#!/usr/bin/env python3
"""Phone alerts (web push) — offline.

Runs the real backend code. The database and the senders are faked; one section
uses the real pywebpush with throwaway keys and only the network patched.

    backend/venv/bin/python _tests/web_push.py

Exits non-zero on any failure.
"""
import asyncio
import base64
import json
import logging
import os
import sys
import time
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
os.environ["SUPABASE_URL"] = "https://example.supabase.co"
os.environ["SUPABASE_SERVICE_ROLE_KEY"] = "aaa.bbb.ccc"
os.environ["FRONTEND_URL"] = "https://my-app.example.com/,http://localhost:3000"

import http_ece  # noqa: E402
import httpx  # noqa: E402
import requests  # noqa: E402
from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric import ec  # noqa: E402
from fastapi import FastAPI  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from pywebpush import WebPushException  # noqa: E402

from routers import messages, push  # noqa: E402
from services import push_client, supabase_client  # noqa: E402

APP_URL = "https://my-app.example.com"
failures: list[str] = []
total = 0


def check(label, ok):
    global total
    total += 1
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures.append(label)


def configure(on=True):
    for name in ("VAPID_PRIVATE_KEY", "VAPID_PUBLIC_KEY"):
        os.environ.pop(name, None)
    if on:
        os.environ["VAPID_PRIVATE_KEY"] = "test-private"
        os.environ["VAPID_PUBLIC_KEY"] = "test-public"


LOGS: list[str] = []


class _Collect(logging.Handler):
    def emit(self, record):
        LOGS.append(record.getMessage())


for name in ("services.push_client", "routers.messages"):
    logging.getLogger(name).addHandler(_Collect())
    logging.getLogger(name).propagate = False


# ── 1. The DB helpers: real supabase client, the HTTP call captured ──────────
HTTP: list = []
_real_send = httpx.Client.send


def _capture(self, request, **kwargs):
    HTTP.append(request)
    return httpx.Response(200, json=[], request=request)


httpx.Client.send = _capture
EP = "https://fcm.googleapis.com/fcm/send/SECRET-DEVICE-ID"

supabase_client.upsert_push_subscription("h1", EP, "p", "a", "UA")
r = HTTP[-1]
check("upsert is keyed on endpoint (re-subscribe = same row)",
      r.method == "POST" and r.url.path.endswith("/push_subscriptions")
      and r.url.params.get("on_conflict") == "endpoint"
      and "merge-duplicates" in r.headers.get("prefer", "")
      and json.loads(r.content)["host_id"] == "h1")
supabase_client.delete_host_push_subscription("h1", EP)
r = HTTP[-1]
check("host delete is limited to endpoint AND host",
      r.method == "DELETE" and r.url.params.get("endpoint") == f"eq.{EP}"
      and r.url.params.get("host_id") == "eq.h1")
supabase_client.list_push_subscriptions("h1")
r = HTTP[-1]
check("list is by host", r.method == "GET" and r.url.params.get("host_id") == "eq.h1")
supabase_client.delete_push_subscription(EP)
r = HTTP[-1]
check("expired delete is by endpoint",
      r.method == "DELETE" and r.url.params.get("endpoint") == f"eq.{EP}")
supabase_client.mark_push_success(EP)
r = HTTP[-1]
check("success stamps last_success_at on that endpoint",
      r.method == "PATCH" and r.url.params.get("endpoint") == f"eq.{EP}"
      and list(json.loads(r.content)) == ["last_success_at"])
httpx.Client.send = _real_send


# ── Fakes ────────────────────────────────────────────────────────────────────
class FakeDB:
    """Records calls; returns None unless a result was given."""

    def __init__(self, subs=(), **results):
        self.subs, self.calls = list(subs), []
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
        def call(*args, **kwargs):
            self.calls.append((name, args))
            result = self.results.get(name)
            if isinstance(result, Exception):
                raise result
            if name == "list_push_subscriptions":
                return list(self.subs)
            return result
        return call

    def args_of(self, name):
        return [a for n, a in self.calls if n == name]


def device(n):
    return {"endpoint": f"https://push.example.com/send/SECRET-{n}", "p256dh": "p", "auth": "a"}


PUSHES: list[dict] = []
BEHAVIOUR: dict = {}  # endpoint -> int status | Exception | float seconds to hang
ORDER: list[str] = []


def _fake_webpush(**kwargs):
    ORDER.append("push")
    claims = kwargs["vapid_claims"]
    PUSHES.append({**kwargs, "claims_at_call": dict(claims)})
    claims["aud"] = "mutated"  # the real one writes into the dict it is given
    what = BEHAVIOUR.get(kwargs["subscription_info"]["endpoint"])
    if isinstance(what, int):
        raise WebPushException("Push failed", response=SimpleNamespace(
            status_code=what, text="", headers={}))
    if isinstance(what, Exception):
        raise what
    if isinstance(what, float):
        time.sleep(what)


async def _send_alert(chat_id, text, buttons):
    ORDER.append("telegram")
    return 1


async def _send_email(to, subject, html, from_name=None):
    ORDER.append("email")
    return True


_real_webpush = push_client.webpush
push_client.webpush = _fake_webpush
messages.telegram_client.send_alert = _send_alert
messages.email_client.send_email = _send_email

GUEST = {"booking_id": "B1", "property_id": "p1", "name": "Maria",
         "check_in": "2026-12-10T21:00:00+00:00", "check_out": "2026-12-12T17:00:00+00:00",
         "stay_timezone": "America/Mexico_City"}
CHAT_URL = f"{APP_URL}/chat-live?booking=B1&property=p1"


def alert(db, reason="check_in_question", prop="Bungalow", icon="🔔", behaviour=None):
    for log in (PUSHES, ORDER, LOGS):
        log.clear()
    BEHAVIOUR.clear()
    BEHAVIOUR.update(behaviour or {})
    messages.supabase_client = push_client.supabase_client = db
    asyncio.run(messages._notify_host_escalation(
        GUEST, "c1", "h1", prop, "GUESTWORDS door code 4471", "DRAFTWORDS the code is 4471",
        CHAT_URL, reason, icon, []))
    return [json.loads(p["data"]) for p in PUSHES]


# ── 2. Payload ───────────────────────────────────────────────────────────────
configure()
sent = alert(FakeDB([device(1)]))
check("payload is exactly the contract's shape", sent == [{
    "kind": "escalation", "title": "🔔 Maria · Bungalow",
    "body": "Your guest needs your attention.", "url": CHAT_URL, "tag": "c1"}])
raw = PUSHES[0]["data"]
check("no guest message, draft or stay dates in it",
      not any(w in raw for w in ("GUESTWORDS", "DRAFTWORDS", "4471", "Dec", "Stay")))
check("Telegram, then email, then push", ORDER == ["telegram", "email", "push"])
sent = alert(FakeDB([device(1)]), reason="very_long_" * 60, prop="Casa " * 60)[0]
check("long title is trimmed to 120; an unlisted code never reaches the lock screen",
      len(sent["title"]) == 120 and sent["body"] == "Your guest needs your attention.")
sent = alert(FakeDB([device(1)]), reason=None, prop=None, icon="💬")[0]
check("follow-up: no reason -> empty body; no property -> 'Your property'",
      sent["body"] == "" and sent["title"] == "💬 Maria · Your property")

# ── 3. Sending rules ─────────────────────────────────────────────────────────
db = FakeDB([device(1), device(2)])
alert(db)
check("timeout 5, ttl 3600, Urgency high on every device", len(PUSHES) == 2 and all(
    p["timeout"] == 5 and p["ttl"] == 3600 and p["headers"] == {"Urgency": "high"}
    for p in PUSHES))
check("a fresh claims dict per device, sub = first FRONTEND_URL without slash",
      [p["claims_at_call"] for p in PUSHES] == [{"sub": APP_URL}] * 2)
check("success -> last_success_at for each", len(db.args_of("mark_push_success")) == 2)

db = FakeDB([device(n) for n in range(1, 6)])
alert(db, behaviour={
    device(1)["endpoint"]: ConnectionError(f"failed for url {device(1)['endpoint']}"),
    device(2)["endpoint"]: 410,
    device(3)["endpoint"]: 404,
    device(4)["endpoint"]: 500,
})
check("one device failing doesn't stop the others", len(PUSHES) == 5)
check("404 and 410 delete the row; 500 and a network error keep it",
      sorted(a[0] for a in db.args_of("delete_push_subscription"))
      == [device(2)["endpoint"], device(3)["endpoint"]])
check("only the delivered device is stamped",
      db.args_of("mark_push_success") == [(device(5)["endpoint"],)])
check("warnings never contain a device address",
      LOGS and not any("SECRET-" in line for line in LOGS))

db = FakeDB([device(1)], mark_push_success=RuntimeError("db down"),
            delete_push_subscription=RuntimeError("db down"))
alert(db)
check("a failing DB stamp doesn't raise", ORDER[-1] == "push")
alert(db, behaviour={device(1)["endpoint"]: 410})
check("a failing DB delete doesn't raise", any("bookkeeping" in line for line in LOGS))

alert(FakeDB(list_push_subscriptions=RuntimeError("table missing")))
check("push blowing up leaves Telegram and email sent",
      ORDER == ["telegram", "email"] and any("push host alert failed" in line for line in LOGS))

# ── 4. Not configured ────────────────────────────────────────────────────────
configure(False)
push_client._warned_off = False
db = FakeDB([device(1)])
alert(db)
first = list(LOGS)
alert(db)
check("no VAPID keys -> skipped, DB not touched, Telegram and email unaffected",
      ORDER == ["telegram", "email"] and not db.args_of("list_push_subscriptions"))
check("...and logged once, not on every alert",
      sum("web push is off" in line for line in first + LOGS) == 1)

# ── 5. Slow push service ─────────────────────────────────────────────────────
configure()
push_client._SEND_CAP_S = 0.2
push_client.supabase_client = FakeDB([device(1)])
BEHAVIOUR.clear()
BEHAVIOUR[device(1)["endpoint"]] = 1.0


async def _timed():
    start = time.monotonic()
    await push_client.send_to_host("h1", {})
    return time.monotonic() - start


check("the whole send gives up at the cap", asyncio.run(_timed()) < 0.6)
push_client._SEND_CAP_S = 8
BEHAVIOUR.clear()


# ── 6. The real pywebpush with throwaway keys; only the network is patched ───
def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


server_key, device_key = (ec.generate_private_key(ec.SECP256R1()) for _ in range(2))
auth_secret = os.urandom(16)
os.environ["VAPID_PRIVATE_KEY"] = b64(server_key.private_bytes(
    serialization.Encoding.DER, serialization.PrivateFormat.PKCS8,
    serialization.NoEncryption()))
real_device = {
    "endpoint": EP, "auth": b64(auth_secret),
    "p256dh": b64(device_key.public_key().public_bytes(
        serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)),
}
POSTS: list = []
STATUS = [201]


def _post(url, **kwargs):
    POSTS.append((url, kwargs))
    return SimpleNamespace(status_code=STATUS[0], reason="", text="", headers={})


push_client.webpush, _real_post, requests.post = _real_webpush, requests.post, _post
db = push_client.supabase_client = FakeDB()
ok = asyncio.run(push_client.send_to_device(real_device, {"kind": "test", "title": "hi"}))
url, kw = POSTS[-1]
headers = {k.lower(): v for k, v in kw["headers"].items()}
check("real pywebpush: signed, Urgency high, TTL 3600, 5 s timeout",
      ok and url == EP and headers.get("urgency") == "high" and headers.get("ttl") == "3600"
      and headers.get("authorization", "").startswith("vapid ") and kw["timeout"] == 5)
plain = http_ece.decrypt(kw["data"], private_key=device_key, auth_secret=auth_secret,
                         version="aes128gcm")
check("the device can decrypt exactly the JSON we sent",
      json.loads(plain) == {"kind": "test", "title": "hi"})
STATUS[0] = 410
ok = asyncio.run(push_client.send_to_device(real_device, {}))
check("real 410 -> False and the row is deleted",
      not ok and db.args_of("delete_push_subscription") == [(EP,)])
push_client.webpush, requests.post = _fake_webpush, _real_post

# ── 7. Endpoints ─────────────────────────────────────────────────────────────
configure()
app = FastAPI()
app.include_router(push.router, prefix="/api")
api = TestClient(app)
HOST = {"Authorization": "Bearer good"}
BODY = {"endpoint": EP, "keys": {"p256dh": "p", "auth": "a"}, "user_agent": "UA"}


def fresh_db(user="h1"):
    db = FakeDB(get_user_id_from_token=user)
    messages.supabase_client = push.supabase_client = push_client.supabase_client = db
    PUSHES.clear()
    BEHAVIOUR.clear()
    return db


r = api.get("/api/push/public-key")
check("public key", r.status_code == 200 and r.json() == {"public_key": "test-public"})

db = fresh_db()
r = api.post("/api/push/subscribe", json=BODY, headers=HOST)
check("subscribe stores the device and sends the test push",
      r.status_code == 200 and r.json() == {"status": "subscribed", "test_sent": True}
      and db.args_of("upsert_push_subscription") == [("h1", EP, "p", "a", "UA")]
      and [json.loads(p["data"]) for p in PUSHES] == [{
          "kind": "test", "title": "Alerts are on for this device",
          "body": "You'll get guest alerts here.", "url": APP_URL, "tag": "test"}])
BEHAVIOUR[EP] = 500
r = api.post("/api/push/subscribe", json=BODY, headers=HOST)
check("test push refused -> still subscribed, test_sent false",
      r.status_code == 200 and r.json()["test_sent"] is False)
db = fresh_db()
r = api.post("/api/push/subscribe", json={k: BODY[k] for k in ("endpoint", "keys")}, headers=HOST)
check("user_agent is optional", r.status_code == 200
      and db.args_of("upsert_push_subscription")[0][-1] is None)

bad = {
    "not JSON": b"{nope",
    "a list": [BODY],
    "no endpoint": {"keys": BODY["keys"]},
    "http endpoint": {**BODY, "endpoint": "http://fcm.googleapis.com/x"},
    "endpoint too long": {**BODY, "endpoint": "https://fcm.googleapis.com/" + "x" * 1000},
    "endpoint not text": {**BODY, "endpoint": 5},
    "no keys": {"endpoint": EP},
    "empty p256dh": {**BODY, "keys": {"p256dh": "", "auth": "a"}},
    "p256dh too long": {**BODY, "keys": {"p256dh": "x" * 201, "auth": "a"}},
    "auth too long": {**BODY, "keys": {"p256dh": "p", "auth": "x" * 101}},
    "user_agent too long": {**BODY, "user_agent": "x" * 301},
}
for label, body in bad.items():
    db = fresh_db()
    kwargs = {"content": body} if isinstance(body, bytes) else {"json": body}
    r = api.post("/api/push/subscribe", headers=HOST, **kwargs)
    check(f"400, nothing stored: {label}",
          r.status_code == 400 and not db.args_of("upsert_push_subscription") and not PUSHES)

for url in (
    "https://fcm.googleapis.com/fcm/send/abc",
    "https://fcm.googleapis.com:443/wp/abc",
    "https://updates.push.services.mozilla.com/wpush/v2/abc",
    "https://web.push.apple.com/abc",
    "https://wns2-bl2p.notify.windows.com/w/?token=BQY%2bAA%3d",
):
    db = fresh_db()
    r = api.post("/api/push/subscribe", json={**BODY, "endpoint": url}, headers=HOST)
    check(f"allowed push service: {url}",
          r.status_code == 200 and db.args_of("upsert_push_subscription")[0][1] == url)

for url in (
    "https://fcm.googleapis.com.evil.com/x",
    "https://evil.com/fcm.googleapis.com",
    "https://user@fcm.googleapis.com/x",
    "https://fcm.googleapis.com:8443/x",
    "https://evil.com\\.push.apple.com/x",
    "https://evil.com\t.push.apple.com/x",
    "https://evil.com#.push.apple.com",
    "https://evilpush.apple.com/x",
    "https://push.apple.com/x",
    "https://metadata.google.internal/x",
    "HTTPS://fcm.googleapis.com/x",
):
    db = fresh_db()
    r = api.post("/api/push/subscribe", json={**BODY, "endpoint": url}, headers=HOST)
    check(f"400, not a push service: {url!r}",
          r.status_code == 400 and r.json() == {"detail": "Invalid subscription data"}
          and not db.args_of("upsert_push_subscription") and not PUSHES)

db = fresh_db()
check("401 without a token",api.post("/api/push/subscribe", json=BODY).status_code == 401
      and api.post("/api/push/unsubscribe", json={"endpoint": EP}).status_code == 401)
db = fresh_db(user=None)
check("401 with a bad token",
      api.post("/api/push/subscribe", json=BODY, headers=HOST).status_code == 401
      and not db.args_of("upsert_push_subscription"))

db = fresh_db()
answers = [api.post("/api/push/unsubscribe", json={"endpoint": EP}, headers=HOST)
           for _ in range(2)]
check("unsubscribe: this host's row only, safe to repeat",
      all(a.status_code == 200 and a.json() == {"status": "unsubscribed"} for a in answers)
      and db.args_of("delete_host_push_subscription") == [("h1", EP)] * 2)
check("unsubscribe 400 on a bad body",
      api.post("/api/push/unsubscribe", json={}, headers=HOST).status_code == 400)

configure(False)
db = fresh_db()
check("503 when not configured (key and subscribe), nothing stored",
      api.get("/api/push/public-key").status_code == 503
      and api.post("/api/push/subscribe", json=BODY, headers=HOST).status_code == 503
      and not db.args_of("upsert_push_subscription"))
check("a device can still be switched off without keys",
      api.post("/api/push/unsubscribe", json={"endpoint": EP}, headers=HOST).status_code == 200)

print(f"\n{total - len(failures)}/{total} passed, {len(failures)} failure(s)")
sys.exit(1 if failures else 0)
