"""Thin async wrapper over Brevo's transactional email API.

Same shape as telegram_client.py: best-effort, never raises — a send failure
is logged and swallowed so it can never break a guest-facing flow. httpx is
already a backend dependency (see telegram_client.py, supabase_client.py).

Brevo's free plan sends 300/day with no end date (SendGrid, used until
2026-12-07, was only a 60-day trial and refused everything once it ran out).

Beta note: no domain is owned yet, so EMAIL_FROM is a single verified Gmail
address. Brevo replaces a free-mail sender with a @*.brevosend.com address in
the recipient's inbox until a domain is authenticated; switching EMAIL_FROM to
a domain address needs no code change.
"""
import logging
import os

import httpx

log = logging.getLogger(__name__)

_API = "https://api.brevo.com/v3/smtp/email"


def _env(name: str) -> str:
    # strip(): a key saved from Windows carries an invisible \r that breaks headers
    value = (os.environ.get(name) or "").strip()
    if not value:
        raise RuntimeError(f"{name} is not set")
    return value


async def send_email(to: str, subject: str, html: str, from_name: str | None = None) -> bool:
    """Send one HTML email. Returns True on success, False on any failure
    (missing config, network error, non-2xx) — never raises. from_name is an
    optional display name next to the verified sender address (e.g. the
    waitlist mail shows "Mayordommo")."""
    try:
        sender = {"email": _env("EMAIL_FROM")}
        if from_name:
            sender["name"] = from_name
        async with httpx.AsyncClient(timeout=15) as client:
            resp = await client.post(
                _API,
                headers={"api-key": _env("BREVO_API_KEY")},
                json={
                    "sender": sender,
                    "to": [{"email": to}],
                    "subject": subject,
                    "htmlContent": html,
                },
            )
        if resp.status_code >= 300:
            log.warning("brevo send_email failed: %s %s", resp.status_code, resp.text)
            return False
        return True
    except Exception as exc:  # missing config, network/transport — never bubble up
        log.warning("brevo send_email error: %s", exc)
        return False
