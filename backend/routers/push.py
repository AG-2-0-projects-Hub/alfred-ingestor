"""Phone alerts (web push): public key, subscribe, unsubscribe.

Contract: _Context/WEB_PUSH_CONTRACT_2026-12-07.md.
"""
import asyncio
import logging
import re
from urllib.parse import urlsplit

from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel, Field, field_validator

from routers.messages import _host_lang, _require_host
from services import host_texts, push_client, supabase_client

router = APIRouter()
log = logging.getLogger(__name__)

# The backend POSTs to whatever address is saved, so only real push services get
# in: Chrome (exact host), then Firefox, Safari and Edge/Windows (subdomains).
_PUSH_HOST = "fcm.googleapis.com"
_PUSH_SUFFIXES = (".push.services.mozilla.com", ".push.apple.com", ".notify.windows.com")


# Limits mirror the CHECK constraints on public.push_subscriptions.
class _Keys(BaseModel):
    p256dh: str = Field(min_length=1, max_length=200)
    auth: str = Field(min_length=1, max_length=100)


class SubscribeRequest(BaseModel):
    endpoint: str = Field(max_length=1000, pattern="^https://")
    keys: _Keys
    user_agent: str | None = Field(default=None, max_length=300)

    @field_validator("endpoint")
    @classmethod
    def _known_push_service(cls, url: str) -> str:
        parts = urlsplit(url)
        host = parts.hostname or ""
        # Printable ASCII without backslash, and a bare host (no user@, no other
        # port): urllib and requests read `https://evil.com\.push.apple.com`
        # differently — it looks like Apple here and is sent to evil.com.
        if not (re.fullmatch(r"[!-\[\]-~]+", url)
                and re.fullmatch(r"[A-Za-z0-9.-]+(:443)?", parts.netloc)
                and (host == _PUSH_HOST or host.endswith(_PUSH_SUFFIXES))):
            log.warning("push subscribe refused, not a known push service: %r", host[:100])
            raise ValueError("not a known push service")
        return url


class UnsubscribeRequest(BaseModel):
    endpoint: str = Field(min_length=1, max_length=1000)


async def _parse(request: Request, model: type[BaseModel]):
    """Validate by hand: the contract answers 400, FastAPI's own would be 422."""
    try:
        return model.model_validate(await request.json())
    except ValueError:  # bad JSON and pydantic's ValidationError both
        raise HTTPException(status_code=400, detail="Invalid subscription data")


def _require_configured() -> str:
    key = push_client.public_key()
    if not key:
        raise HTTPException(status_code=503, detail="Phone alerts are not configured")
    return key


@router.get("/push/public-key")
async def push_public_key():
    return {"public_key": _require_configured()}


@router.post("/push/subscribe")
async def push_subscribe(request: Request, authorization: str | None = Header(default=None)):
    host_id = await _require_host(authorization)
    _require_configured()
    req = await _parse(request, SubscribeRequest)
    await asyncio.to_thread(
        supabase_client.upsert_push_subscription,
        host_id, req.endpoint, req.keys.p256dh, req.keys.auth, req.user_agent,
    )
    lang = await _host_lang(host_id)
    test_sent = await push_client.send_to_device(
        {"endpoint": req.endpoint, "p256dh": req.keys.p256dh, "auth": req.keys.auth},
        {
            "kind": "test",
            "title": host_texts.t(lang, "push_on_title"),
            "body": host_texts.t(lang, "push_on_body"),
            "url": push_client.frontend_url(),
            "tag": "test",
        },
    )
    return {"status": "subscribed", "test_sent": test_sent}


@router.post("/push/unsubscribe")
async def push_unsubscribe(request: Request, authorization: str | None = Header(default=None)):
    host_id = await _require_host(authorization)
    req = await _parse(request, UnsubscribeRequest)
    await asyncio.to_thread(
        supabase_client.delete_host_push_subscription, host_id, req.endpoint
    )
    return {"status": "unsubscribed"}
