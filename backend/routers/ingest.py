"""
POST /api/ingest — dispatches background file processing (Phase 2, 2026-09-16).

Rewritten from a synchronous SSE stream to a bounded, sub-second JSON
dispatcher: Cloud Run kills a long-running request at a hard 300s platform
timeout independent of any app-level retry/timeout tuning, and when that
fired mid-ingest the property row was orphaned at status="Ingesting" with no
final status ever written (see
_Context/Train_Now_Reliability_and_QA_Process_Plan_2026-09-15.md items 1+3,
and migrations/2026-09-16_ingest_background_worker.sql for the full incident
history and DB-side design). The actual file/scrape/merge work now runs in
routers/ingest_worker.py, dispatched via Cloud Tasks — this endpoint's only
job is: resolve the canonical property, do the couple of fast setup calls,
mint a run_id, and fire one task. The frontend gets `property_id` back
immediately and relies entirely on Supabase realtime on the row for progress
(ingest_files/status), not a stream read.

REQ-19: idempotent via canonical property lookup on airbnb_url
REQ-20: 409 lock when status == Ingesting AND the heartbeat is fresh — a
         STALE "Ingesting" (the exact orphaned-row case above) no longer
         blocks retry; see _heartbeat_stale.
REQ-21: status → Ingested once ANY content is usable (a scrape, or at least one
         successful file); a run with nothing usable at all sets Ingest_Error.
         (Enforced in ingest_worker.ingest_maybe_complete now, not here.)
REQ-22: file fingerprints persisted per-file as each one completes, via the
         atomic ingest_record_file_result RPC (see supabase_client.py).
REQ-26: scraper called before any file processing (in ingest_worker.run_start)
REQ-28: scraper failure surfaces error and aborts (in ingest_worker.run_start)
"""

import asyncio
import os
import uuid
from datetime import datetime, timezone

from fastapi import APIRouter, Header, HTTPException
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from services import supabase_client, gemini_merge_resolve, task_queue
import services.gemini_client as gemini_client
from routers import ingest_worker
from routers.messages import _require_host, _require_property_owner

router = APIRouter()

_STALE_HEARTBEAT_S = ingest_worker.STALE_HEARTBEAT_S

# `link_taken` is what the app looks for; it says it in the host's language.
def _link_taken() -> HTTPException:
    return HTTPException(status_code=409, detail="link_taken")


class IngestRequest(BaseModel):
    property_id: str
    property_name: str = ""
    airbnb_url: str = ""


def _heartbeat_stale(heartbeat_iso: str | None) -> bool:
    if not heartbeat_iso:
        return True
    try:
        ts = datetime.fromisoformat(heartbeat_iso.replace("Z", "+00:00"))
    except ValueError:
        return True
    return (datetime.now(timezone.utc) - ts).total_seconds() > _STALE_HEARTBEAT_S


@router.post("/ingest")
async def ingest(req: IngestRequest, authorization: str | None = Header(default=None)):
    airbnb_url = req.airbnb_url.strip()
    temp_id = req.property_id
    owner_id = await _require_host(authorization)

    # A property that already exists at temp_id must be the caller's. Checked
    # before anything below touches it: the canonical-name branch moves
    # temp_id's uploaded files into the caller's own property, and
    # insert_property upserts name/url onto the row. An id with no row yet is
    # simply created owned by the caller.
    existing = await asyncio.to_thread(supabase_client.get_property_owner, temp_id)
    if existing and existing.get("owner_id") != owner_id:
        raise HTTPException(status_code=403, detail="Not your property")

    # Resolve canonical property by nickname, scoped to the current owner so
    # two users naming a property "Bungalowww" get separate rows.
    property_id = temp_id
    property_name_clean = req.property_name.strip()
    if property_name_clean:
        canonical = await asyncio.to_thread(
            supabase_client.get_canonical_property_by_name, property_name_clean, owner_id
        )
        if canonical:
            property_id = canonical["id"]
            # Heartbeat-conditional: a row orphaned at "Ingesting" (the 300s-kill
            # incident this whole rewrite exists to fix) used to 409 EVERY
            # subsequent Train Now click forever — refusing the one thing a host
            # would naturally try. A run that's actually still alive (fresh
            # heartbeat) still locks; a stale one gets silently taken over below.
            if canonical.get("status") == "Ingesting" and not _heartbeat_stale(
                canonical.get("ingest_heartbeat_at")
            ):
                return JSONResponse(
                    status_code=409,
                    content={"detail": "Ingestion already in progress for this property."},
                )

    # Bounded setup work only — a few DB/storage calls, comfortably under a
    # second. The frontend needs property_id back immediately to start its
    # realtime subscription; actual file/scrape processing happens entirely
    # in background Cloud Tasks workers from here on (routers/ingest_worker.py).
    try:
        # The row first: it is refused when another home already uses the link, and
        # the files must not have landed in this home's folder by then.
        await asyncio.to_thread(
            supabase_client.insert_property, property_id, req.property_name, airbnb_url, owner_id
        )
        if property_id != temp_id:
            await asyncio.to_thread(
                supabase_client.move_files_in_storage, temp_id, property_id
            )
    except Exception as exc:
        if supabase_client.is_duplicate(exc):
            raise _link_taken() from None
        return JSONResponse(
            status_code=500,
            content={"detail": f"Could not start ingestion: {type(exc).__name__}: {exc}"},
        )

    run_id = str(uuid.uuid4())
    await asyncio.to_thread(supabase_client.begin_ingest_run, property_id, run_id, {})
    ingest_worker.dispatch_task(
        "/api/ingest-worker/start",
        {"property_id": property_id, "run_id": run_id},
        name=task_queue.sanitize_task_name(f"ing-start-{property_id}-{run_id}"),
    )

    return {"property_id": property_id, "run_id": run_id}


@router.post("/ingest/{property_id}/resume")
async def resume_ingest(property_id: str, authorization: str | None = Header(default=None)):
    """Host-triggered recovery for a stalled property — the self-service
    version of the by-hand fix used on a real stuck property 2026-09-16
    (a direct /merge call). Idempotent by construction (safe to mash):
    terminal status -> no-op; Ingested with no master_json -> enqueue merge
    (exactly that by-hand fix); anything else -> mint a fresh run and
    re-dispatch the remaining work (same path the watchdog uses automatically
    on a stale heartbeat)."""
    await _require_property_owner(authorization, property_id)

    prop = await asyncio.to_thread(supabase_client.get_ingest_run, property_id)
    if prop is None:
        raise HTTPException(status_code=404, detail="Property not found.")

    status = prop.get("status", "")
    terminal = {"Merged", "Conflict_Pending", "Trained", "Fully_Trained"}
    if status in terminal:
        return {"status": status, "message": "Already at a terminal state — nothing to resume."}

    if status == "Ingested" and not prop.get("master_json"):
        run_id = prop.get("ingest_run_id") or ""
        ingest_worker.dispatch_task(
            "/api/ingest-worker/merge-step",
            {"property_id": property_id, "run_id": run_id},
            name=task_queue.sanitize_task_name(f"ing-merge-{property_id}-{run_id or 'resume'}"),
        )
        return {"status": "Ingested", "message": "Merge enqueued."}

    await ingest_worker.resume_run(property_id)
    return {"status": "Ingesting", "message": "Resumed — re-dispatched remaining work."}


class RetryScrapeRequest(BaseModel):
    airbnb_url: str = ""


_ALREADY_TRAINED = {"Merged", "Trained", "Fully_Trained", "Conflict_Pending"}


@router.post("/ingest/{property_id}/retry-scrape")
async def retry_scrape(
    property_id: str, req: RetryScrapeRequest, authorization: str | None = Header(default=None)
):
    """Host-triggered manual retry after the scrape-quality failsafe gave up
    (see migrations/2026-09-17_scrape_retry.sql), covering two distinct
    situations that share the same give-up UI (warning icon + fix-link
    dialog on the property's Overview tab):
      - reason='low_completeness': the property already trained fine on the
        uploaded files, Alfred just couldn't read the listing. A scrape-only
        retry is enough — dispatches the same worker the background retry
        uses, immediately instead of on a delay.
      - reason='unreachable' (or any other non-terminal status): the scrape
        failed hard and ingest never ran at all (REQ-28 aborts on that).
        A scrape-only retry isn't enough here — routes through the existing
        resume_run recovery instead, which reprocesses files + merge too.
    Optionally updates the URL first (the host fixing a stale/private/
    removed link)."""
    await _require_property_owner(authorization, property_id)

    prop = await asyncio.to_thread(supabase_client.get_ingest_run, property_id)
    if prop is None:
        raise HTTPException(status_code=404, detail="Property not found.")

    new_url = req.airbnb_url.strip()
    if new_url:
        try:
            await asyncio.to_thread(
                supabase_client.update_airbnb_url,
                property_id,
                new_url,
                # A not-ready home re-runs the whole training, which skips the scrape
                # when there is listing text: the old link's text must not stand in
                # for the new link. A trained home keeps it until the new read works.
                prop.get("status") not in _ALREADY_TRAINED
                and new_url != (prop.get("airbnb_url") or "").strip(),
            )
        except Exception as exc:
            if supabase_client.is_duplicate(exc):
                raise _link_taken() from None
            raise

    if prop.get("status") not in _ALREADY_TRAINED:
        await ingest_worker.resume_run(property_id)
        return {"status": "retrying", "mode": "resume"}

    # Homes trained before runs existed have no id (the worker needs one to match).
    run_id = prop.get("ingest_run_id")
    if not run_id:
        run_id = str(uuid.uuid4())
        await asyncio.to_thread(supabase_client.set_ingest_run_id, property_id, run_id)

    # Status doesn't change during a scrape-only retry (unlike the resume_run
    # branch above, which already flips to "Ingesting" and gets the existing
    # Processing badge for free) -- without this, nothing signals the retry
    # is in flight and the host sees no feedback between submitting and it
    # resolving. Cleared by run_retry_scrape on its way out either way
    # (success clears scrape_retry entirely, failure re-sets the give-up
    # shape without this key).
    current_retry = dict(prop.get("scrape_retry") or {})
    current_retry["retrying"] = True
    await asyncio.to_thread(supabase_client.set_scrape_retry, property_id, current_retry)

    ingest_worker.dispatch_task(
        "/api/ingest-worker/retry-scrape",
        {"property_id": property_id, "run_id": run_id},
        name=task_queue.sanitize_task_name(f"ing-scraperetry-manual-{property_id}-{uuid.uuid4()}"),
    )
    return {"status": "retrying"}


# ── Add Knowledge ─────────────────────────────────────────────────────────────

class AddKnowledgeRequest(BaseModel):
    property_id: str
    text: str = ""
    storage_path: str = ""  # voice path: "<uuid>/user_uploads/<filename>"


@router.post("/ingest/add-knowledge")
async def add_knowledge(req: AddKnowledgeRequest, authorization: str | None = Header(default=None)):
    await _require_property_owner(authorization, req.property_id)
    if not req.text and not req.storage_path:
        return JSONResponse(status_code=422, content={"detail": "Provide text or storage_path."})

    # Resolve text from voice if needed
    knowledge_text = req.text
    if req.storage_path and not req.text:
        parts = req.storage_path.split("/")
        # storage_path format: <property_id>/user_uploads/<filename>
        if len(parts) >= 3:
            prop_id_from_path = parts[0]
            if prop_id_from_path != req.property_id:
                # Would otherwise read another property's file into this one.
                return JSONResponse(
                    status_code=422,
                    content={"detail": "storage_path must belong to this property."},
                )
            filename = parts[-1]
            ext = filename.rsplit(".", 1)[-1].lower() if "." in filename else "m4a"
            mime = {"m4a": "audio/m4a", "mp3": "audio/mp3", "wav": "audio/wav",
                    "webm": "audio/webm", "ogg": "audio/ogg"}.get(ext, "audio/m4a")
            data = await asyncio.to_thread(
                supabase_client.download_file, prop_id_from_path, filename
            )
            knowledge_text = await gemini_client.process_with_prompt_c(data, mime)

    # Fetch current master_json
    row = await asyncio.to_thread(supabase_client.get_property_for_merge, req.property_id)
    if not row:
        return JSONResponse(status_code=404, content={"detail": "Property not found."})

    # Run Gemini Knowledge Injector. The injection takes seconds: if a training or another
    # note changed the knowledge meanwhile, redo it on the new one instead of overwriting it.
    remembered = False
    for _ in range(3):
        master_json = row.get("master_json") or {}
        result = await gemini_merge_resolve.run_knowledge_injection(master_json, knowledge_text)
        updated_json = result.get("master_json", master_json)
        if not remembered:  # kept for every later training, which rebuilds master_json
            await asyncio.to_thread(
                supabase_client.append_host_told, req.property_id, [knowledge_text])
            remembered = True
        row = await asyncio.to_thread(supabase_client.get_property_for_merge, req.property_id) or row
        if (row.get("master_json") or {}) == master_json:
            break

    # Persist
    await asyncio.to_thread(supabase_client.update_master_json, req.property_id, updated_json)

    return {"status": "ok", "master_json": updated_json, "changes_log": result.get("changes_log", [])}


# ── Knowledge Base Query ──────────────────────────────────────────────────────

class QueryKnowledgeRequest(BaseModel):
    property_id: str
    question: str


@router.post("/ingest/query-knowledge")
async def query_knowledge(req: QueryKnowledgeRequest, authorization: str | None = Header(default=None)):
    await _require_property_owner(authorization, req.property_id)
    prop = await asyncio.to_thread(supabase_client.get_property_for_chat, req.property_id)
    if not prop:
        raise HTTPException(status_code=404, detail="Property not found.")
    master_json = prop.get("master_json")
    if not master_json:
        raise HTTPException(
            status_code=422,
            detail="No knowledge base found for this property. Ingest and merge files first.",
        )
    learned_knowledge = prop.get("learned_knowledge") or []
    answer = await gemini_client.query_knowledge_base(
        master_json, req.question, learned_knowledge=learned_knowledge
    )
    return {"answer": answer}
