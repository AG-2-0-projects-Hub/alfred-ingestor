"""A real re-train keeps what the host told Sebastian and answered (STAGING, throwaway home, ~1 min).

Trains a home from two text files that disagree, answers the question, tells it two facts (one
corrects a file), re-trains, and checks the host's words won. The home is deleted at the end.
Before the fix (2026-12-22) all four re-train checks failed: the old Wi-Fi password came back.
Run: backend/venv/bin/python _tests/retrain_keeps_told.py [backend url]
"""
import json, re, sys, time, uuid, urllib.request, urllib.error
from pathlib import Path
from supabase import create_client
ROOT = Path(__file__).resolve().parents[1]
def env(p): return {k: v.strip().strip("\"'") for k, v in re.findall(r"^([A-Z_0-9]+)=(.*)$", (ROOT / p).read_text(), re.M)}
be, e = env("backend/.env"), env("_tests/fixtures/.env.test")
assert "gcxxilzfhwlsjcvtpsvj" in be["SUPABASE_URL"] and "gcxxilzfhwlsjcvtpsvj" in e["SUPABASE_URL"], "staging only"
API = (sys.argv[1] if len(sys.argv) > 1 else env("_tests/fixtures/.env.test").get("BACKEND_URL") or "https://alfred-backend-staging-798387479883.europe-west3.run.app").rstrip("/")
assert "staging" in API
svc = create_client(be["SUPABASE_URL"], be["SUPABASE_SERVICE_ROLE_KEY"])
c = create_client(e["SUPABASE_URL"], e["SUPABASE_ANON_KEY"])
tok = c.auth.sign_in_with_password({"email": e["TEST_HOST_EMAIL"], "password": e["TEST_HOST_PASSWORD"]}).session.access_token
pid, name = str(uuid.uuid4()), f"QA Retrain {int(time.time())}"
def post(path, body, t=200):
    r = urllib.request.Request(API + path, json.dumps(body).encode(), {"Content-Type": "application/json", "Authorization": f"Bearer {tok}"})
    try:
        with urllib.request.urlopen(r, timeout=t) as x: return x.status, json.loads(x.read())
    except urllib.error.HTTPError as x: return x.code, x.read().decode()[:300]
def row(): return svc.table("properties").select("status,master_json,learned_knowledge,resolution_history,ingest_run_id").eq("id", pid).single().execute().data
def wait(old_run=None, limit=280):
    t0 = time.time()
    while time.time() - t0 < limit:
        r = row()
        if r["status"] in ("Merged", "Conflict_Pending", "Trained", "Ingest_Error", "Scrape_Error") and r["ingest_run_id"] != old_run:
            print(f"   {r['status']} after {time.time()-t0:.0f}s"); return r
        time.sleep(4)
    raise SystemExit(f"timeout, status {row()['status']}")
def has(r, facts):
    s = json.dumps(r["master_json"], ensure_ascii=False).lower()
    return {k: v.lower() in s for k, v in facts.items()}
failed = 0
def check(label, ok):
    global failed; failed += not ok; print(("PASS " if ok else "FAIL ") + label)
F1 = "HOUSE GUIDE\nTwo-bedroom flat with a terrace.\nWi-Fi network: CasaTest. Wi-Fi password: naranja2024.\nCheck-in from 15:00. Check-out by 11:00.\nThe washing machine is in the kitchen.\n"
F2 = "MESSAGE TO GUESTS\nWelcome! Please remember that check-out is at 12:00 noon.\nBins go out on Tuesday evening.\n"
up = c.storage.from_("Property_assets")
try:
    for n, t in (("guide.txt", F1), ("message.txt", F2)):
        up.upload(f"{pid}/user_uploads/{n}", t.encode(), {"content-type": "text/plain"})
    print("train:", post("/api/ingest", {"property_id": pid, "property_name": name, "airbnb_url": ""})[0]); r = wait()
    if r["status"] == "Conflict_Pending":
        def paths(o, p=""):
            if isinstance(o, dict):
                if o.get("_conflict") is True: yield p
                for k, v in o.items(): yield from paths(v, f"{p}.{k}" if p else k)
        ps = [p for p in paths(r["master_json"])]; print("conflicts:", ps)
        s, b = post(f"/api/resolve/{pid}", {"resolutions": [{"field": p, "value": "10:30", "input_method": "custom"} for p in ps]})
        print("answered 10:30:", s, b.get("status") if isinstance(b, dict) else b)
    for t in ("The spare key is inside the blue flowerpot on the terrace.", "The Wi-Fi password has changed. It is now limon8842."):
        print("told:", post("/api/ingest/add-knowledge", {"property_id": pid, "text": t})[0])
    facts = {"key": "blue flowerpot", "new wifi": "limon8842", "old wifi": "naranja2024", "answer": "10:30"}
    want = {"key": True, "new wifi": True, "old wifi": False, "answer": True}
    before = row()
    check("before the re-train: Sebastian knows all of it", has(before, facts) == want)
    print("re-train:", post("/api/ingest", {"property_id": pid, "property_name": name, "airbnb_url": ""})[0])
    after = wait(before["ingest_run_id"])
    got = has(after, facts)
    check("re-train: the typed fact is kept", got["key"])
    check("re-train: the corrected Wi-Fi password is kept", got["new wifi"])
    check("re-train: the old Wi-Fi password does not come back", not got["old wifi"])
    check("re-train: the answer is kept and not asked again", got["answer"] and after["status"] != "Conflict_Pending")
    check("re-train: the files are still in it", has(after, {"w": "washing", "b": "tuesday"}) == {"w": True, "b": True})
finally:
    print("cleanup soft-delete:", post(f"/api/property/{pid}/soft-delete", {})[0])
    left = svc.storage.from_("Property_assets").list(f"{pid}/user_uploads"); print("files left:", len(left)); print("home id:", pid)
print("ALL PASS" if not failed else f"{failed} FAILED")
sys.exit(bool(failed))
