#!/usr/bin/env python3
"""Fixing or retrying a home's Airbnb link (offline).

Runs the real endpoint and the real start/retry workers; only the database,
the scraper, the merge and the task queue are faked.

    backend/venv/bin/python _tests/retry_link.py

Exits non-zero on any failure.
"""
import asyncio
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-key")

from routers import ingest, ingest_worker  # noqa: E402
from services import supabase_client  # noqa: E402

failures: list[str] = []


def check(label, ok):
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures.append(label)


HOME = "11111111-1111-4111-8111-111111111111"
OLD, NEW = "https://www.airbnb.com/rooms/1", "https://www.airbnb.com/rooms/2"


class Result:
    def __init__(self, data):
        self.data = data


class Query:
    def __init__(self, row):
        self.row, self.patch, self.match = row, None, True

    def select(self, *_):
        return self

    def update(self, patch):
        self.patch = patch
        return self

    def eq(self, col, val):
        self.match = self.match and self.row.get(col) == val
        return self

    def maybe_single(self):
        return self

    def execute(self):
        if self.patch is None:
            return Result(dict(self.row) if self.match else None)
        if self.match:
            self.row.update(self.patch)
        return Result([dict(self.row)] if self.match else [])


class FakeDB:
    def __init__(self, row):
        self.row = row

    def table(self, _name):
        return Query(self.row)


def run(url="", **kw):
    """Call the endpoint, then run the task it queued. Returns what happened."""
    row = {
        "id": HOME, "owner_id": "host-1", "name": "Casa", "deleted_at": None,
        "status": "Merged", "airbnb_url": OLD, "ingest_run_id": None,
        "scraped_markdown": "old text", "ingested_markdown": "", "master_json": {"a": 1},
        "scrape_retry": {"attempts": 2, "next_retry_at": None, "reason": "low_completeness"},
        "curated_photos": [], "file_fingerprints": {},
    }
    row.update(kw)
    db, tasks, scraped, merged = FakeDB(row), [], [], []
    supabase_client.get_client = lambda: db
    supabase_client._now = lambda: "NOW"
    supabase_client.get_user_id_from_token = lambda t: "host-1"
    supabase_client.list_upload_files = lambda pid: []
    ingest_worker.dispatch_task = lambda path, body, **_: tasks.append((path, body))

    async def scrape(pid, link):
        scraped.append(link)
        row["scraped_markdown"] = f"text of {link}"
        return {"data": row["scraped_markdown"], "data_completeness": "High"}

    async def merge(pid, prop):
        merged.append(prop["scraped_markdown"])

    async def finish(pid, rid):
        merged.append(row["scraped_markdown"])

    ingest_worker._scrape_and_save = scrape
    ingest_worker.run_merge_and_save = merge
    ingest_worker._finish_ordispatch_task_merge = finish
    code = 200
    try:
        asyncio.run(ingest.retry_scrape(
            HOME, ingest.RetryScrapeRequest(airbnb_url=url), authorization="Bearer x"))
    except ingest.HTTPException as e:
        code = e.status_code
    status_after_tap = row["status"]
    for path, body in list(tasks):
        work = {"/api/ingest-worker/start": ingest_worker.run_start,
                "/api/ingest-worker/retry-scrape": ingest_worker.run_retry_scrape}.get(path)
        if work:
            asyncio.run(work(body["property_id"], body["run_id"]))
    return code, row, scraped, merged, status_after_tap


# ── Trained home from before run ids existed ─────────────────────────────────
code, row, scraped, merged, status = run(url=NEW)
check("trained, no run id, new link: accepted", code == 200)
check("  the worker reads the new link", scraped == [NEW])
check("  the merge gets the new text", merged == [f"text of {NEW}"])
check("  status did not change while retrying", status == "Merged")
check("  the broken-link flag is cleared", row["scrape_retry"] == {})

code, row, scraped, _, _ = run()
check("trained, no run id, same link again: reads the saved link", code == 200 and scraped == [OLD])

code, row, scraped, _, _ = run(url=NEW, ingest_run_id="r-1")
check("trained with a run id: keeps it", row["ingest_run_id"] == "r-1" and scraped == [NEW])

# ── Home that never got ready ────────────────────────────────────────────────
broken = {"status": "Ingest_Error", "master_json": None, "ingest_run_id": "r-1",
          "scrape_retry": {"attempts": 2, "next_retry_at": None, "reason": "unreachable"}}
code, row, scraped, merged, _ = run(url=NEW, **broken)
check("not ready, new link, old text on file: reads the new link", scraped == [NEW])
check("  training uses the new text only", merged == [f"text of {NEW}"])
check("  the broken-link flag is cleared", row["scrape_retry"] == {})

code, row, scraped, merged, _ = run(url=OLD, **broken)
check("not ready, same link, text on file: keeps the text, no second read",
      scraped == [] and merged == ["old text"])

code, row, scraped, _, _ = run(**{**broken, "scraped_markdown": None})
check("not ready, no text, Try again: reads the saved link", scraped == [OLD])

# ── Someone else's home ──────────────────────────────────────────────────────
code, row, scraped, _, _ = run(url=NEW, owner_id="someone-else")
check("another host's home: 403, link unchanged",
      code == 403 and row["airbnb_url"] == OLD and not scraped)

print()
if failures:
    print(f"{len(failures)} FAILED")
    sys.exit(1)
print("all passed")
