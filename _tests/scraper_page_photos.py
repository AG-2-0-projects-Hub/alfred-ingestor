#!/usr/bin/env python3
"""Listing photos come from the page's own data when the markdown has none (offline).

Staging, 2026-12-20: Airbnb's gallery stopped reaching Firecrawl's markdown, so new
homes trained without a cover or photos. The HTML below has the shape of the real page.

    backend/venv/bin/python _tests/scraper_page_photos.py [real-page.html ...]

Exits non-zero on any failure. With real pages it prints what it found in each.
"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scraper"))

import main as scraper  # noqa: E402

P = "https://a0.muscache.com/im/pictures/"
failures = 0


def check(label, ok, detail=""):
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {label}" + (f"\n      {detail}" if detail and not ok else ""))


def image(name):
    return {"__typename": "ImageMediaTourItem", "image": {"uri": P + name, "caption": None}}


def page(state=None, ld=None):
    return (
        (f'<script id="data-deferred-state-0" data-x="1" type="application/json">{json.dumps(state)}</script>' if state else "")
        + (f'<script type="application/ld+json">{json.dumps(ld)}</script>' if ld else "")
    )


STATE = {"niobeClientData": [["k", {"data": {"node": {"pdpPresentation": {
    "mediaTour": {"stops": [
        {"name": "Kitchen", "items": [image("k.jpg")]},
        {"name": "Bedroom 1 [big]", "items": [image("b.jpg"), image("cover.jpg")]},
    ]},
    "heroMedia": {"edges": [{"node": {"image": {"uri": P + "cover.jpg"}}}]},
    "accessibilityFeatures": {"stops": [{"items": [image("ramp.jpg")]}]},
    "reviews": [{"avatar": {"uri": P + "user/me.jpg"}}],
}}}}]]}
LD = {"@type": "VacationRental", "image": [P + "1.jpg", P + "2.jpg"]}
W = "?im_w=720"


def found(markdown, html):
    return [(c["url"].replace(P, ""), c["caption"]) for c in
            scraper._extract_candidate_photos(scraper._with_page_photos(markdown, html))]


got = found("# Home", page(STATE, LD))
check("the photo tour: cover first, room names kept, nothing else from the page",
      got == [("cover.jpg" + W, "Bedroom 1  big"), ("k.jpg" + W, "Kitchen"), ("b.jpg" + W, "Bedroom 1  big")], str(got))
got = found("# Home", page({"other": 1}, LD))
check("no tour: the search-engine list", got == [("1.jpg" + W, ""), ("2.jpg" + W, "")], str(got))
got = found("# Home", page({"mediaTour": None, "heroMedia": None}))
check("neither: no photos, no error", got == [], str(got))
got = found(f"# Home\n![Cocina]({P}k.jpg?im_w=720)", page(STATE))
check("a photo already in the text is not added twice",
      [u for u, _ in got].count("k.jpg" + W) == 1 and len(got) == 3 and got[0][1] == "Cocina", str(got))
check("broken page data: the text is unchanged",
      scraper._with_page_photos("# Home", '<script id="data-deferred-state-0">{oops</script>') == "# Home")
check("no HTML at all: the text is unchanged", scraper._with_page_photos("# Home", "") == "# Home")

for path in sys.argv[1:]:
    photos = found("# Home", Path(path).read_text(encoding="utf-8"))
    check(f"real page {Path(path).name}: {len(photos)} photos, rooms {sorted({c for _, c in photos})}", len(photos) > 8)
    print("      first:", photos[0])

print(f"{failures} FAILED" if failures else "all passed")
sys.exit(bool(failures))
