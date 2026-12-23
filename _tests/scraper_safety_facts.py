#!/usr/bin/env python3
"""The scraper never drops a listing's safety facts, and never invents one (real Gemini calls, ~1 min).

Structures three saved real listings and one made-up listing with no safety section, several times
each, with the scraper's own prompt. Before the fix (2026-12-22) "Pool/hot tub without a gate or
lock" was lost in 8 of 12 runs. The saved listings are git-ignored, so this runs on this computer.
    GOOGLE_GENAI_USE_VERTEXAI=true GOOGLE_CLOUD_PROJECT=... GOOGLE_CLOUD_LOCATION=global \\
        backend/venv/bin/python _tests/scraper_safety_facts.py [runs]
Exits non-zero on any failure.
"""
import json
import sys
import types
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scraper"))
try:
    import firecrawl  # noqa: F401
except ImportError:  # the backend's venv has no firecrawl; nothing is scraped here
    sys.modules["firecrawl"] = types.SimpleNamespace(Firecrawl=None, FirecrawlApp=None)
import main as scraper  # noqa: E402

RAW = ROOT / "_Context/full_fidelity_harness/raw_scrapes"
POOL, SMOKE, CO = ("without a gate",), ("no smoke alarm", "unavailable: smoke alarm"), ("carbon monoxide", "monóxido")
# listing -> (text, facts that must be in safety_security, words that must not be there)
CASES = {
    "Bungalow (pool without a gate)": ((RAW / "Bungalow_raw.md").read_text(), [POOL, SMOKE, ("security camera",)], []),
    "Dos Rios (Spanish)": ((RAW / "Dos_Rios_raw.md").read_text(), [("no hay alarma de humo",), CO], ["gate", "sin puerta", "sin reja"]),
    "Sta Prisca": ((RAW / "Sta_Prsca_raw.md").read_text(), [], ["gate or lock", "sin puerta ni"]),
    "no safety section": (scraper._FIXTURE_WITH_FACTS + "\nShared pool on the roof.", [("smoke alarm",)],
                          ["gate", "monoxide", "camera", "no smoke", "hot tub"]),
}
runs = int(sys.argv[1]) if len(sys.argv) > 1 else 6
client = scraper.get_gemini_client()


def once(name):
    text, must, never = CASES[name]
    out = json.loads(scraper._structure(client, text))
    safety = " | ".join((out.get("amenities") or {}).get("safety_security") or [])
    low = safety.lower()
    lost = [m[0] for m in must if not any(w in low for w in m)]
    return name, lost, [w for w in never if w in low], safety


with ThreadPoolExecutor(12) as pool:
    results = list(pool.map(once, [n for n in CASES for _ in range(runs)]))
failed = 0
for name in CASES:
    mine = [r for r in results if r[0] == name]
    bad = [r for r in mine if r[1] or r[2]]
    failed += len(bad)
    print(f"{'FAIL' if bad else 'PASS'} {name}: {len(mine) - len(bad)} of {len(mine)} runs clean")
    for r in bad[:3]:
        print(f"     lost {r[1]}, not in the listing {r[2]}: {r[3][:300]}")
print("ALL PASS" if not failed else f"{failed} FAILED")
sys.exit(bool(failed))
