#!/usr/bin/env python3
"""A guest in danger gets safety advice in every chat state (offline).

Covers the part that does not depend on the model: the phrase check (and gas vs
other dangers), the two fixed lines (with the home's own local numbers when its
data has any), hiding the host's phone, and what the guest pipeline does in each
state on each channel: the fixed line only when Alfred will not answer.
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
        "I smell a bit of gas", "I smell a little gas near the stove", "it smells a bit like gas",
        "there is a faint smell of gas", "the stove is leaking gas",
        "A small fire started in the wastebasket", "A small fire started on the kitchen counter",
        "There are flames inside the oven", "flames in the oven", "The pan caught fire",
        "we have a grease fire", "there is a little fire on the stove", "a fire just broke out",
        "the pan is in flames",
    ],
    "es": [
        "Huele a gas en la cocina", "huele muy fuerte a gas", "Creo que hay una fuga de gas",
        "¡Está saliendo humo de la cocina, creo que hay fuego!", "Hay un incendio",
        "se está quemando la cortina", "No puedo respirar", "mi mamá no respira",
        "se desmayó", "está sangrando mucho", "Me picó un alacrán, ¿qué hago?",
        "me pico un alacran", "Alguien está intentando entrar a la casa",
        "alguien se esta metiendo por la ventana", "necesitamos una ambulancia",
        "No sé si hay fuego pero sale humo",
        "huele un poco a gas", "Huele como a gas", "se está saliendo el gas", "se sale el gas",
        "¡Se prendió el aceite del sartén!", "se prendió el aceite", "Se prendió la estufa", "se me prendió el sartén",
        "Se prendió un fuego pequeño en la cocina", "hay un fuego pequeño en la sala", "hay un pequeño fuego",
        "se prendió fuego en la cocina", "el sartén está en llamas", "hay llamas en el horno",
        "La casa está llena de humo", "se llenó de humo la cocina",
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
    "Is the stove gas or electric?", "¿La estufa es de gas o eléctrica?", "Where is the gas valve?",
    "We ran out of gas", "Se acabó el gas", "No hay gas", "I smell gas station fumes outside",
    "Huele un poco a gasolina",
    "Can we light a small fire in the fireplace?", "¿Se puede hacer un fuego pequeño en la chimenea?",
    "Is there a fire extinguisher?", "The oven doesn't light", "Where is the fire pit?",
    "¿Podemos hacer una fogata en la playa?", "There is a small fire pit in the garden, can we use it?",
    "I started a small fire in the fireplace, it is lovely", "Ya se prendió la estufa, gracias",
    "No se prendió la estufa", "No prende el horno", "¿Cómo se prende la estufa?",
    "Déjalo a fuego lento en la estufa",
]
for language, messages_list in DANGER.items():
    missed = [m for m in messages_list if emergency.detect(m) != language]
    check(f"danger is recognised ({language}, {len(messages_list)} phrasings)", not missed, f"missed: {missed}")
false_hits = [m for m in HARMLESS if emergency.detect(m)]
check(f"harmless messages are left alone ({len(HARMLESS)})", not false_hits, f"flagged: {false_hits}")

GAS_ONLY = ["I smell gas", "I smell a bit of gas", "the stove is leaking gas", "Huele a gas en la cocina",
            "se está saliendo el gas", "There is a gas leak and I feel dizzy"]
NOT_GAS_ONLY = ["There is a gas leak and the curtain is on fire", "I smell gas, my friend passed out",
                "Huele a gas y no puedo respirar", "Hay un incendio", "He is unconscious",
                "Is there a gas station nearby?"]
wrong = [m for m in GAS_ONLY if not emergency.gas_only(m)]
check("a gas smell on its own is gas", not wrong, f"not gas: {wrong}")
wrong = [m for m in NOT_GAS_ONLY if emergency.gas_only(m)]
check("gas with something worse, other dangers and harmless questions are not 'gas'", not wrong, f"gas: {wrong}")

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
check("other danger, English: 911 recommended", line ==
      "If anyone is hurt or in danger, we recommend calling 911. Don't wait for a reply in this chat.", line)
line = emergency.safety_line("es", want[:1])
check("other danger, Spanish, with a local number", line ==
      "Si alguien está herido o en peligro, te recomendamos llamar al 911. Números locales: Policía 777 000 3333."
      " No esperes una respuesta en este chat.", line)
line = emergency.safety_line("en", want[:1], gas=True)
check("gas, English: stove first, then 911 recommended, local number last", line ==
      "If you smell gas, check the stove first: if a burner is on with no flame, turn it off. Open windows and doors."
      " Don't switch lights or appliances on or off, and don't use flames or lighters. If the smell is strong or"
      " doesn't go away, or anyone feels dizzy or sick, we recommend leaving the house and calling 911 from outside."
      " Local numbers: Police 777 000 3333.", line)
line = emergency.safety_line("es", [], gas=True)
check("gas, Spanish", line ==
      "Si huele a gas, primero revisa la estufa: si hay un quemador abierto sin flama, ciérralo. Abre puertas y"
      " ventanas. No prendas ni apagues luces o aparatos, y no uses cerillos ni encendedores. Si el olor es fuerte o"
      " no se quita, o alguien se siente mareado o mal, te recomendamos salir de la casa y llamar al 911 desde afuera.",
      line)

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
FIRE = "The curtain is on fire"
EN_LINE = emergency.safety_line("en", [], gas=True)  # what GAS gets
FIRE_LINE = emergency.safety_line("en", [])
ANSWER = "First check the stove. If the smell stays, we recommend calling 911 from outside."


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
        if isinstance(self.recent, Exception):
            raise self.recent
        return self.recent

    def insert_message(self, _conv, sender, content, **kwargs):
        if content == MODEL.get("unsaveable"):
            raise RuntimeError("insert failed")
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
    await asyncio.sleep(MODEL.get("sleep", 0))
    if isinstance(MODEL.get("raise"), BaseException):
        raise MODEL["raise"]
    if "result" in MODEL:
        return MODEL["result"]
    return {"reply_to_guest": MODEL.get("reply", ANSWER), "requires_escalation": MODEL.get("escalate", False),
            "escalation_reason": MODEL.get("reason"), "detected_language": "english",
            "requires_web_search": "search_sleep" in MODEL, "search_query": "q"}


async def _search(**_):
    await asyncio.sleep(MODEL["search_sleep"])
    return ANSWER


messages.gemini_messenger.second_pass_with_search = _search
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


def ai_rows():
    return [e[2] for e in LOG if e[0] == "saved" and e[1] == "ai"]


def sent(channel):
    return [e[2] for e in LOG if e[0] == "sent" and e[1] == channel]


def red():
    return alerts() == [("emergency_reported", "🚨")]


# Alfred answers: its reply is the only message.
MODEL = {}
r = turn()
check("answering: one reply, Alfred's own, no fixed line", ai_rows() == [ANSWER], str(LOG))
check("answering: handed to the host as an emergency even if the model did not escalate",
      r["result"]["requires_escalation"] and red(), str(LOG))
for channel in ("telegram", "whatsapp"):
    r = turn(channel=channel)
    check(f"answering on {channel}: nothing pushed ahead of Alfred's reply",
          not sent(channel) and r["result"]["reply"] == ANSWER, str(LOG))
MODEL = {"escalate": True, "reason": "emergency_gas_leak"}
turn()
check("answering: the model's own emergency reason is kept", alerts() == [("emergency_gas_leak", "🚨")], str(alerts()))

# Safety net: Alfred's reply forgot 911.
MODEL = {"reply": "Please open the windows."}
r = turn()
check("reply without 911: the gas line is added to it, still one message",
      ai_rows() == [f"Please open the windows.\n\n{EN_LINE}"] and r["result"]["reply"] == ai_rows()[0], str(LOG))
turn(message=FIRE)
check("reply without 911, fire: the other-danger line is added",
      ai_rows() == [f"Please open the windows.\n\n{FIRE_LINE}"], str(LOG))
MODEL = {"reply": ""}
turn()
check("empty reply: the guest gets the line", ai_rows() == [EN_LINE], str(LOG))
MODEL = {"reply": "Please open the windows."}
turn(message="the kitchen is stuffy")
check("harmless message: reply untouched", ai_rows() == ["Please open the windows."] and not alerts(), str(LOG))

# Alfred will not answer: the fixed line, in every such state, on every channel.
SILENT = {
    "with the host": ({"mode": "intervene"}, {}),
    "too many messages": ({"recent": 999}, {}),
    "property not trained": ({"master_json": None}, {}),
    "stay over": ({"check_out": "2020-01-01T00:00:00+00:00"}, {}),
    "model too slow": ({}, {"raise": asyncio.TimeoutError()}),
    "model errors": ({}, {"raise": RuntimeError("boom")}),
    "model returns nothing usable": ({}, {"result": {}}),
    "something else breaks": ({"recent": RuntimeError("db")}, {}),
    "Alfred's reply cannot be saved": ({}, {"unsaveable": ANSWER}),
}
for state, (kwargs, model) in SILENT.items():
    wrong = []
    for channel in ("web", "telegram", "whatsapp"):
        for message, line in ((GAS, EN_LINE), (FIRE, FIRE_LINE)):
            MODEL = model
            turn(message=message, channel=channel, **kwargs)
            pushed = [t for c in ("telegram", "whatsapp") for t in sent(c) if t == line]
            if len(saved(line)) != 1 or not red() or len(pushed) != (channel != "web"):
                wrong.append((channel, message, LOG[:]))
    check(f"{state}: one fixed line (gas or other), sent to the app, host told it is an emergency",
          not wrong, str(wrong[:1]))

MODEL = {}
r = turn(mode="intervene", reason="host_approval_required_late_checkout")
check("with the host: chat turns Emergency",
      ("conversation", {"requires_attention": True, "escalation_reason": "emergency_reported"}) in LOG, str(LOG))
check("with the host: the model still stays out", ("model",) not in LOG and r["result"]["reply"] is None)
r = turn(message="can I check out late?", mode="intervene", reason="host_approval_required_late_checkout")
check("with the host, harmless message: no line, ordinary follow-up alert",
      not ai_rows() and alerts() == [(None, "💬")], str(LOG))
for state, kwargs in (("too many messages", {"recent": 999}), ("property not trained", {"master_json": None})):
    r = turn(**kwargs)
    check(f"{state}: the line comes first, and the guest is told the host was alerted",
          ai_rows()[0] == EN_LINE and r["result"]["requires_escalation"], str(LOG))

# The shorter wait for a danger (shrunk here so the test is quick).
limits = messages.DANGER_TIMEOUT_S, messages.GEMINI_TIMEOUT_S
check("the real waits: 20 s for a danger, 45 s otherwise", limits == (20, 45), str(limits))
messages.DANGER_TIMEOUT_S, messages.GEMINI_TIMEOUT_S = 0.2, 2
MODEL = {"sleep": 0.5}
r = turn()
check("danger: gives up after the short wait, sends the line",
      r["error"] == "HTTPException" and ai_rows() == [EN_LINE] and red(), str((r, LOG)))
r = turn(message="what is the wifi password?")
check("ordinary message: still gets the long wait", r["error"] is None and ai_rows() == [ANSWER], str((r, LOG)))
MODEL = {"sleep": 0.12, "search_sleep": 0.12}
r = turn()
check("danger with a web search: one short wait covers both calls",
      r["error"] == "HTTPException" and ai_rows() == [EN_LINE], str((r, LOG)))
messages.DANGER_TIMEOUT_S, messages.GEMINI_TIMEOUT_S = limits

MODEL = {}
turn(channel="web", mode="intervene")
check("web: nothing is pushed to the apps", not any(e[0] == "sent" for e in LOG))
FAIL_SEND = True
turn(channel="telegram", mode="intervene")
check("app send fails: line still saved and the host still told", bool(saved(EN_LINE)) and red(), str(LOG))
FAIL_SEND = False


def said(minutes_ago):
    stamp = (datetime.now(timezone.utc) - timedelta(minutes=minutes_ago)).isoformat()
    return [{"sender_type": "ai", "content": EN_LINE, "created_at": stamp},
            {"sender_type": "guest", "content": "help"}, {"sender_type": "host", "content": "on my way"}]


turn(mode="intervene", history=said(2))
check("a second frightened message soon after: line not repeated, host still alerted",
      not saved(EN_LINE) and red(), str(LOG))
turn(message=FIRE, mode="intervene", history=said(2))
check("a fire right after a gas line still gets its own line", bool(saved(FIRE_LINE)), str(LOG))
turn(mode="intervene", history=said(180))
check("a new danger hours later gets the line again, even with only the host in between",
      bool(saved(EN_LINE)), str(LOG))
turn(mode="intervene", history=[{"sender_type": "ai", "content": EN_LINE}])
check("unreadable time on the old line: said again", bool(saved(EN_LINE)), str(LOG))
turn(message="Huele a gas", mode="intervene", master_json=LOCAL)
check("Spanish message: Spanish gas line with the home's local numbers",
      bool(saved(emergency.safety_line("es", want, gas=True))), str(LOG))
turn(message="what is the wifi password?")
check("harmless message: exactly as before", ai_rows() == [ANSWER] and alerts() == [], str(LOG))

print(f"\n{'ALL PASS' if not failures else f'{failures} FAILED'}")
sys.exit(1 if failures else 0)
