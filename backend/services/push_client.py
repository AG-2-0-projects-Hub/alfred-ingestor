"""Web push (phone alerts) over pywebpush.

Same promise as email_client / telegram_client: best-effort, never raises, safe
on the guest's reply path. Contract: _Context/WEB_PUSH_CONTRACT_2026-12-07.md.

A device's endpoint is a secret address — only the push service's origin is ever
logged, and never a library error text (those carry the full URL).
"""
import asyncio
import json
import logging
import os

from pywebpush import WebPushException, webpush

from services import supabase_client

log = logging.getLogger(__name__)

_DEVICE_TIMEOUT_S = 5   # webpush() has NO timeout unless given one
_SEND_CAP_S = 8         # all of a host's devices together
_TTL_S = 3600           # phone unreachable longer than this: the news is stale
_warned_off = False


def _env(name: str) -> str:
    # strip(): a key saved from Windows carries an invisible \r
    return (os.environ.get(name) or "").strip()


def frontend_url() -> str:
    # FRONTEND_URL may be a comma-separated CORS list; py_vapid also rejects a
    # trailing slash in the `sub` claim.
    return _env("FRONTEND_URL").split(",")[0].strip().rstrip("/")


def public_key() -> str | None:
    """The VAPID public key, or None unless both keys are set (push is off)."""
    global _warned_off
    if _env("VAPID_PRIVATE_KEY") and _env("VAPID_PUBLIC_KEY"):
        return _env("VAPID_PUBLIC_KEY")
    if not _warned_off:
        log.warning("web push is off: VAPID_PRIVATE_KEY / VAPID_PUBLIC_KEY not set")
        _warned_off = True
    return None


def _bookkeep(write, endpoint: str) -> None:
    try:
        write(endpoint)
    except Exception as exc:
        log.warning("web push bookkeeping failed: %s", type(exc).__name__)


def _send_one(sub: dict, data: str) -> bool:
    """Blocking send to one device. True if the push service accepted it."""
    endpoint = sub["endpoint"]
    try:
        webpush(
            subscription_info={
                "endpoint": endpoint,
                "keys": {"p256dh": sub["p256dh"], "auth": sub["auth"]},
            },
            data=data,
            vapid_private_key=_env("VAPID_PRIVATE_KEY"),
            vapid_claims={"sub": frontend_url()},  # fresh: pywebpush mutates it
            timeout=_DEVICE_TIMEOUT_S,
            ttl=_TTL_S,
            headers={"Urgency": "high"},
        )
    except Exception as exc:
        status = exc.status_code if isinstance(exc, WebPushException) else None
        if status in (404, 410):  # unsubscribed or expired: forget the device
            _bookkeep(supabase_client.delete_push_subscription, endpoint)
        else:
            log.warning("web push failed: %s status=%s service=%s",
                        type(exc).__name__, status, "/".join(endpoint.split("/")[:3]))
        return False
    _bookkeep(supabase_client.mark_push_success, endpoint)
    return True


async def send_to_device(sub: dict, payload: dict) -> bool:
    """One device (the test push after subscribing)."""
    try:
        return await asyncio.wait_for(
            asyncio.to_thread(_send_one, sub, json.dumps(payload)), _SEND_CAP_S
        )
    except asyncio.TimeoutError:
        log.warning("web push: gave up after %ss", _SEND_CAP_S)
        return False


async def send_to_host(host_id: str, payload: dict) -> None:
    """Every device of one host, in parallel. A DB error propagates (the caller's
    try block logs it); a device error never does."""
    if not public_key():
        return

    async def _all() -> None:
        subs = await asyncio.to_thread(supabase_client.list_push_subscriptions, host_id)
        data = json.dumps(payload)
        await asyncio.gather(*(asyncio.to_thread(_send_one, s, data) for s in subs or []))

    try:
        await asyncio.wait_for(_all(), _SEND_CAP_S)
    except asyncio.TimeoutError:
        log.warning("web push: gave up after %ss", _SEND_CAP_S)
