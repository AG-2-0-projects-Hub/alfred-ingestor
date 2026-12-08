#!/usr/bin/env python3
"""Hand-over notices to a messaging-app guest (offline).

The guest is told the host was ALERTED at hand-over, and that they are speaking
with the host only once the host has actually written.

Runs the real backend code; only the database and the senders are faked.

    backend/venv/bin/python _tests/guest_notices.py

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

SENT: list = []
FAIL_ITALIC = False

GUEST = {"property_id": "p1", "telegram_chat_id": "11", "whatsapp_wa_id": "22",
         "preferred_language": None}
PROPERTY = {"name": "Casa", "master_json": {"host_profile": {"name": "Ana"}}}


class FakeDB:
    """Every call returns None unless a result was given; an Exception is raised."""

    def __init__(self, **results):
        self.results = results

    def __getattr__(self, name):
        def call(*a, **k):
            out = self.results.get(name)
            if isinstance(out, Exception):
                raise out
            return out
        return call


async def _italic(_to, text):
    if FAIL_ITALIC:
        raise RuntimeError("send failed")
    SENT.append(("notice", text))


async def _message(_to, text):
    SENT.append(("message", text))


async def _whatsapp_deliver(_conversation_id, _wa_id, text):
    SENT.append(("message", text))


for client in (messages.telegram_client, messages.whatsapp_client):
    client.send_italic = _italic
    client.send_message = _message
messages._deliver_host_whatsapp = _whatsapp_deliver


def row(sender, content="x"):
    return {"sender_type": sender, "content": content}


HANDOVER = row("system", "__SYS_INTERVENE__")
RESUME = row("system", "__SYS_RESUME__")


def host_writes(history, channel="telegram", **db):
    SENT.clear()
    messages.supabase_client = FakeDB(**{
        "get_conversation_messages": history,
        "get_active_channel": channel,
        "get_guest_by_conversation_id": GUEST,
        "get_property_for_chat": PROPERTY,
        **db,
    })
    asyncio.run(messages._host_send_core("c1", "On my way"))
    return list(SENT)


def hand_over(language=None, channel="telegram"):
    SENT.clear()
    asyncio.run(messages._notify_channel_transition(
        {**GUEST, "preferred_language": language}, "Ana", "intervene", channel))
    return list(SENT)


JOINED = ("notice", "You are now speaking with your host Ana.")
REPLY = ("message", "On my way")

failures = 0


def check(label, got, want):
    global failures
    ok = got == want
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {label}")
    if not ok:
        print(f"      got:  {got}\n      want: {want}")


for channel in ("telegram", "whatsapp"):
    check(f"{channel}: hand-over says the host was alerted, not that they are here",
          hand_over(channel=channel),
          [("notice", "Your host Ana has been alerted and will reply here.")])
    check(f"{channel}: first host reply announces the host, then delivers it",
          host_writes([row("guest"), HANDOVER], channel), [JOINED, REPLY])
check("hand-over in Spanish", hand_over("es-MX"),
      [("notice", "Avisamos a tu anfitrión Ana. Te responderá aquí.")])
check("second host reply is not announced again",
      host_writes([HANDOVER, row("host"), row("guest")]), [REPLY])
check("announced again after Alfred was back",
      host_writes([HANDOVER, row("host"), RESUME, row("guest")]), [JOINED, REPLY])
check("host writes first, with no hand-over marker",
      host_writes([row("guest"), row("ai")]), [JOINED, REPLY])
check("web guest gets nothing on a messaging app",
      host_writes([HANDOVER], channel="web"), [])
check("history unreadable: reply still goes, no notice",
      host_writes([], get_conversation_messages=RuntimeError("db")), [REPLY])
check("property unreadable: reply still goes",
      host_writes([HANDOVER], get_property_for_chat=RuntimeError("db")), [REPLY])

FAIL_ITALIC = True
check("notice cannot be sent: reply still goes", host_writes([HANDOVER]), [REPLY])

print(f"\n{'ALL PASS' if not failures else f'{failures} FAILED'}")
sys.exit(1 if failures else 0)
