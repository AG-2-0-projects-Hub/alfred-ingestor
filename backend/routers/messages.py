import asyncio
import functools
import hashlib
import logging
import os
import random
import re
import secrets
import string
import time
import unicodedata
from datetime import datetime, timedelta, timezone
from urllib.parse import quote

import sentry_sdk
from fastapi import APIRouter, BackgroundTasks, Header, HTTPException, Request
from fastapi.responses import HTMLResponse
from pydantic import BaseModel
from services import (
    burst_buffer, email_client, emergency, guardrails, host_texts, learning_triage,
    push_client, stay, supabase_client, gemini_messenger, task_queue,
    telegram_client, welcome, whatsapp_client,
)
from routers.guest_auth import _resolve_identity  # host/property name from master_json

router = APIRouter()
log = logging.getLogger(__name__)

GEMINI_TIMEOUT_S = 45
DANGER_TIMEOUT_S = 20  # a guest in danger gets the fixed safety line sooner


async def _require_host(authorization: str | None) -> str:
    """Validate the host's Supabase access token (Authorization: Bearer <token>)
    and return the host user id. These endpoints run as service-role (bypassing
    RLS), so the caller must be authenticated here; per-object ownership is then
    checked by the caller via supabase_client.host_owns_*."""
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="Missing bearer token")
    token = authorization.split(" ", 1)[1].strip()
    host_id = await asyncio.to_thread(supabase_client.get_user_id_from_token, token)
    if not host_id:
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    return host_id


async def _require_property_owner(authorization: str | None, property_id: str) -> str:
    """_require_host plus 'this property is yours' (403 otherwise — also for an
    id that doesn't exist). For the property-scoped routes in ingest.py and
    merge_resolve.py, which run as service-role and so must police themselves."""
    host_id = await _require_host(authorization)
    if not await asyncio.to_thread(supabase_client.host_owns_property, host_id, property_id):
        raise HTTPException(status_code=403, detail="Not your property")
    return host_id


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


async def _notify_channel_transition(
    guest: dict | None, host_name: str | None, kind: str,
    active_channel: str = "telegram",
) -> None:
    """Push the same transition notice the web shows to a messaging-app guest.

    kind: 'intervene' (the host is alerted), 'joined' (the host has written) or
    'resume' (Alfred is back). Copy mirrors
    ChatSystemMessages.formatForGuest. Routes ONLY to the guest's ACTIVE
    channel — a web guest sees the marker via realtime, so pinging their Telegram
    or WhatsApp as well would be a duplicate notice on a channel they've left.
    No-op for 'web' and for a guest with no id on the active channel.
    Best-effort: a notice that fails to send must never break the caller.
    """
    if not guest:
        return

    # (identifier field, sender) per channel. Adding a channel means adding a row.
    senders = {
        "telegram": ("telegram_chat_id", telegram_client.send_italic),
        "whatsapp": ("whatsapp_wa_id", whatsapp_client.send_italic),
    }
    entry = senders.get(active_channel)
    if not entry:
        return
    field, send = entry

    recipient = guest.get(field)
    if not recipient:
        return

    text = guardrails.transition_notice(
        kind, host_name, guest.get("preferred_language"),
    )
    try:
        await send(recipient, text)
    except Exception as exc:
        log.warning(
            "%s transition notice (%s) failed: %s", active_channel, kind, exc
        )


def _escape_html(text: str) -> str:
    return (text or "").replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


_PROFILE_READ_CAP_S = 5


async def _host_profile(host_id: str | None) -> dict:
    """The host's notification settings and ui_locale; {} if unknown or
    unreadable. Never raises: a language lookup must not cost an alert or a
    reply."""
    if not host_id:
        return {}
    try:
        return await asyncio.wait_for(asyncio.to_thread(
            supabase_client.get_host_notification_settings, host_id,
        ), _PROFILE_READ_CAP_S) or {}
    except Exception as exc:
        log.warning("host profile unreadable for host=%s: %s",
                    host_id, type(exc).__name__)
        return {}


async def _host_lang(host_id: str | None) -> str:
    return host_texts.lang_of((await _host_profile(host_id)).get("ui_locale"))


def _alert_guest(guest: dict | None, lang: str | None = None) -> tuple[str, str]:
    """(name, stay dates) so a host can tell one guest's alert from another's.
    Never raises: it runs on the guest's reply path."""
    guest = guest or {}
    name = (" ".join((guest.get("name") or "").split())[:60]
            or host_texts.t(lang, "guest"))
    try:
        dates = stay.short_range(stay.describe(
            guest.get("check_in"), guest.get("check_out"), guest.get("stay_timezone"),
        ), host_texts.months(lang))
    except Exception as exc:
        log.warning("host alert: unreadable stay for booking=%s: %s",
                    guest.get("booking_id"), exc)
        dates = ""
    return name, dates


def _build_host_alert_text(
    guest_name: str, stay_dates: str,
    property_name: str | None, escalation_reason: str | None,
    guest_message: str, draft_reply: str, host_chat_url: str,
    icon: str = "🔔", lang: str | None = None,
) -> str:
    """Compose the HTML text of a Telegram escalation alert. Guest/AI content is
    freeform and untrusted by Telegram's HTML parser (an unescaped `<`/`>`/`&`
    would 400 the send) — everything interpolated here is escaped.
    The guest's name leads so it shows in a lock-screen preview."""
    title = property_name or host_texts.t(lang, "property_title")
    lines = [f"{icon} <b>{_escape_html(guest_name)} · {_escape_html(title)}</b>"]
    if stay_dates:
        lines.append(host_texts.t(lang, "stay", dates=stay_dates))
    if escalation_reason:
        lines.append(_escape_html(host_texts.reason_sentence(lang, escalation_reason)))
    lines.append("")
    lines.append(f"“{_escape_html(guest_message)}”")
    if draft_reply:
        lines.append("")
        lines.append(host_texts.t(lang, "draft", draft=_escape_html(draft_reply)))
    lines.append("")
    lines.append(host_texts.t(lang, "full_conversation", url=host_chat_url))
    return "\n".join(lines)


def _build_host_alert_email_html(
    guest_name: str, stay_dates: str,
    property_name: str | None, escalation_reason: str | None,
    guest_message: str, draft_reply: str, host_chat_url: str, unsub_url: str,
    lang: str | None = None,
) -> str:
    """Compose the HTML body of a host escalation email. Guest/AI content is
    freeform and untrusted — everything interpolated here is escaped."""
    title = property_name or host_texts.t(lang, "property_title")
    parts = [f"<p><b>{_escape_html(guest_name)} · {_escape_html(title)}</b></p>"]
    if stay_dates:
        parts.append(f"<p>{host_texts.t(lang, 'stay', dates=stay_dates)}</p>")
    if escalation_reason:
        parts.append(f"<p>{_escape_html(host_texts.reason_sentence(lang, escalation_reason))}</p>")
    parts.append(f"<p>“{_escape_html(guest_message)}”</p>")
    if draft_reply:
        parts.append(f"<p>{host_texts.t(lang, 'draft', draft=_escape_html(draft_reply))}</p>")
    parts.append(f'<p><a href="{host_chat_url}">'
                 f'{host_texts.t(lang, "open_conversation")}</a></p>')
    parts.append(
        '<p style="color:#888;font-size:12px;margin-top:24px">'
        f'<a href="{unsub_url}" style="color:#888">{host_texts.t(lang, "stop_emails")}</a>'
        "</p>"
    )
    return "\n".join(parts)


def _build_host_push_payload(
    guest_name: str, property_name: str | None, escalation_reason: str | None,
    host_chat_url: str, conversation_id: str, icon: str = "🔔",
    lang: str | None = None,
) -> dict:
    """The phone alert. It shows on a lock screen, so it says who and why only —
    never the guest's message or Alfred's draft (they are not even passed in)."""
    title = property_name or host_texts.t(lang, "property_title")
    reason = (host_texts.reason_sentence(lang, escalation_reason)
              if escalation_reason else "")
    return {
        "kind": "escalation",
        "title": f"{icon} {guest_name} · {title}"[:120],
        "body": reason[:120],
        "url": host_chat_url,
        "tag": conversation_id,  # the same guest again replaces, never stacks
    }


def _attachment_label(lang: str, media_kind: str | None, image_count: int) -> str:
    if media_kind == "image":
        return (host_texts.t(lang, "images", count=image_count)
                if image_count > 1 else host_texts.t(lang, "image"))
    return host_texts.t(lang, "voice_message") if media_kind == "audio" else ""


async def _notify_host_escalation(
    guest: dict | None,
    conversation_id: str, owner_id: str | None, property_name: str | None,
    guest_message: str | tuple[str | None, int], draft_reply: str, host_chat_url: str,
    escalation_reason: str | None, icon: str, buttons: list[tuple[str, str]],
) -> None:
    """Best-effort host alert across every channel the host has configured.
    Telegram, email and phone push are independent — each fires if set up, and
    one channel's failure never suppresses another or breaks the guest reply
    (see FIX_VERIFY_PROTOCOL FMEA, host-escalation-email plan).

    Written in the host's language: `buttons` are (host_texts key, callback
    data), and for an attachment sent without text `guest_message` is
    (media_kind, image_count), named here once the language is known."""
    if not owner_id:
        return
    settings = await _host_profile(owner_id)
    lang = host_texts.lang_of(settings.get("ui_locale"))
    guest_name, stay_dates = _alert_guest(guest, lang)
    if isinstance(guest_message, tuple):
        guest_message = _attachment_label(lang, *guest_message)

    try:
        host_chat_id = await asyncio.to_thread(
            supabase_client.get_host_telegram_chat_id, owner_id
        )
        if host_chat_id:
            alert_text = _build_host_alert_text(
                guest_name, stay_dates, property_name, escalation_reason,
                guest_message, draft_reply, host_chat_url, icon=icon, lang=lang,
            )
            sent_message_id = await telegram_client.send_alert(
                host_chat_id, alert_text,
                [(host_texts.t(lang, key), data) for key, data in buttons],
            )
            if sent_message_id:
                await asyncio.to_thread(
                    supabase_client.update_conversation,
                    conversation_id, host_alert_message_id=sent_message_id,
                )
    except Exception as exc:
        log.warning("telegram host alert failed for conversation=%s: %s",
                    conversation_id, exc)

    try:
        email = settings.get("notification_email")
        token = settings.get("escalation_email_unsub_token")
        if email and settings.get("escalation_email_enabled") and token:
            backend_url = os.environ.get("BACKEND_URL", "").strip().rstrip("/")
            unsub_url = f"{backend_url}/api/host/escalation-email/unsubscribe?token={token}"
            html = _build_host_alert_email_html(
                guest_name, stay_dates, property_name, escalation_reason,
                guest_message, draft_reply, host_chat_url, unsub_url, lang=lang,
            )
            await email_client.send_email(
                email,
                host_texts.t(lang, "subject", icon=icon, guest=guest_name,
                             property=property_name or host_texts.t(lang, "property_inline")),
                html,
            )
    except Exception as exc:
        log.warning("email host alert failed for conversation=%s: %s",
                    conversation_id, exc)

    try:
        await push_client.send_to_host(owner_id, _build_host_push_payload(
            guest_name, property_name, escalation_reason, host_chat_url,
            conversation_id, icon=icon, lang=lang,
        ))
    except Exception as exc:
        log.warning("push host alert failed for conversation=%s: %s",
                    conversation_id, type(exc).__name__)


class WebMediaItem(BaseModel):
    url: str
    kind: str  # 'image' | 'audio'
    mime: str | None = None


class WebIncomingRequest(BaseModel):
    booking_id: str
    message: str = ""
    # Optional media the web client already uploaded to chat_media. When set, the
    # Brain fetches the bytes and analyzes them (image or voice note).
    media_url: str | None = None
    media_kind: str | None = None  # 'image' | 'audio'
    media_mime: str | None = None
    # Several images sent together are ONE turn (the web equivalent of a Telegram
    # album), so Alfred addresses them in a single reply rather than one each.
    # The singular fields above remain for older clients.
    media_items: list[WebMediaItem] | None = None


class HostSendRequest(BaseModel):
    conversation_id: str
    message: str


async def _push_to_other_channels(
    guest: dict, conversation_id: str, text: str, arrived_on: str,
) -> None:
    """Send `text` to every messaging app the guest has linked EXCEPT the one
    they just wrote on (that handler sends result["reply"] itself); a web guest
    reads it live. Best-effort: a refused send (e.g. WhatsApp's 24 h window) is
    logged and never fails the caller — the text is already saved in the chat."""
    if arrived_on != "telegram" and guest.get("telegram_chat_id"):
        try:
            await telegram_client.send_message(guest["telegram_chat_id"], text)
        except Exception as exc:
            log.warning("telegram push failed for conv=%s: %s", conversation_id, exc)
    if arrived_on != "whatsapp" and guest.get("whatsapp_wa_id"):
        try:
            why = await _deliver_host_whatsapp(
                conversation_id, guest["whatsapp_wa_id"], text
            )
            if why:
                log.info("whatsapp push not delivered for conv=%s: %s",
                         conversation_id, why)
        except Exception as exc:
            log.warning("whatsapp push failed for conv=%s: %s", conversation_id, exc)


def _host_chat_url(booking_id: str, property_id: str) -> str:
    frontend_url = os.environ.get("FRONTEND_URL", "").split(",")[0] \
        .strip().rstrip("/")
    return f"{frontend_url}/chat-live?booking={booking_id}&property={property_id}"


# Several frightened messages in a row get the line once; a later danger gets it again.
_SAFETY_REPEAT_AFTER = timedelta(minutes=10)


def _just_said(history: list[dict], line: str) -> bool:
    for m in reversed(history):
        if m.get("sender_type") == "ai" and m.get("content") == line:
            try:
                said = datetime.fromisoformat(
                    str(m.get("created_at")).replace("Z", "+00:00"))
                return datetime.now(timezone.utc) - said < _SAFETY_REPEAT_AFTER
            except (ValueError, TypeError):
                return False  # unreadable time: better said twice than not at all
    return False


def _fixed_line(
    property_data: dict | None, language: str, gas: bool, conversation_id: str,
) -> str:
    try:
        return emergency.safety_line(
            language,
            emergency.local_numbers((property_data or {}).get("master_json")),
            gas,
        )
    except Exception as exc:  # odd property data must not cost the guest the line
        log.warning("safety line: local numbers unreadable for conv=%s: %s",
                    conversation_id, exc)
        return emergency.safety_line(language, [], gas)


async def _send_safety_line(
    guest: dict, conversation_id: str, property_data: dict | None,
    history: list[dict], language: str, gas: bool, channel: str,
) -> None:
    """The guest reports a danger and Alfred is not going to answer (chat with
    the host, rate limit, stay over, untrained home, or a failure): the fixed
    safety line goes out instead. Not repeated within ten minutes. Best-effort:
    never stops the turn."""
    line = _fixed_line(property_data, language, gas, conversation_id)
    if _just_said(history, line):
        return
    try:
        if channel == "telegram" and guest.get("telegram_chat_id"):
            await telegram_client.send_message(guest["telegram_chat_id"], line)
        elif channel == "whatsapp" and guest.get("whatsapp_wa_id"):
            await whatsapp_client.send_message(guest["whatsapp_wa_id"], line)
    except Exception as exc:
        log.warning("safety line: %s send failed for conv=%s: %s",
                    channel, conversation_id, exc)
    try:
        await asyncio.to_thread(
            supabase_client.insert_message, conversation_id, "ai", line,
            is_escalated_interaction=True,
        )
    except Exception as exc:
        log.warning("safety line: not saved for conv=%s: %s", conversation_id, exc)


async def _escalate_emergency(
    guest: dict, conversation: dict, property_data: dict | None, message: str,
) -> str | None:
    """Hand a danger message to the host when Alfred will not (or cannot) answer
    it: rate-limited, property not trained, or the model failed. Returns the host
    name for the messaging-app notice. Best-effort."""
    property_name, host_name = _resolve_identity(property_data)
    try:
        await asyncio.to_thread(
            supabase_client.update_conversation, conversation["id"],
            requires_attention=True, mode="intervene",
            escalation_reason="emergency_reported",
        )
        await asyncio.to_thread(
            supabase_client.insert_message, conversation["id"], "system",
            "__SYS_INTERVENE__",
        )
        await _notify_host_escalation(
            guest, conversation["id"], (property_data or {}).get("owner_id"),
            property_name or (property_data or {}).get("name"), message, "",
            _host_chat_url(guest["booking_id"], guest["property_id"]),
            "emergency_reported", "🚨",
            [("mark_resolved", f"resolved_{guest['booking_id']}")],
        )
    except Exception as exc:
        log.warning("emergency hand-over failed for conv=%s: %s",
                    conversation["id"], exc)
    return host_name


async def _reply_stay_ended(
    guest: dict, conversation: dict, property_data: dict | None, message: str,
    channel: str, media_kind: str | None, image_count: int,
    reason: str = "stay_ended",
) -> dict:
    """A guest wrote after check_out + 24 h. Alfred does not answer the question;
    this follows the normal ESCALATION route (same steps as an auto-escalation in
    process_guest_message): a notice in the guest's language, the conversation
    flagged needs-attention in intervene mode, the "your host has been alerted"
    marker, and the host's escalation alert with Mark Resolved (Telegram / e-mail,
    per their own settings). The notice is also pushed to the guest's other linked
    apps."""
    booking_id = guest["booking_id"]
    # The guest's recorded language (en/es) wins; a guest Alfred never answered
    # ('not_set') gets the property's default — the same language as its welcome.
    lang = guest.get("preferred_language")
    if not guardrails.has_static_notice(lang):
        lang = welcome.language_for_property((property_data or {}).get("master_json"))
    notice = guardrails.stay_ended_reply(lang)
    await asyncio.to_thread(
        supabase_client.insert_message, conversation["id"], "ai", notice,
        is_escalated_interaction=True,
    )
    await asyncio.to_thread(
        supabase_client.update_conversation, conversation["id"],
        ai_status="active", requires_attention=True, mode="intervene",
        escalation_reason=reason,
    )
    await asyncio.to_thread(
        supabase_client.insert_message, conversation["id"], "system", "__SYS_INTERVENE__"
    )
    await _push_to_other_channels(guest, conversation["id"], notice, channel)

    property_name, host_name = _resolve_identity(property_data)
    await _notify_host_escalation(
        guest, conversation["id"], (property_data or {}).get("owner_id"),
        property_name or (property_data or {}).get("name"),
        message or (media_kind, image_count), "",
        _host_chat_url(booking_id, guest["property_id"]),
        reason, "🚨" if reason.startswith("emergency") else "🔔",
        [("mark_resolved", f"resolved_{booking_id}")],
    )
    return {
        "reply": notice,
        "requires_escalation": True,
        "conversation_id": conversation["id"],
        "mode": conversation.get("mode") or "autopilot",
        "host_name": host_name,
    }


async def _say_owed(owed: list) -> None:
    """Send the safety line a danger turn still owes the guest, once."""
    if owed:
        send_line, _hand_over = owed.pop()
        await send_line()


async def process_guest_message(
    booking_id: str, message: str, channel: str = "web",
    media: dict | list[dict] | None = None,
    already_stored: bool = False,
) -> dict:
    """_guest_turn, plus the last safety net: if the turn crashes on a danger
    message before any branch has taken care of it, the guest still gets the
    safety line and the host is still told."""
    owed: list = []
    try:
        return await _guest_turn(
            booking_id, message, channel, media, already_stored, owed)
    except Exception:
        if owed:
            send_line, hand_over = owed.pop()
            await send_line()
            await hand_over()
        raise


async def _guest_turn(
    booking_id: str, message: str, channel: str,
    media: dict | list[dict] | None, already_stored: bool, owed: list,
) -> dict:
    """Channel-agnostic guest pipeline shared by the web chat and the Telegram
    bot. `channel` ('web' | 'telegram') is the channel this message arrived on;
    it becomes the conversation's active_channel so guest-facing pushes follow
    the guest. Runs the Brain (Gemini first pass → optional web-search second
    pass → escalation) and persists everything.

    Returns {reply, requires_escalation, conversation_id, mode}. In intervene
    mode `reply` is None (the host answers). Raises HTTPException(404) if the
    guest/property is missing and HTTPException(504) on Gemini timeout — the web
    caller surfaces these as HTTP errors; the Telegram caller catches them and
    sends a friendly message.
    """
    # Guardrail: cap input length before it hits storage or the prompt.
    message = guardrails.truncate_message(message)

    guest = await asyncio.to_thread(supabase_client.get_guest_by_booking_id, booking_id)
    if not guest:
        raise HTTPException(status_code=404, detail="Guest not found")

    # The listing may be gone — soft-deleted, or its host deleted their account.
    # A web guest is already stopped at /api/guest-token (410), but a Telegram
    # guest holds no token and would otherwise keep chatting onto a tombstone.
    # This must run BEFORE the guest message is stored: insert_message clears
    # archived_at, which would resurrect the conversation into a dashboard nobody
    # owns. (Until now the only thing stopping Telegram was the master_json check
    # further down — incidental, since soft-delete happens to blank it, and it
    # fired only after the message had already been written.)
    property_data = await asyncio.to_thread(
        supabase_client.get_property_for_chat,
        guest["property_id"],
    )
    if property_data and property_data.get("deleted_at"):
        raise HTTPException(
            status_code=410,
            detail={
                "code": "conversation_closed",
                "message": guardrails.closed_conversation_notice(
                    guest.get("preferred_language")
                ),
            },
        )

    conversation = await asyncio.to_thread(
        supabase_client.find_or_create_conversation,
        booking_id,
        guest["property_id"],
    )

    # History as it stood BEFORE this message — Gemini sees it separately from
    # the "Current Guest Message" field (matching the blueprint template).
    history = await asyncio.to_thread(
        supabase_client.get_conversation_messages,
        conversation["id"],
    )

    # A coalesced burst was already written to the DB message-by-message (so the
    # guest and the host each see the bubbles they actually sent). Those trailing
    # guest rows ARE this turn, and `message` is their combined text — peel them
    # off the history so the model isn't handed the same words twice.
    if already_stored:
        while history and history[-1].get("sender_type") == "guest":
            history.pop()

    # Danger (gas, fire, medical, intruder). When Alfred answers, its own reply
    # carries the safety advice. Every path where it will not answer sends the
    # fixed line instead (_say_owed). services/emergency
    danger = emergency.detect(message)
    gas = emergency.gas_only(message)
    if danger:
        owed.append((
            functools.partial(
                _send_safety_line, guest, conversation["id"], property_data,
                history, danger, gas, channel),
            functools.partial(
                _escalate_emergency, guest, conversation, property_data, message),
        ))

    # Dedupe guard: a client retry (web) or a Telegram webhook re-delivery can
    # replay the same message. Skip the insert if it's identical to the most
    # recent guest message — avoids piling up duplicate guest rows on retry.
    last_guest = next(
        (m for m in reversed(history) if m.get("sender_type") == "guest"), None
    )
    is_duplicate = last_guest is not None and last_guest.get("content") == message

    # Media (image / voice) vs plain text. For media we attach the raw bytes to
    # the Gemini call below so Alfred actually analyzes the photo / voice note.
    # `media` is a list because a Telegram album arrives as several photos that
    # must produce ONE reply, not one per photo. A single dict is still accepted.
    media_items = [media] if isinstance(media, dict) else list(media or [])
    media_parts: list[tuple[bytes, str]] = []
    media_kind: str | None = None  # 'image' | 'audio' — what this turn carried
    image_count = 0
    for item in media_items:
        kind = item.get("kind")
        mime = item.get("mime") or ("image/jpeg" if kind == "image" else "audio/ogg")
        media_kind = media_kind or kind
        if kind == "image":
            image_count += 1

        item_bytes: bytes | None = None
        if item.get("bytes") is not None:
            # Telegram: persist to chat_media so the host sees it in the dashboard,
            # then log the guest row here (the web client does its own upload+insert).
            item_bytes = item["bytes"]
            ext = (mime.split("/")[-1].split(";")[0]
                   or ("jpg" if kind == "image" else "ogg"))
            ts = int(datetime.now(timezone.utc).timestamp() * 1000)
            storage_path: str | None = (
                f"{conversation['id']}/chat_media/{kind}_{ts}_{len(media_parts)}.{ext}"
            )
            try:
                await asyncio.to_thread(
                    supabase_client.upload_chat_media,
                    storage_path, item_bytes, mime,
                )
            except Exception as exc:
                log.warning("chat_media upload failed for booking=%s: %s", booking_id, exc)
                storage_path = None
            await asyncio.to_thread(
                supabase_client.insert_message,
                conversation["id"],
                "guest",
                message or ("[image]" if kind == "image" else "[voice message]"),
                message_type=kind,
                media_url=storage_path,
            )
        elif item.get("url"):
            # Web: the client already uploaded to chat_media and inserted the
            # message row — just fetch the bytes for analysis.
            try:
                item_bytes = await asyncio.to_thread(
                    supabase_client.download_chat_media, item["url"]
                )
            except Exception as exc:
                log.warning("chat_media download failed for booking=%s: %s", booking_id, exc)

        if item_bytes:
            media_parts.append((item_bytes, mime))

    if not media_items and not is_duplicate and not already_stored:
        # Always log the guest message so the host can see it even in intervene mode.
        await asyncio.to_thread(
            supabase_client.insert_message,
            conversation["id"],
            "guest",
            message,
        )

    # Follow the guest: the channel this message arrived on becomes the active
    # one, so host replies + transition notices route back to it (and only it).
    if conversation.get("active_channel") != channel:
        await asyncio.to_thread(
            supabase_client.set_active_channel, conversation["id"], channel
        )

    if conversation.get("mode") == "intervene":
        await _say_owed(owed)
        await asyncio.to_thread(
            supabase_client.update_conversation,
            conversation["id"],
            ai_status="paused",
        )
        # A danger turns an ordinary open chat into a red Emergency, and the
        # host's alert says so.
        alert_reason, alert_icon = None, "💬"
        if danger:
            current = conversation.get("escalation_reason") or ""
            alert_reason = (current if current.startswith("emergency")
                            else "emergency_reported")
            alert_icon = "🚨"
            await asyncio.to_thread(
                supabase_client.update_conversation, conversation["id"],
                requires_attention=True, escalation_reason=alert_reason,
            )

        # The host needs every guest follow-up while already escalated, not
        # just the one message that triggered it — otherwise Telegram is
        # one-way (found live 2026-09-23): a web host sees these via
        # realtime, but a Telegram-only host saw nothing after the first
        # alert. Forward each one the same way, with its own Mark Resolved
        # button, and re-point host_alert_message_id at it so a reply-to
        # always targets the guest's latest message.
        owner_id = (property_data or {}).get("owner_id")
        property_name, _ = _resolve_identity(property_data)
        frontend_url = os.environ.get("FRONTEND_URL", "").split(",")[0] \
            .strip().rstrip("/")
        host_chat_url = (
            f"{frontend_url}/chat-live?booking={booking_id}"
            f"&property={property_data['id']}"
        )
        await _notify_host_escalation(
            guest, conversation["id"], owner_id,
            property_name or (property_data or {}).get("name"),
            message or (media_kind, image_count), "", host_chat_url,
            alert_reason, alert_icon,
            [("mark_resolved", f"resolved_{booking_id}")],
        )

        return {
            "reply": None,
            "requires_escalation": False,
            "conversation_id": conversation["id"],
            "mode": "intervene",
        }

    # Guardrail: per-conversation rate limit (R3 — runaway cost/abuse). Checked
    # after the guest message is stored (host always sees it) but before any
    # Gemini spend. On breach the cooldown notice is posted at most once per
    # streak — repeat breaches stay silent.
    now = datetime.now(timezone.utc)
    hourly = await asyncio.to_thread(
        supabase_client.count_recent_guest_messages,
        conversation["id"], (now - timedelta(hours=1)).isoformat(),
    )
    daily = hourly
    if hourly <= guardrails.RATE_LIMIT_PER_HOUR:
        daily = await asyncio.to_thread(
            supabase_client.count_recent_guest_messages,
            conversation["id"], (now - timedelta(hours=24)).isoformat(),
        )
    if hourly > guardrails.RATE_LIMIT_PER_HOUR or daily > guardrails.RATE_LIMIT_PER_DAY:
        log.warning("rate limit tripped for booking=%s (hour=%s day=%s)",
                    booking_id, hourly, daily)
        await _say_owed(owed)
        notice = guardrails.rate_limit_reply(guest.get("preferred_language"))
        last_ai = next(
            (m for m in reversed(history) if m.get("sender_type") == "ai"), None
        )
        reply_out = None
        if last_ai is None or last_ai.get("content") != notice:
            await asyncio.to_thread(
                supabase_client.insert_message, conversation["id"], "ai", notice
            )
            reply_out = notice
        host_name = (await _escalate_emergency(
            guest, conversation, property_data, message)) if danger else None
        return {
            "reply": reply_out,
            "requires_escalation": bool(danger),
            "conversation_id": conversation["id"],
            "mode": conversation.get("mode") or "autopilot",
            "host_name": host_name,
        }

    # The stay is over (check_out + 24 h): Alfred stops answering, the guest is
    # told so, and the host gets the message. Deliberately AFTER the intervene
    # branch (a host mid-conversation isn't contradicted — they already get every
    # follow-up) and AFTER the rate limit (a guest hammering an ended chat can't
    # flood the host with alerts).
    if stay.is_over(guest.get("check_out"), now):
        await _say_owed(owed)
        return await _reply_stay_ended(
            guest, conversation, property_data, message, channel,
            media_kind, image_count,
            reason="emergency_reported" if danger else "stay_ended",
        )

    # (property_data was fetched above, before the first write, so the
    # deleted-listing guard could run ahead of it.)
    if not property_data:
        raise HTTPException(status_code=404, detail="Property data not found")
    if not property_data.get("master_json"):
        # create_guest blocks link creation until the property is trained, but
        # this is the safety net for a link generated before that guard existed,
        # or shared before Merge ran. The guest's message is already stored
        # above — reply instead of leaving them with silence and a 404 they
        # never see.
        await _say_owed(owed)
        notice = guardrails.not_yet_trained_reply(guest.get("preferred_language"))
        await asyncio.to_thread(
            supabase_client.insert_message, conversation["id"], "ai", notice
        )
        host_name = (await _escalate_emergency(
            guest, conversation, property_data, message)) if danger else None
        return {
            "reply": notice,
            "requires_escalation": bool(danger),
            "conversation_id": conversation["id"],
            "mode": conversation.get("mode") or "autopilot",
            "host_name": host_name,
        }

    # Attach the guest's media (if any) to the first pass, with a short text
    # anchor so a caption-less photo/voice note still has a prompt. An album is
    # announced as one prompt so Alfred addresses the photos together.
    if message:
        prompt_message = message
    elif media_kind == "image":
        prompt_message = "[image]" if image_count <= 1 else f"[{image_count} images]"
    elif media_kind == "audio":
        prompt_message = "[voice message]"
    else:
        prompt_message = message

    # This guest's booking (read fresh with the guest row above) as local dates/
    # times for both passes. Fails soft: a bad value only means no dates for Alfred.
    try:
        stay_desc = stay.describe(guest.get("check_in"), guest.get("check_out"),
                                  guest.get("stay_timezone"), now)
        guest_stay = stay.prompt_block(stay_desc, now)
    except Exception as exc:
        log.warning("stay block failed for booking=%s: %s", booking_id, exc)
        stay_desc, guest_stay = {}, ""

    # Only a saved name: blank leaves both prompts exactly as they were.
    home_name = property_data.get("guest_facing_name") or ""
    phase = "first_pass"
    limit = DANGER_TIMEOUT_S if danger else GEMINI_TIMEOUT_S
    started = time.monotonic()
    try:
        first_result = await asyncio.wait_for(
            gemini_messenger.first_pass(
                master_json=property_data["master_json"],
                conversation_history=history,
                preferred_language=guest.get("preferred_language") or "not_set",
                guest_message=prompt_message,
                learned_knowledge=property_data.get("learned_knowledge") or [],
                media=media_parts or None,
                guest_stay=guest_stay,
                home_name=home_name,
            ),
            timeout=limit,
        )

        if first_result.get("requires_web_search") and first_result.get("search_query"):
            phase = "second_pass_search"
            reply = await asyncio.wait_for(
                gemini_messenger.second_pass_with_search(
                    master_json=property_data["master_json"],
                    conversation_history=history,
                    preferred_language=guest.get("preferred_language") or "not_set",
                    guest_message=message,
                    search_query=first_result["search_query"],
                    guest_stay=guest_stay,
                    home_name=home_name,
                ),
                # For a danger the 20 s cover both passes together.
                timeout=limit - (time.monotonic() - started) if danger else limit,
            )
        else:
            reply = first_result["reply_to_guest"]
    except asyncio.TimeoutError:
        log.warning(
            "Gemini %s exceeded %ss for booking=%s; returning 504 so the client gets a CORS-friendly error",
            phase, limit, booking_id,
        )
        await _say_owed(owed)
        await asyncio.to_thread(
            supabase_client.update_conversation,
            conversation["id"],
            ai_status="error",
        )
        if danger:
            await _escalate_emergency(guest, conversation, property_data, message)
        raise HTTPException(
            status_code=504,
            detail={"code": "gemini_timeout", "retry": True,
                    "message": f"Sebastian took longer than {limit}s to respond."},
        )
    except Exception:
        # Any other model failure leaves the guest without an answer: for a
        # danger they get the safety line and the host is still told.
        if danger:
            await _say_owed(owed)
            await _escalate_emergency(guest, conversation, property_data, message)
        raise

    requires_escalation = bool(first_result.get("requires_escalation"))
    escalation_reason = first_result.get("escalation_reason")
    # The phrase check does not trust the model to have escalated a danger.
    if danger:
        requires_escalation = True
        if not (escalation_reason or "").startswith("emergency"):
            escalation_reason = "emergency_reported"

    # Guardrail: high-stakes backstop (R2). If the guest asked for an address,
    # access code, wifi password, or check-in/out time that the Master JSON
    # can't safely answer (missing or conflicted) and the model did NOT
    # escalate, don't trust its reply — replace it with a safe holding line
    # and force the escalation the prompt should have produced.
    if not requires_escalation:
        backstop = guardrails.high_stakes_backstop(
            message, property_data["master_json"]
        )
        # The booking itself carries both times: a check-time question is answerable.
        if (backstop and backstop["intent"] == "check_time"
                and stay_desc.get("check_in_time") and stay_desc.get("check_out_time")):
            backstop = None
        if backstop:
            log.warning(
                "high-stakes backstop tripped: intent=%s reason=%s booking=%s",
                backstop["intent"], backstop["reason"], booking_id,
            )
            requires_escalation = True
            escalation_reason = backstop["reason"]
            reply = guardrails.holding_reply(
                first_result.get("detected_language")
                or guest.get("preferred_language")
            )

    # Media-burst escalation: a guest sending several PHOTOS in a short burst
    # usually wants a human to look, so escalate — Alfred's analysis still goes
    # out as the reply. Only photos count and only within the burst window: a
    # single photo, or a voice note, is ordinary conversation and must not
    # escalate on volume alone.
    if image_count and not requires_escalation:
        recent_images = await asyncio.to_thread(
            supabase_client.count_recent_guest_media,
            conversation["id"],
            (datetime.now(timezone.utc)
             - timedelta(minutes=guardrails.MEDIA_BURST_WINDOW_MIN)).isoformat(),
            ("image",),
        )
        if recent_images >= guardrails.MEDIA_ESCALATE_COUNT:
            log.info("media-burst escalation for booking=%s (images=%s in %smin)",
                     booking_id, recent_images, guardrails.MEDIA_BURST_WINDOW_MIN)
            requires_escalation = True
            escalation_reason = "media_needs_host_review"

    # Persist the language Alfred actually replied in, so the next turn has a
    # stable anchor instead of re-detecting (and possibly flip-flopping) from
    # scratch. The prompt only reports a real, deliberate switch.
    detected_language = first_result.get("detected_language")
    if detected_language:
        await asyncio.to_thread(
            supabase_client.update_guest_language, booking_id, detected_language
        )

    # A danger reply that never mentions 911 (or says nothing) gets the fixed
    # line added to it: one message, so it reads in order on every channel.
    if danger and "911" not in (reply or ""):
        log.warning("danger reply without 911 for conv=%s", conversation["id"])
        line = _fixed_line(property_data, danger, gas, conversation["id"])
        reply = f"{reply}\n\n{line}" if reply else line

    await asyncio.to_thread(
        supabase_client.insert_message,
        conversation["id"],
        "ai",
        reply,
        sentiment=first_result.get("sentiment"),
        is_escalated_interaction=requires_escalation,
        used_learned_knowledge=bool(first_result.get("used_learned_knowledge")),
    )

    update_fields: dict = {"ai_status": "active"}
    if requires_escalation:
        update_fields["requires_attention"] = True
        update_fields["mode"] = "intervene"
        update_fields["escalation_reason"] = escalation_reason

    await asyncio.to_thread(
        supabase_client.update_conversation,
        conversation["id"],
        **update_fields,
    )

    # On auto-escalation, insert a system marker so the guest sees
    # "Your host [name] has been alerted" even when the host hasn't
    # opened the chat dialog yet. Frontend renderers expand the marker
    # per-viewer (guest vs host). Marker kept in sync with
    # frontend/lib/utils/chat_system_messages.dart.
    host_name = None
    if requires_escalation:
        await asyncio.to_thread(
            supabase_client.insert_message,
            conversation["id"],
            "system",
            "__SYS_INTERVENE__",
        )
        # A web guest renders the marker via realtime. A Telegram guest can't,
        # so the "your host has been alerted" notice is pushed by the
        # Telegram caller AFTER it delivers Alfred's reply — otherwise the notice
        # arrives first and Alfred's reply reads as if the host wrote it. Return
        # the host name so the caller can send it in the right order.
        property_name, host_name = _resolve_identity(property_data)

        # Best-effort alert to the host — Telegram, email and/or phone push,
        # whichever they've configured. Never blocks or breaks the guest-facing
        # reply on any failure (see FIX_VERIFY_PROTOCOL FMEA for this change).
        owner_id = (property_data or {}).get("owner_id")
        frontend_url = os.environ.get("FRONTEND_URL", "").split(",")[0] \
            .strip().rstrip("/")
        host_chat_url = (
            f"{frontend_url}/chat-live?booking={booking_id}"
            f"&property={property_data['id']}"
        )
        await _notify_host_escalation(
            guest, conversation["id"], owner_id,
            property_name or (property_data or {}).get("name"),
            message or (media_kind, image_count), reply, host_chat_url, escalation_reason,
            "🚨" if (escalation_reason or "").startswith("emergency") else "🔔",
            [("mark_resolved", f"resolved_{booking_id}")],
        )

    return {
        "reply": reply,
        "requires_escalation": requires_escalation,
        "conversation_id": conversation["id"],
        "mode": conversation.get("mode") or "autopilot",
        "host_name": host_name,
    }


@router.post("/messages/web-incoming")
async def web_incoming(
    req: WebIncomingRequest, background_tasks: BackgroundTasks, request: Request,
):
    # The booking_id is the only credential here, so repeated misses from one IP
    # are throttled (see guardrails.lookup_blocked).
    ip = guardrails.client_ip(request)
    if guardrails.lookup_blocked(ip):
        raise HTTPException(status_code=429, detail="Too many attempts. Try again later.")
    try:
        return await _web_incoming(req, background_tasks)
    except HTTPException as he:
        if he.status_code == 404:
            guardrails.note_lookup_miss(ip)
        raise


async def _web_incoming(req: WebIncomingRequest, background_tasks: BackgroundTasks):
    media: dict | list[dict] | None = None
    if req.media_items:
        media = [
            {"kind": i.kind, "url": i.url, "mime": i.mime} for i in req.media_items
        ]
    elif req.media_url and req.media_kind:
        media = {"kind": req.media_kind, "url": req.media_url, "mime": req.media_mime}

    # A web guest splits a thought across messages just like a Telegram one, so
    # plain text is coalesced into a single turn the same way (see burst_buffer).
    # The client renders Alfred's reply from the realtime stream, not from this
    # response, so answering later costs it nothing. Media keeps its own path.
    if media is None and req.message:
        await store_guest_text(req.booking_id, req.message, channel="web")
        opened = burst_buffer.add(f"web:{req.booking_id}", req.message)
        if opened:
            _schedule_web_burst(req.booking_id, req.message, background_tasks)
        return {"status": "queued", "reply": None}

    result = await process_guest_message(req.booking_id, req.message, media=media)
    if result["mode"] == "intervene":
        return {"status": "intervene_mode", "reply": None}
    return {
        "reply": result["reply"],
        "requires_escalation": result["requires_escalation"],
        "conversation_id": result["conversation_id"],
    }


async def store_guest_text(booking_id: str, text: str, channel: str = "web") -> None:
    """Persist one guest message immediately, before Alfred answers.

    A burst is answered as a single turn, but each message is still stored as the
    guest actually typed it: the host sees the real bubbles, and the web guest's
    optimistic bubbles reconcile against matching rows (they match on content —
    a merged row would leave them stranded on screen).
    """
    text = guardrails.truncate_message(text)
    guest = await asyncio.to_thread(supabase_client.get_guest_by_booking_id, booking_id)
    if not guest:
        raise HTTPException(status_code=404, detail="Guest not found")
    conversation = await asyncio.to_thread(
        supabase_client.find_or_create_conversation,
        booking_id, guest["property_id"],
    )
    await asyncio.to_thread(
        supabase_client.insert_message, conversation["id"], "guest", text,
    )
    if conversation.get("active_channel") != channel:
        await asyncio.to_thread(
            supabase_client.set_active_channel, conversation["id"], channel
        )


def _schedule_web_burst(
    booking_id: str, seed_text: str, background_tasks: BackgroundTasks,
) -> None:
    if not task_queue.enabled():
        background_tasks.add_task(_sleep_then_flush_web_burst, booking_id)
        return
    task_queue.enqueue(
        "/api/messages/flush-burst",
        {"booking_id": booking_id, "seed": [seed_text]},
        delay_seconds=burst_buffer.WINDOW_SECONDS,
        name=f"webburst-{task_queue.sanitize_task_name(booking_id)}"
             f"-{int(time.time())}",
    )


async def _sleep_then_flush_web_burst(booking_id: str) -> None:
    await asyncio.sleep(burst_buffer.WINDOW_SECONDS)
    await _flush_web_burst(booking_id, [])


async def _flush_web_burst(booking_id: str, seed: list[str]) -> None:
    messages = burst_buffer.pop(f"web:{booking_id}", seed)
    if not messages:
        return
    await process_guest_message(
        booking_id, burst_buffer.combine(messages), already_stored=True,
    )


@router.post("/messages/flush-burst")
async def flush_burst(req: Request):
    """Worker endpoint — Cloud Tasks only (guarded by the same shared secret as
    the Telegram webhook, since this service must stay publicly reachable)."""
    expected = os.environ.get("TELEGRAM_WEBHOOK_SECRET")
    if not expected or req.headers.get("X-Telegram-Bot-Api-Secret-Token") != expected:
        raise HTTPException(status_code=403, detail="forbidden")
    try:
        job = await req.json()
    except Exception:
        return {"ok": True}
    await _flush_web_burst(job.get("booking_id"), job.get("seed") or [])
    return {"ok": True}


def _host_is_writing(history: list[dict]) -> bool:
    """True once the host has written since the last hand-over / resume marker."""
    for row in reversed(history):
        if row["sender_type"] in ("host", "system"):
            return row["sender_type"] == "host"
    return False


async def _announce_host_joined(guest: dict, active_channel: str) -> None:
    """Best-effort: never stops the host's own message from going out."""
    try:
        prop = await asyncio.to_thread(
            supabase_client.get_property_for_chat, guest["property_id"]
        )
        _, host_name = _resolve_identity(prop)
        await _notify_channel_transition(guest, host_name, "joined", active_channel)
    except Exception as exc:
        log.warning("host_send: joined notice failed: %s", exc)


async def _host_send_core(conversation_id: str, message: str) -> str | None:
    """Insert the host's message, pause the AI, and deliver to the guest's
    active channel. Shared by the JWT-authenticated HTTP route and the
    Telegram-origin host-reply path (routers/telegram._handle_host_reply),
    which authenticates by chat_id ownership instead of a bearer token.
    Returns a WhatsApp delivery-failure explanation, or None on success/no
    delivery needed."""
    # Read BEFORE inserting: is this the host's first reply since the last
    # hand-over? That is when a messaging-app guest is told the host is here.
    # ponytail: if that first reply is undeliverable (WhatsApp window), the
    # notice is not repeated on the next one.
    first_reply = False
    try:
        earlier = await asyncio.to_thread(
            supabase_client.get_conversation_messages, conversation_id
        )
        first_reply = not _host_is_writing(earlier)
    except Exception as exc:
        log.warning("host_send: history read failed for conv=%s: %s",
                    conversation_id, exc)
    await asyncio.to_thread(
        supabase_client.insert_message,
        conversation_id,
        "host",
        message,
    )
    await asyncio.to_thread(
        supabase_client.update_conversation,
        conversation_id,
        ai_status="paused",
    )

    # Deliver the host's reply to their messaging app ONLY if that is the guest's
    # active channel. A web guest reads it live via Supabase realtime — don't also
    # ping their Telegram/WhatsApp. Best-effort: never fail the host send if
    # delivery hiccups, the message is already stored and visible on the dashboard.
    delivery: str | None = None
    active_channel: str | None = None
    try:
        active_channel = await asyncio.to_thread(
            supabase_client.get_active_channel, conversation_id
        )
        if active_channel in ("telegram", "whatsapp"):
            guest = await asyncio.to_thread(
                supabase_client.get_guest_by_conversation_id, conversation_id
            )
            if first_reply and guest:
                await _announce_host_joined(guest, active_channel)
            if active_channel == "telegram" and (guest or {}).get("telegram_chat_id"):
                await telegram_client.send_message(
                    guest["telegram_chat_id"], message
                )
            elif active_channel == "whatsapp" and (guest or {}).get("whatsapp_wa_id"):
                delivery = await _deliver_host_whatsapp(
                    conversation_id, guest["whatsapp_wa_id"], message
                )
    except Exception as exc:
        log.warning("host_send: %s delivery failed for conv=%s: %s",
                    active_channel or "?", conversation_id, exc)
    return delivery


@router.post("/messages/host-send")
async def host_send(req: HostSendRequest, authorization: str | None = Header(default=None)):
    host_id = await _require_host(authorization)
    if not await asyncio.to_thread(
        supabase_client.host_owns_conversation, host_id, req.conversation_id
    ):
        raise HTTPException(status_code=403, detail="Not your conversation")
    delivery = await _host_send_core(req.conversation_id, req.message)

    # `delivery` is set only when the guest is on WhatsApp and Meta would not (or
    # did not) accept the message. The host must be told — silently reporting
    # "sent" for something the guest will never receive is the worst outcome here.
    if delivery:
        return {"status": "sent",
                "delivery": _delivery_for_host(delivery, await _host_lang(host_id))}
    return {"status": "sent"}


# Meta only permits a free-form message within 24h of the guest's last inbound
# one. Checked slightly under the limit so a reply composed right at the boundary
# doesn't fail between our check and Meta's.
_WA_WINDOW = timedelta(hours=23, minutes=55)

_WA_WINDOW_CLOSED = host_texts.t("en", "wa_window_closed")
_WA_UNDELIVERED = host_texts.t("en", "wa_undelivered")


def _delivery_for_host(delivery: str, lang: str) -> str:
    """_deliver_host_whatsapp's (English) explanation in the host's language."""
    key = "wa_window_closed" if delivery == _WA_WINDOW_CLOSED else "wa_undelivered"
    return host_texts.t(lang, key)


async def _deliver_host_whatsapp(
    conversation_id: str, wa_id: str, message: str,
) -> str | None:
    """Send the host's reply to a WhatsApp guest. Returns None on success, or a
    host-facing explanation of why it was not delivered.

    This branch exists because WhatsApp — unlike Telegram and web — refuses
    free-form messages outside a 24-hour window from the guest's last inbound
    message. A host answering an escalation the next morning is the ordinary case
    that hits it, so it is checked BEFORE sending rather than discovered from an
    error code. Sending an approved template instead is deliberately out of scope
    for the beta.
    """
    last_inbound = await asyncio.to_thread(
        supabase_client.get_last_guest_inbound_at, conversation_id
    )
    if last_inbound:
        try:
            stamp = datetime.fromisoformat(last_inbound.replace("Z", "+00:00"))
            if datetime.now(timezone.utc) - stamp > _WA_WINDOW:
                log.info("host_send: WhatsApp window closed for conv=%s",
                         conversation_id)
                return _WA_WINDOW_CLOSED
        except ValueError:
            # An unparseable stamp must not block a send that would have worked —
            # let Meta be the authority and fall through to the error code below.
            log.warning("host_send: bad last_guest_inbound_at %r for conv=%s",
                        last_inbound, conversation_id)

    result = await whatsapp_client.send_message(wa_id, message)
    code = whatsapp_client.send_failed_code(result)
    if code == whatsapp_client.WINDOW_EXPIRED_CODE:
        return _WA_WINDOW_CLOSED
    if code:
        return _WA_UNDELIVERED
    return None


# ── Resolve escalation + learn ────────────────────────────────────────────────

class ResolveRequest(BaseModel):
    booking_id: str


async def _resolve_conversation_core(booking_id: str) -> dict:
    """Everything resolve_conversation does after ownership is verified.
    Shared by the JWT-authenticated HTTP route and the Telegram "Mark Resolved"
    callback handler (routers/telegram._handle_callback), which verifies
    ownership itself via host_owns_booking before calling this. Idempotent on
    a double-resolve: get_conversation_thread_for_resolve returns an empty
    thread once the escalated messages are already marked resolved, so a
    repeat call is a "dropped/no_content" no-op rather than a second
    summarizer call or duplicate learned entry."""
    guest = await asyncio.to_thread(supabase_client.get_guest_by_booking_id, booking_id)
    if not guest:
        raise HTTPException(status_code=404, detail="Guest not found")

    conv_id, thread, escalation_reason = await asyncio.to_thread(
        supabase_client.get_conversation_thread_for_resolve,
        booking_id,
    )
    if not conv_id:
        raise HTTPException(status_code=404, detail="Conversation not found")

    property_id = guest["property_id"]

    # ── Automated-learning triage ────────────────────────────────────────────
    # Two layers decide whether this resolution becomes reusable knowledge; every
    # outcome is recorded (pseudonymized) in the learning_events ledger.
    learned_entry = None
    event = None  # (disposition, skip_reason, summary-or-None) to record

    if not thread:
        # Nothing to learn from (manual resolve of an empty/pending thread).
        event = ("dropped", "no_content", None)
    elif learning_triage.reason_disposition(escalation_reason) == "drop":
        # Layer 1: emergencies / hostility / financial / out-of-scope never
        # learn — skip the summarizer entirely (cheaper + no PII exposure).
        event = ("dropped", learning_triage.layer1_skip_reason(escalation_reason), None)
    else:
        # Layer 2: let the summarizer judge reusability.
        try:
            summary = await asyncio.wait_for(
                gemini_messenger.summarize_escalation(thread),
                timeout=GEMINI_TIMEOUT_S,
            )
            reusable = bool(summary.get("is_reusable_knowledge"))
            has_content = bool(
                (summary.get("problem_summary") or "").strip()
                or (summary.get("solution_summary") or "").strip()
            )
            if reusable and has_content:
                learned_entry = {
                    "problem_summary": summary.get("problem_summary", ""),
                    "solution_summary": summary.get("solution_summary", ""),
                    "category": summary.get("category", "other"),
                    "language": summary.get("language", "en"),
                    "resolved_at": _now_iso(),
                    "booking_id": booking_id,
                    "reviewed": False,
                }
                event = ("learned", None, summary)
            else:
                event = ("dropped", summary.get("skip_reason") or "not_reusable", summary)
        except asyncio.TimeoutError:
            log.warning(
                "Gemini summarizer exceeded %ss for booking=%s; resolving without learning",
                GEMINI_TIMEOUT_S, booking_id,
            )
            event = ("dropped", "summarizer_timeout", None)
        except Exception as exc:
            log.exception("Summarizer failed for booking=%s: %s", booking_id, exc)
            event = ("dropped", "summarizer_error", None)

    await asyncio.to_thread(
        supabase_client.resolve_conversation,
        conv_id,
        property_id,
        learned_entry,
    )

    # Record the triage outcome in the permanent ledger. Best-effort — a ledger
    # hiccup must never fail the resolve the host just performed.
    if event:
        disposition, skip_reason, summary = event
        try:
            await asyncio.to_thread(
                supabase_client.record_learning_event,
                property_id,
                booking_id,
                escalation_reason,
                disposition,
                skip_reason,
                (summary or {}).get("problem_summary"),
                (summary or {}).get("solution_summary"),
                (summary or {}).get("category"),
                (summary or {}).get("language"),
            )
        except Exception as exc:
            log.warning("learning_events insert failed for booking=%s: %s",
                        booking_id, exc)

    # __SYS_RESOLVED__ marker so a WEB guest sees "Sebastian has resumed" via
    # realtime (frontend/lib/utils/chat_system_messages.dart renders it).
    # Used to be inserted by the frontend right after this endpoint returned —
    # correct for the dashboard's own Resolve button, but a no-op for a
    # Telegram-originated resolve (routers/telegram._handle_callback calls
    # this function directly, no frontend involved) — found live 2026-09-23,
    # same class of gap as the guest-follow-up-forwarding one. Owning the
    # insert here instead makes it work regardless of caller; the frontend's
    # own insert is removed in the same change to avoid a duplicate marker.
    await asyncio.to_thread(
        supabase_client.insert_message, conv_id, "system", "__SYS_RESOLVED__",
    )

    # Telegram guest gets the same notice pushed directly — only if TG is
    # their active channel (a web guest just saw the marker above instead).
    active_channel = await asyncio.to_thread(
        supabase_client.get_active_channel, conv_id
    )
    await _notify_channel_transition(guest, None, "resume", active_channel)

    # Clear the host's Telegram "locked-in conversation" if it was pointing at
    # THIS one — resolving a different escalation must not touch it. Runs
    # whether resolve came from the dashboard or the Telegram "Mark Resolved"
    # callback, so a dashboard resolve doesn't leave a stale Telegram lock
    # behind (routers/telegram._handle_host_reply's own stale-lock detection
    # is only a backstop for this, not the primary mechanism). Best-effort —
    # never fail the resolve itself over this.
    try:
        owner = await asyncio.to_thread(supabase_client.get_property_for_chat, property_id)
        owner_id = (owner or {}).get("owner_id")
        if owner_id:
            locked_booking_id = await asyncio.to_thread(
                supabase_client.get_host_active_conversation_booking_id, owner_id
            )
            if locked_booking_id == booking_id:
                await asyncio.to_thread(
                    supabase_client.set_host_active_conversation, owner_id, None
                )
    except Exception as exc:
        log.warning("telegram lock clear failed for booking=%s: %s", booking_id, exc)

    return {"status": "resolved", "learned": learned_entry}


class EscalationEmailRequest(BaseModel):
    email: str
    enabled: bool


_EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

# Double opt-in (2026-10-02): a host can only REQUEST alerts to an address; they
# start once the address's owner confirms via the e-mailed link. The DB trigger
# host_profiles_lock_alert_email_cols stops a host's own session from writing
# these columns directly, so this endpoint is the only way in.
_CONFIRM_TTL = timedelta(hours=48)
_CONFIRM_HOST_COOLDOWN = timedelta(seconds=60)     # resend spacing, per host
_CONFIRM_ADDRESS_COOLDOWN = timedelta(minutes=10)  # per address, across all hosts
# RFC 2606 reserved TLD: can never receive mail, so the confirm link may be
# handed back in the response instead (lets QA play the mailbox owner). Harmless
# in any environment — it can only "confirm" an undeliverable address.
_TEST_ONLY_ADDRESS_SUFFIX = "@example.invalid"


def _hash_token(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def _email_action_page(body_html: str, status_code: int = 200) -> HTMLResponse:
    return HTMLResponse(
        '<html><head><meta name="viewport" content="width=device-width,initial-scale=1">'
        "<title>Larium</title></head>"
        '<body style="font-family:sans-serif;max-width:480px;margin:48px auto;padding:0 16px">'
        f"{body_html}</body></html>",
        status_code=status_code,
    )


def _build_confirmation_email_html(email: str, confirm_url: str) -> str:
    return (
        f"<p>Someone asked Larium to email <b>{_escape_html(email)}</b> whenever a guest "
        "needs a host's attention.</p>"
        f'<p><a href="{confirm_url}">Review and confirm</a> — alerts only start once you do. '
        "The link works for 48 hours.</p>"
        "<p>If this wasn't you, ignore this email. Nothing will be sent to you.</p>"
    )


@router.post("/host/escalation-email")
async def set_escalation_email(
    req: EscalationEmailRequest, authorization: str | None = Header(default=None),
):
    """enabled=true REQUESTS email alerts: the address is stored as pending and
    a one-time confirmation link is e-mailed to it. Alerts only start once its
    owner confirms (confirm_escalation_email_submit below). enabled=false drops
    the address and cancels any pending request. Requesting a different address
    switches the old one off immediately — nothing is ever sent to an
    unconfirmed address."""
    host_id = await _require_host(authorization)

    if not req.enabled:
        await asyncio.to_thread(
            supabase_client.update_host_escalation_email, host_id, None, False, None,
        )
        return {"status": "disconnected"}

    email = req.email.strip().lower()
    if len(email) > 254 or not _EMAIL_RE.match(email):
        raise HTTPException(status_code=400, detail="A valid email is required.")

    current = await asyncio.to_thread(
        supabase_client.get_host_notification_settings, host_id
    )
    if current["escalation_email_enabled"] and current["notification_email"] == email:
        return {"status": "connected"}  # already confirmed — nothing to send

    now = datetime.now(timezone.utc)
    pending_until = current["escalation_email_confirm_expires_at"]
    if pending_until:
        issued_at = datetime.fromisoformat(pending_until.replace("Z", "+00:00")) - _CONFIRM_TTL
        if now - issued_at < _CONFIRM_HOST_COOLDOWN:
            raise HTTPException(status_code=429, detail="Please wait a minute before requesting another email.")
    recently = await asyncio.to_thread(
        supabase_client.escalation_email_recently_requested,
        email, host_id, (now + _CONFIRM_TTL - _CONFIRM_ADDRESS_COOLDOWN).isoformat(),
    )
    if recently:
        raise HTTPException(status_code=429, detail="A confirmation email was just sent to that address. Try again in a few minutes.")

    raw_token = secrets.token_urlsafe(32)
    await asyncio.to_thread(
        supabase_client.update_host_escalation_email,
        host_id, email, False, None,
        _hash_token(raw_token), (now + _CONFIRM_TTL).isoformat(),
    )

    backend_url = os.environ.get("BACKEND_URL", "").strip().rstrip("/")
    confirm_url = f"{backend_url}/api/host/escalation-email/confirm?token={raw_token}"
    if email.endswith(_TEST_ONLY_ADDRESS_SUFFIX):
        return {"status": "pending", "confirm_url": confirm_url}

    sent = await email_client.send_email(
        email, "Confirm Larium email alerts", _build_confirmation_email_html(email, confirm_url),
    )
    if not sent:
        # Don't leave the host staring at "check your inbox" for a mail that
        # was never sent — drop the pending request and say so.
        await asyncio.to_thread(
            supabase_client.update_host_escalation_email, host_id, None, False, None,
        )
        raise HTTPException(status_code=502, detail="Couldn't send the confirmation email.")
    return {"status": "pending"}


@router.get("/host/escalation-email/confirm", response_class=HTMLResponse)
async def confirm_escalation_email_page(token: str):
    """Public — the token is the authorization. Shows a page with a Confirm
    button and changes NOTHING: mail scanners that prefetch links must not be
    able to confirm for the recipient. The POST below does the confirming."""
    email = await asyncio.to_thread(
        supabase_client.get_pending_escalation_email, _hash_token(token)
    )
    if not email:
        return _email_action_page(
            "<p>This confirmation link is no longer valid — it may have expired or already "
            "been used. Ask for a new one from your Larium profile.</p>", 400,
        )
    return _email_action_page(
        f"<p>Send Larium alerts to <b>{_escape_html(email)}</b>?</p>"
        f'<form method="post" action="?token={quote(token)}">'
        '<button type="submit" style="font-size:16px;padding:10px 20px">'
        "Yes, send me alerts</button></form>"
    )


@router.post("/host/escalation-email/confirm", response_class=HTMLResponse)
async def confirm_escalation_email_submit(token: str):
    """Public — the token is the authorization. One atomic UPDATE: valid and
    unexpired -> alerts on (with a fresh unsubscribe token); otherwise nothing
    changes. A second click finds the token already spent."""
    email = await asyncio.to_thread(
        supabase_client.confirm_escalation_email,
        _hash_token(token), secrets.token_urlsafe(24),
    )
    if not email:
        return _email_action_page(
            "<p>This confirmation link is no longer valid — it may have expired or already "
            "been used. Ask for a new one from your Larium profile.</p>", 400,
        )
    return _email_action_page(
        f"<p>Done — Sebastian will email <b>{_escape_html(email)}</b> when a guest needs "
        "attention. Every alert includes a link to stop them.</p>"
    )


@router.get("/host/escalation-email/unsubscribe", response_class=HTMLResponse)
async def unsubscribe_escalation_email(token: str):
    """Public, no login required — the token itself is the authorization, so
    a third party who received alerts for an address they don't own (a host's
    typo) can stop them without needing account access."""
    host_id = await asyncio.to_thread(supabase_client.get_host_id_by_unsub_token, token)
    if host_id:
        await asyncio.to_thread(
            supabase_client.update_host_escalation_email, host_id, None, False, None,
        )
        body = "You've been unsubscribed from Larium alert emails."
    else:
        body = "This unsubscribe link is no longer valid — you're already unsubscribed."
    return f"<html><body><p>{body}</p></body></html>"


@router.post("/conversations/resolve")
async def resolve_conversation(req: ResolveRequest, authorization: str | None = Header(default=None)):
    host_id = await _require_host(authorization)
    if not await asyncio.to_thread(
        supabase_client.host_owns_booking, host_id, req.booking_id
    ):
        raise HTTPException(status_code=403, detail="Not your conversation")
    return await _resolve_conversation_core(req.booking_id)


class ArchiveRequest(BaseModel):
    conversation_id: str


@router.post("/conversations/archive")
async def archive_conversation(req: ArchiveRequest, authorization: str | None = Header(default=None)):
    """Manually archive a conversation (host "delete conversation" action).

    Non-destructive: it drops off the dashboard active list but keeps messages
    and returns to active if the guest sends a new message (see
    supabase_client.insert_message)."""
    host_id = await _require_host(authorization)
    if not await asyncio.to_thread(
        supabase_client.host_owns_conversation, host_id, req.conversation_id
    ):
        raise HTTPException(status_code=403, detail="Not your conversation")
    await asyncio.to_thread(
        supabase_client.archive_conversation, req.conversation_id
    )
    return {"status": "archived"}


class TransitionRequest(BaseModel):
    conversation_id: str
    kind: str  # 'intervene' | 'resume'


@router.post("/conversations/announce-transition")
async def announce_transition(req: TransitionRequest, authorization: str | None = Header(default=None)):
    """Called by the host dashboard right after it inserts a manual mode-change
    marker (Intervene / Resume). Pushes the matching notice to the guest's
    Telegram if linked. No-op for web-only guests. Best-effort."""
    host_id = await _require_host(authorization)
    if not await asyncio.to_thread(
        supabase_client.host_owns_conversation, host_id, req.conversation_id
    ):
        raise HTTPException(status_code=403, detail="Not your conversation")
    guest = await asyncio.to_thread(
        supabase_client.get_guest_by_conversation_id, req.conversation_id
    )
    active_channel = await asyncio.to_thread(
        supabase_client.get_active_channel, req.conversation_id
    )
    host_name = None
    if req.kind == "intervene" and guest:
        prop = await asyncio.to_thread(
            supabase_client.get_property_for_chat, guest["property_id"]
        )
        _, host_name = _resolve_identity(prop)
    await _notify_channel_transition(guest, host_name, req.kind, active_channel)
    return {"status": "ok"}


# ── Guest link generation ─────────────────────────────────────────────────────

class CreateGuestRequest(BaseModel):
    property_id: str
    guest_name: str = "Guest"
    # Stay dates (YYYY-MM-DD) + an IANA time zone, all three or none ("Add later":
    # the link then gets a provisional end — see services/stay.py). Times are
    # optional HH:MM (listing's local time); none = whole days.
    check_in_date: str | None = None
    check_out_date: str | None = None
    stay_timezone: str | None = None
    check_in_time: str | None = None
    check_out_time: str | None = None


class StayRequest(BaseModel):
    check_in_date: str
    check_out_date: str
    stay_timezone: str
    check_in_time: str | None = None
    check_out_time: str | None = None


def _parse_stay(
    req: CreateGuestRequest | StayRequest,
) -> tuple[datetime | None, datetime | None, str | None]:
    """(check_in, check_out, tz) as UTC instants, or (None, None, None) when no
    dates were sent. 422 when only some were, or they don't make sense."""
    given = [req.check_in_date, req.check_out_date, req.stay_timezone]
    if not any(given + [req.check_in_time, req.check_out_time]):
        return None, None, None
    if not all(given):
        raise HTTPException(
            status_code=422,
            detail="Send check-in date, check-out date and time zone together.",
        )
    try:
        check_in, check_out = stay.to_instants(
            *given, check_in_time=req.check_in_time, check_out_time=req.check_out_time,
        )
    except stay.StayError as exc:
        raise HTTPException(status_code=422, detail=str(exc))
    return check_in, check_out, req.stay_timezone


def _slugify(text: str) -> str:
    """ASCII only: routers/whatsapp._BOOKING_RE has to find the whole code in the
    guest's message, so 'Cabaña del Río' becomes 'cabana-del-rio'. Letters with
    no ASCII form are dropped."""
    text = unicodedata.normalize("NFKD", text.casefold()).encode("ascii", "ignore").decode()
    text = re.sub(r"[^a-z0-9\s_-]", "", text)
    return re.sub(r"[\s_-]+", "-", text).strip("-")


# 10 random chars (~52 bits) for new links; links made before 2026-11-09 have 6
# and still work (routers/whatsapp._BOOKING_RE accepts both). The slug is capped
# so "<slug>-<suffix>" stays well under Telegram's 64-char /start payload limit.
def _random_suffix(n: int = 10) -> str:
    return "".join(random.choices(string.ascii_lowercase + string.digits, k=n))


@router.get("/properties/{property_id}/stay-defaults")
async def get_stay_defaults(
    property_id: str, browser_tz: str | None = None,
    authorization: str | None = Header(default=None),
):
    """What the new-guest dialog pre-fills: the listing's time zone (coordinates,
    else country, else the host's browser zone) and its check-in/out times.
    Anything unknown comes back null and the UI leaves that field empty."""
    await _require_property_owner(authorization, property_id)
    prop = await asyncio.to_thread(supabase_client.get_property_for_chat, property_id)
    master = (prop or {}).get("master_json")
    zone, source = stay.resolve_zone(master, browser_tz)
    check_in_time, check_out_time = stay.listing_times(master)
    return {
        "timezone": zone, "timezone_source": source,
        "check_in_time": check_in_time, "check_out_time": check_out_time,
    }


@router.get("/guests/{booking_id}/stay")
async def get_guest_stay(
    booking_id: str, authorization: str | None = Header(default=None),
):
    """The guest's stay as the host reads it (local dates/times, see stay.describe)."""
    host_id = await _require_host(authorization)
    if not await asyncio.to_thread(
        supabase_client.host_owns_booking, host_id, booking_id
    ):
        raise HTTPException(status_code=403, detail="Not your guest")
    row = await asyncio.to_thread(supabase_client.get_guest_stay, booking_id)
    if not row:
        raise HTTPException(status_code=404, detail="Guest not found")
    return stay.describe(row.get("check_in"), row.get("check_out"), row.get("stay_timezone"))


@router.post("/guests/{booking_id}/stay")
async def set_guest_stay(
    booking_id: str, req: StayRequest,
    authorization: str | None = Header(default=None),
):
    """Host (re)sets a guest's stay dates. Applies from the guest's NEXT message:
    the cutoff is evaluated per message against the current check_out."""
    host_id = await _require_host(authorization)
    if not await asyncio.to_thread(
        supabase_client.host_owns_booking, host_id, booking_id
    ):
        raise HTTPException(status_code=403, detail="Not your guest")
    check_in, check_out, tz = _parse_stay(req)
    await asyncio.to_thread(
        supabase_client.update_guest_stay, booking_id, check_in, check_out, tz
    )
    return {
        "check_in": check_in.isoformat(),
        "check_out": check_out.isoformat(),
        "stay_timezone": tz,
    }


@router.post("/guests")
async def create_guest(req: CreateGuestRequest, authorization: str | None = Header(default=None)):
    host_id = await _require_host(authorization)
    if not await asyncio.to_thread(
        supabase_client.host_owns_property, host_id, req.property_id
    ):
        raise HTTPException(status_code=403, detail="Not your property")
    check_in, check_out, stay_tz = _parse_stay(req)
    prop = await asyncio.to_thread(supabase_client.get_property_for_chat, req.property_id)
    if not prop:
        raise HTTPException(status_code=404, detail="Property not found")
    if not prop.get("master_json"):
        raise HTTPException(
            status_code=422,
            detail="This property hasn't finished training yet — merge it "
                   "before creating a guest link.",
        )

    # The code is visible to the guest, so it uses the name guests see, never
    # the host's nickname (unless that is all there is). New links only.
    slug = _slugify(_resolve_identity(prop)[0] or "")[:30].strip("-") or "property"
    frontend_url = os.environ.get("FRONTEND_URL", "").split(",")[0].strip().rstrip("/")
    bot_username = os.environ.get("TELEGRAM_BOT_USERNAME", "").lstrip("@").strip()
    # t.me and telegram.me are interchangeable official front-ends for the same
    # deep link. Keep the domain configurable: on 2026-07-13 t.me stopped
    # resolving worldwide (NXDOMAIN from three independent networks) while
    # telegram.me stayed up, which would otherwise have left every guest unable
    # to reach the bot with no lever on our side.
    tg_domain = os.environ.get("TELEGRAM_LINK_DOMAIN", "t.me").strip().strip("/")
    # wa.me wants the number in E.164 WITHOUT the '+' or any separators.
    wa_number = re.sub(r"\D", "", os.environ.get("WHATSAPP_NUMBER", ""))

    # Retry on booking_id collision (very unlikely but safe)
    for _ in range(5):
        booking_id = f"{slug}-{_random_suffix()}"
        guest_chat_url = f"{frontend_url}/chat?booking={booking_id}"
        host_chat_url = f"{frontend_url}/chat-live?booking={booking_id}&property={req.property_id}"
        # Telegram deep link: tapping it opens the bot and sends `/start <booking_id>`,
        # which links this guest's chat. booking_ids are [a-z0-9-] → Telegram-safe.
        telegram_link = (
            f"https://{tg_domain}/{bot_username}?start={booking_id}"
            if bot_username else None
        )
        # WhatsApp has no equivalent of Telegram's invisible ?start= payload — the
        # ONLY way to carry the booking id is a prefilled message the guest can
        # edit or delete before sending. So the id is put at the very END of the
        # text, where it survives casual trimming, and routers/whatsapp.py parses
        # it back out with a fallback for when it doesn't arrive at all.
        whatsapp_link = (
            f"https://wa.me/{wa_number}"
            f"?text={quote(f'Hola Sebastián, mi reserva es {booking_id}')}"
            if wa_number else None
        )
        try:
            await asyncio.to_thread(
                supabase_client.create_guest,
                booking_id,
                req.property_id,
                req.guest_name,
                guest_chat_url,
                host_chat_url,
                check_in, check_out, stay_tz,
            )
            # Create the conversation + store the welcome now, so the new link
            # shows on the dashboard immediately as "Awaiting reply" (pending),
            # before the guest ever opens it. Idempotent on later /open.
            # The guest exists by now: if this step fails the host still gets the
            # links (an error would make them create the same guest twice).
            try:
                property_name, _ = _resolve_identity(prop)
                welcome_text = welcome.build_welcome(
                    property_name or prop.get("name"),
                    prop.get("master_json"),
                    also_english=bool(prop.get("welcome_also_english")),
                )
                await asyncio.to_thread(
                    supabase_client.ensure_conversation_with_welcome,
                    booking_id, req.property_id, welcome_text,
                )
            except Exception as exc:
                sentry_sdk.capture_exception(exc)
            return {
                "booking_id": booking_id,
                "guest_chat_url": guest_chat_url,
                "host_chat_url": host_chat_url,
                "telegram_link": telegram_link,
                "whatsapp_link": whatsapp_link,
            }
        except Exception as exc:
            if "duplicate" in str(exc).lower() or "unique" in str(exc).lower():
                continue
            raise HTTPException(status_code=500, detail=str(exc))

    raise HTTPException(status_code=500, detail="Could not generate unique booking ID")
