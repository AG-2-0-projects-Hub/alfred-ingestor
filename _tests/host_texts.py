#!/usr/bin/env python3
"""Host-facing texts follow host_profiles.ui_locale (offline).

Runs the real backend code; only the database and the senders are faked.

    backend/venv/bin/python _tests/host_texts.py

Exits non-zero on any failure.
"""
import asyncio
import os
import string
import sys
import time
from pathlib import Path

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-key")

from routers import messages, push, telegram  # noqa: E402
from services import host_texts, stay, supabase_client  # noqa: E402

TEXTS = host_texts.TEXTS
failures: list[str] = []
total = 0


def check(label, ok, got=None):
    global total
    total += 1
    print(("PASS " if ok else "FAIL ") + label + ("" if ok or got is None else f"  -> {got!r}"))
    if not ok:
        failures.append(label)


# ── 1. The table ─────────────────────────────────────────────────────────────
def fields(text):
    return sorted(f for _, f, _, _ in string.Formatter().parse(text) if f)


check("es has exactly the keys en has", set(TEXTS["es"]) == set(TEXTS["en"]),
      set(TEXTS["es"]) ^ set(TEXTS["en"]))
check("same placeholders in every language",
      all(fields(TEXTS["es"].get(k, "")) == fields(v) for k, v in TEXTS["en"].items()))
check("no text carries < > & (safe in HTML as is)",
      not any(c in v for table in TEXTS.values() for v in table.values() for c in "<>&"))
check("12 month names per language",
      all(len(host_texts.months(lang)) == 12 for lang in TEXTS))

# Every code the code base can write, plus every one seen in the staging ledger.
KNOWN = [
    "emergency_fire", "emergency_gas_leak", "emergency_lockout", "emergency_reported",
    "emergency_animal_intruder", "emergency_dangerous_animal", "emergency_animal_intrusion",
    "financial_request", "guest_hostility", "out_of_scope_request",
    "host_approval_required_early_checkin", "host_approval_required_late_checkout",
    "host_approval_required_extra_guests", "host_approval_required_pool_heating",
    "essential_amenity_broken_ac", "essential_amenity_broken_wifi",
    "information_not_in_database", "conflicting_information_in_database",
    "unknown_question", "media_needs_host_review", "stay_ended",
]
for lang in TEXTS:
    bad = [c for c in KNOWN if (s := host_texts.reason_sentence(lang, c)) == TEXTS[lang]["reason.other"]
           or "_" in s]
    check(f"{lang}: every known reason code has its own sentence", not bad, bad)
    check(f"{lang}: every reason sentence fits a push body",
          all(len(v) <= 120 for k, v in TEXTS[lang].items() if k.startswith("reason.")))
check("unlisted detail -> its family's sentence",
      [host_texts.reason_sentence("es", c) for c in
       ("emergency_flood", "essential_amenity_broken_shower", "host_approval_required_party")]
      == [TEXTS["es"][f"reason.{f}"] for f in
          ("emergency", "essential_amenity_broken", "host_approval_required")])
check("unknown code -> generic, never the raw code",
      host_texts.reason_sentence("es", "something_new") == TEXTS["es"]["reason.other"]
      and host_texts.reason_sentence("en", "something_new") == TEXTS["en"]["reason.other"])
check("None / unsupported / empty -> English",
      [host_texts.lang_of(v) for v in (None, "fr", "", "es", "en")]
      == ["en", "en", "en", "es", "en"])


# ── 2. Builders, per language ────────────────────────────────────────────────
WANT = {
    "es": ("Tu propiedad", "Tu huésped reporta un incendio.", "Borrador de Sebastián: “ok”",
           "Conversación completa: https://x", "Abrir conversación completa",
           "Dejar de recibir estos correos"),
    "en": ("Your property", "Your guest reports a fire.", "Sebastian's draft: “ok”",
           "Full conversation: https://x", "Open full conversation",
           "Stop these email alerts"),
}
for lang in ("es", "en", None, "fr"):
    title, reason, draft, full, open_, stop = WANT["es" if lang == "es" else "en"]
    text = messages._build_host_alert_text(
        "Ana", "", None, "emergency_fire", "hi", "ok", "https://x", lang=lang)
    html = messages._build_host_alert_email_html(
        "Ana", "", None, "emergency_fire", "hi", "ok", "https://x", "https://u", lang=lang)
    body = messages._build_host_push_payload(
        "Ana", None, "emergency_fire", "https://x", "c1", lang=lang)
    check(f"telegram text, lang={lang}", all(s in text for s in (title, reason, draft, full))
          and "emergency" not in text.replace(reason, ""), text)
    check(f"email body, lang={lang}",
          all(s in html for s in (title, reason, draft, open_, stop)), html)
    check(f"push payload, lang={lang}",
          body["title"] == f"🔔 Ana · {title}" and body["body"] == reason, body)

text = messages._build_host_alert_text(
    "A<b>", "", "C & D", "emergency_fire", "1<2", "x&y", "https://x", lang="es")
check("guest, property, message and draft are still escaped",
      "A&lt;b&gt; · C &amp; D" in text and "1&lt;2" in text and "x&amp;y" in text, text)

check("Spanish month names, across months and years",
      [stay.short_range({"provisional": False, "check_in_date": a, "check_out_date": b},
                        host_texts.months("es"))
       for a, b in (("2026-12-10", "2026-12-12"), ("2026-12-30", "2027-01-02"),
                    ("2027-08-01", "2027-08-01"))]
      == ["10–12 dic", "30 dic – 2 ene", "1 ago"])


# ── 3. The profile read on PROD (no column yet) ──────────────────────────────
HTTP: list = []
_real_send = httpx.Client.send


def _capture(self, request, **kwargs):
    HTTP.append(request)
    row = {"notification_email": "h@x.com", "escalation_email_enabled": True,
           "escalation_email_unsub_token": "t"}  # no ui_locale in the row
    return httpx.Response(200, json=row, request=request)  # maybe_single: one object


httpx.Client.send = _capture
settings = supabase_client.get_host_notification_settings("h1")
httpx.Client.send = _real_send
check("column missing: the read asks for no column by name and still returns the e-mail",
      HTTP[-1].url.params.get("select") == "*" and settings["notification_email"] == "h@x.com"
      and host_texts.lang_of(settings["ui_locale"]) == "en", settings)


# ── 4. The whole alert, fake database and senders ────────────────────────────
class FakeDB:
    """Every call returns None unless a result was given; exceptions are raised."""

    def __init__(self, locale=None, **results):
        self.calls: list = []
        self.results = {
            "get_host_telegram_chat_id": "1",
            "get_host_notification_settings": {
                "notification_email": "host@example.com",
                "escalation_email_enabled": True,
                "escalation_email_unsub_token": "t",
                "ui_locale": locale,
            },
            **results,
        }

    def __getattr__(self, name):
        def call(*args, **kwargs):
            self.calls.append(name)
            result = self.results.get(name)
            if isinstance(result, Exception):
                raise result
            return result(*args) if callable(result) else result
        return call


SENT: dict = {}


async def _send_alert(chat_id, text, buttons):
    SENT["telegram"], SENT["buttons"] = text, buttons
    return 1


async def _send_email(to, subject, html, from_name=None):
    SENT["subject"], SENT["html"] = subject, html
    return True


async def _send_to_host(owner_id, payload):
    SENT["push"] = payload


async def _send_message(chat_id, text):
    SENT.setdefault("out", []).append(text)


async def _answer(callback_id, text=None):
    SENT["toast"] = text


async def _edit(chat_id, message_id, text):
    SENT["edited"] = text


messages.telegram_client.send_alert = _send_alert
messages.telegram_client.send_message = _send_message
messages.telegram_client.send_italic = _send_message
messages.telegram_client.answer_callback_query = _answer
messages.telegram_client.edit_message = _edit
messages.email_client.send_email = _send_email
messages.push_client.send_to_host = _send_to_host


def use(db):
    SENT.clear()
    messages.supabase_client = telegram.supabase_client = push.supabase_client = db
    return db


GUEST = {"booking_id": "B1", "property_id": "p1", "name": None,
         "check_in": "2026-12-10T06:00:00+00:00", "check_out": "2026-12-13T06:00:00+00:00",
         "stay_timezone": "America/Mexico_City"}


def alert(db, message="Help"):
    use(db)
    asyncio.run(messages._notify_host_escalation(
        GUEST, "c1", "h1", None, message, "", "https://x", "stay_ended", "🔔",
        [("mark_resolved", "resolved_B1")]))


db = FakeDB("es")
alert(db)
check("es: all three channels in Spanish",
      SENT["telegram"].startswith("🔔 <b>Huésped · Tu propiedad</b>\nEstancia: 10–12 dic\n"
                                  "Tu huésped escribió después de terminar su estancia.")
      and SENT["subject"] == "🔔 Sebastián te necesita — Huésped · tu propiedad"
      and "Estancia: 10–12 dic" in SENT["html"]
      and SENT["push"]["title"] == "🔔 Huésped · Tu propiedad", SENT)
check("es: button label translated, callback data unchanged",
      SENT["buttons"] == [("✅ Marcar como resuelto", "resolved_B1")], SENT["buttons"])
check("one profile read per alert", db.calls.count("get_host_notification_settings") == 1)

for kind, count, want in (("image", 1, "[imagen]"), ("image", 3, "[3 imágenes]"),
                          ("audio", 0, "[mensaje de voz]")):
    alert(FakeDB("es"), message=(kind, count))
    check(f"attachment without text reads {want}", f"“{want}”" in SENT["telegram"], SENT["telegram"])

for locale in (None, "fr"):
    alert(FakeDB(locale))
    check(f"ui_locale={locale}: English alert and button",
          SENT["buttons"] == [("✅ Mark Resolved", "resolved_B1")]
          and SENT["subject"] == "🔔 Sebastian needs you — Guest · your property", SENT)

alert(FakeDB(get_host_notification_settings=RuntimeError("db down")))
check("profile read fails: Telegram and push still go, in English; no e-mail",
      SENT["buttons"][0][0] == "✅ Mark Resolved" and "push" in SENT and "html" not in SENT, SENT)

messages._PROFILE_READ_CAP_S = 0.1
started = time.monotonic()
alert(FakeDB(get_host_notification_settings=lambda _id: time.sleep(0.6)))
check("profile read hangs: capped, then English",
      SENT["buttons"][0][0] == "✅ Mark Resolved" and "push" in SENT, time.monotonic() - started)
messages._PROFILE_READ_CAP_S = 5


# ── 5. Telegram bot replies ──────────────────────────────────────────────────
TARGET = {"id": "c1", "booking_id": "B1", "mode": "intervene",
          "guest_name": "Ana", "property_name": "Casa"}
TWO = [TARGET, {**TARGET, "booking_id": "B2", "guest_name": None, "property_name": None}]


def bot(locale="es", **results):
    return use(FakeDB(locale, get_host_by_telegram_chat_id="h1", **results))


bot(resolve_host_telegram_code="h1")
asyncio.run(telegram._handle_host_start("1", "code"))
check("connected", SENT["out"] == [TEXTS["es"]["linked"]], SENT["out"])

bot(resolve_host_telegram_code=None)
asyncio.run(telegram._handle_host_start("1", "code"))
check("expired link: every language, host unknown",
      all(TEXTS[lang]["link_expired"] in SENT["out"][0] for lang in TEXTS), SENT["out"])

bot(get_active_intervene_conversations=[])
asyncio.run(telegram._handle_host_switch("1", "h1"))
check("/switch with nothing waiting", SENT["out"] == [TEXTS["es"]["none_active"]], SENT["out"])

bot(get_active_intervene_conversations=TWO)
asyncio.run(telegram._handle_host_switch("1", "h1"))
check("picker", SENT["telegram"] == "Tienes 2 conversaciones activas. Elige a cuál responder:"
      and SENT["buttons"] == [("Ana — Casa", "select_B1"), ("tu huésped", "select_B2")], SENT)

bot(get_active_intervene_conversations=TWO[:1])
asyncio.run(telegram._handle_host_switch("1", "h1"))
check("picker, one", SENT["telegram"].startswith("Tienes 1 conversación activa."), SENT)

bot(get_active_intervene_conversations=RuntimeError("boom"))
asyncio.run(telegram._handle_host_switch("1", "h1"))
check("host error message", SENT["out"] == [TEXTS["es"]["generic_error"]], SENT["out"])

bot(get_host_active_conversation_booking_id="B9", get_conversation_for_host_lock=None,
    get_active_intervene_conversations=[])
asyncio.run(telegram._handle_host_reply("1", "h1", "hola", None))
check("stale lock, nothing waiting",
      SENT["out"] == ["Esa conversación ya estaba resuelta. No hay ninguna conversación "
                      "esperando respuesta."], SENT["out"])

_real_core = messages._host_send_core
for delivery, want in ((None, "✓ Enviado a Ana — Casa"),
                       (messages._WA_WINDOW_CLOSED, "⚠️ " + TEXTS["es"]["wa_window_closed"]),
                       (messages._WA_UNDELIVERED, "⚠️ " + TEXTS["es"]["wa_undelivered"])):
    async def _core(conversation_id, message, _delivery=delivery):
        return _delivery

    messages._host_send_core = _core
    bot(get_host_active_conversation_booking_id="B1", get_conversation_for_host_lock=TARGET)
    asyncio.run(telegram._handle_host_reply("1", "h1", "hola", None))
    check(f"reply outcome: {want[:30]}", SENT["out"] == [want], SENT["out"])
messages._host_send_core = _real_core

bot(get_conversation_for_host_lock=TARGET)
asyncio.run(telegram._handle_select_callback("cb", "1", 7, "B1"))
check("picker tap", SENT["toast"] == "Conectado" and SENT["edited"]
      == "🔗 Conectado con Ana — Casa. Escribe tu respuesta aquí.", SENT)

bot(get_conversation_for_host_lock=None)
asyncio.run(telegram._handle_select_callback("cb", "1", 7, "B1"))
check("picker tap on a closed conversation", SENT["toast"] == "Esa conversación ya no está activa"
      and SENT["edited"] == "Esa conversación ya no está activa.", SENT)


def tap(data):
    asyncio.run(telegram._handle_callback(
        {"id": "cb", "data": data, "message": {"chat": {"id": 1}, "message_id": 7}}))


_real_resolve = messages._resolve_conversation_core


async def _resolved(booking_id):
    SENT["resolved"] = booking_id


async def _broken(booking_id):
    raise RuntimeError("boom")


messages._resolve_conversation_core = _resolved
bot(host_owns_booking=True)
tap("resolved_B1")
check("Mark Resolved: old button data still resolves, Spanish answer",
      SENT.get("resolved") == "B1" and SENT["toast"] == "Resuelto ✓"
      and SENT["edited"] == "✅ Resuelto", SENT)
bot(host_owns_booking=False)
tap("resolved_B1")
check("not your conversation", SENT["toast"] == "Esta conversación no es tuya", SENT)
messages._resolve_conversation_core = _broken
bot(host_owns_booking=True)
tap("resolved_B1")
check("resolve fails", SENT["toast"] == "Algo salió mal. Inténtalo desde el panel.", SENT)
messages._resolve_conversation_core = _real_resolve
bot()
tap("whatever")
check("unsupported button", SENT["toast"] == "Acción no disponible", SENT)
bot(None, host_owns_booking=False)
tap("resolved_B1")
check("ui_locale null: bot answers in English", SENT["toast"] == "Not your conversation", SENT)


# ── 6. Dashboard warning and the "alerts are on" push ────────────────────────
async def _closed(conversation_id, message):
    return messages._WA_WINDOW_CLOSED


async def _who(authorization):
    return "h1"


messages._host_send_core = _closed
messages._require_host = push._require_host = _who
use(FakeDB("es", host_owns_conversation=True))
res = asyncio.run(messages.host_send(
    messages.HostSendRequest(conversation_id="c1", message="hola"), authorization="Bearer t"))
check("dashboard gets the WhatsApp warning in Spanish",
      res == {"status": "sent", "delivery": TEXTS["es"]["wa_window_closed"]}, res)
messages._host_send_core = _real_core


class _Request:
    async def json(self):
        return {"endpoint": "https://fcm.googleapis.com/fcm/send/x", "keys": {"p256dh": "p", "auth": "a"}}


async def _send_to_device(sub, payload):
    SENT["test_push"] = payload
    return True


push.push_client.send_to_device = _send_to_device
push._require_configured = lambda: "key"
for locale, want in (("es", "es"), (None, "en")):
    use(FakeDB(locale))
    asyncio.run(push.push_subscribe(_Request(), authorization="Bearer t"))
    check(f"test push, ui_locale={locale}",
          (SENT["test_push"]["title"], SENT["test_push"]["body"])
          == (TEXTS[want]["push_on_title"], TEXTS[want]["push_on_body"]), SENT["test_push"])

print(f"\n{total - len(failures)}/{total} passed, {len(failures)} failure(s)")
sys.exit(1 if failures else 0)
