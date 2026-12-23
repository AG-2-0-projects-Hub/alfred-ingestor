"""Fixed texts the HOST reads: escalation alerts (Telegram, email, push), the
Telegram bot's replies and the WhatsApp "not delivered" warnings. Guest texts
live in guardrails.py; nothing here goes to a guest or into a prompt.

A new language is one more entry in TEXTS (same keys). The host's choice is
host_profiles.ui_locale; null or anything not listed here reads as English.

Values are plain text: callers that send HTML escape what they interpolate (the
texts themselves contain no < > &).
"""

TEXTS: dict[str, dict[str, str]] = {
    "en": {
        "months": "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec",

        # ── Why the host is being alerted (escalation_reason) ──
        "reason.emergency": "Your guest reports an emergency.",
        "reason.emergency_fire": "Your guest reports a fire.",
        "reason.emergency_gas_leak": "Your guest reports a gas leak.",
        "reason.emergency_lockout": "Your guest is locked out.",
        "reason.information_not_in_database": "Sebastian doesn't have the answer to your guest's question.",
        "reason.unknown_question": "Sebastian doesn't have the answer to your guest's question.",
        "reason.conflicting_information_in_database": "Your property info contradicts itself on your guest's question.",
        "reason.guest_hostility": "Your guest seems upset.",
        "reason.financial_request": "Your guest is asking about money (refund, discount or charge).",
        "reason.out_of_scope_request": "Your guest asks for something only you can decide.",
        "reason.host_approval_required": "Your guest asks for something that needs your OK.",
        "reason.host_approval_required_early_checkin": "Your guest wants to check in early.",
        "reason.host_approval_required_late_checkout": "Your guest wants to check out late.",
        "reason.host_approval_required_extra_guests": "Your guest wants to bring extra people.",
        "reason.host_approval_required_pool_heating": "Your guest wants the pool heated.",
        "reason.essential_amenity_broken": "Something essential isn't working.",
        "reason.essential_amenity_broken_ac": "The air conditioning isn't working.",
        "reason.essential_amenity_broken_heating": "The heating isn't working.",
        "reason.essential_amenity_broken_hot_water": "There's no hot water.",
        "reason.essential_amenity_broken_refrigerator": "The fridge isn't working.",
        "reason.essential_amenity_broken_door_lock": "The door lock isn't working.",
        "reason.essential_amenity_broken_wifi": "The wifi isn't working.",
        "reason.media_needs_host_review": "Your guest sent several photos. Please take a look.",
        "reason.stay_ended": "Your guest wrote after the stay ended.",
        "reason.other": "Your guest needs your attention.",

        # ── Alerts ──
        "guest": "Guest",
        "property_title": "Your property",
        "property_inline": "your property",
        "stay": "Stay: {dates}",
        "draft": "Sebastian's draft: “{draft}”",
        "full_conversation": "Full conversation: {url}",
        "open_conversation": "Open full conversation",
        "stop_emails": "Stop these email alerts",
        "subject": "{icon} Sebastian needs you — {guest} · {property}",
        "image": "[image]",
        "images": "[{count} images]",
        "voice_message": "[voice message]",
        "mark_resolved": "✅ Mark Resolved",
        "push_on_title": "Alerts are on for this device",
        "push_on_body": "You'll get guest alerts here.",

        # ── WhatsApp delivery warnings ──
        "wa_window_closed": (
            "WhatsApp's 24-hour reply window has closed, so this message could not be "
            "delivered. It is saved here, and the guest will see it as soon as they "
            "message again."
        ),
        "wa_undelivered": (
            "WhatsApp did not accept this message, so the guest has not received it. "
            "It is saved here."
        ),

        # ── Telegram bot replies ──
        "link_expired": (
            "This connection link has expired or was already used. Generate a new one "
            "from your dashboard profile."
        ),
        "linked": "✅ Connected! You'll get an alert here whenever a guest needs you.",
        "none_active": "No conversation is currently waiting for a reply.",
        "your_guest": "your guest",
        "picker_one": "You have 1 active conversation. Choose one to reply to:",
        "picker_many": "You have {count} active conversations. Choose one to reply to:",
        "generic_error": "Sorry, something went wrong on my side. Please try again in a moment.",
        "already_resolved": "That conversation was already resolved.",
        "sent_to": "✓ Sent to {label}",
        "not_active": "That conversation is no longer active",
        "connected": "Connected",
        "connected_to": "🔗 Connected to {label}. Type your reply here.",
        "something_wrong": "Something went wrong",
        "unsupported": "Unsupported action",
        "not_yours": "Not your conversation",
        "try_dashboard": "Something went wrong — try the dashboard",
        "resolved_toast": "Resolved ✓",
        "resolved_message": "✅ Resolved",
    },
    "es": {
        "months": "ene feb mar abr may jun jul ago sep oct nov dic",

        "reason.emergency": "Tu huésped reporta una emergencia.",
        "reason.emergency_fire": "Tu huésped reporta un incendio.",
        "reason.emergency_gas_leak": "Tu huésped reporta una fuga de gas.",
        "reason.emergency_lockout": "Tu huésped se quedó afuera y no puede entrar.",
        "reason.information_not_in_database": "Sebastián no tiene la respuesta a lo que pregunta tu huésped.",
        "reason.unknown_question": "Sebastián no tiene la respuesta a lo que pregunta tu huésped.",
        "reason.conflicting_information_in_database": "La información de tu propiedad se contradice en lo que pregunta tu huésped.",
        "reason.guest_hostility": "Se nota molestia en los mensajes de tu huésped.",
        "reason.financial_request": "Tu huésped pregunta por dinero (reembolso, descuento o cobro).",
        "reason.out_of_scope_request": "Tu huésped pide algo que solo tú puedes decidir.",
        "reason.host_approval_required": "Tu huésped pide algo que necesita tu autorización.",
        "reason.host_approval_required_early_checkin": "Tu huésped quiere llegar antes de la hora de entrada.",
        "reason.host_approval_required_late_checkout": "Tu huésped quiere salir más tarde.",
        "reason.host_approval_required_extra_guests": "Tu huésped quiere llevar más personas.",
        "reason.host_approval_required_pool_heating": "Tu huésped quiere que se caliente la alberca.",
        "reason.essential_amenity_broken": "Algo esencial no está funcionando.",
        "reason.essential_amenity_broken_ac": "El aire acondicionado no funciona.",
        "reason.essential_amenity_broken_heating": "La calefacción no funciona.",
        "reason.essential_amenity_broken_hot_water": "No hay agua caliente.",
        "reason.essential_amenity_broken_refrigerator": "El refrigerador no funciona.",
        "reason.essential_amenity_broken_door_lock": "La cerradura de la puerta no funciona.",
        "reason.essential_amenity_broken_wifi": "El wifi no funciona.",
        "reason.media_needs_host_review": "Tu huésped mandó varias fotos. Échales un ojo.",
        "reason.stay_ended": "Tu huésped escribió después de terminar su estancia.",
        "reason.other": "Tu huésped necesita tu atención.",

        "guest": "Huésped",
        "property_title": "Tu propiedad",
        "property_inline": "tu propiedad",
        "stay": "Estancia: {dates}",
        "draft": "Borrador de Sebastián: “{draft}”",
        "full_conversation": "Conversación completa: {url}",
        "open_conversation": "Abrir conversación completa",
        "stop_emails": "Dejar de recibir estos correos",
        "subject": "{icon} Sebastián te necesita — {guest} · {property}",
        "image": "[imagen]",
        "images": "[{count} imágenes]",
        "voice_message": "[mensaje de voz]",
        "mark_resolved": "✅ Marcar como resuelto",
        "push_on_title": "Avisos activados en este dispositivo",
        "push_on_body": "Aquí te avisaremos de tus huéspedes.",

        "wa_window_closed": (
            "La ventana de 24 horas para responder por WhatsApp ya se cerró y este "
            "mensaje no se pudo entregar. Quedó guardado aquí y tu huésped lo verá "
            "cuando vuelva a escribir."
        ),
        "wa_undelivered": (
            "WhatsApp no aceptó este mensaje y tu huésped no lo recibió. "
            "Quedó guardado aquí."
        ),

        "link_expired": (
            "Este enlace de conexión ya venció o ya se usó. Genera uno nuevo desde tu "
            "perfil en el panel."
        ),
        "linked": "✅ ¡Conectado! Aquí te avisaremos cuando un huésped te necesite.",
        "none_active": "No hay ninguna conversación esperando respuesta.",
        "your_guest": "tu huésped",
        "picker_one": "Tienes 1 conversación activa. Elige a cuál responder:",
        "picker_many": "Tienes {count} conversaciones activas. Elige a cuál responder:",
        "generic_error": "Algo salió mal de mi lado. Inténtalo de nuevo en un momento.",
        "already_resolved": "Esa conversación ya estaba resuelta.",
        "sent_to": "✓ Enviado a {label}",
        "not_active": "Esa conversación ya no está activa",
        "connected": "Conectado",
        "connected_to": "🔗 Conectado con {label}. Escribe tu respuesta aquí.",
        "something_wrong": "Algo salió mal",
        "unsupported": "Acción no disponible",
        "not_yours": "Esta conversación no es tuya",
        "try_dashboard": "Algo salió mal. Inténtalo desde el panel.",
        "resolved_toast": "Resuelto ✓",
        "resolved_message": "✅ Resuelto",
    },
}

# Codes that carry a detail after the family name (emergency_<type>, …): an
# unlisted detail gets the family's sentence, never the raw code.
_REASON_FAMILIES = ("emergency", "essential_amenity_broken", "host_approval_required")


def lang_of(ui_locale: str | None) -> str:
    return ui_locale if ui_locale in TEXTS else "en"


def t(lang: str | None, key: str, **values) -> str:
    text = TEXTS[lang_of(lang)][key]
    return text.format(**values) if values else text


def months(lang: str | None) -> list[str]:
    return t(lang, "months").split()


def reason_sentence(lang: str | None, escalation_reason: str) -> str:
    code = escalation_reason.strip().lower()
    table = TEXTS[lang_of(lang)]
    if f"reason.{code}" in table:
        return table[f"reason.{code}"]
    family = next((f for f in _REASON_FAMILIES if code.startswith(f)), "other")
    return table[f"reason.{family}"]
