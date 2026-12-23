import os
import secrets
import uuid
from datetime import datetime, timedelta, timezone

import httpx
from supabase import create_client, Client

from services import stay

_client: Client | None = None


class _RetryReads(httpx.BaseTransport):
    """The database closes an idle connection now and then, and the next request on
    it fails with "Server disconnected" (Sentry ALFRED-BACKEND-D). A read is safe to
    send again; a write is not, it may already have been saved."""

    def __init__(self, inner: httpx.BaseTransport):
        self._inner = inner

    def handle_request(self, request: httpx.Request) -> httpx.Response:
        try:
            return self._inner.handle_request(request)
        except httpx.RemoteProtocolError:
            if request.method not in ("GET", "HEAD"):
                raise
            return self._inner.handle_request(request)

    def close(self) -> None:
        self._inner.close()


def get_client() -> Client:
    global _client
    if _client is None:
        url = os.environ["SUPABASE_URL"]
        key = os.environ["SUPABASE_SERVICE_ROLE_KEY"]
        _client = create_client(url, key)
        # ponytail: a private httpx attribute (httpx is pinned). Handing our own
        # client to supabase would share it between database and storage.
        session = _client.postgrest.session
        session._transport = _RetryReads(session._transport)
    return _client


def _is_uuid(value: str) -> bool:
    try:
        uuid.UUID(value)
        return True
    except (ValueError, AttributeError, TypeError):
        return False


def is_duplicate(exc: Exception) -> bool:
    """A database refusal because the value is already taken."""
    return getattr(exc, "code", None) == "23505" or "duplicate key" in str(exc).lower()


BUCKET = "Property_assets"


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


# ── Property row ──────────────────────────────────────────────────────────────

def insert_property(
    property_id: str,
    name: str = "",
    airbnb_url: str = "",
    owner_id: str | None = None,
) -> None:
    """Upsert a row in the properties table, preserving existing fields.

    owner_id is set ONLY when the row is being created for the first time.
    On subsequent upserts (re-ingest, status update, etc.) the existing
    owner_id is preserved — never silently overwritten. Prevents accidental
    cross-tenant property transfer when two users ingest the same nickname
    (see BUG-004 / bug-backlog).
    """
    client = get_client()

    # Check if row already exists. If yes, never touch owner_id.
    existing = (
        client.table("properties")
        .select("id, owner_id")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    is_new_row = existing is None or existing.data is None

    row: dict = {"id": property_id, "updated_at": _now()}
    if name:
        row["name"] = name
    if airbnb_url:
        row["airbnb_url"] = airbnb_url
    if owner_id and is_new_row:
        row["owner_id"] = owner_id
    client.table("properties").upsert(row).execute()


def get_canonical_property(airbnb_url: str) -> dict | None:
    """Find an existing property by airbnb_url. Returns the row or None. (REQ-01, REQ-19)"""
    client = get_client()
    result = (
        client.table("properties")
        .select("id, status, name")
        .eq("airbnb_url", airbnb_url)
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def get_canonical_property_by_name(name: str, owner_id: str | None = None) -> dict | None:
    """Find an existing property by nickname, scoped to a specific owner.

    Returns None unless an owner_id is provided — prevents cross-tenant
    name collisions where User B's "Bungalowww" ingest hijacks User A's
    property. (BUG-004 / bug-backlog)

    Anonymous / unauthenticated ingests (owner_id=None) deliberately get
    no canonical match — they will create a fresh property row.
    """
    if not owner_id:
        return None
    client = get_client()
    result = (
        client.table("properties")
        .select("id, status, name, owner_id, ingest_heartbeat_at")
        .eq("name", name)
        .eq("owner_id", owner_id)
        .is_("deleted_at", "null")  # B2: never treat a soft-deleted tombstone as
        .maybe_single()             # canonical — re-adding must create a fresh row,
        .execute()                  # not silently revive (and re-hide) the tombstone.
    )
    return result.data if result else None


def update_status(property_id: str, status: str) -> None:
    """PATCH properties SET status = <status>, updated_at = NOW() WHERE id = property_id."""
    client = get_client()
    client.table("properties").update(
        {"status": status, "updated_at": _now()}
    ).eq("id", property_id).execute()


def save_scraped_markdown(property_id: str, scraped_markdown: str) -> None:
    """Write scraped_markdown to the property row. Called by ingestor after scraper response. (REQ-27 reliability)"""
    client = get_client()
    client.table("properties").update(
        {"scraped_markdown": scraped_markdown, "updated_at": _now()}
    ).eq("id", property_id).execute()


def save_photo_triage(
    property_id: str, curated_photos: list[dict], rejected_photos: list[dict]
) -> None:
    """Write the two-phase photo triage results to the property row. Non-fatal
    if it fails — the scraper wraps triage in try/except and simply never
    calls this on error, leaving both columns at their `[]` default."""
    client = get_client()
    client.table("properties").update(
        {
            "curated_photos": curated_photos,
            "rejected_photos": rejected_photos,
            "updated_at": _now(),
        }
    ).eq("id", property_id).execute()


# ── Scrape-quality retry (failsafe) ─────────────────────────────────────────
# Added 2026-09-17 after a real incident (Firecrawl cache serving an
# incomplete Airbnb page indefinitely — root-caused and fixed directly in
# scraper/main.py). This is the failsafe layer for whatever *other* cause
# might one day produce the same "Low completeness" signal. See
# migrations/2026-09-17_scrape_retry.sql for the column's shape.

def set_scrape_retry(property_id: str, data: dict) -> None:
    """Write the scrape_retry bookkeeping dict wholesale — callers always
    pass the complete intended shape (schedule a retry, or record a give-up),
    never a partial patch, so there's no read-modify-write race to guard."""
    client = get_client()
    client.table("properties").update(
        {"scrape_retry": data, "updated_at": _now()}
    ).eq("id", property_id).execute()


def get_property_for_scrape_retry(property_id: str) -> dict | None:
    """Fetch fields needed by the background/manual scrape-retry worker."""
    client = get_client()
    result = (
        client.table("properties")
        .select(
            "name, status, airbnb_url, ingest_run_id, scraped_markdown, "
            "ingested_markdown, curated_photos, master_json"
        )
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def set_ingest_run_id(property_id: str, run_id: str) -> None:
    """Give a home a run id without starting a run (status stays as it is)."""
    get_client().table("properties").update(
        {"ingest_run_id": run_id, "updated_at": _now()}
    ).eq("id", property_id).execute()


def update_airbnb_url(
    property_id: str, airbnb_url: str, drop_scraped_text: bool = False
) -> None:
    """Host-triggered fix for a link the give-up state flagged as unreadable."""
    client = get_client()
    patch = {"airbnb_url": airbnb_url, "updated_at": _now()}
    if drop_scraped_text:
        patch["scraped_markdown"] = None
    client.table("properties").update(patch).eq("id", property_id).execute()


def append_ingested_markdown(property_id: str, new_markdown: str) -> None:
    """Fetch existing ingested_markdown, append new_markdown, and save back."""
    client = get_client()
    result = (
        client.table("properties")
        .select("ingested_markdown")
        .eq("id", property_id)
        .single()
        .execute()
    )
    existing = (result.data or {}).get("ingested_markdown") or ""
    combined = existing + "\n\n---\n\n" + new_markdown if existing else new_markdown
    client.table("properties").update(
        {"ingested_markdown": combined, "updated_at": _now()}
    ).eq("id", property_id).execute()


# ── File fingerprints ─────────────────────────────────────────────────────────

def get_file_fingerprints(property_id: str) -> dict:
    """Fetch file_fingerprints JSONB for a property. Returns {} if row not found. (REQ-22)"""
    client = get_client()
    result = (
        client.table("properties")
        .select("file_fingerprints")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    return (result.data or {}).get("file_fingerprints") or {}


def update_file_fingerprints(property_id: str, fingerprints: dict) -> None:
    """Write updated file_fingerprints JSONB back to the property row. (REQ-22)"""
    client = get_client()
    client.table("properties").update(
        {"file_fingerprints": fingerprints, "updated_at": _now()}
    ).eq("id", property_id).execute()


# ── Ingest worker (Cloud Tasks background jobs) ─────────────────────────────
# Added 2026-09-16, Phase 2 of Train Now reliability. See
# migrations/2026-09-16_ingest_background_worker.sql for the three RPC
# functions wrapped below — they exist because concurrent per-file workers
# need an atomic read-modify-write on the ingest_files jsonb column; a plain
# postgrest UPDATE can't express that the way it can a single conditional
# field (see claim_merge, which doesn't need an RPC for that reason).

def begin_ingest_run(
    property_id: str,
    run_id: str,
    file_states: dict[str, str],
    expected_run_id: str | None = None,
) -> bool:
    """Mint a fresh run: status -> Ingesting, set the fencing token (any
    in-flight task carrying the OLD run_id becomes a no-op the moment it next
    calls an RPC), seed ingest_files with each file's starting state
    ('pending' or 'skipped' — computed by the caller via hash_guard before
    this call), stamp a heartbeat so it doesn't read as stale immediately.

    expected_run_id (2026-09-19): ingest_worker.run_start calls this a SECOND
    time, after the scrape completes, to re-seed ingest_files with the real
    per-file plan — that call was completely unconditional (no ingest_run_id
    check at all), so a Stop click landing mid-scrape got silently undone the
    instant the scrape finished: this write blindly resurrected the original
    run_id and flipped status back to Ingesting, and the pipeline carried on
    to a real merge minutes later with no further host action (found live,
    the actual mechanism behind "Stop appeared to work but training
    continued anyway" — claim_merge's own fencing was necessary but not
    sufficient, since the row was never really cancelled to begin with by the
    time file/merge work ran). The initial call from the /ingest dispatcher
    and resume_run's call are deliberately starting a run, not continuing an
    existing one — they pass None (unconditional, unchanged). Returns
    whether the write matched -- always True when expected_run_id is None.
    """
    client = get_client()
    files = {name: {"state": state} for name, state in file_states.items()}
    query = (
        client.table("properties")
        .update({
            "status": "Ingesting",
            "ingest_run_id": run_id,
            "ingest_files": files,
            "ingest_stage": "processing",
            "ingest_heartbeat_at": _now(),
            "updated_at": _now(),
        })
        .eq("id", property_id)
    )
    if expected_run_id is not None:
        query = query.eq("ingest_run_id", expected_run_id)
    result = query.execute()
    return bool(result.data)


def get_ingest_run(property_id: str) -> dict | None:
    """Everything a worker task or the /resume endpoint needs to act on a run."""
    client = get_client()
    result = (
        client.table("properties")
        .select(
            "id, owner_id, name, status, airbnb_url, ingest_run_id, ingest_files, "
            "ingest_heartbeat_at, ingest_stage, file_fingerprints, scraped_markdown, "
            "ingested_markdown, master_json, scrape_retry"
        )
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def touch_ingest_heartbeat(property_id: str, run_id: str, stage: str | None = None) -> None:
    """Cheap liveness signal for a step that isn't a per-file claim (e.g. mid-
    scrape, before any file work has started) — keeps the watchdog from
    mistaking a slow-but-alive step for a dead one."""
    client = get_client()
    row: dict = {"ingest_heartbeat_at": _now()}
    if stage:
        row["ingest_stage"] = stage
    client.table("properties").update(row) \
        .eq("id", property_id).eq("ingest_run_id", run_id).execute()


def claim_ingest_file(property_id: str, run_id: str, filename: str) -> bool:
    """Atomically mark one file 'running' + bump its attempt count. False means
    this task's run_id no longer matches the row — a zombie task from a run
    that Resume/watchdog already superseded. The caller must then do nothing."""
    client = get_client()
    result = client.rpc("ingest_claim_file", {
        "p_property_id": property_id, "p_run_id": run_id, "p_filename": filename,
    }).execute()
    return bool(result.data)


def record_ingest_file_result(
    property_id: str, run_id: str, filename: str, state: str,
    markdown: str | None = None, fingerprint_size: int | None = None,
    error: str | None = None,
) -> bool:
    """Atomically persist one file's TERMINAL outcome ('done' or 'failed') —
    markdown concat + fingerprint write + per-file state, one statement, so
    concurrent file workers can't lose-update each other the way the old
    sequential-only append_ingested_markdown/update_file_fingerprints could.
    Only call this on a terminal result; a transient failure that Cloud Tasks
    will retry should NOT write here (see ingest_worker.py) — the next claim's
    bumped attempt count is what the UI's "Retrying (n)" reads."""
    if state not in ("done", "failed"):
        raise ValueError(f"record_ingest_file_result: invalid state {state!r}")
    client = get_client()
    result = client.rpc("ingest_record_file_result", {
        "p_property_id": property_id, "p_run_id": run_id, "p_filename": filename,
        "p_state": state, "p_markdown": markdown,
        "p_fingerprint_size": fingerprint_size, "p_error": error,
    }).execute()
    return bool(result.data)


def maybe_complete_ingest(property_id: str, run_id: str) -> str | None:
    """Atomically flip status Ingesting -> Ingested/Ingest_Error once every
    entry in ingest_files is terminal. Every file-worker calls this after its
    own file finishes; the DB-side WHERE-guarded UPDATE means only the one
    that actually observes zero remaining pending/running files gets a
    non-None return — that's the signal to enqueue the merge task, so exactly
    one merge gets enqueued no matter how many workers finish at once."""
    client = get_client()
    result = client.rpc("ingest_maybe_complete", {
        "p_property_id": property_id, "p_run_id": run_id,
    }).execute()
    return result.data


def claim_merge(property_id: str, run_id: str) -> bool:
    """Atomically flip Ingested -> Merging. No RPC needed — a single
    conditional field UPDATE is already atomic under Postgres's own row lock,
    unlike the jsonb read-modify-write functions above. A retried/duplicate
    merge task loses this race and does nothing; True means THIS call won it.

    Fenced on ingest_run_id (2026-09-19) — this used to check status alone,
    so a Stopped run's already-in-flight file completion could still claim
    and run a full merge minutes after cancel_initial_ingest_run cleared the
    row, silently overwriting the cancellation (found live: Stop appeared to
    work, the property kept training in the background anyway)."""
    client = get_client()
    result = (
        client.table("properties")
        .update({"status": "Merging", "updated_at": _now()})
        .eq("id", property_id).eq("status", "Ingested").eq("ingest_run_id", run_id)
        .execute()
    )
    return bool(result.data)


# ── Storage ───────────────────────────────────────────────────────────────────

def list_upload_files(property_id: str) -> list[dict]:
    """List files at Property_assets/{property_id}/user_uploads/."""
    client = get_client()
    resp = client.storage.from_(BUCKET).list(
        f"{property_id}/user_uploads",
        {"limit": 100, "offset": 0, "sortBy": {"column": "name", "order": "asc"}},
    )
    return resp or []


def download_file(property_id: str, filename: str) -> bytes:
    """Download a file from Supabase Storage. Returns raw bytes."""
    client = get_client()
    path = f"{property_id}/user_uploads/{filename}"
    return client.storage.from_(BUCKET).download(path)


_CHAT_MEDIA_BUCKET = "chat_media"


def upload_chat_media(path: str, data: bytes, content_type: str) -> None:
    """Upload guest media (from Telegram) into the chat_media bucket so the host
    sees it in the dashboard, just like web-uploaded media. Path convention
    matches the web client: "{conversation_id}/chat_media/{filename}"."""
    client = get_client()
    client.storage.from_(_CHAT_MEDIA_BUCKET).upload(
        path, data, {"content-type": content_type, "upsert": "false"}
    )


def download_chat_media(path: str) -> bytes:
    """Download raw bytes of a chat_media object (for Gemini analysis)."""
    client = get_client()
    return client.storage.from_(_CHAT_MEDIA_BUCKET).download(path)


def upload_host_avatar(uid: str, data: bytes, content_type: str, ext: str) -> str:
    """Upload a host's avatar to host_avatars/{uid}/ under the SERVICE role and
    return its public URL. The caller (backend) authenticates the host token and
    scopes the path to their own uid, so this is a safe bypass of the storage
    RLS write policy — which the Flutter web client couldn't satisfy directly."""
    client = get_client()
    ts = int(datetime.now(timezone.utc).timestamp() * 1000)
    path = f"{uid}/avatar_{ts}.{ext}"
    client.storage.from_("host_avatars").upload(
        path, data, {"content-type": content_type, "upsert": "true"}
    )
    return client.storage.from_("host_avatars").get_public_url(path)


def count_recent_guest_media(
    conversation_id: str,
    since_iso: str,
    kinds: tuple[str, ...] = ("image", "audio"),
) -> int:
    """Guest media messages of `kinds` in this conversation since `since_iso` —
    feeds the media-burst escalation (a guest sending several photos usually
    wants a human to look)."""
    client = get_client()
    result = (
        client.table("messages")
        .select("id", count="exact")
        .eq("conversation_id", conversation_id)
        .eq("sender_type", "guest")
        .in_("message_type", list(kinds))
        .gte("created_at", since_iso)
        .execute()
    )
    return result.count or 0


def move_files_in_storage(src_id: str, dest_id: str) -> None:
    """Move all user_uploads from src_id folder to dest_id folder. (REQ-01, REQ-19)"""
    client = get_client()
    files = list_upload_files(src_id)
    for f in files:
        src_path = f"{src_id}/user_uploads/{f['name']}"
        dest_path = f"{dest_id}/user_uploads/{f['name']}"
        try:
            client.storage.from_(BUCKET).move(src_path, dest_path)
        except Exception as exc:
            print(f"move_files_in_storage: failed to move {src_path} → {dest_path}: {exc}")


# ── Merge / Resolve ───────────────────────────────────────────────────────────

def get_property_for_merge(property_id: str) -> dict | None:
    """Fetch fields needed by the merge endpoint."""
    client = get_client()
    result = (
        client.table("properties")
        .select("status, scraped_markdown, ingested_markdown, master_json, curated_photos")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def save_merge_result(
    property_id: str,
    master_json_dict: dict,
    status: str,
    conflict_status: str,
    expected_run_id: str | None = None,
) -> bool:
    """Write master_json, status, and Conflict_status after a successful merge.

    expected_run_id (2026-09-19): the background merge-step task passes the
    run_id it was claimed under so this final write is fenced too, not just
    claim_merge's entry -- a Gemini merge call can run for many seconds after
    claim_merge succeeds, wide enough for a Stop click to land mid-call and
    clear ingest_run_id before this write commits. None (the host-triggered
    /merge endpoint's own call, which has no run_id concept) keeps the prior
    unconditional behavior. Returns whether the write actually matched a row
    -- always True when expected_run_id is None."""
    client = get_client()
    query = (
        client.table("properties")
        .update({
            "master_json": master_json_dict,
            "status": status,
            "Conflict_status": conflict_status,
            "updated_at": _now(),
        })
        .eq("id", property_id)
    )
    if expected_run_id is not None:
        query = query.eq("ingest_run_id", expected_run_id)
    result = query.execute()
    return bool(result.data)


def set_guest_facing_name_if_unset(
    property_id: str, name: str, expected_run_id: str | None = None
) -> None:
    """Store training's suggested guest-facing name only while the column is
    NULL: a name the host saved, or '' (they emptied it), is never overwritten.
    expected_run_id fences it like save_merge_result, so a stopped run leaves
    no name behind."""
    query = (
        get_client().table("properties")
        .update({"guest_facing_name": name})
        .eq("id", property_id)
        .is_("guest_facing_name", "null")
    )
    if expected_run_id is not None:
        query = query.eq("ingest_run_id", expected_run_id)
    query.execute()


def get_property_for_resolve(property_id: str) -> dict | None:
    """Fetch fields needed by the resolve endpoint."""
    client = get_client()
    result = (
        client.table("properties")
        .select("status, master_json, resolution_history")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def save_resolve_result(
    property_id: str,
    master_json_dict: dict,
    history_text_entry: str,
    history_json_entry: dict | None,
    status: str,
    conflict_status: str,
) -> None:
    """Append history_text_entry to resolution_history (append-only),
    replace resolution_history_json, and write the updated master_json."""
    client = get_client()
    existing_result = (
        client.table("properties")
        .select("resolution_history")
        .eq("id", property_id)
        .single()
        .execute()
    )
    existing = (existing_result.data or {}).get("resolution_history") or ""
    if history_text_entry:
        combined = existing + "\n\n---\n\n" + history_text_entry if existing else history_text_entry
    else:
        combined = existing
    client.table("properties").update({
        "master_json": master_json_dict,
        "resolution_history": combined,
        "resolution_history_json": history_json_entry,
        "status": status,
        "Conflict_status": conflict_status,
        "updated_at": _now(),
    }).eq("id", property_id).execute()


# ── Messenger ─────────────────────────────────────────────────────────────────

def get_guest_by_booking_id(booking_id: str) -> dict | None:
    client = get_client()
    result = (
        client.table("guests")
        .select("id, name, booking_id, property_id, preferred_language, "
                "telegram_chat_id, whatsapp_wa_id, check_in, check_out, stay_timezone")
        .eq("booking_id", booking_id)
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def get_guest_by_telegram_chat_id(chat_id: str) -> dict | None:
    """Find the guest linked to a Telegram chat (via /start <booking_id>)."""
    client = get_client()
    result = (
        client.table("guests")
        .select("id, name, booking_id, property_id, preferred_language, "
                "telegram_chat_id, whatsapp_wa_id")
        .eq("telegram_chat_id", str(chat_id))
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def link_guest_telegram(booking_id: str, chat_id: str) -> None:
    """Attach a Telegram chat to a guest booking.

    A Telegram account maps to exactly one booking (unique index on
    telegram_chat_id). So first RELEASE this chat from any other booking it was
    linked to, then attach it here. This makes /start on a new booking MOVE the
    link instead of hitting a unique violation — needed for a returning guest
    (new stay, same Telegram) and for testing several bookings from one account.
    """
    client = get_client()
    cid = str(chat_id)
    client.table("guests").update({"telegram_chat_id": None}) \
        .eq("telegram_chat_id", cid).neq("booking_id", booking_id).execute()
    client.table("guests").update({"telegram_chat_id": cid}) \
        .eq("booking_id", booking_id).execute()


def get_guest_by_whatsapp_wa_id(wa_id: str) -> dict | None:
    """Find the guest linked to a WhatsApp sender.

    `wa_id` is Meta's identifier for the sender: their phone number in E.164
    WITHOUT the leading '+' (e.g. "5215512345678"). Always compare as text.
    """
    client = get_client()
    result = (
        client.table("guests")
        .select("id, name, booking_id, property_id, preferred_language, "
                "telegram_chat_id, whatsapp_wa_id")
        .eq("whatsapp_wa_id", str(wa_id))
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def link_guest_whatsapp(booking_id: str, wa_id: str) -> None:
    """Attach a WhatsApp sender to a guest booking.

    Same contract as link_guest_telegram: one WhatsApp account maps to at most one
    booking (partial unique index on whatsapp_wa_id), so RELEASE the id from any
    other booking first, then attach it here. That makes a returning guest's new
    booking MOVE the link instead of hitting a unique violation — and lets one
    phone test several bookings.
    """
    client = get_client()
    wid = str(wa_id)
    client.table("guests").update({"whatsapp_wa_id": None}) \
        .eq("whatsapp_wa_id", wid).neq("booking_id", booking_id).execute()
    client.table("guests").update({"whatsapp_wa_id": wid}) \
        .eq("booking_id", booking_id).execute()


def update_guest_language(booking_id: str, language: str) -> None:
    """Persist the established conversation language so future turns have a stable
    anchor (avoids re-detecting from scratch each message). Only meaningful,
    non-empty values are written."""
    if not language or not language.strip():
        return
    client = get_client()
    client.table("guests").update(
        {"preferred_language": language.strip().lower()}
    ).eq("booking_id", booking_id).execute()


def get_guest_by_conversation_id(conversation_id: str) -> dict | None:
    """Resolve the guest behind a conversation — used to deliver a host reply to
    the guest's Telegram chat when they're Telegram-linked."""
    client = get_client()
    conv = (
        client.table("conversations")
        .select("booking_id")
        .eq("id", conversation_id)
        .maybe_single()
        .execute()
    )
    if not (conv and conv.data):
        return None
    return get_guest_by_booking_id(conv.data["booking_id"])


def get_property_for_chat(property_id: str) -> dict | None:
    client = get_client()
    result = (
        client.table("properties")
        .select("id, owner_id, master_json, name, learned_knowledge, deleted_at, "
                "welcome_also_english, guest_facing_name")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    return result.data if result else None


# ── Host Telegram linking (escalation alerts + reply-from-Telegram) ────────────
# Host-side analogue of the guest telegram_chat_id/whatsapp_wa_id linking above.

_HOST_LINK_CODE_TTL_MIN = 10


def create_host_telegram_link_code(host_id: str) -> str:
    """Mint a one-time Telegram-connect code for this host, upserting
    host_profiles the same lazy way ProfileDialog already does (a host may not
    have a row yet). High-entropy + short-lived: a valid code grants "receive
    this host's escalation alerts and can reply to guests as this host," so it
    is a credential, not a cosmetic id — see the migration's WHY note."""
    client = get_client()
    code = secrets.token_urlsafe(12)
    expires_at = (
        datetime.now(timezone.utc) + timedelta(minutes=_HOST_LINK_CODE_TTL_MIN)
    ).isoformat()
    client.table("host_profiles").upsert({
        "id": host_id,
        "telegram_link_code": code,
        "telegram_link_code_expires_at": expires_at,
    }).execute()
    return code


def resolve_host_telegram_code(code: str) -> str | None:
    """Host id for an unexpired link code, or None (unknown or expired) — the
    caller must not link on None. Does not consume the code; link_host_telegram
    clears it on success."""
    client = get_client()
    result = (
        client.table("host_profiles")
        .select("id, telegram_link_code_expires_at")
        .eq("telegram_link_code", code)
        .maybe_single()
        .execute()
    )
    if not (result and result.data):
        return None
    expires_at = result.data.get("telegram_link_code_expires_at")
    if not expires_at:
        return None
    try:
        stamp = datetime.fromisoformat(expires_at.replace("Z", "+00:00"))
    except ValueError:
        return None
    if datetime.now(timezone.utc) > stamp:
        return None
    return result.data["id"]


def link_host_telegram(host_id: str, chat_id: str) -> None:
    """Attach a Telegram chat to a host account and clear the one-time code.

    Mirrors link_guest_telegram's "move, don't duplicate" contract: release
    this chat_id from any OTHER host first (so re-tapping Start from a new
    phone moves the link rather than hitting the unique index), then attach it
    here and consume the code.
    """
    client = get_client()
    cid = str(chat_id)
    client.table("host_profiles").update({"telegram_chat_id": None}) \
        .eq("telegram_chat_id", cid).neq("id", host_id).execute()
    client.table("host_profiles").update({
        "telegram_chat_id": cid,
        "telegram_link_code": None,
        "telegram_link_code_expires_at": None,
    }).eq("id", host_id).execute()


def get_host_telegram_chat_id(host_id: str) -> str | None:
    """The linked Telegram chat_id for a host, or None if never connected."""
    result = (
        get_client().table("host_profiles")
        .select("telegram_chat_id")
        .eq("id", host_id)
        .maybe_single()
        .execute()
    )
    return (result.data or {}).get("telegram_chat_id") if result else None


def get_host_by_telegram_chat_id(chat_id) -> str | None:
    """Host id linked to this Telegram chat, or None — the common case, since
    most inbound chats are guests, not hosts."""
    result = (
        get_client().table("host_profiles")
        .select("id")
        .eq("telegram_chat_id", str(chat_id))
        .maybe_single()
        .execute()
    )
    return (result.data or {}).get("id") if result else None


def get_host_notification_settings(host_id: str) -> dict:
    """A host's email-escalation settings and app language, or all-empty defaults
    if the row doesn't exist yet. Callers treat a missing row the same as
    "not configured".

    Selects * on purpose: naming ui_locale would fail the whole read (and with it
    the email alert) on a database that doesn't have the column yet."""
    result = (
        get_client().table("host_profiles")
        .select("*")
        .eq("id", host_id)
        .maybe_single()
        .execute()
    )
    data = (result.data or {}) if result else {}
    return {
        "notification_email": data.get("notification_email"),
        "escalation_email_enabled": bool(data.get("escalation_email_enabled")),
        "escalation_email_unsub_token": data.get("escalation_email_unsub_token"),
        "escalation_email_confirm_expires_at": data.get("escalation_email_confirm_expires_at"),
        "ui_locale": data.get("ui_locale"),
    }


def update_host_escalation_email(
    host_id: str, email: str | None, enabled: bool, unsub_token: str | None,
    confirm_hash: str | None = None, confirm_expires_at: str | None = None,
) -> None:
    """Persist a host's email-escalation settings. unsub_token is the caller's
    responsibility to (re)generate on activation — this just stores it.
    The pending-confirmation pair defaults to None, so every caller that
    doesn't pass it (unsubscribe, disconnect) also cancels a pending request.
    A host's own session cannot write these columns (DB trigger
    host_profiles_lock_alert_email_cols) — only this service-role path can."""
    get_client().table("host_profiles").update({
        "notification_email": email,
        "escalation_email_enabled": enabled,
        "escalation_email_unsub_token": unsub_token,
        "escalation_email_confirm_hash": confirm_hash,
        "escalation_email_confirm_expires_at": confirm_expires_at,
    }).eq("id", host_id).execute()


def get_pending_escalation_email(token_hash: str) -> str | None:
    """Address awaiting confirmation for this token hash, or None if the link
    is unknown, already used, or past its expiry. Read-only."""
    result = (
        get_client().table("host_profiles")
        .select("notification_email")
        .eq("escalation_email_confirm_hash", token_hash)
        .gt("escalation_email_confirm_expires_at", _now())
        .maybe_single()
        .execute()
    )
    return (result.data or {}).get("notification_email") if result else None


def confirm_escalation_email(token_hash: str, unsub_token: str) -> str | None:
    """Atomically turn a still-valid pending confirmation into an active alert
    address (one UPDATE, so a double click or a race can't confirm twice).
    Returns the confirmed address, or None if the link is unknown/used/expired."""
    result = (
        get_client().table("host_profiles")
        .update({
            "escalation_email_enabled": True,
            "escalation_email_unsub_token": unsub_token,
            "escalation_email_confirm_hash": None,
            "escalation_email_confirm_expires_at": None,
        })
        .eq("escalation_email_confirm_hash", token_hash)
        .gt("escalation_email_confirm_expires_at", _now())
        .execute()
    )
    rows = result.data or []
    return rows[0].get("notification_email") if rows else None


def escalation_email_recently_requested(
    email: str, exclude_host_id: str, issued_after_expiry: str,
) -> bool:
    """True if ANOTHER host asked for a confirmation to this address recently
    (their pending expiry is later than `issued_after_expiry`, i.e. it was
    issued inside the cooldown window). Stops one address being mail-bombed
    from many accounts."""
    result = (
        get_client().table("host_profiles")
        .select("id")
        .eq("notification_email", email)
        .neq("id", exclude_host_id)
        .gt("escalation_email_confirm_expires_at", issued_after_expiry)
        .limit(1)
        .execute()
    )
    return bool(result.data)


def get_host_id_by_unsub_token(token: str) -> str | None:
    """Host id owning this unsubscribe token, or None if it doesn't match any
    row (already used with a since-regenerated token, or never valid)."""
    result = (
        get_client().table("host_profiles")
        .select("id")
        .eq("escalation_email_unsub_token", token)
        .maybe_single()
        .execute()
    )
    return (result.data or {}).get("id") if result else None


# ── Phone alerts (web push): backend-only table, one row per host device ─────

def upsert_push_subscription(
    host_id: str, endpoint: str, p256dh: str, auth: str, user_agent: str | None,
) -> None:
    """Keyed on endpoint: subscribing again, or another host signing in on the
    same device, takes over the row — one device never gets two alerts."""
    get_client().table("push_subscriptions").upsert({
        "host_id": host_id, "endpoint": endpoint, "p256dh": p256dh,
        "auth": auth, "user_agent": user_agent,
    }, on_conflict="endpoint").execute()


def delete_host_push_subscription(host_id: str, endpoint: str) -> None:
    """The host switched a device off — only ever their own row."""
    (get_client().table("push_subscriptions").delete()
     .eq("endpoint", endpoint).eq("host_id", host_id).execute())


def list_push_subscriptions(host_id: str) -> list[dict]:
    result = (
        get_client().table("push_subscriptions")
        .select("endpoint, p256dh, auth")
        .eq("host_id", host_id)
        .execute()
    )
    return result.data or []


def delete_push_subscription(endpoint: str) -> None:
    """The push service says this device is gone."""
    get_client().table("push_subscriptions").delete().eq("endpoint", endpoint).execute()


def mark_push_success(endpoint: str) -> None:
    get_client().table("push_subscriptions").update(
        {"last_success_at": _now()}
    ).eq("endpoint", endpoint).execute()


def _conversation_display_names(
    client, property_id: str, booking_id: str,
) -> tuple[str | None, str | None]:
    """(guest_name, property_name) for a single conversation — shared by the
    few host-facing lookups below that resolve one conversation at a time.
    get_active_intervene_conversations batches its own version instead, since
    it may resolve many at once."""
    prop = client.table("properties").select("name") \
        .eq("id", property_id).maybe_single().execute()
    guest = client.table("guests").select("name") \
        .eq("booking_id", booking_id).maybe_single().execute()
    return (
        (guest.data or {}).get("name") if guest else None,
        (prop.data or {}).get("name") if prop else None,
    )


def get_conversation_by_host_alert_message_id(
    host_id: str, message_id: int,
) -> dict | None:
    """Resolve a Telegram reply-to onto its conversation, scoped to this host's
    OWN properties — a reply-to belonging to a different host's alert (should
    never happen, but never trust client-supplied ids) returns None rather than
    ever touching another host's conversation."""
    client = get_client()
    conv_res = (
        client.table("conversations")
        .select("id, booking_id, property_id, mode")
        .eq("host_alert_message_id", message_id)
        .maybe_single()
        .execute()
    )
    if not (conv_res and conv_res.data):
        return None
    conv = conv_res.data
    if not host_owns_property(host_id, conv["property_id"]):
        return None
    guest_name, property_name = _conversation_display_names(
        client, conv["property_id"], conv["booking_id"]
    )
    return {
        "id": conv["id"],
        "booking_id": conv["booking_id"],
        "mode": conv.get("mode"),
        "guest_name": guest_name,
        "property_name": property_name,
    }


def get_conversation_for_host_lock(host_id: str, booking_id: str) -> dict | None:
    """Resolve a booking_id (a Telegram lock, or a picker's select_<booking_id>
    callback) onto its conversation, scoped to this host's OWN properties —
    same ownership contract as get_conversation_by_host_alert_message_id.
    Includes `mode` so the caller can detect a stale lock/selection (the
    conversation was resolved some other way, e.g. the dashboard)."""
    client = get_client()
    guest_res = (
        client.table("guests").select("property_id")
        .eq("booking_id", booking_id).maybe_single().execute()
    )
    if not (guest_res and guest_res.data):
        return None
    property_id = guest_res.data["property_id"]
    if not host_owns_property(host_id, property_id):
        return None
    conv_res = (
        client.table("conversations").select("id, mode")
        .eq("booking_id", booking_id).maybe_single().execute()
    )
    if not (conv_res and conv_res.data):
        return None
    guest_name, property_name = _conversation_display_names(
        client, property_id, booking_id
    )
    return {
        "id": conv_res.data["id"],
        "mode": conv_res.data.get("mode"),
        "guest_name": guest_name,
        "property_name": property_name,
    }


def get_host_active_conversation_booking_id(host_id: str) -> str | None:
    """The booking_id a host's plain Telegram messages currently route to, or
    None if unlocked."""
    result = (
        get_client().table("host_profiles")
        .select("active_conversation_booking_id")
        .eq("id", host_id)
        .maybe_single()
        .execute()
    )
    return (result.data or {}).get("active_conversation_booking_id") if result else None


def set_host_active_conversation(host_id: str, booking_id: str | None) -> None:
    """Set (or clear, with None) this host's Telegram 'locked-in' conversation."""
    get_client().table("host_profiles").update(
        {"active_conversation_booking_id": booking_id}
    ).eq("id", host_id).execute()


def get_active_intervene_conversations(host_id: str) -> list[dict]:
    """Every conversation currently awaiting a host reply, across all of this
    host's properties — the single-active-escalation fallback for a Telegram
    reply that isn't a reply-to any specific alert."""
    client = get_client()
    props_res = (
        client.table("properties").select("id, name")
        .eq("owner_id", host_id).execute()
    )
    properties = {p["id"]: p["name"] for p in (props_res.data or [])}
    if not properties:
        return []
    convs_res = (
        client.table("conversations")
        .select("id, booking_id, property_id")
        .in_("property_id", list(properties.keys()))
        .eq("mode", "intervene")
        .execute()
    )
    conversations = convs_res.data or []
    if not conversations:
        return []
    booking_ids = [c["booking_id"] for c in conversations]
    guests_res = (
        client.table("guests").select("booking_id, name")
        .in_("booking_id", booking_ids).execute()
    )
    guest_names = {g["booking_id"]: g.get("name") for g in (guests_res.data or [])}
    return [
        {
            "id": c["id"],
            "booking_id": c["booking_id"],
            "guest_name": guest_names.get(c["booking_id"]),
            "property_name": properties.get(c["property_id"]),
        }
        for c in conversations
    ]


def find_or_create_conversation(booking_id: str, property_id: str) -> dict:
    client = get_client()
    result = (
        client.table("conversations")
        .select("*")
        .eq("booking_id", booking_id)
        .maybe_single()
        .execute()
    )
    if result and result.data:
        return result.data
    insert_result = client.table("conversations").insert({
        "booking_id": booking_id,
        "property_id": property_id,
        "requires_attention": False,
        "mode": "autopilot",
        "ai_status": "active",
        "last_message_at": _now(),
    }).execute()
    return insert_result.data[0]


def ensure_conversation_with_welcome(
    booking_id: str, property_id: str, welcome_text: str
) -> tuple[dict, bool]:
    """Get-or-create the conversation and, if it has no messages yet, post the
    welcome as Alfred's first message. Returns (conversation, welcome_inserted).

    Idempotent: safe to call on every /start and every guest-token load — the
    welcome is inserted at most once (only when the thread is empty).
    """
    client = get_client()
    conversation = find_or_create_conversation(booking_id, property_id)
    existing = (
        client.table("messages")
        .select("id")
        .eq("conversation_id", conversation["id"])
        .limit(1)
        .execute()
    )
    if existing.data:
        return conversation, False
    insert_message(conversation["id"], "ai", welcome_text)
    return conversation, True


def count_recent_guest_messages(conversation_id: str, since_iso: str) -> int:
    """Guest messages in this conversation since `since_iso` (rate limiting).

    NOTE: `messages` currently has no index beyond its PK, so this filters via
    a scan — fine at current volume. Index TODO (pending approval):
    CREATE INDEX idx_messages_conversation_created ON messages (conversation_id, created_at);
    """
    client = get_client()
    result = (
        client.table("messages")
        .select("id", count="exact")
        .eq("conversation_id", conversation_id)
        .eq("sender_type", "guest")
        .gte("created_at", since_iso)
        .execute()
    )
    return result.count or 0


def get_conversation_messages(conversation_id: str) -> list[dict]:
    client = get_client()
    result = (
        client.table("messages")
        .select("sender_type, content, created_at")
        .eq("conversation_id", conversation_id)
        .order("created_at")
        .execute()
    )
    return result.data or []


def insert_message(
    conversation_id: str,
    sender_type: str,
    content: str,
    sentiment: str | None = None,
    is_escalated_interaction: bool = False,
    used_learned_knowledge: bool = False,
    message_type: str = "text",
    media_url: str | None = None,
) -> dict:
    client = get_client()
    row: dict = {
        "conversation_id": conversation_id,
        "sender_type": sender_type,
        "content": content,
        "sentiment": sentiment,
        "status": "delivered",
        "is_escalated_interaction": is_escalated_interaction,
        "used_learned_knowledge": used_learned_knowledge,
        "message_type": message_type,
    }
    if media_url:
        row["media_url"] = media_url
    result = client.table("messages").insert(row).execute()

    # First guest message flips the conversation out of the "Awaiting reply"
    # (pending) state on the dashboard. Guarded so it writes at most once.
    if sender_type == "guest":
        client.table("conversations").update({"has_guest_message": True}) \
            .eq("id", conversation_id).eq("has_guest_message", False).execute()

        # Reactivate an archived conversation: a new guest message pulls it back
        # into the active list (covers both auto-archive on check_out and manual
        # host archive). Done unconditionally — clearing an already-null
        # archived_at is a harmless no-op, and bumping last_message_at on each
        # guest message is correct anyway (it also stops the hourly cron from
        # immediately re-archiving a conversation revived after check_out).
        client.table("conversations").update(
            {"archived_at": None, "last_message_at": _now()}
        ).eq("id", conversation_id).execute()

    # A BEFORE INSERT trigger (suppress_dup_system_marker) can skip a duplicate
    # consecutive system marker, in which case no row is returned. Callers of
    # marker inserts ignore the return; guard so we don't IndexError on skip.
    return result.data[0] if result.data else {}


def get_conversation_thread_for_resolve(
    booking_id: str,
) -> tuple[str | None, list[dict], str | None]:
    """Returns (conversation_id, messages, escalation_reason) where messages are
    all rows since the earliest unresolved escalated message, including host
    replies and guest follow-ups. `escalation_reason` is read here (before
    resolve_conversation nulls it) so the learning triage can gate on it.
    Returns (None, [], None) if no conversation found."""
    client = get_client()
    conv_result = (
        client.table("conversations")
        .select("id, escalation_reason")
        .eq("booking_id", booking_id)
        .maybe_single()
        .execute()
    )
    if not (conv_result and conv_result.data):
        return None, [], None
    conv_id = conv_result.data["id"]
    escalation_reason = conv_result.data.get("escalation_reason")
    first_esc = (
        client.table("messages")
        .select("created_at")
        .eq("conversation_id", conv_id)
        .eq("is_escalated_interaction", True)
        .is_("resolution_status", "null")
        .order("created_at")
        .limit(1)
        .execute()
    )
    if not first_esc.data:
        return conv_id, [], escalation_reason
    threshold = first_esc.data[0]["created_at"]
    thread = (
        client.table("messages")
        .select("id, sender_type, content, created_at, is_escalated_interaction")
        .eq("conversation_id", conv_id)
        .gte("created_at", threshold)
        .order("created_at")
        .execute()
    )
    return conv_id, (thread.data or []), escalation_reason


def resolve_conversation(
    conversation_id: str,
    property_id: str,
    learned_entry: dict | None,
) -> None:
    """Atomically de-escalate a conversation and (optionally) append the learned
    Q&A entry to properties.learned_knowledge."""
    client = get_client()

    client.table("messages").update({
        "is_learned": True,
        "resolution_status": "resolved",
    }).eq("conversation_id", conversation_id) \
      .eq("is_escalated_interaction", True) \
      .is_("resolution_status", "null") \
      .execute()

    client.table("conversations").update({
        "mode": "autopilot",
        "requires_attention": False,
        "escalation_reason": None,
        "ai_status": "active",
        "last_message_at": _now(),
    }).eq("id", conversation_id).execute()

    if learned_entry:
        existing = (
            client.table("properties")
            .select("learned_knowledge")
            .eq("id", property_id)
            .single()
            .execute()
        )
        current_arr = (existing.data or {}).get("learned_knowledge") or []
        if not isinstance(current_arr, list):
            current_arr = []
        current_arr.append(learned_entry)
        client.table("properties").update({
            "learned_knowledge": current_arr,
            "updated_at": _now(),
        }).eq("id", property_id).execute()


def record_learning_event(
    property_id: str | None,
    booking_id: str | None,
    escalation_reason: str | None,
    disposition: str,
    skip_reason: str | None = None,
    problem_summary: str | None = None,
    solution_summary: str | None = None,
    category: str | None = None,
    language: str | None = None,
) -> None:
    """Append one row to the pseudonymized learning_events ledger (permanent
    internal record of every triage decision — learned or dropped). No guest
    name/PII: the summarizer is instructed to omit it, and only property_id +
    booking_id (opaque) are stored. Best-effort — never fail the resolve."""
    client = get_client()
    client.table("learning_events").insert({
        "property_id": property_id,
        "booking_id": booking_id,
        "escalation_reason": escalation_reason,
        "problem_summary": problem_summary,
        "solution_summary": solution_summary,
        "category": category,
        "language": language,
        "disposition": disposition,
        "skip_reason": skip_reason,
    }).execute()


def set_active_channel(conversation_id: str, channel: str) -> None:
    """Record the channel the guest is currently using ('web' | 'telegram' |
    'whatsapp'). Guest-facing pushes route only to this channel."""
    get_client().table("conversations").update(
        {"active_channel": channel}
    ).eq("id", conversation_id).execute()


def touch_guest_inbound(conversation_id: str) -> None:
    """Stamp the guest's latest inbound message time.

    WhatsApp-specific: Meta only allows a free-form send within 24h of the guest's
    last inbound message, so this is what host_send checks before promising the
    host their reply was delivered. Currently written by the WhatsApp router only
    — the column stays NULL for web and Telegram conversations, which is correct
    since neither has a send window.
    """
    get_client().table("conversations").update(
        {"last_guest_inbound_at": _now()}
    ).eq("id", conversation_id).execute()


def get_last_guest_inbound_at(conversation_id: str) -> str | None:
    """Timestamp of the guest's last inbound message, or None if never recorded."""
    result = (
        get_client()
        .table("conversations")
        .select("last_guest_inbound_at")
        .eq("id", conversation_id)
        .maybe_single()
        .execute()
    )
    if not (result and result.data):
        return None
    return result.data.get("last_guest_inbound_at")


def get_active_channel(conversation_id: str) -> str:
    """Current active channel for a conversation; defaults to 'web'."""
    result = (
        get_client()
        .table("conversations")
        .select("active_channel")
        .eq("id", conversation_id)
        .maybe_single()
        .execute()
    )
    if result and result.data:
        return result.data.get("active_channel") or "web"
    return "web"


def update_conversation(conversation_id: str, **fields) -> None:
    client = get_client()
    fields["last_message_at"] = _now()
    client.table("conversations").update(fields).eq("id", conversation_id).execute()


def archive_conversation(conversation_id: str) -> None:
    """Manually archive a conversation (host "delete conversation" action).

    Non-destructive: messages/training are kept and the conversation returns to
    the active list if the guest sends a new message (see insert_message)."""
    client = get_client()
    client.table("conversations").update(
        {"archived_at": _now()}
    ).eq("id", conversation_id).execute()


# ── Storage ───────────────────────────────────────────────────────────────────

# ── Knowledge injection ───────────────────────────────────────────────────────

def get_host_told(property_id: str) -> list[dict]:
    """What the host told Sebastian by hand, oldest first (properties.host_told)."""
    result = (
        get_client().table("properties").select("host_told")
        .eq("id", property_id).maybe_single().execute()
    )
    return ((result.data if result else None) or {}).get("host_told") or []


def append_host_told(property_id: str, texts: list[str]) -> None:
    """Remember what the host said, so the next training keeps it. Atomic append."""
    entries = [{"at": _now(), "text": t.strip()} for t in texts if t.strip()]
    if entries:
        get_client().rpc(
            "append_host_told", {"p_property_id": property_id, "p_entries": entries}
        ).execute()


def update_master_json(property_id: str, master_json_dict: dict) -> None:
    """Overwrite master_json only — does not touch status or Conflict_status."""
    client = get_client()
    client.table("properties").update(
        {"master_json": master_json_dict, "updated_at": _now()}
    ).eq("id", property_id).execute()


# ── Guest / booking ───────────────────────────────────────────────────────────

def create_guest(
    booking_id: str,
    property_id: str,
    name: str,
    guest_chat_url: str,
    host_chat_url: str,
    check_in: datetime | None = None,
    check_out: datetime | None = None,
    stay_timezone: str | None = None,
) -> dict:
    """Insert a new guest booking row and return it. Without dates the stay is
    provisional (see services/stay.py) and stay_timezone stays NULL."""
    client = get_client()
    now = datetime.now(timezone.utc)
    result = client.table("guests").insert({
        "booking_id": booking_id,
        "property_id": property_id,
        "name": name,
        # Start neutral — the working language is established from the actual
        # conversation, not seeded to English (which caused false "switches").
        "preferred_language": "not_set",
        "guest_chat_url": guest_chat_url,
        "host_chat_url": host_chat_url,
        # check_out drives auto-archiving of the conversation once it passes
        # (pg_cron job auto-archive-conversations) and the chat cutoff 24 h later
        # (process_guest_message). Provisional until the host enters real dates.
        "check_in": (check_in or now).isoformat(),
        "check_out": (check_out or now + stay.PROVISIONAL).isoformat(),
        "stay_timezone": stay_timezone,
    }).execute()
    return result.data[0]


def get_guest_stay(booking_id: str) -> dict | None:
    result = (
        get_client().table("guests")
        .select("check_in, check_out, stay_timezone")
        .eq("booking_id", booking_id)
        .maybe_single()
        .execute()
    )
    return result.data if result else None


def update_guest_stay(
    booking_id: str, check_in: datetime, check_out: datetime, stay_timezone: str,
) -> None:
    """Host-confirmed stay dates (instants from services/stay.to_instants)."""
    get_client().table("guests").update({
        "check_in": check_in.isoformat(),
        "check_out": check_out.isoformat(),
        "stay_timezone": stay_timezone,
    }).eq("booking_id", booking_id).execute()


def get_guests_for_property(property_id: str) -> list[dict]:
    """Return all guests for a property joined with their conversation row."""
    client = get_client()
    result = (
        client.table("guests")
        .select("id, booking_id, name, guest_chat_url, host_chat_url, conversations(mode, last_message_at, requires_attention, ai_status)")
        .eq("property_id", property_id)
        .order("booking_id")
        .execute()
    )
    return result.data or []


# ── Soft delete ─────────────────────────────────────────────────────────────

def get_user_id_from_token(access_token: str) -> str | None:
    """Validate a host access token against Supabase Auth and return the user
    id (sub). Uses GoTrue's /user endpoint (algorithm-agnostic) rather than
    local HS256 verification, because the project migrated to asymmetric JWT
    signing keys — host session tokens are no longer signed with the legacy
    HS256 secret, so local jwt.decode(..., HS256) would reject them."""
    client = get_client()
    try:
        resp = client.auth.get_user(access_token)
    except Exception:
        return None
    if resp and getattr(resp, "user", None):
        return resp.user.id
    return None


# ── Host authorization helpers ──────────────────────────────────────────────
# The backend uses the service-role key (bypasses RLS), so every host-initiated,
# state-changing endpoint must verify ownership itself. Each helper resolves the
# target down to its owning property and checks properties.owner_id == host uid.

def get_property_owner(property_id: str) -> dict | None:
    """The property's {owner_id} row, or None if no such property exists."""
    if not _is_uuid(property_id):  # the database answers a malformed id with an error
        return None
    client = get_client()
    res = (
        client.table("properties")
        .select("owner_id")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    return res.data if res else None


def host_owns_property(host_id: str, property_id: str) -> bool:
    """True if the property exists and is owned by this host."""
    if not _is_uuid(property_id):
        return False
    client = get_client()
    res = (
        client.table("properties")
        .select("id")
        .eq("id", property_id)
        .eq("owner_id", host_id)
        .maybe_single()
        .execute()
    )
    return bool(res and res.data)


def host_owns_conversation(host_id: str, conversation_id: str) -> bool:
    """True if the conversation's property is owned by this host."""
    client = get_client()
    conv = (
        client.table("conversations")
        .select("property_id")
        .eq("id", conversation_id)
        .maybe_single()
        .execute()
    )
    if not (conv and conv.data and conv.data.get("property_id")):
        return False
    return host_owns_property(host_id, conv.data["property_id"])


def host_owns_booking(host_id: str, booking_id: str) -> bool:
    """True if the booking's guest belongs to a property owned by this host."""
    client = get_client()
    guest = (
        client.table("guests")
        .select("property_id")
        .eq("booking_id", booking_id)
        .maybe_single()
        .execute()
    )
    if not (guest and guest.data and guest.data.get("property_id")):
        return False
    return host_owns_property(host_id, guest.data["property_id"])


def soft_delete_property(property_id: str, owner_id: str) -> str:
    """Soft-delete a property: blank its ingested/scraped/master data, drop its
    storage files, anonymize its guests' names, and stamp deleted_at — while
    deliberately KEEPING the property row (as a tombstone) plus all
    conversations and messages, which we retain for internal AI training.

    Ownership is enforced here: returns "not_found" if the row is missing and
    "forbidden" if owner_id doesn't match. Returns "ok" on success.
    """
    client = get_client()
    existing = (
        client.table("properties")
        .select("id, owner_id")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    if existing is None or existing.data is None:
        return "not_found"
    if existing.data.get("owner_id") != owner_id:
        return "forbidden"

    # Blank the property data columns + stamp the tombstone FIRST, so the
    # delete the host sees is durable even if a later best-effort step fails.
    # NOTE: learned_knowledge is NOT NULL — clear it to [] (an empty array),
    # never None, or the whole update is rejected and nothing gets deleted.
    #
    # ingest_run_id is cleared here too (2026-09-19, host-triggered delete
    # during Processing) -- every ingest_worker.py RPC is scoped
    # `WHERE ingest_run_id = <the id it was dispatched with>` and silently
    # no-ops otherwise (see that file's "Task fencing" docstring), so clearing
    # it is what stops an in-flight background task from writing a real
    # result into this row after it's already supposed to be gone. No Cloud
    # Tasks cancellation API call needed -- the fencing design already makes
    # a zombie task harmless.
    client.table("properties").update({
        "master_json": None,
        "ingested_markdown": None,
        "scraped_markdown": None,
        "file_fingerprints": None,
        "learned_knowledge": [],
        "host_told": [],  # NOT NULL, like learned_knowledge
        "resolution_history": None,
        "resolution_history_json": None,
        "status": "deleted",
        "deleted_at": _now(),
        "updated_at": _now(),
        "ingest_run_id": None,
        # NOT NULL, like learned_knowledge above -- {} (empty jsonb object),
        # never None, or the whole update is rejected (confirmed live:
        # postgrest.exceptions.APIError 23502 on a real staging call).
        "ingest_files": {},
        "ingest_heartbeat_at": None,
        "ingest_stage": None,
        # NOT NULL too -- same fix as ingest_files above (confirmed live,
        # same 23502 error class, one column at a time).
        "scrape_retry": {},
        "main_photo_url": None,
    }).eq("id", property_id).execute()

    # Anonymize guests — keep the rows (FK + chat linkage) but strip the
    # personal name down to a non-identifying label derived from the booking.
    guests = (
        client.table("guests")
        .select("id, booking_id")
        .eq("property_id", property_id)
        .execute()
    ).data or []
    for g in guests:
        bid = (g.get("booking_id") or g["id"]) or ""
        suffix = bid[-5:] if len(bid) >= 5 else bid
        client.table("guests").update({"name": f"Guest {suffix}"}).eq("id", g["id"]).execute()

    # Remove all stored files for the property (best-effort).
    _delete_property_storage(property_id)
    return "ok"


def cancel_initial_ingest_run(property_id: str, owner_id: str) -> str:
    """Host-triggered Stop during a property's FIRST training run (Add
    Property screen only -- never a retrain/resolve, both of which already
    have master_json and so fail the guard below). Unlike soft_delete_property,
    this deliberately does NOT touch name, airbnb_url, file_fingerprints, or
    storage -- the host stays on the same form with what they already typed
    and uploaded, ready to hit Train Now again.

    Clearing ingest_run_id is what makes the in-flight background task a
    no-op the next time it calls any ingest_worker.py RPC (see that file's
    "Task fencing" docstring) -- no Cloud Tasks cancellation API needed.

    Returns "ok", "not_found", "forbidden", or "already_trained" (refused --
    this property has real content; only soft-delete or the drawer's own
    controls apply once it's past its first run).
    """
    client = get_client()
    existing = (
        client.table("properties")
        .select("id, owner_id, master_json")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    if existing is None or existing.data is None:
        return "not_found"
    if existing.data.get("owner_id") != owner_id:
        return "forbidden"
    if existing.data.get("master_json") is not None:
        return "already_trained"

    client.table("properties").update({
        "status": None,
        "ingest_run_id": None,
        # NOT NULL -- see soft_delete_property's comment on the same column.
        "ingest_files": {},
        "ingest_heartbeat_at": None,
        "ingest_stage": None,
        "ingested_markdown": None,
        "scraped_markdown": None,
        "updated_at": _now(),
    }).eq("id", property_id).execute()
    return "ok"


def _delete_host_avatars(host_id: str) -> None:
    """Best-effort removal of every avatar the host ever uploaded.

    upload_host_avatar timestamps each file rather than overwriting, so a host
    who changed their picture has several — and the bucket is PUBLIC, so leaving
    any behind leaves a public photo of a person who just deleted their account.
    """
    client = get_client()
    try:
        files = client.storage.from_("host_avatars").list(
            host_id, {"limit": 1000, "offset": 0}
        )
        paths = [f"{host_id}/{f['name']}" for f in files or []]
    except Exception as exc:
        print(f"_delete_host_avatars: list failed: {exc}")
        return
    if paths:
        try:
            client.storage.from_("host_avatars").remove(paths)
        except Exception as exc:
            print(f"_delete_host_avatars: remove failed: {exc}")


def delete_host_account(host_id: str) -> dict:
    """Delete a host's account and all their property data, KEEPING the
    conversations — archived, with their guests already pseudonymized.

    The property rows survive as tombstones because they have to: `guests` and
    `conversations` hold FKs to `properties` with no ON DELETE, so a hard delete
    would be rejected. That constraint is also what makes the spec work — the
    conversations we want to retain are exactly what pins the tombstone.

    Order matters. The property data is blanked first (durable), then the
    best-effort cleanup runs, and the auth user is deleted LAST: once it's gone
    the host can no longer sign in to retry, so anything that could fail must
    have already run. Returns a summary for the caller to log.
    """
    client = get_client()

    props = (
        client.table("properties")
        .select("id, deleted_at")
        .eq("owner_id", host_id)
        .execute()
    ).data or []

    deleted_now = 0
    for p in props:
        # Already-tombstoned properties keep their conversations, so they still
        # need the archive + Telegram-unlink pass below; they just don't need
        # blanking twice.
        if not p.get("deleted_at"):
            if soft_delete_property(p["id"], host_id) == "ok":
                deleted_now += 1

    # Sever the Telegram link and archive the conversations. Without the unlink,
    # the bot still maps that chat_id to a guest; the deleted_at guard in
    # process_guest_message would answer them with the closed notice, but there
    # is no reason to keep a live mapping to a host who no longer exists.
    archived = 0
    for p in props:
        guests = (
            client.table("guests")
            .select("id")
            .eq("property_id", p["id"])
            .execute()
        ).data or []
        for g in guests:
            client.table("guests").update(
                {"telegram_chat_id": None}
            ).eq("id", g["id"]).execute()

        convs = (
            client.table("conversations")
            .select("id")
            .eq("property_id", p["id"])
            .is_("archived_at", "null")
            .execute()
        ).data or []
        for c in convs:
            archive_conversation(c["id"])
            archived += 1

    _delete_host_avatars(host_id)

    # host_profiles has ON DELETE CASCADE from auth.users, so deleting the auth
    # user below would take it anyway — but do it explicitly so the row is gone
    # even if the auth delete fails and the host retries.
    try:
        client.table("host_profiles").delete().eq("id", host_id).execute()
    except Exception as exc:
        print(f"delete_host_account: host_profiles delete failed: {exc}")

    # Last: the point of no return.
    client.auth.admin.delete_user(host_id)

    return {
        "properties_seen": len(props),
        "properties_deleted": deleted_now,
        "conversations_archived": archived,
    }


def _delete_property_storage(property_id: str) -> None:
    """Best-effort removal of all objects under the property's storage prefix."""
    client = get_client()
    paths: list[str] = []
    for sub in ("user_uploads", "hero_image"):
        try:
            files = client.storage.from_(BUCKET).list(
                f"{property_id}/{sub}", {"limit": 1000, "offset": 0}
            )
            for f in files or []:
                paths.append(f"{property_id}/{sub}/{f['name']}")
        except Exception as exc:
            print(f"_delete_property_storage: list {sub} failed: {exc}")
    if paths:
        try:
            client.storage.from_(BUCKET).remove(paths)
        except Exception as exc:
            print(f"_delete_property_storage: remove failed: {exc}")


# ── Storage ───────────────────────────────────────────────────────────────────

def upload_hero_image(property_id: str, image_url: str) -> None:
    """Download thumbnail from Airbnb URL and store under {property_id}/hero_image/main.jpg. (REQ-18)"""
    import httpx

    client = get_client()
    resp = httpx.get(image_url, timeout=30, follow_redirects=True)
    resp.raise_for_status()
    content_type = resp.headers.get("content-type", "image/jpeg").split(";")[0].strip()
    path = f"{property_id}/hero_image/main.jpg"
    client.storage.from_(BUCKET).upload(
        path,
        resp.content,
        file_options={"content-type": content_type, "upsert": "true"},
    )


def get_main_photo_url(property_id: str) -> str | None:
    """The cover the host picked on the property page, or None (also None if the
    column is not there yet: the re-train then behaves as it always did)."""
    try:
        res = (
            get_client().table("properties")
            .select("main_photo_url")
            .eq("id", property_id)
            .maybe_single()
            .execute()
        )
    except Exception as exc:
        print(f"get_main_photo_url failed (treated as none): {exc}")
        return None
    return ((res.data or {}).get("main_photo_url") or None) if res else None


def set_main_photo(property_id: str, owner_id: str, url: str) -> str:
    """The host picks one of the home's own scraped photos as its cover (R4).

    Returns "not_found" (no such home), "forbidden" (another host's), "gone"
    (soft-deleted), "not_curated" (url is not one of this home's curated photos:
    the only URLs we ever download), "download_failed", or "ok".

    Order matters for a retry: the cover file is replaced FIRST, the column is
    written second, so a failure in between leaves the old cover and the old
    column, and the same call can simply be repeated.
    """
    client = get_client()
    res = (
        client.table("properties")
        .select("owner_id, deleted_at, curated_photos")
        .eq("id", property_id)
        .maybe_single()
        .execute()
    )
    row = res.data if res else None
    if not row:
        return "not_found"
    if row.get("owner_id") != owner_id:
        return "forbidden"
    if row.get("deleted_at"):
        return "gone"
    photos = row.get("curated_photos") or []
    if not any(isinstance(p, dict) and p.get("url") == url for p in photos):
        return "not_curated"
    try:
        upload_hero_image(property_id, url)
    except Exception as exc:
        print(f"set_main_photo: cover upload failed: {exc}")
        return "download_failed"
    client.table("properties").update(
        {"main_photo_url": url, "updated_at": _now()}
    ).eq("id", property_id).execute()
    return "ok"


# ── Waitlist (Mayordommo landing; routers/waitlist.py) ────────────────────────
# Table waitlist_signups has RLS on and no policy for the public key: this
# service-role path is the only way in (migrations/2026-10-05_waitlist_*.sql).

def waitlist_get(email: str) -> dict | None:
    """The signup row for this (already lower-cased) address, or None."""
    result = (
        get_client().table("waitlist_signups")
        .select("*")
        .eq("email", email)
        .maybe_single()
        .execute()
    )
    return (result.data or None) if result else None


def waitlist_insert(row: dict) -> None:
    get_client().table("waitlist_signups").insert(row).execute()


def waitlist_update(email: str, fields: dict) -> None:
    get_client().table("waitlist_signups").update(fields).eq("email", email).execute()


def waitlist_count_since(column: str, since_iso: str) -> int:
    """How many signups have `column` (created_at / confirm_sent_at) after
    `since_iso`: the minute cap on new signups and the daily cap on emails."""
    result = (
        get_client().table("waitlist_signups")
        .select("id", count="exact")
        .gt(column, since_iso)
        .limit(1)
        .execute()
    )
    return int(result.count or 0)


def waitlist_pending_email(token_hash: str) -> str | None:
    """Address awaiting confirmation for this token hash, or None if the link
    is unknown, already used, or past its expiry. Read-only."""
    result = (
        get_client().table("waitlist_signups")
        .select("email")
        .eq("confirm_hash", token_hash)
        .gt("confirm_expires_at", _now())
        .maybe_single()
        .execute()
    )
    return (result.data or {}).get("email") if result else None


def waitlist_confirm(token_hash: str) -> str | None:
    """Atomically turn a still-valid pending confirmation into a confirmed
    signup (one UPDATE, so a double click or a race cannot confirm twice).
    Returns the confirmed address, or None if the link is unknown/used/expired."""
    result = (
        get_client().table("waitlist_signups")
        .update({"confirmed_at": _now(), "confirm_hash": None, "confirm_expires_at": None})
        .eq("confirm_hash", token_hash)
        .gt("confirm_expires_at", _now())
        .execute()
    )
    rows = result.data or []
    return rows[0].get("email") if rows else None


def waitlist_email_by_unsub_token(token: str) -> str | None:
    result = (
        get_client().table("waitlist_signups")
        .select("email")
        .eq("unsub_token", token)
        .maybe_single()
        .execute()
    )
    return (result.data or {}).get("email") if result else None


def waitlist_unsubscribe(token: str) -> str | None:
    """Mark the signup unsubscribed (the row stays so we never e-mail them
    again) and cancel any pending confirmation. Returns the address, or None
    if the token matches nothing. Idempotent."""
    result = (
        get_client().table("waitlist_signups")
        .update({"unsubscribed_at": _now(), "confirm_hash": None, "confirm_expires_at": None})
        .eq("unsub_token", token)
        .execute()
    )
    rows = result.data or []
    return rows[0].get("email") if rows else None
