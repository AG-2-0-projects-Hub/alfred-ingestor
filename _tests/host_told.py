#!/usr/bin/env python3
"""What the host told Sebastian by hand survives every training (offline).

Runs the real add-knowledge and resolve endpoints and the real merge step; only the
database and Gemini are faked. The real training is _tests/retrain_keeps_told.py.

    backend/venv/bin/python _tests/host_told.py

Exits non-zero on any failure.
"""
import asyncio
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-key")

from routers import ingest, merge_resolve  # noqa: E402
from services import gemini_merge_resolve as gmr, supabase_client as db  # noqa: E402

failures: list[str] = []


def check(label, ok):
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures.append(label)


home: dict = {}
seen: dict = {}


def reset(**kw):
    home.clear()
    seen.clear()
    home.update({"status": "Merged", "scraped_markdown": "", "ingested_markdown": "GUIDE", "host_told": [],
                 "master_json": {"wifi": "old"}, **kw})


async def owner(*_):
    return "host"


def tell(_id, texts):
    home["host_told"] = home["host_told"] + [{"at": "now", "text": t} for t in texts]


def save_merge(_id, master, status, *_):
    home.update(master_json=master, status=status)
    return True


ingest._require_property_owner = merge_resolve._require_property_owner = owner
db.get_property_for_merge = db.get_property_for_resolve = lambda _id: dict(home)
db.get_host_told = lambda _id: list(home["host_told"])
db.append_host_told = tell
db.update_master_json = lambda _id, m: home.update(master_json=m)
db.save_merge_result = save_merge
db.save_resolve_result = lambda _id, m, _t, _h, status, _c: home.update(master_json=m, status=status)


async def merger(_scraped, ingested, *_):
    seen["ingested"] = ingested
    if seen.get("during"):
        seen["during"]()
    return {"from": "training"}


async def inject(master, text):
    seen.setdefault("injected", []).append(text)
    if seen.get("on_inject"):
        seen.pop("on_inject")()
    return {"master_json": {**master, f"told: {text}": True}}


async def resolver(master, _resolutions):
    return {"master_json": {**master, "conflict_report": []}, "resolution_history": {}}


gmr.run_merger, gmr.run_knowledge_injection, gmr.run_resolver = merger, inject, resolver
texts = lambda: [e["text"] for e in home["host_told"]]  # noqa: E731
tell_api = lambda t: ingest.add_knowledge(ingest.AddKnowledgeRequest(property_id="p", text=t), "x")  # noqa: E731


async def main():
    check("nothing told: the merge input is exactly as before", gmr.with_host_told("GUIDE", []) == "GUIDE")

    reset()
    await tell_api("Key in the blue pot")
    check("typed fact: known now and remembered", "told: Key in the blue pot" in home["master_json"] and texts() == ["Key in the blue pot"])
    await merge_resolve.run_merge_and_save("p", dict(home))
    check("re-train: the merge gets the host's words last", seen["ingested"].startswith("GUIDE") and seen["ingested"].rstrip().endswith("1. Key in the blue pot"))
    check("re-train: the list is still there for the next one", texts() == ["Key in the blue pot"])

    reset()
    seen["during"] = lambda: tell("p", ["Said mid-training"])
    await merge_resolve.run_merge_and_save("p", dict(home))
    check("told while the merge runs: added before saving", "told: Said mid-training" in home["master_json"] and "from" in home["master_json"])

    reset()
    seen["on_inject"] = lambda: home.update(master_json={"from": "new training"})
    await tell_api("Late note")
    check("training ends while a note is saved: the new knowledge is kept", home["master_json"] == {"from": "new training", "told: Late note": True} and texts() == ["Late note"])

    async def broken(*_):
        raise ValueError("Gemini down")
    reset()
    gmr.run_knowledge_injection = broken
    try:
        await tell_api("Never confirmed")
    except ValueError:
        pass
    gmr.run_knowledge_injection = inject
    check("adding failed: nothing half-remembered", texts() == [] and home["master_json"] == {"wifi": "old"})

    reset(host_told=[{"text": "Kept"}])
    gmr.run_merger = broken
    try:
        await merge_resolve.run_merge_and_save("p", dict(home))
    except ValueError:
        pass
    gmr.run_merger = merger
    check("training failed: old knowledge and the list stay", texts() == ["Kept"] and home["master_json"] == {"wifi": "old"})

    reset(status="Conflict_Pending", master_json={"conflict_report": [{"id": "times.out", "question": "11 or 12?"}]})
    await merge_resolve.resolve_conflicts("p", merge_resolve.ResolveRequest(resolutions=[
        {"field": "times.out", "value": "10:30"}, {"field": "unknown.path", "value": "yes"}]), "x")
    check("answers are remembered with their question", texts() == [
        'Asked "11 or 12?" (about times.out), the host answered: 10:30',
        'Asked "unknown.path" (about unknown.path), the host answered: yes'])


asyncio.run(main())
print("ALL PASS" if not failures else f"{len(failures)} FAILED")
sys.exit(bool(failures))
