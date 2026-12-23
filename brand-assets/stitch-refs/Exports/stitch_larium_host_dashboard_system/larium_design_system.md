---
version: alpha
name: Larium-app
description: "Larium is the host app of an AI guest concierge for vacation rentals in Mexico. A calm, night-shift interface: deep aubergine canvas (#160C24), frosted plum-glass cards, pearl text, and one warm light, Lantern Gold (#F4B64C), that only ever means 'a person is needed' or 'your next step'. Amethyst (#AB81F2) is James, the AI butler: his chat bubbles, his glow, focus. Celadon (#90CEA8) means all is well on autopilot. Óxido red (#DB6D63) is reserved for emergencies and failures. Marcellus (one regular weight) for titles and big numbers, Manrope for everything the host reads or taps. Dark is the default; a warm bone light theme (#F4ECE0) follows the same logic with hairlines instead of glow."

colors:
  # Dark theme (default)
  canvas: "#160C24"
  surface: "#25153C"
  ink: "#F4EFF8"
  ink-muted: "#BCA9D5"
  hand: "#F4B64C"
  on-hand: "#160C24"
  hand-text: "#F4B64C"
  brand: "#AB81F2"
  on-brand: "#160C24"
  brand-text: "#BA96F6"
  status: "#90CEA8"
  danger: "#DB6D63"
  on-danger: "#160C24"
  # Light theme
  light-canvas: "#F4ECE0"
  light-surface: "#FCF8F1"
  light-ink: "#1B102C"
  light-ink-muted: "#5E4D75"
  light-on-hand: "#1B102C"
  light-brand: "#6235AF"
  light-on-brand: "#FCF8F1"
  light-brand-text: "#6235AF"
  light-status: "#2E6A4C"
  light-danger: "#A6382E"
  light-on-danger: "#FCF8F1"

typography:
  page-title:
    fontFamily: Marcellus
    fontSize: 28px
    fontWeight: 400
    lineHeight: 1.15
    letterSpacing: 0
  window-title:
    fontFamily: Marcellus
    fontSize: 19px
    fontWeight: 400
    lineHeight: 1.25
    letterSpacing: 0
  stat-number:
    fontFamily: Marcellus
    fontSize: 32px
    fontWeight: 400
    lineHeight: 1.0
    letterSpacing: 0
  wordmark:
    fontFamily: Marcellus
    fontSize: 24px
    fontWeight: 400
    lineHeight: 1.0
    letterSpacing: 0.01em
  card-title:
    fontFamily: Manrope
    fontSize: 17px
    fontWeight: 600
    lineHeight: 1.30
    letterSpacing: 0
  body:
    fontFamily: Manrope
    fontSize: 15px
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

components:
  button-primary:
    backgroundColor: "{colors.hand}"
    textColor: "{colors.on-hand}"
    typography: "{typography.button}"
    rounded: "{rounded.sm}"
    padding: 12px 18px
  button-urgent:
    backgroundColor: "{colors.danger}"
    textColor: "{colors.on-danger}"
    typography: "{typography.button}"
    rounded: "{rounded.sm}"
    padding: 12px 18px
  chip-needs-you:
    backgroundColor: "{colors.hand}"
    textColor: "{colors.on-hand}"
    typography: "{typography.caption}"
    rounded: "{rounded.pill}"
    padding: 6px 10px
  chip-autopilot:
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
  window:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.xl}"
    padding: 24px
  bubble-james:
    backgroundColor: "{colors.brand}"
    textColor: "{colors.on-brand}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.lg}"
    padding: 10px 14px
  bubble-guest:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.lg}"
    padding: 10px 14px
  bubble-host:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.canvas}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.lg}"
    padding: 10px 14px
  text-input:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.md}"
    padding: 12px 14px
  top-bar:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.pill}"
    height: 60px
  card-light:
    backgroundColor: "{colors.light-surface}"
    textColor: "{colors.light-ink}"
    typography: "{typography.body}"
    rounded: "{rounded.lg}"
    padding: 20px
  bubble-james-light:
    backgroundColor: "{colors.light-brand}"
    textColor: "{colors.light-on-brand}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.lg}"
    padding: 10px 14px
  button-primary-light:
    backgroundColor: "{colors.hand}"
    textColor: "{colors.light-on-hand}"
    typography: "{typography.button}"
    rounded: "{rounded.sm}"
    padding: 12px 18px
---

## Overview

**Larium** is the web app (installable as a phone app) that a vacation-rental host in Mexico uses to run **James**, an AI butler. James answers guests on WhatsApp, Telegram and a web chat, day and night, and calls the host in only when it matters. The host opens Larium for two reasons: to see at a glance that every home is fine, and to act fast when James needs them. Most hosts use it on a phone; desktop is second.

The visual world is a lamp left on at night: someone is home and the light is on. The interface is calm, quiet and warm, never busy. The logo is a lit doorway (a pearl arch with a gold door), never a letter or monogram. The wordmark is lowercase `larium` in Marcellus.

**Atmosphere:** "Daily App Balanced" density, calm and roomy but never sparse. Restrained motion. Premium hospitality, not tech startup.

## Colors

One warm light, one presence colour, one alarm. Never use a colour for decoration.

- **Aubergine (#160C24):** page background (dark). **Plum Glass (#25153C):** cards, panels, inputs.
- **Pearl (#F4EFF8):** primary text. **Lilac Mist (#BCA9D5):** secondary text, captions, metadata.
- **Lantern Gold (#F4B64C):** the only warm colour. It means "a person is needed" or "this is your next step": the single primary button per view, the "Te necesita" state, the door light in the logo. Text on gold is Aubergine.
- **Amethyst (#AB81F2):** James. His chat bubbles, the soft glow around a chat he is handling, his writing dots, focus rings. **Lilac (#BA96F6):** purple text and links.
- **Celadon (#90CEA8):** all good, on autopilot. Small dot plus text, never a big fill.
- **Óxido (#DB6D63):** emergency or failed only, always with an icon and a word ("Urgente", "No se envió").
- **Light theme:** Bone (#F4ECE0) page, Bone Light (#FCF8F1) cards, Aubergine Ink (#1B102C) text, Dusk Violet (#5E4D75) secondary, Deep Amethyst (#6235AF) for James and links, Deep Celadon (#2E6A4C) status, deep Óxido (#A6382E). Gold stays a fill only (button or chip), never gold text on bone.

All text pairs meet WCAG AA (lowest 5.1:1). No colour outside this list.

## Typography

- **Marcellus**, one regular weight only (no bold, no italic): the wordmark, page and window titles, big stat numbers. Hierarchy comes from size and spacing.
- **Manrope** (500/600/700): every label, button, chip, body text and chat message.
- Body never below 14px; captions 12px. Sentence case everywhere, never ALL CAPS buttons.
- Spanish (Mexico) first, written in "tú". Spanish runs about 25% longer than English: every label must fit or wrap gracefully.

## Layout

- Spacing steps 4 / 8 / 12 / 16 / 24 / 32 / 48.
- **Phone (390 wide) is the primary design.** 16px side gutters, single column, bottom-reachable primary action (sticky bottom bar when content is long), tap targets at least 44x44px.
- **Desktop (1280-1440 wide):** content max-width about 1200px, centred; property cards in a responsive grid (3-4 per row); panels open as a right-side drawer or a centred window.
- Top bar: a floating frosted pill with the logo mark and wordmark on the left, account and help on the right. On phones, keep it to the logo plus at most two icons.

## Elevation and depth

**Elevation is light and glass, not shadow.**

- Cards, windows and the top bar are **frosted glass**: a white tint of 7% to 3% over the background, 24px backdrop blur, a 1px rim light (brighter at two opposite corners), and a faint grain. In light theme: white 76% to 62%, a hairline rim.
- Behind the glass, a soft ambient background: an Amethyst glow top-left, a faint Lantern Gold glow bottom-right, deep Amethyst bottom-centre, on Aubergine. No hard circles, no stripes.
- **A glow is a message, not decoration:** Óxido glow = emergency, gold glow = your turn, Amethyst glow = James is handling this chat. Only those glow. Normal cards, buttons and fields never glow. The glow sits outside the edge and stands still.

## Shapes

Radii: 10px buttons and controls, 12px inputs, 14px cards, 16px windows, full pill for chips and the top bar. Icons: Material Symbols Outlined, 20-24px, Lilac Mist or Pearl.

## Components

- **Primary button:** Lantern Gold fill, Aubergine text, 10px radius. **Exactly one per view**, and it is always the next step. Secondary buttons: Lilac outline on glass. Tertiary: Lilac text link.
- **Urgent button:** Óxido fill, Aubergine text, with an icon.
- **Disabled is explained:** a disabled button stays visible with one short line next to it saying what is missing.
- **Chips:** "Te necesita" (gold fill), "Piloto automático" (Celadon dot + Celadon text on dark), "Urgente" (Óxido fill + icon), "Entrenando…" (Lilac text + small progress).
- **Property card:** glass card with a photo of the home on top (dusk architecture), the home's name, one plain status line, and the one action that matters for that home. Its state shows through the border glow and the chip, ranked: Urgente > Te necesita > James is chatting > guest staying now > quiet.
- **Stat tile:** Marcellus number, Manrope caption under it, glass, no icon clutter.
- **Chat:** James's bubbles solid Amethyst with Aubergine text, the guest's bubbles frosted Plum Glass with Pearl text, the host's own bubbles solid Pearl with Aubergine text. A small sender label above the first bubble of a run. The input sits at the bottom, always visible.
- **Windows:** title in Marcellus 19px, one quiet subtitle line in 12px Lilac Mist under it, at most two icon actions plus a ⋮ menu and ✕ on the right, a hairline under the header. No third header line, no tinted header strip.
- **Phone sheets:** below 600px, windows become sheets with an 8px inset; quick menus are bottom sheets.
- **Feedback:** success and errors appear next to the thing that changed, in plain words, never raw codes. Destructive actions ask first or offer Undo.
- **Loading:** skeletons shaped like the real content; long jobs (training a home takes about 2 minutes) show the current step in words.
- **Empty states:** one short sentence and the gold next-step button.

### Component Kit files

Styled HTML sticker sheets in `components/`, with `<!-- COMPONENT: name -->`
comment markers. Read each file before use.

- **Button** → `@components/button.html` — `button-primary`, `button-icon`, `button-with-icon`
- **Card** → `@components/card.html` — `card-elevated`, `card-action`, `card-interactive`, `card-interactive-2`
- **Chip** → `@components/chip.html` — `chip-action`, `chip-input`, `chip-with-icon`
- **Typography** → `@components/typography.html` — `typography-display`, `typography-body`, `typography-label`

## Motion

Calm. Hover and press feedback under 100ms (press = scale 0.98). Only four things move: the walkthrough ring, the unread dot, James's writing dots and a live recording indicator. Gold pulse 2.2s, emergency 1.3s. Everything stops under reduced motion.

## Words

Plain host language in natural Mexican Spanish, never technical (founder-approved 2026-12-17): "Entrenar" (never ingest, scrape, merge, JSON), "Piloto automático", the mode switch "Responde James" / "Respondo yo", "Te necesita" / "James te necesita", "Urgente", "Link para tu huésped", "Marcar como resuelto", "Propiedad", "Estancia", "Llegada" / "Salida", "huésped", "anfitrión/anfitriona". Show dates of a stay, never booking ids. Never "24/7", "AI-powered", "seamless", "unleash".

## Do and don't

- Do keep gold meaning a person is needed or the next step. Do pair Óxido with an icon and a word. Do keep exactly one primary button per view. Do design phone first.
- Don't use emojis, robot or sparkle icons, a letter monogram, purple buttons, neon or gradient text, generic SaaS blue/teal/coral, pure black (#000000) or pure white backgrounds, stock "John Doe" names, or "3 equal feature cards" marketing layouts. Don't bake text into images.
