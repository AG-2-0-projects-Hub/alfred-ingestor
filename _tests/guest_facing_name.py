#!/usr/bin/env python3
"""The name guests see for a home (offline).

Runs the real backend code; only the database and Gemini are faked.

    backend/venv/bin/python _tests/guest_facing_name.py

Exits non-zero on any failure.
"""
import asyncio
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-key")
os.environ["WHATSAPP_NUMBER"] = "5215500000000"

from routers import merge_resolve, messages, whatsapp  # noqa: E402
from routers.guest_auth import _resolve_identity  # noqa: E402
from services import gemini_merge_resolve as merger  # noqa: E402
from services import gemini_messenger, supabase_client  # noqa: E402

failures: list[str] = []


def check(label, ok):
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures.append(label)


class FakeDB:
    """Records every call; returns what was given for it, else None."""

    def __init__(self, **results):
        self.results, self.calls = results, []

    def __getattr__(self, name):
        def call(*args, **kwargs):
            self.calls.append((name, args))
            result = self.results.get(name)
            if isinstance(result, Exception):
                raise result
            return result
        return call


def prop(guest_name, nickname="Mama's flat", title="Departamento céntrico, 2 recámaras"):
    return {
        "guest_facing_name": guest_name, "name": nickname,
        "master_json": {"property_identity": {"property_name": title}},
    }


# ── Which name wins ──────────────────────────────────────────────────────────
check("saved name wins", _resolve_identity(prop("Casa Azul"))[0] == "Casa Azul")
for empty in (None, "", "   "):
    check(f"{empty!r} falls back to the listing title",
          _resolve_identity(prop(empty))[0] == "Departamento céntrico, 2 recámaras")
check("no title either: the nickname, as before",
      _resolve_identity(prop(None, title=""))[0] == "Mama's flat")

# ── The suggestion check ─────────────────────────────────────────────────────
TITLE = "🏡 Casa Azul | Cabaña del Río · 3BR, Private Pool near Centro"
for given, expected in [
    ("Casa Azul", "Casa Azul"),
    ("  casa   azul ", "casa azul"),
    ("Cabana del Rio", "Cabana del Rio"),        # accents do not matter
    ("✨ Casa Azul |", "Casa Azul"),             # symbols and separators removed
    ("“Casa Azul”", "Casa Azul"),
    ("Casa Roja", ""),                           # a word the title does not have
    ("Casa Azul Beach", ""),
    ("A", ""),
    ("de", ""),                                  # no real word in it
    ("Casa Azul Cabaña del Río Private Pool", ""),  # too long, never cut
    (None, ""),
    (42, ""),
]:
    got = merger._clean_guest_facing_name(given, TITLE)
    check(f"suggestion {given!r} -> {expected!r}", got == expected)
check("no title, no suggestion", merger._clean_guest_facing_name("Casa Azul", "") == "")

SCRAPED = json.dumps({"property_identity": {"property_name": TITLE}})
check("title comes from the scraper's JSON",
      merger._listing_title(SCRAPED, {}, "Mama's flat") == TITLE)
check("the nickname is never a title",
      merger._listing_title("", {"property_identity": {"property_name": "Mama's flat"}},
                            "Mama's flat") == "")
check("uploads only: the grounded property name",
      merger._listing_title("plain text", {"property_identity": {"property_name": "Casa Azul"}},
                            "x") == "Casa Azul")


async def extract(model_output, scraped=SCRAPED):
    async def fake(*_a, **_k):
        return type("R", (), {"text": json.dumps(model_output)})()
    merger._get_client = lambda: None
    merger.genai_factory.generate_with_retry = fake
    return await merger._extract_universal_fields(scraped, "", "Mama's flat")


out = asyncio.run(extract({"guest_facing_name": "Casa Azul Centro"}))
check("a shortened (not literal) name survives the grounding guard",
      out == {"_guest_facing_name_suggestion": "Casa Azul Centro"})
out = asyncio.run(extract({"guest_facing_name": "Villa Paraíso"}))
check("a made-up name is dropped", out == {})

# ── Training stores it, outside master_json ──────────────────────────────────


def train(suggestion, save_error=None):
    result = {"property_identity": {"property_name": TITLE}}
    if suggestion:
        result["_guest_facing_name_suggestion"] = suggestion

    async def fake_merger(*_a, **_k):
        return dict(result)

    db = FakeDB(save_merge_result=True, get_host_told=[], set_guest_facing_name_if_unset=save_error)
    merge_resolve.supabase_client = db
    merge_resolve.gemini_merge_resolve.run_merger = fake_merger
    out = asyncio.run(merge_resolve.run_merge_and_save("p1", {}, expected_run_id="r1"))
    return out, [c for c in db.calls if not c[0].startswith("get_")]  # writes only


out, calls = train("Casa Azul")
check("stored before the status flips, under the run id",
      [c[0] for c in calls] == ["set_guest_facing_name_if_unset", "save_merge_result"]
      and calls[0][1] == ("p1", "Casa Azul", "r1"))
check("not part of master_json",
      "_guest_facing_name_suggestion" not in calls[-1][1][1] and out["status"] == "Merged")
out, calls = train(None)
check("no suggestion, no write", [c[0] for c in calls] == ["save_merge_result"])
out, calls = train("Casa Azul", save_error=RuntimeError("column missing"))
check("a failed name write does not fail training", out["status"] == "Merged")


class Query:
    def __init__(self):
        self.steps = []

    def __getattr__(self, name):
        def step(*args):
            self.steps.append((name, *args))
            return self
        return step


query = Query()
supabase_client.get_client = lambda: query
supabase_client.set_guest_facing_name_if_unset("p1", "Casa Azul", "r1")
check("only written while the column is NULL (a saved or emptied name stays)",
      ("is_", "guest_facing_name", "null") in query.steps
      and ("eq", "ingest_run_id", "r1") in query.steps)

# ── Guest link code and welcome ──────────────────────────────────────────────


async def _host(_authorization):
    return "h1"


messages._require_host = _host


def new_link(property_row):
    db = FakeDB(host_owns_property=True, get_property_for_chat=property_row)
    messages.supabase_client = db
    made = asyncio.run(messages.create_guest(
        messages.CreateGuestRequest(property_id="p1", guest_name="Ana"), authorization="x"))
    welcome_text = next(a for n, a in db.calls if n == "ensure_conversation_with_welcome")[2]
    return made, welcome_text


for name, slug in [
    ("Cabaña del Río", "cabana-del-rio"),
    ("Straße 12 — Café", "strasse-12-cafe"),
    ("Casa_Azul & Co.", "casa-azul-co"),
    ("日本の家", "property"),
]:
    made, welcome_text = new_link(prop(name))
    code = made["booking_id"]
    check(f"{name!r} gives the code {slug}-…", code.rsplit("-", 1)[0] == slug)
    check(f"WhatsApp reads the whole code for {name!r}",
          whatsapp._BOOKING_RE.findall(f"Hola Alfred, mi reserva es {code}") == [code])
    check(f"the welcome names {name!r}", name in welcome_text)

made, welcome_text = new_link(prop(None))
check("no saved name: the code comes from the listing title, not the nickname",
      made["booking_id"].rsplit("-", 1)[0] == "departamento-centrico-2-recama"  # capped at 30
      and "mama" not in made["booking_id"])

# ── Alfred's prompt ──────────────────────────────────────────────────────────
plain = gemini_messenger._build_user_prompt({}, [], "es", "hola")
named = gemini_messenger._build_user_prompt({}, [], "es", "hola", home_name="Casa Azul")
check("no saved name: the prompt is unchanged",
      gemini_messenger._build_user_prompt({}, [], "es", "hola", home_name="") == plain
      and "This home's name" not in plain)
check("saved name reaches both passes",
      "This home's name:** Casa Azul" in named
      and "This home's name:** Casa Azul" in gemini_messenger._build_second_pass_prompt(
          {}, [], "es", "hola", "q", home_name="Casa Azul"))

print(f"\n{len(failures)} failure(s)")
sys.exit(1 if failures else 0)
