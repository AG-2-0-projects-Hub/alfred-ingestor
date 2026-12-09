"""Danger in a guest message: the part that does not depend on the model.

The SAFETY rules in gemini_messenger are what make Alfred answer well. This is the
backstop used by routers/messages.process_guest_message (web, Telegram, WhatsApp):

  detect()              a deliberately narrow English / Spanish check for a danger
                        that is happening now
  gas_only()            gas and nothing worse (stove check first)
  safety_line()         the fixed line for when Alfred will not answer, with the
                        home's own local numbers when its data has any (never
                        invented or looked up)
  without_host_phone()  the host's private number never reaches the model

Known limits (accepted for the beta): voice notes, photos and other languages are
not detected here.
"""
import re
import unicodedata


def _plain(text: str) -> str:
    """Lower case, no accents: guests type both ways."""
    text = unicodedata.normalize("NFD", (text or "").lower().replace("’", "'"))
    return "".join(c for c in text if unicodedata.category(c) != "Mn")


# ── Is someone in danger right now? ───────────────────────────────────────────
# A miss still has the model's own SAFETY rules; a false hit hands a calm chat to
# the host as an emergency. So each phrase describes something happening.

# Gas is listed apart: on its own it gets the calmer, stove-first line.
_EN_GAS = re.compile("|".join((
    r"\bsmell(s|ing|ed)?\s+(a\s+)?((very|really|little|bit|slight(ly)?|faint(ly)?)\s+)*(strong(ly)?\s+)?(of\s+|like\s+)?gas\b(?!\s*(station|grill|stove))",
    r"\b(gas\s+(leak|leaking|smell)|(leaks|leaking)\s+gas)\b(?!\s*(detector|alarm|sensor))",
)))

_EN = re.compile("|".join((
    r"\b(on fire|caught fire|catching fire)\b",
    r"\b(there's|theres|there is|we have|it's|started)\s+a\s+((small|little|grease|electrical)\s+)?fire\b"
    r"(?!\s*(pit|place|extinguisher|alarm|escape))(?!\s+in\s+the\s+(fire\s*place|fire\s*pit|chimney|grill|bbq))",
    r"\b(small|little|grease|electrical)\s+fire\s+(just\s+)?(started|broke out)\b|\ba\s+fire\s+(just\s+)?(started|broke out)\b",
    r"\bflames?\s+(are\s+)?(coming\s+)?(in|inside|from|out of)\s+(of\s+)?(the\s+|my\s+)?(oven|pan|stove|microwave|toaster|outlet|kitchen|wall)\b",
    r"\b(is|are)\s+in\s+flames\b",
    r"\bfire\s*!",
    r"\bsmoke\s+(is\s+)?(coming|everywhere|filling|pouring)\b",
    r"\b(full of|filled with)\s+smoke\b",
    r"\b(can't|cant|cannot|can not|isn't|is not|not)\s+breath(e|ing)\b",
    r"\b(trouble|difficulty|hard time)\s+breathing\b",
    r"\b(unconscious|unresponsive|passed out|not waking up)\b",
    r"\bbleeding\s+(a lot|heavily|badly)\b|\blot of blood\b",
    r"\b(seizure|heart attack|overdose)\b|\b(is|am|are)\s+(choking|drowning)\b",
    r"\b(need|call|send|get)\s+(us\s+)?(an?\s+)?ambulance\b",
    r"\b(stung|bitten|bit)\s+by\s+(a\s+|an\s+)?(scorpion|snake)\b",
    r"\bscorpion\s+(just\s+)?(stung|bit)\b|\bsnake\s*bite\b",
    r"\bhit\s+(his|her|their|my)\s+head\b",
    r"\b(someone|somebody|a man|a stranger)\b[^!]{0,25}\b(breaking in|broke in|trying to (get|break) in|forcing)",
    r"\bintruder\b(?!\s*alarm)",
)))

_ES_GAS = re.compile("|".join((
    r"\bhuele\s+((muy|mucho|bastante|fuerte|un|poco|poquito|como|algo|ligeramente)\s+)*a\s+gas\b",
    r"\bolor\s+(muy\s+)?(fuerte\s+)?a\s+gas\b",
    r"(?<!detector de )\bfuga\s+de\s+gas\b|\b(fugando|escapando)\s+(el\s+)?gas\b",
    r"\bse\s+(esta\s+)?(saliendo|sale|escapa|fuga)\s+(el\s+)?gas\b",
)))

_ES = re.compile("|".join((
    r"(?<!de )(?<!contra )\bincendio\b|\bse\s+(esta\s+)?(quemando|incendiando)\b",
    r"\bhay\s+(mucho\s+)?(fuego|humo)\b(?!\s+(en\s+)?(el\s+|la\s+)?(asador|chimenea))",
    r"\b(hay|tenemos|se\s+(prendio|inicio|hizo))\s+(en\s+)?(un\s+)?((pequeno|chico)\s+)?fuego\b"
    r"(?!\s+(pequeno\s+|chico\s+)?(en\s+)?(el\s+|la\s+)?(asador|chimenea|fogata|playa))",
    # "ya / no se prendio la estufa" is about lighting it, not a fire.
    r"(?<!ya )(?<!no )(?<!si )\bse\s+(me\s+)?(prendio|esta\s+prendiendo|incendio)\s+(el|la)\s+(aceite|sarten|grasa|estufa|cortina|horno|cocina|enchufe|contacto|cable)\b",
    r"\b(esta|estan)\s+en\s+llamas\b|\bllamas\s+(en|dentro\s+del?|saliendo\s+del?)\s+(el\s+|la\s+)?(horno|sarten|cocina|enchufe|pared|microondas)\b",
    r"\b(sale|saliendo)\s+(mucho\s+)?humo\b|\bhuele\s+(mucho\s+)?a\s+(quemado|humo)\b|\bfuego\s*!",
    r"\b(llen[oa]|se\s+(esta\s+)?(lleno|llenando))\s+de\s+humo\b",
    r"\bno\s+(puedo|puede|podemos)\s+respirar\b|\bno\s+(esta\s+respirando|respira)\b|\b(le|me)\s+cuesta\s+respirar\b",
    r"\binconsciente\b|\bse\s+desmayo\b|\bno\s+(despierta|reacciona)\b",
    r"\bsangr(a|ando)\s+(mucho|bastante)\b|\bmucha\s+sangre\b",
    r"\b(convulsion(es|ando)?|infarto|sobredosis)\b|\bse\s+(esta\s+)?(ahogando|atragantando)\b",
    r"\b(necesito|necesitamos|llama|llamen|manden|pidan)\s+(a\s+)?(una\s+)?ambulancia\b",
    r"\b(me|le|nos)\s+pico\s+(un\s+)?(alacran|escorpion)\b|\b(me|le|nos)\s+mordio\s+(una\s+)?(serpiente|vibora)\b",
    r"\bse\s+(pego|golpeo)\s+(en\s+)?la\s+cabeza\b",
    r"\b(alguien|un hombre|un extrano)\b[^!]{0,25}\b(entrando|metiendo|metiendose|se metio|intentando entrar|tratando de entrar|forzando)",
    r"\bse\s+(metio|metieron)\s+(alguien|un ladron|a la casa)\b|\b(hay|entro)\s+un\s+(ladron|intruso)\b",
    r"\bnos\s+(estan\s+)?(robando|asaltando)\b",
)))

# "In case of fire…" or "what if there is a gas leak?" is a question, not a danger.
_HYPOTHETICAL = re.compile(r"\b(in case|what if|if there|so i know|por si|en caso de|que pasa si|si hay)\b")
_CLAUSE = re.compile(r"[.,;?\n]| pero | but ")


def _matches(message: str):
    """(language, is it gas) for every danger phrase the message holds."""
    for clause in _CLAUSE.split(_plain(message)):
        if _HYPOTHETICAL.search(clause):
            continue
        for language, gas, other in (("es", _ES_GAS, _ES), ("en", _EN_GAS, _EN)):
            if gas.search(clause):
                yield language, True
            if other.search(clause):
                yield language, False


def detect(message: str) -> str | None:
    """'es' or 'en' (the language that matched) when the guest reports a danger."""
    return next((language for language, _ in _matches(message)), None)


def gas_only(message: str) -> bool:
    """A gas smell and nothing worse: with fire, fainting or anything else on
    top, the guest gets the general danger line instead."""
    found = [gas for _, gas in _matches(message)]
    return bool(found) and all(found)


# ── Phone numbers inside the home's data ──────────────────────────────────────
# master_json is free-form, so everything is judged by where a value sits.

_PHONE_RUN = re.compile(r"\+?\d[\d \-().]{6,}\d")  # a full number inside any text
_PHONE_VALUE = re.compile(r"^\s*(\+?\(?\d[\d\s\-.()]{1,18}\d)\s*(\([^)]*\))?\s*$")
_HOST_PATH = re.compile(r"host|owner|anfitrion|propietario")
_NOT_PUBLIC = re.compile(
    r"host|owner|anfitrion|propietario|guard|caseta|gate|booth|vigilan|security_contact"
    r"|clean|limpieza|maint|mantenimiento|neighbou?r|vecino|staff")
_SERVICES = (
    (re.compile(r"police|policia|seguridad_publica|public_security"), "Police", "Policía"),
    (re.compile(r"bombero|fire_?(dep|stat|brig|fight)"), "Fire", "Bomberos"),
    (re.compile(r"cruz_?roja|red_?cross"), "Red Cross", "Cruz Roja"),
    (re.compile(r"civil_?protection|proteccion_?civil"), "Civil Protection", "Protección Civil"),
    (re.compile(r"ambulanc|hospital(?!ity)|clinic|medical"), "Medical", "Atención médica"),
    (re.compile(r"(local|municipal)_?emergenc|emergenc\w*?_(local|municipal)"), "Local emergency", "Emergencias locales"),
)
# A bare "emergency number" field is only trusted for short public codes (066, 089):
# a full number there could be anyone's, including the host's.
_GENERIC = re.compile(r"emergency_?(number|services|line)|general_?emergency|numero_?(de_?)?emergencia")
_PHONE_KEY = re.compile(r"phone|tel|numero|number|contact|whatsapp|emergenc")
# Whole words only: a host called "Espinosa" must not read as a "pin" field.
_NOT_A_PHONE_FIELD = re.compile(
    r"(^|[._])(password|contrasena|clave|code|codigo|passcode|doorcode|pin|registration|link|url)s?($|[._])")


def _digits(text: str) -> str:
    return re.sub(r"\D", "", text)


def _key(text: str) -> str:
    return _plain(str(text)).replace(" ", "_")


def _leaves(node, path: str = ""):
    """(path, text) for every value. A {name/service/label: …} sibling joins the path,
    so {"name": "Cruz Roja", "phone": "…"} is known to be the Red Cross."""
    if isinstance(node, dict):
        label = "_".join(
            _key(node[k]) for k in ("name", "service", "label")
            if isinstance(node.get(k), str))
        for key, value in node.items():
            yield from _leaves(value, f"{path}.{label}.{_key(key)}" if label else f"{path}.{_key(key)}")
    elif isinstance(node, list):
        for value in node:
            yield from _leaves(value, path)
    elif node is not None and not isinstance(node, bool):
        yield path, str(node)


def local_numbers(master_json: dict | None) -> list[tuple[str, str, str]]:
    """[(service in English, in Spanish, number)] — public emergency numbers that
    the home's own data states, besides 911. At most three."""
    leaves = list(_leaves(master_json or {}))
    private = {
        _digits(run)[-8:]
        for path, value in leaves if _NOT_PUBLIC.search(path)
        for run in _PHONE_RUN.findall(value)
    }
    found: list[tuple[str, str, str]] = []
    seen: set[str] = set()
    for path, value in leaves:
        match = _PHONE_VALUE.match(value)
        if not match or _NOT_PUBLIC.search(path):
            continue
        number = match.group(1).strip()
        digits = _digits(number)
        if not 3 <= len(digits) <= 15 or digits == "911" or digits in seen:
            continue
        if len(digits) >= 8 and digits[-8:] in private:
            continue
        field = path.rsplit(".", 1)[-1]
        if _NOT_A_PHONE_FIELD.search(field):
            continue
        service = next((s for s in _SERVICES if s[0].search(path)), None)
        if service and (_PHONE_KEY.search(field) or service[0].search(field)):
            found.append((service[1], service[2], number))
        elif _GENERIC.search(field) and len(digits) <= 5:
            found.append(("Local emergency", "Emergencias locales", number))
        else:
            continue
        seen.add(digits)
    return found[:3]


def safety_line(language: str, numbers: list[tuple[str, str, str]], gas: bool = False) -> str:
    """Claims nothing about who has been told, so it is true in every chat state.
    911 is recommended, never ordered (founder's wording, 2026-12-08)."""
    es = language == "es"
    local = ", ".join(f"{spanish if es else english} {number}" for english, spanish, number in numbers)
    extra = (f" Números locales: {local}." if es else f" Local numbers: {local}.") if local else ""
    if gas and es:
        return ("Si huele a gas, primero revisa la estufa: si hay un quemador abierto sin flama, ciérralo. "
                "Abre puertas y ventanas. No prendas ni apagues luces o aparatos, y no uses cerillos ni "
                "encendedores. Si el olor es fuerte o no se quita, o alguien se siente mareado o mal, "
                f"te recomendamos salir de la casa y llamar al 911 desde afuera.{extra}")
    if gas:
        return ("If you smell gas, check the stove first: if a burner is on with no flame, turn it off. "
                "Open windows and doors. Don't switch lights or appliances on or off, and don't use flames "
                "or lighters. If the smell is strong or doesn't go away, or anyone feels dizzy or sick, "
                f"we recommend leaving the house and calling 911 from outside.{extra}")
    if es:
        return ("Si alguien está herido o en peligro, te recomendamos llamar al 911."
                f"{extra} No esperes una respuesta en este chat.")
    return ("If anyone is hurt or in danger, we recommend calling 911."
            f"{extra} Don't wait for a reply in this chat.")


def without_host_phone(value, master_json: dict | None):
    """A copy of `value` with the host's own number(s) removed. The numbers are
    read from the host's fields in master_json and removed wherever they repeat."""
    private = {
        digits[-8:]
        for path, text in _leaves(master_json or {})
        if _HOST_PATH.search(path) and not _NOT_A_PHONE_FIELD.search(path)
        for digits in map(_digits, _PHONE_RUN.findall(text))
        if 8 <= len(digits) <= 15
    }
    if not private:
        return value

    def scrub(node, path):
        if isinstance(node, dict):
            return {k: scrub(v, f"{path}.{_key(k)}") for k, v in node.items()}
        if isinstance(node, list):
            return [scrub(v, path) for v in node]
        if node is None or isinstance(node, bool) or _NOT_A_PHONE_FIELD.search(path):
            return node
        text = str(node)
        cleaned = _PHONE_RUN.sub(
            lambda m: "[private]" if _digits(m.group())[-8:] in private else m.group(), text)
        return cleaned if cleaned != text else node

    return scrub(value, "")
