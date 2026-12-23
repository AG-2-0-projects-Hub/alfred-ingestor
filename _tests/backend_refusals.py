#!/usr/bin/env python3
"""What the backend refuses, and what it survives (offline): a link another home
uses, a malformed id, a file it cannot read, a dropped database connection.

    backend/venv/bin/python _tests/backend_refusals.py

Exits non-zero on any failure.
"""
import asyncio
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-key")

from datetime import datetime, timedelta, timezone

import httpx  # noqa: E402
from postgrest.exceptions import APIError  # noqa: E402

from routers import ingest, ingest_worker, messages  # noqa: E402
from services import file_processor, gemini_client, supabase_client  # noqa: E402

failures: list[str] = []


def check(label, ok):
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures.append(label)


HOME = "11111111-1111-4111-8111-111111111111"
DUPLICATE = APIError({"message": "duplicate key value violates unique constraint",
                      "code": "23505", "details": None, "hint": None})


def raises(exc):
    def f(*_a, **_k):
        raise exc
    return f


def status(coro):
    try:
        res = asyncio.run(coro)
        return getattr(res, "status_code", 200), None
    except ingest.HTTPException as e:
        return e.status_code, e.detail


# ── A dropped database connection ────────────────────────────────────────────
class Flaky(httpx.BaseTransport):
    def __init__(self, drops):
        self.calls, self.drops = 0, drops

    def handle_request(self, request):
        self.calls += 1
        if self.calls <= self.drops:
            raise httpx.RemoteProtocolError("Server disconnected")
        return httpx.Response(200, json=[{"owner_id": "h1"}],
                              headers={"content-range": "0-0/1"}, request=request)


def through(drops, act):
    supabase_client._client = None
    session = supabase_client.get_client().postgrest.session
    session._transport._inner = flaky = Flaky(drops)
    try:
        return act(), flaky.calls
    except httpx.RemoteProtocolError:
        return "raised", flaky.calls
    finally:
        supabase_client._client = None


check("a read survives one dropped connection",
      through(1, lambda: supabase_client.get_client().table("properties").select("owner_id")
              .execute().data) == ([{"owner_id": "h1"}], 2))
check("two drops in a row still fail",
      through(2, lambda: supabase_client.get_client().table("properties").select("owner_id")
              .execute().data) == ("raised", 2))
check("a write is never sent twice",
      through(1, lambda: supabase_client.get_client().table("properties").insert({"a": 1})
              .execute().data) == ("raised", 1))

# ── A malformed id never reaches the database ────────────────────────────────
real_get_client = supabase_client.get_client
supabase_client.get_client = raises(AssertionError("asked the database"))
check("malformed id: no owner, not owned",
      supabase_client.get_property_owner("abc") is None
      and supabase_client.host_owns_property("h1", "undefined") is False)
supabase_client.get_client = real_get_client

# ── A link another home of this host already uses ────────────────────────────

# ── A same-name home still training ──────────────────────────────────────────
def same_name(minutes):
    row = {"id": HOME, "status": "Ingesting", "name": "Casa", "owner_id": "h1",
           "ingest_heartbeat_at": (datetime.now(timezone.utc) - timedelta(minutes=minutes)).isoformat()}

    class Answer(httpx.BaseTransport):
        def handle_request(self, request):
            cols = request.url.params.get("select", "").replace(" ", "").split(",")
            return httpx.Response(200, json={k: row[k] for k in cols if k in row}, request=request)

    supabase_client._client = None
    supabase_client.get_client().postgrest.session._transport._inner = Answer()
    kept = supabase_client.insert_property, supabase_client.move_files_in_storage
    supabase_client.insert_property = raises(DUPLICATE)  # reached = not locked
    try:
        return status(ingest.ingest(ingest.IngestRequest(
            property_id="22222222-2222-4222-8222-222222222222", property_name="Casa",
            airbnb_url="https://www.airbnb.com/rooms/1"), authorization="Bearer x"))
    finally:
        supabase_client.insert_property, supabase_client.move_files_in_storage = kept
        supabase_client._client = None


supabase_client.get_user_id_from_token = lambda _t: "h1"
supabase_client.get_property_owner = lambda _id: None
check("same name, still training: refused, no second run", same_name(0) == (409, None))
check("same name, its run died: taken over", same_name(600) == (409, "link_taken"))

moved = []
supabase_client.get_user_id_from_token = lambda _t: "h1"
supabase_client.get_property_owner = lambda _id: None
supabase_client.get_canonical_property_by_name = lambda *_a: None
supabase_client.move_files_in_storage = lambda *a: moved.append(a)
supabase_client.insert_property = raises(DUPLICATE)
req = ingest.IngestRequest(property_id=HOME, property_name="Casa",
                           airbnb_url="https://www.airbnb.com/rooms/1")
check("new home, link taken: 409 link_taken, files stay put",
      status(ingest.ingest(req, authorization="Bearer x")) == (409, "link_taken") and not moved)
supabase_client.insert_property = raises(RuntimeError("db down"))
check("new home, other failure: still 500",
      status(ingest.ingest(req, authorization="Bearer x"))[0] == 500)
supabase_client.host_owns_property = lambda *_a: True
supabase_client.get_property_owner = lambda _id: {"owner_id": "h1"}
supabase_client.get_ingest_run = lambda _id: {
    "id": HOME, "owner_id": "h1", "status": "Merged", "airbnb_url": "x"}
supabase_client.update_airbnb_url = raises(DUPLICATE)
check("changed link, taken: 409 link_taken",
      status(ingest.retry_scrape(HOME, ingest.RetryScrapeRequest(airbnb_url="https://www.airbnb.com/rooms/1"),
                                 authorization="Bearer x")) == (409, "link_taken"))

# ── Files ────────────────────────────────────────────────────────────────────
sent = []


async def fake_text(text):
    sent.append(text)
    return "read"


gemini_client.process_with_prompt_a_text = fake_text


def read(name, data):
    try:
        return asyncio.run(file_processor.process_file(name, data))
    except file_processor.UnsupportedFile as e:
        return str(e)


check("a program renamed to .pdf is refused", read("a.pdf", b"MZ" + b"\0" * 50) == "unsupported_file")
check("a program renamed to .txt is refused", read("a.txt", b"MZ\0\0") == "unsupported_file")
check("an unknown type is refused", read("a.zip", b"PK") == "unsupported_file")
check("none of them reached the model", sent == [])
check("notes are read, accents too", read("a.TXT", "Llegada 15:00, baño".encode()) == "read"
      and sent[-1] == "Llegada 15:00, baño")
check("a Windows (UTF-16) note is read", read("a.txt", "Baño".encode("utf-16")) == "read"
      and sent[-1] == "Baño")

saved, reported = [], []
ingest_worker.sentry_sdk.capture_exception = reported.append
supabase_client.claim_ingest_file = lambda *_a: True
supabase_client.record_ingest_file_result = lambda *a, **k: saved.append((a[3], k.get("error")))
supabase_client.maybe_complete_ingest = lambda *_a: None


def train(data):
    saved.clear(), reported.clear()
    supabase_client.download_file = lambda *_a: data
    return asyncio.run(ingest_worker.run_process_file(HOME, "r1", "a.pdf", 0))


check("training: a file nobody can read fails at once, no alert to us",
      train(b"MZ") is True and saved == [("failed", "unsupported_file")] and not reported)
file_processor._process_document = raises(RuntimeError("model busy"))
check("training: any other failure is still tried again", train(b"%PDF-1.7") is False and not saved)

# ── A guest whose chat could not be prepared still gets a link ───────────────
supabase_client.get_property_for_chat = lambda _id: {
    "id": HOME, "name": "Casa", "owner_id": "h1", "master_json": {"a": 1}}
made = []
supabase_client.create_guest = lambda *a, **_k: made.append(a[0])
supabase_client.ensure_conversation_with_welcome = raises(RuntimeError("db down"))
messages.sentry_sdk.capture_exception = reported.append
reported.clear()
res = asyncio.run(messages.create_guest(
    messages.CreateGuestRequest(property_id=HOME, guest_name="Ana"), authorization="Bearer x"))
check("guest saved, welcome failed: the links come back once, and we hear about it",
      len(made) == 1 and res["booking_id"] == made[0] and len(reported) == 1)

print()
if failures:
    print(f"{len(failures)} FAILED")
    sys.exit(1)
print("ALL PASS")
