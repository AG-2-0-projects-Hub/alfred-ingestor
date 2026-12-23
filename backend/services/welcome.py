"""Guest welcome copy + language detection (pure — no DB, no network).

The welcome is sent in the property's local language by default (derived from
`master_json.location.country`), and additionally in English when the property's
`welcome_also_english` toggle is on. Ships EN + ES; add languages by extending
`WELCOME` and `_COUNTRY_LANG`.
"""

DEFAULT_LANG = "en"

WELCOME = {
    "en": (
        "Welcome to {property}. I'm Sebastian, your invisible assistant for a "
        "flawless stay. Ask me anything — check-in, wifi, details about the "
        "home, or local tips — anytime, day or night. And if you ever need "
        "your host, I'll bring them in."
    ),
    "es": (
        "Bienvenido a {property}. Soy Sebastián, tu asistente invisible para una "
        "estancia perfecta. Pregúntame lo que necesites —entrada, wifi, "
        "detalles sobre el alojamiento o recomendaciones locales— a cualquier "
        "hora. Y si necesitas a tu anfitrión, le aviso al instante."
    ),
}

# Appended (in English) to a non-English welcome when the full English one isn't.
ANY_LANGUAGE = "Happy to chat in English or any language you prefer."

# country (lowercased) → language. Extend as more languages are added.
_COUNTRY_LANG = {
    "mexico": "es", "méxico": "es", "spain": "es", "españa": "es",
    "argentina": "es", "colombia": "es", "peru": "es", "perú": "es",
    "chile": "es", "ecuador": "es", "guatemala": "es", "costa rica": "es",
    "panama": "es", "panamá": "es", "uruguay": "es", "paraguay": "es",
    "bolivia": "es", "honduras": "es", "nicaragua": "es", "el salvador": "es",
    "dominican republic": "es", "república dominicana": "es",
    "venezuela": "es", "cuba": "es", "puerto rico": "es",
}


def _extract_country(master_json: dict | None) -> str | None:
    """The merge prompt nests the country under `location.address`, but older
    payloads put it directly on `location` — accept either, otherwise a Mexican
    property silently gets greeted in English. `address` itself is sometimes a
    plain string (a full address line) rather than a nested object — guard
    against that shape too instead of crashing on `.get()`."""
    location = (master_json or {}).get("location")
    location = location if isinstance(location, dict) else {}
    address = location.get("address")
    address = address if isinstance(address, dict) else {}
    for country in (address.get("country"), location.get("country")):
        if isinstance(country, str) and country.strip():
            return country.strip()
    return None


def language_for_property(master_json: dict | None) -> str:
    country = _extract_country(master_json)
    if country:
        return _COUNTRY_LANG.get(country.lower(), DEFAULT_LANG)
    return DEFAULT_LANG


def build_welcome(property_name: str | None, master_json: dict | None,
                  also_english: bool = False) -> str:
    """Localized welcome. Local language first; append English when toggled on
    (skipped if the local language already IS English)."""
    name = (property_name or "your stay").strip()
    lang = language_for_property(master_json)
    primary = WELCOME.get(lang, WELCOME[DEFAULT_LANG]).format(property=name)
    if lang == "en":
        return primary
    if also_english:
        return f"{primary}\n\n{WELCOME['en'].format(property=name)}"
    return f"{primary}\n\n{ANY_LANGUAGE}"


if __name__ == "__main__":  # python -m services.welcome
    mx = {"location": {"country": "Mexico"}}
    assert build_welcome("P", mx).endswith(ANY_LANGUAGE)
    assert build_welcome("P", mx, also_english=True).endswith(WELCOME["en"].format(property="P"))
    assert ANY_LANGUAGE not in build_welcome("P", {"location": {"country": "USA"}})
    print("WELCOME_TEST: PASS")
