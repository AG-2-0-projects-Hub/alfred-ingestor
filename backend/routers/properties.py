import asyncio
import logging
import os

from fastapi import APIRouter, File, Header, HTTPException, UploadFile
from pydantic import BaseModel
from services import supabase_client

log = logging.getLogger(__name__)

router = APIRouter()

_AVATAR_EXT_MIME = {
    "png": "image/png",
    "jpg": "image/jpeg",
    "jpeg": "image/jpeg",
    "webp": "image/webp",
}


async def _require_host_id(authorization: str | None) -> str:
    """Validate the host bearer token and return the host uid (401 otherwise).
    Mirrors the soft-delete auth so host-only endpoints share one pattern."""
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="Missing bearer token")
    token = authorization.split(" ", 1)[1].strip()
    owner_id = await asyncio.to_thread(supabase_client.get_user_id_from_token, token)
    if not owner_id:
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    return owner_id


@router.post("/host/avatar")
async def upload_host_avatar(
    file: UploadFile = File(...),
    authorization: str | None = Header(default=None),
):
    """Upload the authenticated host's profile photo. The Flutter web client
    couldn't write to the host_avatars bucket directly (storage RLS rejected it),
    so the upload is brokered here: validate the host token, then write under the
    host's own uid folder with the service role. Returns the public URL."""
    uid = await _require_host_id(authorization)
    fname = (file.filename or "avatar.jpg").lower()
    ext = fname.rsplit(".", 1)[-1] if "." in fname else "jpg"
    content_type = _AVATAR_EXT_MIME.get(ext)
    if content_type is None:
        raise HTTPException(status_code=400, detail="Unsupported image type")
    if ext == "jpeg":
        ext = "jpg"
    data = await file.read()
    if not data:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(data) > 5 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Image too large (max 5 MB)")
    url = await asyncio.to_thread(
        supabase_client.upload_host_avatar, uid, data, content_type, ext
    )
    return {"url": url}


@router.post("/host/telegram/link-code")
async def create_host_telegram_link(authorization: str | None = Header(default=None)):
    """Mint a one-time Telegram-connect deep link for the authenticated host.

    Same deep-link shape as create_guest's (backend-only, since the bot
    username/domain env vars aren't exposed to the frontend), namespaced with
    an 'H-' prefix so routers/telegram.py's /start handler can tell a host code
    from a guest booking_id (booking_ids are always fully lowercase-slug, never
    'H-' prefixed).
    """
    uid = await _require_host_id(authorization)
    bot_username = os.environ.get("TELEGRAM_BOT_USERNAME", "").lstrip("@").strip()
    tg_domain = os.environ.get("TELEGRAM_LINK_DOMAIN", "t.me").strip().strip("/")
    if not bot_username:
        raise HTTPException(status_code=500, detail="Telegram is not configured")
    code = await asyncio.to_thread(
        supabase_client.create_host_telegram_link_code, uid
    )
    return {"telegram_link": f"https://{tg_domain}/{bot_username}?start=H-{code}"}


@router.post("/property/{property_id}/soft-delete")
async def soft_delete_property(
    property_id: str, authorization: str | None = Header(default=None)
):
    """Soft-delete a property the caller owns: blank its data, drop its storage,
    anonymize its guests, and keep its conversations/messages for training.

    Ownership is enforced from the host's access token, which is validated via
    Supabase Auth (GoTrue) — algorithm-agnostic, so it works regardless of
    whether the project signs sessions with the legacy HS256 secret or the new
    asymmetric JWT signing keys. The work itself runs under the service role.
    """
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="Missing bearer token")
    token = authorization.split(" ", 1)[1].strip()

    owner_id = await asyncio.to_thread(supabase_client.get_user_id_from_token, token)
    if not owner_id:
        raise HTTPException(status_code=401, detail="Invalid or expired token")

    result = await asyncio.to_thread(
        supabase_client.soft_delete_property, property_id, owner_id
    )
    if result == "not_found":
        raise HTTPException(status_code=404, detail="Property not found")
    if result == "forbidden":
        raise HTTPException(status_code=403, detail="Not your property")
    return {"status": "deleted"}


class MainPhotoRequest(BaseModel):
    url: str


@router.post("/property/{property_id}/main-photo")
async def set_main_photo(
    property_id: str,
    body: MainPhotoRequest,
    authorization: str | None = Header(default=None),
):
    """The host picks one of the home's own scraped photos as its cover. Same
    ownership check as soft-delete; a soft-deleted home is refused; only a URL
    already in this home's curated photos is accepted (422 otherwise)."""
    owner_id = await _require_host_id(authorization)
    result = await asyncio.to_thread(
        supabase_client.set_main_photo, property_id, owner_id, body.url
    )
    if result in ("not_found", "gone"):
        raise HTTPException(status_code=404, detail="Property not found")
    if result == "forbidden":
        raise HTTPException(status_code=403, detail="Not your property")
    if result == "not_curated":
        raise HTTPException(status_code=422, detail="That photo is not one of this property's photos")
    if result == "download_failed":
        raise HTTPException(status_code=502, detail="Could not fetch that photo")
    return {"status": "ok", "main_photo_url": body.url}


@router.post("/property/{property_id}/cancel-initial-train")
async def cancel_initial_train(
    property_id: str, authorization: str | None = Header(default=None)
):
    """Host clicked Stop on the Add Property screen during the property's
    FIRST training run. Fences out the in-flight background task and clears
    the run/status columns, but keeps name/airbnb_url/uploaded files intact —
    the host stays on the same form, ready to hit Train Now again. Refused
    (already_trained) once the property has real content; that path is
    soft-delete or the drawer's own controls instead."""
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="Missing bearer token")
    token = authorization.split(" ", 1)[1].strip()

    owner_id = await asyncio.to_thread(supabase_client.get_user_id_from_token, token)
    if not owner_id:
        raise HTTPException(status_code=401, detail="Invalid or expired token")

    result = await asyncio.to_thread(
        supabase_client.cancel_initial_ingest_run, property_id, owner_id
    )
    if result == "not_found":
        raise HTTPException(status_code=404, detail="Property not found")
    if result == "forbidden":
        raise HTTPException(status_code=403, detail="Not your property")
    if result == "already_trained":
        raise HTTPException(
            status_code=409,
            detail="This property already has content — Stop only applies to the first training run.",
        )
    return {"status": "cancelled"}


@router.post("/host/delete-account")
async def delete_account(authorization: str | None = Header(default=None)):
    """Delete the caller's account and all their property data.

    The conversations are KEPT — archived, with their guests already
    pseudonymized to "Guest xxxxx" by the per-property soft-delete. They are
    retained for internal AI training and cannot be dropped anyway: guests and
    conversations hold FKs to properties with no ON DELETE.

    No property id and no ownership check: the host being deleted IS the subject
    of the token, so there is nothing to authorize beyond proving they hold it.
    Irreversible — the confirmation lives in the UI.
    """
    host_id = await _require_host_id(authorization)

    try:
        summary = await asyncio.to_thread(
            supabase_client.delete_host_account, host_id
        )
    except Exception as exc:
        # The host is mid-deletion and cannot be left guessing. Surface a real
        # failure instead of a 200 that silently kept their data.
        log.exception("delete_host_account failed for host=%s", host_id)
        raise HTTPException(
            status_code=500, detail="Could not delete the account. Nothing was lost — please try again."
        ) from exc

    log.info("account deleted host=%s summary=%s", host_id, summary)
    return {"status": "deleted", **summary}
