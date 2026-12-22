"""Property_assets: only a home's owner can list, read, replace, add or delete its files (STAGING).

Two real QA hosts (.env.test.qa2 = A, .env.test.qa3 = B) through the public API, the way the app does it.
Only throwaway files named zz-rules-*; removed at the end with the service key.
Run: backend/venv/bin/python _tests/storage_owner_rules.py
"""
import re, sys, time, uuid
from pathlib import Path
from supabase import create_client

ROOT = Path(__file__).resolve().parents[1]
B = "Property_assets"


def env(p):
    return {k: v.strip().strip("\"'") for k, v in re.findall(r"^([A-Z_0-9]+)=(.*)$", (ROOT / p).read_text(), re.M)}


be, ea, eb = env("backend/.env"), env("_tests/fixtures/.env.test.qa2"), env("_tests/fixtures/.env.test.qa3")
assert "gcxxilzfhwlsjcvtpsvj" in be["SUPABASE_URL"], "staging only"
svc = create_client(be["SUPABASE_URL"], be["SUPABASE_SERVICE_ROLE_KEY"]).storage.from_(B)


def host(e):
    c = create_client(e["SUPABASE_URL"], e["SUPABASE_ANON_KEY"])
    c.auth.sign_in_with_password({"email": e["TEST_HOST_EMAIL"], "password": e["TEST_HOST_PASSWORD"]})
    return c.storage.from_(B)


a, b = host(ea), host(eb)
anon = create_client(ea["SUPABASE_URL"], ea["SUPABASE_ANON_KEY"]).storage.from_(B)
A, H = ea["TEST_PROPERTY_ID"], eb["TEST_PROPERTY_ID"]
tag = f"zz-rules-{int(time.time())}.txt"
new = str(uuid.uuid4())  # Add a home: files go up before the property row exists
pa, pb, pn = f"{A}/user_uploads/{tag}", f"{H}/user_uploads/{tag}", f"{new}/user_uploads/{tag}"
UP = {"content-type": "text/plain", "upsert": "true"}
failed = 0


def ok(fn):
    try:
        r = fn()
        return r if r is not None else True
    except Exception:
        return False


def check(label, good):
    global failed
    failed += not good
    print(("PASS " if good else "FAIL ") + label)


def text(path):
    return ok(lambda: svc.download(path).decode())


made = [pa, pb, pn, f"{H}/user_uploads/x-{tag}", f"{A}/user_uploads/moved-{tag}", f"{H}/user_uploads/moved-{tag}"]
try:
    svc.upload(pb, b"B original", {"content-type": "text/plain"})
    # The app's own paths keep working
    check("own home: upload", ok(lambda: a.upload(pa, b"one", UP)))
    check("own home: replace (same name)", ok(lambda: a.upload(pa, b"two", UP)) and text(pa) == "two")
    check("own home: signed link", ok(lambda: a.create_signed_url(pa, 60)))
    check("own home: list", any(f["name"] == tag for f in ok(lambda: a.list(f"{A}/user_uploads", {"limit": 1000})) or []))
    check("new home, no row yet: upload", ok(lambda: a.upload(pn, b"one", UP)))
    check("new home, no row yet: replace", ok(lambda: a.upload(pn, b"two", UP)) and text(pn) == "two")
    check("new home, no row yet: signed link", ok(lambda: a.create_signed_url(pn, 60)))
    # Another host's files are out of reach
    check("other host: cannot read", not ok(lambda: a.download(pb)))
    check("other host: cannot get a link", not ok(lambda: a.create_signed_url(pb, 60)))
    check("other host: cannot list", not (ok(lambda: a.list(f"{H}/user_uploads", {"limit": 1000})) or []))
    ok(lambda: a.upload(pb, b"HACKED", UP))
    check("other host: cannot replace", text(pb) == "B original")
    ok(lambda: a.upload(made[3], b"poison", UP))
    check("other host: cannot add a file", not text(made[3]))
    ok(lambda: a.move(pa, made[5]))
    check("other host: cannot move a file in", not text(made[5]))
    if text(made[5]):
        svc.move(made[5], pa)
    ok(lambda: a.remove([pb]))
    check("other host: cannot delete", bool(text(pb)))
    check("other host: cannot read a home being added", not ok(lambda: b.download(pn)))
    check("signed out: cannot read", not ok(lambda: anon.download(pa)))
    # The bin button
    ok(lambda: a.remove([pa]))
    check("own home: delete really deletes", not text(pa))
    ok(lambda: a.remove([pn]))
    check("new home, no row yet: delete really deletes", not text(pn))
finally:
    svc.remove(made)
print("ALL PASS" if not failed else f"{failed} FAILED")
sys.exit(bool(failed))
