#!/usr/bin/env python3
"""Picking a home's main photo (offline).

Runs the real backend code; only the database, the photo download and the
token check are faked.

    backend/venv/bin/python _tests/main_photo.py

Exits non-zero on any failure.
"""
import asyncio
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-key")

from fastapi import HTTPException  # noqa: E402
from routers import properties  # noqa: E402
from services import supabase_client  # noqa: E402

failures: list[str] = []


def check(label, ok):
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures.append(label)


A = "https://a0.muscache.com/im/pictures/a.jpg?im_w=720"
B = "https://a0.muscache.com/im/pictures/b.jpg?im_w=720"
FOREIGN = "https://evil.example.com/x.jpg"


class Result:
    def __init__(self, data):
        self.data = data


class Query:
    def __init__(self, db, patch=None):
        self.db, self.patch, self.pid = db, patch, None

    def select(self, *_):
        return self

    def update(self, patch):
        self.patch = patch
        return self

    def eq(self, col, val):
        if col == "id":
            self.pid = val
        return self

    def maybe_single(self):
        return self

    def execute(self):
        if self.patch is not None:
            self.db.events.append(("update", dict(self.patch)))
            if self.db.row and self.pid == self.db.row["id"]:
                self.db.row.update(self.patch)
            return Result(None)
        if self.db.row and self.pid == self.db.row["id"]:
            return Result(dict(self.db.row))
        return Result(None)


class FakeDB:
    def __init__(self, row):
        self.row, self.events = row, []

    def table(self, _name):
        return Query(self)


def home(**kw):
    row = {
        "id": "p1", "owner_id": "host-1", "deleted_at": None,
        "curated_photos": [{"url": A, "room": "pool"}, {"url": B, "room": "bedroom_1"}],
        "main_photo_url": None,
    }
    row.update(kw)
    return row


def run(row, owner="host-1", url=B, download_ok=True, token="host-1"):
    """Call the real endpoint; returns (db, status code or 200, body)."""
    db = FakeDB(row)
    supabase_client.get_client = lambda: db
    supabase_client._now = lambda: "NOW"

    def upload(pid, image_url):
        db.events.append(("upload", pid, image_url))
        if not download_ok:
            raise RuntimeError("download failed")

    supabase_client.upload_hero_image = upload
    supabase_client.get_user_id_from_token = lambda t: token
    try:
        body = asyncio.run(properties.set_main_photo(
            "p1", properties.MainPhotoRequest(url=url), authorization="Bearer x"))
        return db, 200, body
    except HTTPException as e:
        return db, e.status_code, None


# ── Happy path: file first, column second ────────────────────────────────────
db, code, body = run(home())
check("own photo: 200", code == 200)
check("cover file replaced with that photo", ("upload", "p1", B) in db.events)
check("column written", db.row["main_photo_url"] == B)
kinds = [e[0] for e in db.events]
check("order: upload, then column", kinds.index("upload") < kinds.index("update"))

# ── Same pick twice (a retry or a double tap) ────────────────────────────────
db2, code2, _ = run(db.row)
check("twice: 200 again", code2 == 200 and db2.row["main_photo_url"] == B)

# ── Refusals ─────────────────────────────────────────────────────────────────
db, code, _ = run(home(), url=FOREIGN)
check("a URL that is not one of the home's photos: 422", code == 422)
check("  nothing downloaded or written", not db.events)

db, code, _ = run(home(owner_id="someone-else"))
check("another host's home: 403", code == 403)
check("  nothing downloaded or written", not db.events)

db, code, _ = run(home(deleted_at="2026-12-01T00:00:00Z"))
check("soft-deleted home: refused (404)", code == 404)
check("  nothing downloaded or written", not db.events)

db = FakeDB(None)
supabase_client.get_client = lambda: db
supabase_client.get_user_id_from_token = lambda t: "host-1"
try:
    asyncio.run(properties.set_main_photo(
        "p1", properties.MainPhotoRequest(url=A), authorization="Bearer x"))
    code = 200
except HTTPException as e:
    code = e.status_code
check("no such home: 404", code == 404)

db, code, _ = run(home(), token=None)
check("bad token: 401", code == 401)

# ── The download fails: old cover and old column stay ────────────────────────
db, code, _ = run(home(main_photo_url=A), download_ok=False)
check("download fails: 502", code == 502)
check("  column untouched", db.row["main_photo_url"] == A)
check("  no column write at all", all(e[0] != "update" for e in db.events))

# ── Re-train keeps the host's pick ───────────────────────────────────────────
supabase_client.get_client = lambda: FakeDB(home(main_photo_url=B))
check("worker reads the pick", supabase_client.get_main_photo_url("p1") == B)
supabase_client.get_client = lambda: FakeDB(home())
check("no pick: none", supabase_client.get_main_photo_url("p1") is None)


class Boom:
    def table(self, _):
        raise RuntimeError("column main_photo_url does not exist")


supabase_client.get_client = lambda: Boom()
check("column missing (migration not applied): none, no crash",
      supabase_client.get_main_photo_url("p1") is None)

src = (Path(__file__).resolve().parent.parent / "backend/routers/ingest_worker.py").read_text()
check("worker checks the pick before it uploads the cover",
      src.index("get_main_photo_url") < src.index("supabase_client.upload_hero_image"))

# ── Delete clears the pick ───────────────────────────────────────────────────
src = (Path(__file__).resolve().parent.parent / "backend/services/supabase_client.py").read_text()
start = src.index("def soft_delete_property")
check("soft-delete nulls main_photo_url",
      '"main_photo_url": None' in src[start:src.index("# Anonymize guests", start)])

print()
if failures:
    print(f"{len(failures)} FAILED")
    sys.exit(1)
print("all passed")
