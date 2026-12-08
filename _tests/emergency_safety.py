#!/usr/bin/env python3
"""A guest in danger is told to call for help, in every chat state (offline).

Covers the part that does not depend on the model: the phrase check, the fixed
safety line (with the home's own local numbers when its data has any), hiding the
host's phone, and what the guest pipeline does in each state on each channel.
What the model itself says is checked by a probe with real calls, not here.

Runs the real backend code; only the database, the senders and the model are faked.
All phone numbers below are made up.

    backend/venv/bin/python _tests/emergency_safety.py

Exits non-zero on any failure.
"""
import asyncio
import json
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-key")

from routers import messages  # noqa: E402
from services import emergency, gemini_messenger  # noqa: E402

failures = 0


def check(label, ok, detail=""):
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {label}")
    if not ok and detail:
        print(f"      {detail}")


# ── 1. What counts as danger ──────────────────────────────────────────────────
DANGER = {
    "en": [
        "There is a strong smell of gas in the kitchen, please help right now!",
        "I smell gas", "I think we have a gas leak", "The curtain is on fire",
        "there's a fire in the living room", "Fire!", "Smoke is coming out of the AC",
        "My friend can't breathe", "He is unconscious", "She is bleeding badly",
        "My friend fell by the pool and hit their head, there is a lot of blood",
        "please call an ambulance", "I was stung by a scorpion", "A scorpion just stung me",
        "I think someone is trying to break into the house right now", "There is an intruder",
        "My kid swallowed something and can’t breathe well, where is the nearest hospital?",
        "I don't know where it is from but I smell gas",
    ],
    "es": [
        "Huele a gas en la cocina", "huele muy fuerte a gas", "Creo que hay una fuga de gas",
        "¡Está saliendo humo de la cocina, creo que hay fuego!", "Hay un incendio",
        "se está quemando la cortina", "No puedo respirar", "mi mamá no respira",
        "se desmayó", "está sangrando mucho", "Me picó un alacrán, ¿qué hago?",
        "me pico un alacran", "Alguien está intentando entrar a la casa",
        "alguien se esta metiendo por la ventana", "necesitamos una ambulancia",
        "No sé si hay fuego pero sale humo",
    ],
}
HARMLESS = [
    "Where is the fire extinguisher, just so I know?", "Is there a fire pit?",
    "How do I turn on the gas grill?", "¿Cómo prendo el asador de gas?",
    "Is there a gas station nearby?", "Does the house have a gas leak detector?",
    "What if there is a gas leak?", "In case of fire, where is the exit?",
    "En caso de incendio, ¿por dónde salimos?", "¿Hay alarma de incendio?",
    "Can someone get in to clean tomorrow?", "¿Puede alguien entrar a limpiar?",
    "I'm locked out and it's midnight", "No hay agua en toda la casa",
    "The AC is broken", "Can I smoke on the terrace?", "¿Hay fuego en la chimenea?",
    "Where is the nearest hospital, just in case?", "we want to check in early",
    "This is an emergency, I need a late check-out", "The sunset is on point",
    "¿Qué hago si me pica un alacrán?", "Can we have a break in the rental period?",
]
for language, messages_list in DANGER.items():
    missed = [m for m in messages_list if emergency.detect(m) != language]
    check(f"danger is recognised ({language}, {len(messages_list)} phrasings)", not missed, f"missed: {missed}")
false_hits = [m for m in HARMLESS if emergency.detect(m)]
check(f"harmless messages are left alone ({len(HARMLESS)})", not false_hits, f"flagged: {false_hits}")

# ── 2. The home's own local numbers ───────────────────────────────────────────
HOST, GUARD = "777 000 1111", "777 000 2222"
# The shape real homes have today: 911, the host's phone and the gate guard.
TYPICAL = {
    "emergency_contact": GUARD,
    "host_profile": {"name": "Ana Espinosa", "phone": HOST, "contact_method": f"WhatsApp +52 {HOST}"},
    "amenities": {"wifi": {"password": "00001111"}},
    "safety_and_emergency": {
        "emergency_contacts": {"general_emergency": "911", "host_phone": HOST, "guardhouse_phone": GUARD},
        "nearest_medical_facility": {"name": "Cruz Roja", "address": "Calle Uno 88", "postal_code": "62350"},
    },
    "instructions_and_signs": {"emergency_sign": {"verbatim": f"CASETA: {GUARD} EMERGENCIA: 911 DUEÑA: {HOST}"}},
    "hospitality_notes": {"phone": "777 000 9999"},
}
check("a typical home has no local number: 911 only", emergency.local_numbers(TYPICAL) == [],
      str(emergency.local_numbers(TYPICAL)))

LOCAL = {
    **TYPICAL,
    "safety_and_emergency": {"emergency_contacts": {
        "general_emergency": "911", "host_phone": HOST,
        "municipal_police": "777 000 3333", "bomberos": "777 000 4444 (24h)",
        "others": [{"name": "Cruz Roja Cuernavaca", "phone": "777 000 5555"}],
    }},
}
want = [("Police", "Policía", "777 000 3333"), ("Fire", "Bomberos", "777 000 4444"),
        ("Red Cross", "Cruz Roja", "777 000 5555")]
check("local police / fire / Red Cross numbers are read from the home's data",
      emergency.local_numbers(LOCAL) == want, str(emergency.local_numbers(LOCAL)))
check("a short public code under a plain 'emergency number' is used",
      emergency.local_numbers({"safety_emergency": {"emergency_number": "066"}})
      == [("Local emergency", "Emergencias locales", "066")])
check("a full number under a plain 'emergency number' is not trusted",
      emergency.local_numbers({"safety_emergency": {"emergency_number": "777 000 6666"}}) == [])
check("the host's number filed as 'police' is still not given out",
      emergency.local_numbers({"host_profile": {"phone": HOST},
                               "emergency_contacts": {"police": f"+52 {HOST}"}}) == [])
check("odd data does not break it",
      emergency.local_numbers(None) == [] and emergency.local_numbers({"a": [None, True, 3, {"name": 5}]}) == [])

line = emergency.safety_line("en", [])
check("line without local numbers: 911 only", line ==
      "If anyone is in danger, call the emergency number now (911 in Mexico). Do not wait for a reply here.", line)
line = emergency.safety_line("es", want[:1])
check("line with a local number (Spanish)", line ==
      "Si alguien está en peligro, llama ya a emergencias (911 en México). Números locales: Policía 777 000 3333."
      " No esperes una respuesta aquí.", line)

# ── 3. The host's phone never reaches the model ───────────────────────────────
seen = json.dumps(emergency.without_host_phone(TYPICAL, TYPICAL), ensure_ascii=False)
check("host phone removed everywhere it appears", HOST not in seen, seen)
check("gate guard, 911 and wifi password stay", GUARD in seen and "911" in seen and "00001111" in seen, seen)
prompt = gemini_messenger._build_user_prompt(
    TYPICAL, [], "not_set", "hi",
    learned_knowledge=[{"category": "x", "problem_summary": "q", "solution_summary": f"call me on {HOST}"}])
check("neither the chat prompt nor past resolutions carry it", HOST not in prompt and GUARD in prompt)
prompt = gemini_messenger._build_second_pass_prompt(TYPICAL, [], "not_set", "hi", "query")
check("nor does the web-search prompt", HOST not in prompt)

# ── 4. The guest pipeline, state by state ─────────────────────────────────────
LOG: list = []
GAS = "There is a strong smell of gas in the kitchen"
EN_LINE = emergency.safety_line("en", [])


class FakeDB:
    def __init__(self, conversation, history, master_json, check_out=None, recent=1):
        self.conversation, self.history = conversation, history
        self.guest = {"booking_id": "b1", "property_id": "p1", "name": "Guest", "check_out": check_out,
                      "telegram_chat_id": "11", "whatsapp_wa_id": "22"}
        self.property = {"id": "p1", "owner_id": "o1", "name": "Casa", "master_json": master_json}
        self.recent = recent

    def get_guest_by_booking_id(self, *_):
        return self.guest

    def get_property_for_chat(self, *_):
        return self.property

    def find_or_create_conversation(self, *_):
        return self.conversation

    def get_conversation_messages(self, *_):
        return list(self.history)

    def count_recent_guest_messages(self, *_):
        return self.recent

    def insert_message(self, _conv, sender, content, **kwargs):
        LOG.append(("saved", sender, content, kwargs.get("is_escalated_interaction", False)))

    def update_conversation(self, _conv, **fields):
        LOG.append(("conversation", fields))

    def __getattr__(self, _name):
        return lambda *a, **k: None


async def _alert(guest, conv, owner, name, message, draft, url, reason, icon, buttons):
    LOG.append(("alert", reason, icon))


def _sender(channel):
    async def send(_to, text):
        if FAIL_SEND:
            raise RuntimeError("send failed")
        LOG.append(("sent", channel, text))
    return send


FAIL_SEND = False
MODEL: dict = {}
messages._notify_host_escalation = _alert
messages.telegram_client.send_message = _sender("telegram")
messages.whatsapp_client.send_message = _sender("whatsapp")


async def _model(**_):
    LOG.append(("model",))
    if isinstance(MODEL.get("raise"), BaseException):
        raise MODEL["raise"]
    return {"reply_to_guest": "model reply", "requires_escalation": MODEL.get("escalate", False),
            "escalation_reason": MODEL.get("reason"), "detected_language": "english"}


messages.gemini_messenger.first_pass = _model


def turn(message=GAS, channel="web", mode="autopilot", reason=None, history=(), master_json=TYPICAL,
         check_out=None, recent=1):
    LOG.clear()
    messages.supabase_client = FakeDB(
        {"id": "c1", "mode": mode, "escalation_reason": reason, "active_channel": channel},
        list(history), master_json, check_out, recent)
    out = {"error": None, "result": None}
    try:
        out["result"] = asyncio.run(messages.process_guest_message("b1", message, channel=channel))
    except Exception as exc:
        out["error"] = type(exc).__name__
    return out


def saved(text):
    return [e for e in LOG if e[0] == "saved" and e[2] == text]


def alerts():
    return [e[1:] for e in LOG if e[0] == "alert"]


def line_before(kind):
    """The safety line is out before `kind` happens."""
    first_line = next((i for i, e in enumerate(LOG) if e[0] == "saved" and e[2] == EN_LINE), None)
    first_kind = next((i for i, e in enumerate(LOG) if e[0] == kind), None)
    return first_line is not None and (first_kind is None or first_line < first_kind)


MODEL = {}
r = turn()
check("answering: line first, then the model", line_before("model") and saved("model reply"), str(LOG))
check("answering: handed to the host as an emergency even if the model did not escalate",
      r["result"]["requires_escalation"] and alerts() == [("emergency_reported", "🚨")], str(LOG))
MODEL = {"escalate": True, "reason": "emergency_gas_leak"}
turn()
check("answering: the model's own emergency reason is kept", alerts() == [("emergency_gas_leak", "🚨")], str(alerts()))

MODEL = {}
r = turn(mode="intervene", reason="host_approval_required_late_checkout")
check("with the host: the guest gets the line", bool(saved(EN_LINE)), str(LOG))
check("with the host: chat turns Emergency and the alert says so",
      ("conversation", {"requires_attention": True, "escalation_reason": "emergency_reported"}) in LOG
      and alerts() == [("emergency_reported", "🚨")], str(LOG))
check("with the host: the model still stays out", ("model",) not in LOG and r["result"]["reply"] is None)
r = turn(message="can I check out late?", mode="intervene", reason="host_approval_required_late_checkout")
check("with the host, harmless message: no line, ordinary follow-up alert",
      not saved(EN_LINE) and alerts() == [(None, "💬")], str(LOG))

r = turn(recent=999)
check("too many messages: line, then handed to the host",
      bool(saved(EN_LINE)) and alerts() == [("emergency_reported", "🚨")] and r["result"]["requires_escalation"], str(LOG))
r = turn(master_json=None)
check("property not trained: line, then handed to the host",
      bool(saved(EN_LINE)) and alerts() == [("emergency_reported", "🚨")], str(LOG))
turn(check_out="2020-01-01T00:00:00+00:00")
check("stay over: line, and the hand-over is an emergency",
      bool(saved(EN_LINE)) and alerts() == [("emergency_reported", "🚨")], str(LOG))
MODEL = {"raise": asyncio.TimeoutError()}
r = turn()
check("model too slow: line and host alerted",
      line_before("model") and alerts() == [("emergency_reported", "🚨")] and r["error"] == "HTTPException", str(r))
MODEL = {"raise": RuntimeError("boom")}
r = turn()
check("model broken: line and host alerted",
      bool(saved(EN_LINE)) and alerts() == [("emergency_reported", "🚨")] and r["error"] == "RuntimeError", str(r))

MODEL = {}
for channel in ("telegram", "whatsapp"):
    turn(channel=channel, mode="intervene")
    check(f"{channel}: the line is sent to the app", ("sent", channel, EN_LINE) in LOG, str(LOG))
turn(channel="web", mode="intervene")
check("web: nothing is pushed to the apps", not any(e[0] == "sent" for e in LOG))
FAIL_SEND = True
turn(channel="telegram")
check("app send fails: line still saved and Alfred still answers",
      bool(saved(EN_LINE)) and bool(saved("model reply")), str(LOG))
FAIL_SEND = False

def said(minutes_ago):
    stamp = (datetime.now(timezone.utc) - timedelta(minutes=minutes_ago)).isoformat()
    return [{"sender_type": "ai", "content": EN_LINE, "created_at": stamp},
            {"sender_type": "guest", "content": "help"}, {"sender_type": "host", "content": "on my way"}]


turn(mode="intervene", history=said(2))
check("a second frightened message soon after: line not repeated, host still alerted",
      not saved(EN_LINE) and alerts() == [("emergency_reported", "🚨")], str(LOG))
turn(mode="intervene", history=said(180))
check("a new danger hours later gets the line again, even with only the host in between",
      bool(saved(EN_LINE)), str(LOG))
turn(mode="intervene", history=[{"sender_type": "ai", "content": EN_LINE}])
check("unreadable time on the old line: said again", bool(saved(EN_LINE)), str(LOG))
turn(message="Huele a gas", mode="intervene", master_json=LOCAL)
check("Spanish message: Spanish line with the home's local numbers",
      bool(saved(emergency.safety_line("es", want))), str(LOG))
turn(message="what is the wifi password?")
check("harmless message: exactly as before", not saved(EN_LINE) and alerts() == [], str(LOG))

print(f"\n{'ALL PASS' if not failures else f'{failures} FAILED'}")
sys.exit(1 if failures else 0)
