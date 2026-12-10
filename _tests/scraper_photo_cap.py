#!/usr/bin/env python3
"""A stuck photo check cannot hold up /scrape (offline).

Staging, 2026-12-09: one phase-1 photo call took 174 s, past the backend's 120 s
/scrape timeout, and Train Now ended in Ingest_Error. Runs the real /scrape
handler with the caps shrunk to 1 s; only Firecrawl, the photo downloads and
Gemini are faked.

    backend/venv/bin/python _tests/scraper_photo_cap.py

Exits non-zero on any failure.
"""
import asyncio
import sys
import time
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scraper"))

import main as scraper  # noqa: E402

CAP, SLOW = 1, 3
URL = "https://a0.muscache.com/im/pictures/a.jpg"
MARKDOWN = f"![Bedroom 1]({URL})"
DATA = '{"meta": {"data_completeness": "High"}}'
PHASE1 = '[{"index": 1, "is_property_photo": true, "room": "bedroom"}]'
PHASE2 = '[{"index": 1, "still_property_photo": true, "room": "bedroom_1", "description": "A double bed."}]'
CURATED = [{"url": URL, "room": "bedroom_1", "description": "A double bed.", "source": "scrape"}]

failures = 0


def check(label, ok, detail=""):
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {label}")
    if not ok and detail:
        print(f"      {detail}")


class FakeGemini:
    def __init__(self, structure=0, p1=0, p2=0, p1_errors=(), p2_errors=()):
        self.delay = {0: structure, 1: p1, 2: p2}
        self.errors = {0: [], 1: list(p1_errors), 2: list(p2_errors)}
        self.sdk_timeouts = {}  # photo phase -> HttpOptions.timeout it was sent with

    def generate_content(self, *, model, contents, config):
        if config.response_schema:
            phase = 0
        else:
            phase = 1 if contents[0].parts[0].text.startswith("You are triaging") else 2
            self.sdk_timeouts[phase] = config.http_options and config.http_options.timeout
        time.sleep(self.delay[phase])
        if self.errors[phase]:
            raise self.errors[phase].pop(0)
        return SimpleNamespace(text=(DATA, PHASE1, PHASE2)[phase])


async def heartbeat(gaps):
    last = time.perf_counter()
    while True:
        await asyncio.sleep(0.05)
        gaps.append(time.perf_counter() - last)
        last = time.perf_counter()


async def scrape(fake, p1_download=0, p2_download=0):
    """(response, seconds, longest event-loop stall). Timed inside the loop:
    asyncio.run waits for abandoned threads before it returns."""
    async def download_async(client, semaphore, url):
        await asyncio.sleep(p1_download)
        return b"x", "image/jpeg"

    def download(url):
        time.sleep(p2_download)
        return b"x", "image/jpeg"

    scraper.get_firecrawl_client = lambda: SimpleNamespace(
        scrape=lambda url, **_: SimpleNamespace(markdown=MARKDOWN)
    )
    scraper.get_gemini_client = lambda: SimpleNamespace(models=fake)
    scraper._download_image_async = download_async
    scraper._download_image = download

    gaps = [0.0]
    beat = asyncio.create_task(heartbeat(gaps))
    await asyncio.sleep(0.1)
    t0 = time.perf_counter()
    response = await scraper.scrape_airbnb(scraper.ScrapeRequest(url="https://airbnb.com/rooms/1"))
    seconds = time.perf_counter() - t0
    await asyncio.sleep(0.1)  # lets the heartbeat record a stall that ended the request
    beat.cancel()
    return response, seconds, max(gaps)


def expect(label, result, curated, within):
    response, seconds, _ = result
    got = (response["data"], response["curated_photos"], response["rejected_photos"])
    check(
        f"{label} ({seconds:.1f}s)",
        got == (DATA, curated, []) and seconds < within,
        f"want within {within}s, curated={curated}; got {seconds:.1f}s {got}",
    )


async def run():
    scraper._PHASE1_CAP_S = scraper._PHASE2_CAP_S = CAP

    fake = FakeGemini()
    expect("fast path: same response as before", await scrape(fake), CURATED, within=CAP)
    check("both photo calls carry the SDK timeout (ms)",
          fake.sdk_timeouts == {1: CAP * 1000, 2: CAP * 1000}, f"got {fake.sdk_timeouts}")

    fake = FakeGemini(p1=SLOW)
    expect("phase 1 stuck: no photos, scrape returns", await scrape(fake), [], within=CAP + 0.5)
    check("phase 1 stuck: phase 2 is skipped", 2 not in fake.sdk_timeouts)
    expect("phase 2 stuck: no photos, scrape returns", await scrape(FakeGemini(p2=SLOW)), [], within=CAP + 0.5)
    expect("phase 1 near its cap, phase 2 stuck", await scrape(FakeGemini(p1=0.7, p2=SLOW)), [],
           within=0.7 + CAP + 0.5)
    expect("phase 1 downloads stuck", await scrape(FakeGemini(), p1_download=SLOW), [], within=CAP + 0.5)
    expect("phase 2 downloads stuck", await scrape(FakeGemini(), p2_download=SLOW), [], within=CAP + 0.5)

    boom = RuntimeError("500 internal")
    expect("phase 1 error: unchanged", await scrape(FakeGemini(p1_errors=[boom])), [], within=CAP)
    expect("phase 2 error: unchanged", await scrape(FakeGemini(p2_errors=[boom])), [], within=CAP)
    expect("429 once: retried inside the cap",
           await scrape(FakeGemini(p1_errors=[RuntimeError("429 RESOURCE_EXHAUSTED")])), CURATED, within=CAP + 0.5)
    expect("structuring slower than the cap: photos kept",
           await scrape(FakeGemini(structure=CAP + 0.5)), CURATED, within=CAP + 1.0)

    _, _, stall = await scrape(FakeGemini(p1=0.8, p2=0.8))
    check(f"event loop stays free during both photo calls (longest stall {stall:.2f}s)", stall < 0.4)


asyncio.run(run())
print(f"google-genai {scraper.genai.__version__}: " + (f"{failures} FAILED" if failures else "all passed"))
sys.exit(bool(failures))
