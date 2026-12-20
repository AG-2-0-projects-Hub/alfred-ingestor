#!/usr/bin/env python3
"""Host escalation alert — says WHICH guest wrote (offline).

Runs the real backend code; only the database and the two senders are faked.

    backend/venv/bin/python _tests/host_alert.py

Exits non-zero on any failure.
"""
import asyncio
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ.setdefault("SUPABASE_URL", "https://example.supabase.co")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-key")

from routers import messages  # noqa: E402
from services import stay  # noqa: E402

SENT: dict = {}


class FakeDB:
    """Every call returns None unless a result was given for it."""

    def __init__(self, **results):
        self.results = {
            "get_host_telegram_chat_id": "1",
            "get_host_notification_settings": {
                "notification_email": "host@example.com",
                "escalation_email_enabled": True,
                "escalation_email_unsub_token": "t",
            },
            **results,
        }

    def __getattr__(self, name):
        return lambda *a, **k: self.results.get(name)


async def _send_alert(chat_id, text, buttons):
    SENT["telegram"] = text
    return 1


async def _send_email(to, subject, html, from_name=None):
    SENT["subject"], SENT["html"] = subject, html
    return True


messages.telegram_client.send_alert = _send_alert
messages.email_client.send_email = _send_email


def guest(name="Juanito pestanas", dates=("2026-12-10", "2026-12-12"), **extra):
    row = {"booking_id": "B1", "property_id": "p1", "name": name,
           "check_in": None, "check_out": None, "stay_timezone": None}
    if dates:
        cin, cout = stay.to_instants(*dates, "America/Mexico_City", check_in_time=None)
        row.update(check_in=cin.isoformat(), check_out=cout.isoformat(),
                   stay_timezone="America/Mexico_City")
    return {**row, **extra}


def alert(g, reason="emergency_fire", icon="🔔"):
    SENT.clear()
    messages.supabase_client = FakeDB()
    asyncio.run(messages._notify_host_escalation(
        g, "c1", "h1", "Bungalow", "Help!", "", "https://x/chat", reason, icon, []))
    return SENT["telegram"].split("\n")


failures: list[str] = []


def check(label, ok):
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures.append(label)


t = alert(guest())
check("name and property lead the alert", t[0] == "🔔 <b>Juanito pestanas · Bungalow</b>")
check("stay dates, no off-by-one without a check-out time", t[1] == "Stay: 10–12 Dec")
check("message is quoted, no literal 'Guest:'", "“Help!”" in t and "Guest:" not in SENT["telegram"])
check("email subject names the guest",
      SENT["subject"] == "🔔 Sebastian needs you — Juanito pestanas · Bungalow")
check("email body names the guest and dates",
      "<b>Juanito pestanas · Bungalow</b>" in SENT["html"] and "Stay: 10–12 Dec" in SENT["html"])

check("range across months",
      alert(guest(dates=("2026-12-30", "2027-01-02")))[1] == "Stay: 30 Dec – 2 Jan")
check("dates never set -> no stay line",
      not any(line.startswith("Stay:") for line in alert(guest(dates=None))))
for blank in (guest(name=None), guest(name="   "), None):
    check("no name -> 'Guest'", alert(blank)[0] == "🔔 <b>Guest · Bungalow</b>")

t = alert(guest(name="Ana <3 & Bo"))
check("Telegram/email HTML is escaped",
      "Ana &lt;3 &amp; Bo" in t[0] and "Ana &lt;3 &amp; Bo" in SENT["html"])
check("plain-text subject is not escaped", "Ana <3 & Bo" in SENT["subject"])

t = alert(guest(name="A\nB " + "x" * 200))
check("long or multi-line name -> one short line",
      t[0].startswith("🔔 <b>A B xxx") and len(t[0]) < 90 and t[1].startswith("Stay:"))

# A timestamp without a zone makes the date maths raise.
t = alert(guest(check_out="2026-12-12T19:00:00"))
check("unreadable dates -> alert still sent, no stay line",
      t[0].startswith("🔔 <b>Juanito") and not t[1].startswith("Stay:"))


# The two other triggers, through the real message handler.
PROPERTY = {"id": "p1", "name": "Bungalow", "owner_id": "h1", "master_json": {}}


def handle(g, mode):
    SENT.clear()
    messages.supabase_client = FakeDB(
        get_guest_by_booking_id=g, get_property_for_chat=PROPERTY,
        find_or_create_conversation={"id": "c1", "mode": mode, "active_channel": "web"},
        get_conversation_messages=[], count_recent_guest_messages=0,
    )
    asyncio.run(messages.process_guest_message("B1", "Hello?"))
    return SENT.get("telegram", "")


check("follow-up while the host has taken over names the guest",
      handle(guest(), "intervene").startswith("💬 <b>Juanito pestanas · Bungalow</b>"))
check("message after the stay ended names the guest",
      handle(guest(dates=("2026-01-10", "2026-01-12")), "autopilot")
      .startswith("🔔 <b>Juanito pestanas · Bungalow</b>\nStay: 10–12 Jan\n"
                  "Your guest wrote after the stay ended."))

print(f"\n{len(failures)} failure(s)")
sys.exit(1 if failures else 0)
