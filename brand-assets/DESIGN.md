---
version: alpha
name: Mayordommo-lit-doorway
description: "A calm, night-shift hospitality system for an AI guest concierge: deep aubergine canvas (#160C24) lifted by plum glass cards, pearl text, and a single warm light, Lantern Gold (#F4B64C), that only ever means 'a person is needed' or 'someone is home'. Amethyst purple is Alfred's presence (glow, bubbles, focus). Pages open as a dark night hero and hand over to warm bone (#F4ECE0) sections; the light theme keeps the same logic with ink hairlines instead of glow. Display type is Marcellus (a single regular weight), UI and body are Manrope. One red, Óxido, is reserved for urgent or failed states. Photography is cinematic Mexican architecture at dusk with one lit doorway."

colors:
  # Dark theme (default, night hero)
  canvas: "#160C24"
  surface: "#25153C"
  ink: "#F4EFF8"
  ink-muted: "#BCA9D5"
  hand: "#F4B64C"
  on-hand: "#160C24"
  hand-text: "#F4B64C"
  brand: "#AB81F2"
  brand-text: "#BA96F6"
  status: "#90CEA8"
  danger: "#DB6D63"
  on-danger: "#160C24"
  # Light theme (bone sections)
  light-canvas: "#F4ECE0"
  light-surface: "#FCF8F1"
  light-ink: "#1B102C"
  light-ink-muted: "#5E4D75"
  light-on-hand: "#1B102C"
  light-brand: "#6235AF"
  light-brand-text: "#6235AF"
  light-status: "#2E6A4C"
  light-danger: "#A6382E"
  light-on-danger: "#FCF8F1"
  light-hand-text: "#87570A"

# Typography: the pairing (Marcellus 400 + Manrope) is a locked decision (2026-10-04).
# The size scale below is a working default, not a brand decision; tune it in the landing build.
typography:
  display-xl:
    fontFamily: Marcellus
    fontSize: 88px
    fontWeight: 400
    lineHeight: 1.02
    letterSpacing: -0.5px
  display-lg:
    fontFamily: Marcellus
    fontSize: 60px
    fontWeight: 400
    lineHeight: 1.06
    letterSpacing: -0.3px
  display-md:
    fontFamily: Marcellus
    fontSize: 42px
    fontWeight: 400
    lineHeight: 1.10
    letterSpacing: 0
  headline:
    fontFamily: Marcellus
    fontSize: 30px
    fontWeight: 400
    lineHeight: 1.15
    letterSpacing: 0
  wordmark:
    fontFamily: Marcellus
    fontSize: 56px
    fontWeight: 400
    lineHeight: 1.0
    letterSpacing: 0.01em
  card-title:
    fontFamily: Manrope
    fontSize: 19px
    fontWeight: 600
    lineHeight: 1.30
    letterSpacing: 0
  body-lg:
    fontFamily: Manrope
    fontSize: 18px
    fontWeight: 500
    lineHeight: 1.55
    letterSpacing: 0
  body:
    fontFamily: Manrope
    fontSize: 16px
    fontWeight: 500
    lineHeight: 1.55
    letterSpacing: 0
  body-sm:
    fontFamily: Manrope
    fontSize: 14px
    fontWeight: 500
    lineHeight: 1.50
    letterSpacing: 0
  caption:
    fontFamily: Manrope
    fontSize: 12px
    fontWeight: 600
    lineHeight: 1.40
    letterSpacing: 0.02em
  button:
    fontFamily: Manrope
    fontSize: 14px
    fontWeight: 700
    lineHeight: 1.20
    letterSpacing: 0
  eyebrow:
    fontFamily: Manrope
    fontSize: 12px
    fontWeight: 600
    lineHeight: 1.30
    letterSpacing: 0.08em

# Radii are taken from the approved reference sheet (brand-preview.html).
rounded:
  sm: 10px
  md: 12px
  lg: 14px
  xl: 16px
  pill: 999px

spacing:
  xxs: 4px
  xs: 8px
  sm: 12px
  md: 16px
  lg: 24px
  xl: 32px
  xxl: 48px
  section: 96px

components:
  button-primary:
    backgroundColor: "{colors.hand}"
    textColor: "{colors.on-hand}"
    typography: "{typography.button}"
    rounded: "{rounded.sm}"
    padding: 10px 16px
  button-primary-light:
    backgroundColor: "{colors.hand}"
    textColor: "{colors.light-on-hand}"
    typography: "{typography.button}"
    rounded: "{rounded.sm}"
    padding: 10px 16px
  button-urgent:
    backgroundColor: "{colors.danger}"
    textColor: "{colors.on-danger}"
    typography: "{typography.button}"
    rounded: "{rounded.sm}"
    padding: 10px 16px
  button-urgent-light:
    backgroundColor: "{colors.light-danger}"
    textColor: "{colors.light-on-danger}"
    typography: "{typography.button}"
    rounded: "{rounded.sm}"
    padding: 10px 16px
  chip-hand-off:
    backgroundColor: "{colors.hand}"
    textColor: "{colors.on-hand}"
    typography: "{typography.caption}"
    rounded: "{rounded.pill}"
    padding: 6px 10px
  chip-status:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.status}"
    typography: "{typography.caption}"
    rounded: "{rounded.pill}"
    padding: 6px 10px
  chip-urgent:
    backgroundColor: "{colors.danger}"
    textColor: "{colors.on-danger}"
    typography: "{typography.caption}"
    rounded: "{rounded.pill}"
    padding: 6px 10px
  card:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.lg}"
    padding: 20px
  card-light:
    backgroundColor: "{colors.light-surface}"
    textColor: "{colors.light-ink}"
    typography: "{typography.body}"
    rounded: "{rounded.lg}"
    padding: 20px
  window:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.xl}"
    padding: 24px
  window-light:
    backgroundColor: "{colors.light-canvas}"
    textColor: "{colors.light-ink}"
    typography: "{typography.body}"
    rounded: "{rounded.xl}"
    padding: 24px
  bubble-alfred:
    backgroundColor: "{colors.brand}"
    textColor: "{colors.on-hand}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.lg}"
    padding: 10px 14px
  bubble-guest:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.lg}"
    padding: 10px 14px
  text-input:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.md}"
    padding: 10px 14px
  top-nav:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.sm}"
    height: 64px
---

## Overview

> **Name update (decided 2026-12-07):** the public brand is now **Larium** and the in-product butler is **James** (replacing Mayordommo and Alfred). Colours, type, the lit-doorway mark (no letters) and every rule below stay; only the wordmark text, the butler's name and copy change. Where this file says "Mayordommo" or "Alfred", read Larium and James. The full text rename happens with the C2 strings pass.

Mayordommo is the public brand of an AI concierge that answers vacation-rental guests on WhatsApp, Telegram or the web and calls the host in only when it matters. The in-product butler is **Alfred** ("he"). The visual world is a lamp left on at night: a deep aubergine canvas, one warm light, and calm, plain-spoken type. The core metaphor is the **threshold**: someone is home and the light is on. The logo is a lit doorway (an arch with a gold door floating over its own reflection), never a letter or monogram.

Pages follow one structure: a **night hero** (`{colors.canvas}`) with the lit-doorway photography and a clean left-hand space for the headline, then **bone sections** (`{colors.light-canvas}`) for calm explanation, with the same logic and no glow. Every measured competitor site uses a light canvas; the dark-first hero is a deliberate code-break (IDENTITY.md §9).

**Key characteristics**
- One warm light only: Lantern Gold `{colors.hand}`. It means "a person is needed", the primary action, and the doorway light. Never decoration.
- Purple is Alfred's presence: the glow on chats he is handling, his chat bubbles and writing dots, status dots, focus, and purple links.
- One red, Óxido (`{colors.danger}` / `{colors.light-danger}`), only for urgent or failed states, always with an icon and a label.
- Display type is Marcellus (400 only, no bold or italic); UI and body type is Manrope. The wordmark is `Larium` (capital L; the product was renamed from mayordommo, founder 2026-12-17) in Marcellus.
- Spanish first (Mexico), written natively in tú; the product words are plain ("Train now", "autopilot", "step in"), never ingest, scrape or merge.

## Colors

Source of truth: `palette.md` and `tokens.json` (Violet Hour 75% / Dusk Plum 25%). Never change a hex without the founder's approval.

### Dark theme (default)
- **Aubergine** `{colors.canvas}` page and window background. **Plum Glass** `{colors.surface}` cards, panels, inputs.
- **Pearl** `{colors.ink}` text and the logo arch. **Lilac Mist** `{colors.ink-muted}` secondary text.
- **Lantern Gold** `{colors.hand}`: hand-off, primary button fill, doorway light; text on it is `{colors.on-hand}`. Gold as text (`{colors.hand-text}`) is allowed in the dark theme only.
- **Amethyst** `{colors.brand}` glows, bubbles, dots, focus; **Lilac** `{colors.brand-text}` purple text and links.
- **Celadon** `{colors.status}` autopilot-OK dot and text.
- **Óxido** `{colors.danger}` urgent or failed; text on it `{colors.on-danger}`.

### Light theme (bone sections)
- **Bone** `{colors.light-canvas}` and **Bone Light** `{colors.light-surface}`; **Aubergine Ink** `{colors.light-ink}` text and logo arch; **Dusk Violet** `{colors.light-ink-muted}` secondary text.
- **Deep Amethyst** `{colors.light-brand}` brand, links and focus; **Deep Celadon** `{colors.light-status}` status; **Óxido** `{colors.light-danger}` urgent or failed with `{colors.light-on-danger}` on fills.
- Gold stays `{colors.hand}` with `{colors.light-on-hand}` text, as a **chip or button fill only**. No brass or ochre text (`{colors.light-hand-text}` exists only as a rare fallback), no lilac wash on surfaces (a purple ambient *behind* frosted glass is allowed, see Glass and ambient background).

All text pairs meet WCAG AA (lowest 5.1:1, see `palette.md`).

## Typography

Marcellus (one weight, 400) for the wordmark, tagline and display headlines; Manrope for everything the user reads or taps. Marcellus has no bold or italic: never synthesize them (`font-synthesis: none`); hierarchy comes from size, case and spacing, and Manrope carries bold UI text. Text is real type in the design layer, never baked into images (so it can be edited, translated and made accessible). The sizes in the front matter are working defaults to tune in the landing build; the pairing and weights are decisions.

| Token | Size | Weight | Use |
|---|---|---|---|
| `{typography.display-xl}` | 88px | 400 | Hero headline ("Regálate tiempo." is the working line) |
| `{typography.display-lg}` | 60px | 400 | Section openers |
| `{typography.display-md}` | 42px | 400 | Sub-sections |
| `{typography.headline}` | 30px | 400 | Card and banner headings |
| `{typography.wordmark}` | 56px | 400 | The wordmark lockup |
| `{typography.body-lg}` / `{typography.body}` | 18 / 16px | 500 | Body copy |
| `{typography.button}` / `{typography.caption}` / `{typography.eyebrow}` | 14 / 12 / 12px | 700 / 600 / 600 | Buttons, chips, eyebrows |

## Layout

Spacing steps 4 / 8 / 12 / 16 / 24 / 32 / 48 and a 96px section rhythm. Pages are a night hero then bone sections; content max-width ~1200px; hero copy occupies the clean left two thirds, the lit doorway sits right of centre. Mobile: single column, 16px side gutter, hero image uses `object-position:70% 50%`.

## Shape and elevation

Radii: 10px controls, 12px inputs, 14px cards, 16px windows, pill chips. **Elevation is light, not shadow.**

**When to use glow** (founder, 2026-12-08; replaces "purple glow on dark cards, none in light"):
- A glow is a message, not decoration: **Óxido = emergency, Lantern Gold = your turn, Amethyst = Alfred has it.**
- Only alerts, the walkthrough target and Alfred-handled chats glow. Cards, pop-ups, fields, buttons and bars do not.
- Same places in both themes, tighter in light. When two apply: Óxido, then gold, then purple.
- The glow sits outside the edge (never floods a see-through fill) and stands still. Only the walkthrough ring, the unread dot, the writing dots and the live recording indicator move, and all stop under reduced motion.
- Windows, pop-ups and cards are separated by the glass rim and a hairline, not a glow.

## Glass and ambient background (LOCKED 2026-10-04, amends Shape and elevation)

Cards, windows, the nav pill and the conversation panels are **frosted glass** (the webapp's `GlassPanel` idea, redrawn in our palette). Reference mockups: `landing/_preview/webapp-mockup.html` and `bg-lab.html`.

- **App numbers are the calmer ones** (founder, 2026-12-08): why: the 2026-10-04 strength dropped muted text below WCAG AA.
- **Recipe, dark:** 135deg white tint 7% to 3% (strong 10% to 4%), blur 24px, a 1px **rim light** drawn as a gradient border at 45deg (white 55% at the top-right and bottom-left corners, 8% along the edges between).
- **Recipe, light:** white tint 76% to 62% (strong 86% to 71%), blur 24px, rim white 95% at the two corners and Deep Amethyst 22% between.
- **Frosted grain, both themes:** grey noise at 10% soft-light over the panel (kept: muted text on glass still measures 5.2:1 or better on the built app).
- **Hand-off glass cards** keep the same recipe with a Lantern Gold outline and the gold glow. Alfred's chat bubbles are solid brand colour, host bubbles solid, guest bubbles frosted.
- **Ambient background (CSS only, never baked into images), with frosted grain over it (SVG noise, 30% overlay), soft light shapes and no hard circles:**
  - *Dark, "resplandor suave" (D3), app strength:* Amethyst glow top-left (28%), Lantern Gold glow bottom-right (14%), Deep Amethyst glow bottom-centre (40%), on Aubergine.
  - *Light, "alba lila" (L1), app strength:* warm peach (Lantern Gold at 24%) top-left, Deep Amethyst top-right (30%) and bottom-right (34%) on Bone. The purple ambient exists only behind glass.
- **Brillo (intensity):** *suave* is the default everywhere, app included. *Intenso* is reserved for landing shots that need to catch attention: dark gets a large warm door-light glow from the right (D2) and a stronger Deep Amethyst, light gets stronger lilac and amethyst. Same colours, only the intensity changes.
- Contrast on glass over the ambient must be measured in the real build (muted text on light glass is the risk).

## Alfred, the pixel mascot (LOCKED 2026-10-04)

Alfred is a small **pixel-art butler** (a drawn character, not a robot or an AI icon; the "no faces" rule covers photography). Drawn on a 28x34 grid in palette colours only (the sprite uses Aubergine Ink, Plum Glass, Dusk Violet, Deep Amethyst, Amethyst, Lilac, Lilac Mist, Pearl, Celadon, Lantern Gold, plus the Óxido pair for emergencies). Source and live reference: `landing/_preview/alfred-states.html` (earlier rounds: `sprite-study.html`, `alfred-light-study.html`). The face and hands get a polish pass before shipping.

- **Look (candidate A, "El mayordomo"):** white hair, white moustache, lilac-grey face, Deep Amethyst tailcoat, Amethyst bow tie, a napkin over the arm, a lapel pin. **Candidate C, "La puerta"** (the same butler seen from behind in the lit arch) is the hero moment where he manifests; B (the lantern with a face) is not a separate character, only the lantern A carries.
- **Manifest:** pixel-in by ordered dither, with an Amethyst leading edge that settles into the real colours. It can be scrubbed by scroll. Nothing sparkles.
- **States (the lantern colour is the message):** *Autopilot* = Celadon lapel pin, lantern down, no light. *Needs you* = he raises a Lantern Gold lantern and the light spreads. *Emergency* = same pose, Óxido lantern and red light, used only for urgent or failed states and never without an icon and a label ("Urgente"). Gold keeps meaning "a person is needed".
- **Light levels:** *Lit room* is the product level (pixel halo, light pool on the floor, soft bloom). *Intenso* is the landing level (white-hot core, wider halo, slowly pulsing bloom) and identifies an escalation best at small sizes, so it stays a candidate for the product's small escalation icon (undecided). The pixels carry the glow edge; the bloom is CSS on top. Pulses: gold 2.2 s, emergency 1.3 s, both stop under reduced motion.

## Components

- **Primary button:** Lantern Gold fill, ink text, `{rounded.sm}`. One per view. **Urgent button:** Óxido fill, `{colors.on-danger}` text.
- **Chips:** hand-off (gold fill, "Te necesitan"), status (celadon outline, dot, "Autopiloto"), urgent (Óxido fill). Placeholder Spanish labels, copy to be written natively.
- **Cards and windows:** Plum Glass card on Aubergine; Bone Light card with the faint purple outline (light). No glow unless it says something (see When to use glow).
- **Chat:** guest messages on Plum Glass; Alfred's on Amethyst; a gold "step in" pill when a person is needed.
- **Logo and nav:** full mark at 40px and above (`logo/mayordommo-mark-*.svg`), flat mark below that and as the favicon; leave clear space under the logo so the reflection ends before the letters.

## Windows (LOCKED 2026-12-09, B3c; founder picked every open item from the preview)

Every window answers three things at a glance: where am I, what is this about, how do I leave.

- **Types:** *popup* (centred glass window on a scrim, 16px radius, ✕ top right: forms, confirmations, the live chat; small up to ~480px, large up to 1320px). *Full page* (own route, reached by a link or an alert: the logo top-left is always the way back to the dashboard, also with no history). *Drawer* (the property panel, from the right). *Phone sheet* (below 600px a popup keeps an 8px inset and the same header; quick menus are bottom sheets).
- **Header, one pattern:** left, a **title** (Marcellus 17-19px, ink, never purple: purple is Alfred) and under it **one quiet subtitle line** (Manrope 12px, muted, one line, ellipsis). Right, the actions: at most two icon buttons, then ⋮ and, in a popup, ✕. A hairline under it. No third line, no tinted strip, no chip when the window already shows that state beside it.
- **Live-chat header ("Header A"):** the guest's name is the title; the quiet line is `property · dates` (for example "Beautiful House with Cascade Pool · 12–14 Dec"). The dates are a button (tap = edit the stay); on a desktop, hovering them says when the chat closes. A state that needs action replaces the dates with coloured words, not a chip and not a new line: amber "Dates not set", red "Stay ended". The booking id lives in the ⋮ menu ("Copy booking id"); the rule "I answer until 24 hours after check-out, then the chat closes" is in the walkthrough's first tip, never in the header.
- **Logo:** only on a standalone full page (`/chat-live`), top-left, and it is the way back to the dashboard (it goes there even with no history). Mark + the word "Alfred" on a desktop, the mark alone below 600px; at least 44x44px to tap. A popup never has it: it has ✕.
- **Minimal info:** show only what the host needs to act now. Ids, full timestamps and rules live one level deeper (⋮ menu, a details dialog) or in the onboarding, never in a header.
- **No duplicates:** a status chip only if the window does not already show that state beside it (the Mode switch already says Autopilot or Intervene, so the chat header has no mode chip). A label bar inside a body ("Conversation") only when two panes of the same kind sit side by side.
- **Body:** what the host works in (messages, files, fields) is the main thing: panels scroll, the input sits under the conversation, one primary action per view (next section). On a phone (below 600px) the Open issue box is **one row**: icon, "Open issue" and the reason (two lines at most) on the left, the action on the right; 54px on the full page, 70px in the popup, never above 84px (the old box was 111px). The "Mode" caption above the switch stays. Target: the messages keep at least 45% of a 390x844 screen, and at least 30% with the keyboard open (390x500), in the busiest mode (Intervene with an open issue). **Measured on the built app (2026-12-09):** full page 64.6% at 390x844 and 40.2% at 390x500 (both met); popup 47.5% at 390x844 (met) and **19.6% at 390x500 (not met)**: the popup keeps its own header, the "Conversation" bar and the Mode switch above the messages, so with the keyboard open it falls short of 30%. Open item, not hidden (see QUEUE).
- **Host's own bubble, light:** a soft tint (`hostBubble` #E1DBDC, ink text) with a 1px hairline in ink 14% (`hostBubbleEdge`), never solid ink; the hairline is what lifts it off the glass. Dark keeps the solid pearl bubble with no hairline. Alfred's bubbles stay solid brand colour, guest bubbles frosted.
- **Glass, as its own case for the popup:** a window is glass, never matte, so the dashboard shows through it in both themes (the 86% "strong" white is for small controls, not windows). *Dark:* the panel tint (`glassTintStrong`) with blur 20px, on a black 54% scrim. *Light ("Frost 1"):* the same glass as a light card in the built app (white 60% to 44% top-left to bottom-right, blur 24px), on an ink scrim at 32% (`#1B102C`), and the "Conversation" bar has no fill of its own. An earlier draft said the light popup was "lighter than a card"; that was wrong, it is the card's glass on a darker scrim. Never lay a see-through layer on another: inner bars take a hairline, not a fill. Muted text on it measures 4.5:1 or better on the real build (stay dates 7.3:1).
- **Ambient spots move (amends the background above):** the colour spots are drawn once per app launch, each inside its own zone, so every launch looks a little different but all screens of one launch agree. *Light:* the gold spot stays top-left; the three purple spots roam (sky in the right half and upper 60%, lavender in the left half and lower 60%, peach in the right 60% and lower 60%), 10% smaller and 10% less blurred than before. *Dark:* the three visible spots (purple top-left, purple bottom-centre, gold bottom-right) roam inside zones around where they sit today; size and blur unchanged. Both themes must keep muted text at 4.5:1 on every draw (the scenarios T1 and T2 reload several times and assert it).
- **Check:** every window is screenshotted in every mode, light and dark, at 1280 and ~400 wide, with a long name and with no data.

## The next step is always obvious (LOCKED 2026-12-07, app UI)

The host should never wonder what to press. Every screen and dialog is checked against these rules (B1 audit, B3/C1 build):

- **One primary action per view: the next step.** It is the gold button (`button-primary`). Everything else is secondary (lilac outline) or a text link. A needs-you hand-off action outranks any other primary on that view.
- **Blocked is explained, never silent.** If the next step can't run yet, its button stays visible but disabled, with a one-line reason next to it (what's missing and how to fix it).
- **Empty and first-run states point at the next step:** one short sentence plus the gold button. The walkthrough highlight puts a gold glow on the exact button to press (pulse 2.2 s, stops under reduced motion).
- **Reachable on a phone without scrolling:** when content is long, the primary action sits in a sticky bottom bar.
- **Every control answers:** hover (desktop), pressed feedback within 100 ms (slight darken or scale 0.98), a visible 2px Lilac focus ring, a busy state while working (the button shows progress and can't be pressed twice).
- **Confirm where the eye is:** success and errors appear next to the thing that changed, in plain words, not only as a passing toast. Destructive actions ask first or offer undo.

## Imagery and motion

Photography: cinematic night shots of Mexican architecture lit by one pale-golden practical light, aubergine-violet shadows, matte materials, fine grain; people only as hands or from behind; no text, logos or faces. Assets and prompts: `manifest.md`, `embed-guide.md`, `web/*.webp`. The hero still is also the first frame of the scroll-driven video (one slow camera move toward and through the lit doorway; poster and reduced-motion fallback = the still).

## Do and don't

- Do keep gold meaning "a person is needed" (or the doorway light); do pair Óxido with an icon and label; do keep glow to its three meanings; do write plain Spanish.
- Don't use a letter or M monogram, a purple arch, ochre or brass in the light theme, a lilac wash on bone as a card or surface fill (a purple ambient behind frosted glass is fine), teal/coral/blue SaaS styling, robot or sparkle icons, "24/7" or "AI-powered" copy, or any hex outside `palette.md`.
