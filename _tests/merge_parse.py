#!/usr/bin/env python3
"""The merge survives Gemini wrapping its JSON object in a list (offline).

Sentry ALFRED-BACKEND-A (2026-12-08): the freeform merge call answered
`[{...}]` and Train Now died in _deep_merge_universal. Runs the real merge code;
only the Gemini call is faked.

    backend/venv/bin/python _tests/merge_parse.py

Exits non-zero on any failure.
"""
import asyncio
import json
import sys
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))

from services import gemini_merge_resolve as merge  # noqa: E402

failures = 0


def check(label, ok, detail=""):
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {label}")
    if not ok and detail:
        print(f"      {detail}")


def outcome(fn):
    try:
        return fn(), None
    except Exception as exc:
        return None, exc


OBJ = {"_conflicts_summary": {"_has_conflicts": False}, "wifi": "Casa"}

# ── The parser ────────────────────────────────────────────────────────────────
for label, text in (
    ("plain object", json.dumps(OBJ)),
    ("object wrapped in a one-element list", json.dumps([OBJ])),
    ("the same, inside a code fence", f"```json\n{json.dumps([OBJ])}\n```"),
):
    got, err = outcome(lambda: merge._parse_json_response(text))
    check(f"{label} -> the object", got == OBJ, f"got {got!r} {err!r}")

for label, text in (
    ("empty list", "[]"),
    ("list of 2 objects", json.dumps([OBJ, OBJ])),
    ("list holding a string", '["x"]'),
    ("list in a list", json.dumps([[OBJ]])),
    ("string", '"x"'),
    ("number", "5"),
    ("null", "null"),
):
    got, err = outcome(lambda: merge._parse_json_response(text))
    check(f"{label} -> the invalid-JSON error", isinstance(err, json.JSONDecodeError),
          f"got {got!r} {err!r}")

# ── The whole merge, with the model faked ─────────────────────────────────────
UNIVERSAL = {"property_info": {"nickname": "Casa Test"}}
merge._get_client = lambda: None


def run(freeform, universal):
    """freeform / universal: the raw texts the model answers, one per call."""
    answers = {"merger_freeform": list(freeform), "universal_fields": list(universal),
               "merger_grounding_critique": ['{"edits": []}']}
    calls = []

    async def fake(client, label=None, **kwargs):
        calls.append(label)
        return SimpleNamespace(text=answers[label].pop(0))

    merge.genai_factory.generate_with_retry = fake
    got, err = outcome(lambda: asyncio.run(merge.run_merger("scraped", "Casa Test", "Casa Test")))
    return got, err, calls.count("merger_freeform")


good, wrapped = json.dumps(OBJ), json.dumps([OBJ])
uni, uni_wrapped = json.dumps(UNIVERSAL), json.dumps([UNIVERSAL])

for label, f, u in (("freeform wrapped", wrapped, uni), ("universal wrapped", good, uni_wrapped),
                    ("both wrapped", wrapped, uni_wrapped)):
    got, err, n = run([f], [u])
    check(f"merge with {label} gives both halves",
          got is not None and got.get("wifi") == "Casa" and "property_info" in got and n == 1,
          f"got {got!r} {err!r}")

got, err, n = run(["[]", good], [uni])
check("freeform [] then an object: retried and succeeds", got is not None and n == 2, f"{err!r} calls={n}")

got, err, n = run([json.dumps([OBJ, OBJ]), '"x"'], [uni])
check("freeform never an object: the clear merger error after 2 tries",
      isinstance(err, ValueError) and "returned invalid JSON after 2 attempts" in str(err)
      and "JSON object" in str(err) and n == 2, f"{type(err).__name__}: {str(err)[:200]} calls={n}")

for label, bad in (("empty list", "[]"), ("list of 2", json.dumps([UNIVERSAL, UNIVERSAL])), ("string", '"x"')):
    got, err, _ = run([good], [bad])
    check(f"universal answers a {label}: the merge keeps the freeform half", got == OBJ, f"got {got!r} {err!r}")

print("\nALL PASS" if not failures else f"\n{failures} FAILED")
sys.exit(1 if failures else 0)
