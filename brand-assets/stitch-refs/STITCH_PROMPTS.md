# Stitch prompts: Larium app restyle (2026-12-17)

Everything for the Stitch mockups is in this folder and `brand-assets/`. Each prompt below works on its own:
paste it as-is, no other context needed.

## 1. Set up the Stitch project (once)

1. New project, **App** (mobile) mode first. Phone is the primary design; do desktop after (prompt step B of each screen).
2. **Import the design system:** `brand-assets/DESIGN.stitch.md` (an app-only version of our `DESIGN.md`: Larium/James names,
   app type sizes, no landing or photo rules). The full `DESIGN.md` stays the source of truth; don't import that one.
3. **Attach these images** as references (all in this folder unless noted):

| Image | Use it for | Tell Stitch |
|---|---|---|
| `brand-reference-sheet.png` | Colours, type, buttons, chips, glass | "Style reference. Brand name is now Larium, not mayordommo." |
| `webapp-mockup-desktop.png` | The target look of the app (glass cards, photo cards, stat tiles, top bar) | "Look and feel to follow. Ignore the three tabs and two buttons at the very top: they belong to the preview page, not the app." |
| `webapp-mockup-phone.png` | Same, phone width | same |
| `../concept/board-v2.png` | Mood: logo, palette, lit doorway | "Mood only. The wordmark text is now Larium." |
| `../web/hero-courtyard-dusk-1280.webp` (or the PNG in `../banner/`) | Photo style for the property cards | "Property photos look like this: Mexican architecture at dusk, one warm light." |

Don't attach screenshots of today's app as style references: they show the old look. If Stitch needs the
structure, the prompts already describe every element.

## 2. How to work in Stitch

- One screen per prompt. Get the **Dashboard** right first, then say "use the exact style of the Dashboard
  screen" in every later prompt so the set stays consistent.
- Ask for 2-3 variants when a layout feels open; pick, then refine with short edits ("make the stat tiles
  smaller on phone", "move the action to a sticky bottom bar").
- Check each result against the **review checklist** at the end before moving on.
- Send me the picks (export or screenshots). I rebuild them in the Flutter app; Stitch's code is not used.

---

## Prompt 0: the brand block (already inside every prompt below, here for reference)

> **Brand (Larium):** calm night-time hospitality app. Dark theme by default: Aubergine #160C24 page, frosted
> Plum Glass #25153C cards (white tint 7% to 3%, 24px backdrop blur, 1px rim light, faint grain), Pearl #F4EFF8
> text, Lilac Mist #BCA9D5 secondary text. Behind the glass a soft ambient glow: Amethyst top-left, faint Lantern
> Gold bottom-right. **Lantern Gold #F4B64C is the only warm colour and means "a person is needed / your next
> step"**: exactly one gold button per view, Aubergine text on it. **Amethyst #AB81F2 = James**, the AI butler
> (his chat bubbles, his glow, focus rings); Lilac #BA96F6 for links. **Celadon #90CEA8** = all good on
> autopilot (dot + text). **Óxido #DB6D63** = emergency or failed only, always with an icon and a word.
> Fonts: **Marcellus** (regular only) for titles, wordmark and big numbers; **Manrope** for everything else.
> Radii 10px buttons, 12px inputs, 14px cards, 16px windows, pill chips. Glow only as a message (red =
> emergency, gold = your turn, purple = James has it), never decoration. Logo: a pearl arch with a gold door
> (no letters) + wordmark "Larium" (capital L). Spanish (Mexico), tú, plain words. No emojis, no robot or
> sparkle icons, no purple buttons, no pure black, no SaaS blue.

---

## Screen 1: Dashboard (the host's home screen)

**A. Phone (390 x 844)**

```
Design the home screen of "Larium", a phone-first web app that vacation-rental hosts in Mexico use to watch
over James, an AI butler who answers their guests on WhatsApp, Telegram and web chat, and calls the host in
only when it matters. The host opens this screen to see in two seconds that every home is fine, or to act
fast on the one thing that needs them.

Brand (Larium): calm night-time hospitality app. Dark theme: Aubergine #160C24 page, frosted Plum Glass
#25153C cards (white tint 7% to 3%, 24px backdrop blur, 1px rim light, faint grain), Pearl #F4EFF8 text,
Lilac Mist #BCA9D5 secondary text, a soft ambient glow behind the glass (Amethyst top-left, faint Lantern Gold
bottom-right). Lantern Gold #F4B64C is the only warm colour and means "a person is needed / your next step":
exactly one gold button per view, Aubergine text on it. Amethyst #AB81F2 = James (his glow, focus). Lilac
#BA96F6 for links. Celadon #90CEA8 = all good on autopilot. Óxido #DB6D63 = emergency only, always with an
icon and a word. Marcellus (regular only) for titles, wordmark and big numbers; Manrope for everything else.
Radii 10/12/14/16px, pill chips. Glow only as a message (red = emergency, gold = your turn, purple = James
has it). Logo: pearl arch with a gold door, wordmark "Larium" (capital L). Spanish (Mexico), tú. No emojis,
no robot or sparkle icons, no purple buttons, no pure black.

Layout, top to bottom:
1. Top bar: a floating frosted pill. Left: logo mark + "Larium". Right: only a bell icon with a small gold
   dot (alerts). No avatar (it lives in the Perfil tab).
2. Greeting line in Marcellus 28px: "Buenas noches, Ilse". Under it one Lilac Mist line that sums up the
   state: "1 urgente · 1 te necesita · 2 propiedades con huéspedes", and under that one quieter Lilac Mist
   line: "Esta semana James respondió 47 mensajes y te ahorró 6 h." No stat tiles on this screen.
3. "Atención" section, shown only when something needs the host: a short stack of rows, most urgent first.
   - Row 1 (Óxido border + soft red glow): warning icon, "Urgente" chip, "Daniel Ortega · Casa Jacaranda",
     "Huele a gas en la cocina", time "hace 2 min". Whole row tappable; right side: Óxido button "Ver".
   - Row 2 (gold border + soft gold glow): "Te necesita" chip, "Marina López · Loft Roma Norte",
     "Pregunta si puede llegar a las 11 am", "hace 14 min". Outline button "Responder" (the gold primary
     lives in the bottom bar).
4. "Tus propiedades" with a Lilac text link "+ Agregar propiedad" on the right. Then property cards, one per row:
   each card has a 16:9 photo (Mexican architecture at dusk, one warm light), the home's name (Manrope 17
   semibold), one plain status line, and one small text action "Abrir" (same on every card; the whole card
   is tappable and opens the home's panel with its details, reservations, chat history and guest link).
   The state colour washes the WHOLE card (dark, translucent, still frosted), not just the outline. On the
   photo a small "1 chat" chip; under the name one chip per active guest (round initial + first name),
   coloured like the card's state. Card states:
   - Casa Jacaranda: red border glow, chip "Urgente", line "Daniel escribió: huele a gas".
   - Loft Roma Norte: gold border glow, chip "Te necesita", line "Marina espera tu respuesta".
   - Casita Costa: soft Amethyst glow, small writing dots, line "James está respondiendo a Emma".
   - Departamento Tulum: Celadon dot "Piloto automático", line "Huéspedes: Sofía y Tomás · 14-18 dic".
   - Casa del Lago: no glow, line "Sin huéspedes ahora", secondary outline button "Link para tu huésped".
5. Bottom navigation bar, always visible: a floating frosted-glass pill above the safe area, 4 tabs
   (icon + short label) with equal spacing: Inicio (home), Chats (chat bubbles, small gold badge "2" = chats
   that need you), Propiedades (house), Perfil (avatar "I"). Active tab: Pearl icon and label on a soft
   Amethyst pill; inactive: Lilac Mist. In the centre, one raised round Lantern Gold button (56px, Aubergine
   icon) = the one obvious next step: here a chat icon labelled "Responder" (Marina is waiting); when nobody
   needs the host it becomes "+ Nuevo link" (new guest link). This is the only gold button on the screen.
   All 5 slots must fit at 390px with nothing cut off: 5 equal-width columns, the gold button centred in
   the middle column, its label "Responder" in the same small size as the tab labels, and at least 8px of
   space between every label.

UX rules: phone first; 16px side gutters; tap targets at least 44px; everything readable at a glance; plain
Spanish; no booking ids, no technical words; the most urgent thing is always at the top.
```

**B. Desktop (1440 x 900):** after A, prompt:

```
Now the desktop version (1440 x 900) of the same Larium dashboard, same content and style.
1. Navigation: a slim left sidebar (frosted glass, full height) instead of the bottom bar: logo mark +
   "Larium" at the top, then one Lantern Gold button "+ Nuevo link" (new guest link), then 4 items with icon +
   label: Inicio (active, soft Amethyst pill), Chats (gold badge "2"), Propiedades, Perfil (avatar "I").
   No top bar pill; only the bell at the top right of the content.
2. Content max width about 1200px, centred in the space right of the sidebar. Greeting, summary line and the
   quiet line "Esta semana James respondió 47 mensajes y te ahorró 6 h." No stat tiles.
3. The "Atención" rows span the width: the urgent row keeps its Óxido "Ver" button, "Responder" is an outline
   button. Exactly one gold button on screen (the sidebar one).
4. Property cards in a 3-column grid (photo on top), every card with the same text action "Abrir", and a
   dashed "Agregar propiedad" card at the end.
```

**C. Light theme: SKIPPED (founder, 2026-12-17).** Stitch's flat Bone light theme lost the app's current
light look (whole-card colour wash). The build uses the same layout as the dark screens with the app's
existing light style. Old prompt kept for
reference only: "Same screen in the light theme: Bone #F4ECE0 page, Bone Light
#FCF8F1 glass cards (white 76% to 62%), Aubergine Ink #1B102C text, Dusk Violet #5E4D75 secondary, Deep Amethyst
#6235AF for James and links, Deep Celadon #2E6A4C, deep Óxido #A6382E. Gold only as button/chip fill, never
gold text. Hairlines instead of most glow; keep the glows tighter. Keep the layout, navigation and content
exactly the same." (Send it once with the desktop screen selected, once with the phone screen.)

---

## Screen 2: Live chat with a guest (host side)

**A. Phone (390 x 844), full page**

```
Use the exact style of the Larium Dashboard screen. Design the screen where the host reads and answers one
guest conversation. James (the AI butler) normally answers; the host can take over the chat and hand it back.

Brand (Larium): dark theme, Aubergine #160C24 page, frosted Plum Glass #25153C glass, Pearl #F4EFF8 text,
Lilac Mist #BCA9D5 secondary. Lantern Gold #F4B64C = a person is needed / next step, one gold button per view.
Amethyst #AB81F2 = James. Celadon #90CEA8 = autopilot OK. Óxido #DB6D63 = emergency only, with icon + word.
Marcellus for titles, Manrope for the rest. Radii 10/12/14/16px. No emojis, no robot icons.

Content:
1. Header (one pattern for every window): back arrow (left), then the guest's name as the title in
   Marcellus 19px: "Marina López". Under it one quiet 12px Lilac Mist line: "Loft Roma Norte · 12–15 dic"
   (the dates are tappable to edit the stay). Right: a ⋮ menu. A hairline under the header.
2. An "open issue" strip, one row only, gold outline + soft gold glow: bell icon, "Te necesita: James no
   sabía si puede llegar temprano". Right side: secondary button "Resolver".
3. A mode switch (segmented control, two options): "Responde James" | "Respondo yo". Currently
   "Respondo yo" is selected (gold text on the selected segment). Caption above it: "Quién contesta".
4. Messages (the main area, at least half the screen):
   - Guest bubble (frosted Plum Glass, left): "Hola! Llegamos a CDMX a las 9 am, ¿podemos entrar a las 11?"
   - James bubble (solid Amethyst #AB81F2, Aubergine text, right side, label "James"): "¡Hola Marina! Le
     pregunto a Ilse y te aviso en cuanto me responda."
   - System line, centred, small Lilac Mist: "Ilse tomó el chat · 10:42"
   - Host bubble (solid Pearl, Aubergine text, right): "Hola Marina, sí, a las 11 está lista. ¡Bienvenidos!"
   Timestamps small and quiet.
5. Input bar at the bottom, always visible above the keyboard: a rounded text field "Escribe a Marina…",
   a mic icon, and a round gold send button (this is the one gold action).

Also design two state variants of this same screen:
- "Responde James" (autopilot): no open-issue strip, mode switch on "Responde James", a soft Amethyst glow
  around the message area edge, James's writing dots at the bottom, the input shows "Escribe para tomar el chat".
- Emergency: the strip is Óxido with a warning icon: "Urgente: Daniel reporta olor a gas", an Óxido button
  "Llamar a Daniel" and a secondary "Resolver". James's last message told the guest to check the stove and
  recommended calling 911.

Navigation: no bottom bar on this screen (a full-screen chat needs the room for messages and the keyboard);
the back arrow returns to where the host came from.

UX rules: the reply box is never hidden; on a phone with the keyboard open the messages still get at least
30% of the screen; one gold action per state; plain words, never error codes.
```

**B. Desktop (1440 x 900):** "Desktop version of the Larium live chat as a centred glass window (max 1200px)
over the dimmed dashboard: conversation on the left two thirds, a right side panel with 'Quién contesta' (mode
switch), the open issue box, 'Links para Marina' (copy buttons for WhatsApp, Telegram and web chat) and the
stay dates. ✕ top right. Same three states."

---

## Screen 3: Property panel (one home's details)

**A. Phone (390 x 844), a full page inside the Propiedades tab**

```
Use the exact style of the Larium Dashboard screen. Design the page that opens when the host taps a home
(its "Abrir" action). It shows how well James knows this home, lets the host teach him more, and holds every
action for this home: guest link, reservations, chat history, files, delete.

Brand (Larium): dark theme, Aubergine #160C24, frosted Plum Glass #25153C, Pearl #F4EFF8 text, Lilac Mist
#BCA9D5 secondary. Lantern Gold #F4B64C = next step, one gold button. Amethyst #AB81F2 = James. Celadon
#90CEA8 = OK. Óxido #DB6D63 = failed only. Marcellus for titles, Manrope for the rest. No emojis.

Content:
1. Header: photo strip of the home (dusk architecture) with the name over a dark gradient: "Casita Costa"
   (Marcellus), quiet line "Puerto Escondido · Entrenado el 10 dic". Back arrow on the left, ⋮ on the right
   (menu: "Cambiar link de Airbnb", "Volver a entrenar", "Eliminar propiedad" in Óxido).
2. A row of 3 quick actions under the header (outline pills with icon): "Link para tu huésped",
   "Reservas" (calendar: current and upcoming stays), "Historial" (past chats of this home).
3. Tabs: "Resumen" | "Conocimiento" | "Archivos". Show "Resumen":
   - "Lo que James sabe" card: a calm progress meter "James conoce bien esta propiedad" with 6 topic rows,
     each with a Celadon check or a gold dot: Llegada y llaves ✓, WiFi ✓, Reglas de la casa ✓,
     Alberca y seguridad ✓, Estacionamiento (gold dot: "Falta"), Recomendaciones locales ✓.
   - "Cómo te ven tus huéspedes": "Casita Costa" with a small "Cambiar" link.
   - "Idioma de bienvenida": Español, with "también en inglés" toggle.
   - Activity: "38 respuestas esta semana · 2 veces te necesitó".
   - A secondary text link at the end: "Enséñale algo nuevo a James".
4. Variant "Conocimiento" tab: a text box "Cuéntale algo a James sobre esta casa…" with a secondary "Agregar"
   button; a folded row "Aprendido de chats · 2 por revisar" (gold count); a folded row "Pregúntale a James"
   to test answers.
5. Variant "Archivos" tab: the uploaded notes as rows (name, type, date, ✕), a drop zone "Agregar archivos",
   and a secondary button "Volver a entrenar" (shown only when files changed).
6. Bottom navigation bar, same as the Dashboard (Inicio, Chats with gold badge "2", gold centre button,
   Propiedades, Perfil), with Propiedades active. The gold centre button here is "+ Nuevo link" for this
   home; it is the only gold button on the page.

UX rules: show only what the host needs to act; no ids, JSON or technical words; one gold button; destructive
"Eliminar propiedad" lives only in the ⋮ menu.
```

**B. Desktop:** "Desktop version: the same page in the main content area, with the left sidebar from the
Dashboard (Propiedades active, gold '+ Nuevo link' at the top). Header photo strip across the top, quick
actions under it, tabs below, content max 1200px."

---

## Screen 4: Guest chat (the guest's phone)

```
Design the chat screen a vacation-rental guest sees when they open the link their host sent them. They are
a traveller, often tired, sometimes not Mexican; it must feel welcoming, safe and instant, and work with one
thumb. The assistant is James, a calm, polite butler for the home.

Brand (Larium): dark theme, Aubergine #160C24, frosted Plum Glass #25153C, Pearl #F4EFF8 text, Lilac Mist
#BCA9D5 secondary. Amethyst #AB81F2 = James's bubbles (Aubergine text). Lantern Gold #F4B64C = the send
button and "a person is coming" states. Óxido #DB6D63 = emergency or failed only, with icon + word.
Marcellus for the home's name, Manrope for the rest. No emojis in the UI, no robot icons.

Phone 390 x 844:
1. Header: small lit-door logo mark, the home's name "Casita Costa" (Marcellus 19px), quiet line
   "Tu estancia · 14–18 dic". No menu clutter.
2. James's welcome (Amethyst bubble, label "James"): "¡Hola Sofía! Bienvenida a Casita Costa. Soy James y
   estoy aquí para lo que necesites durante tu estancia: llegada, WiFi, la casa o recomendaciones."
3. Three quick-question chips under the welcome (outline pills): "¿Cuál es el WiFi?", "¿A qué hora es la
   salida?", "¿Dónde estaciono?"
4. A guest bubble (frosted glass, right): "¿Cuál es la clave del WiFi?" and James's answer with the network
   name and password in a small copyable block.
5. Input bar: text field "Escribe tu mensaje…", attach-photo icon, mic icon, round gold send button.

Also two variants:
- Host alerted: after a guest reports a problem, a calm system line "Avisé a tu anfitriona, Ilse. Te escribe
  en cuanto pueda." with a small gold lantern icon. Never say the host is already here.
- Message not sent: the last guest bubble shows a small Óxido icon and "No se envió · Toca para reintentar".

Navigation: no bottom bar and no host menus; the guest only ever sees this one chat.

UX rules: one thumb, large targets, the input never hidden, plain friendly Spanish; also works in English.
```

---

## Screen 5: Add a home and train James

```
Use the exact style of the Larium Dashboard screen. Design the flow where a host adds a new home and James
learns it (about 2 minutes). Three phone screens (390 x 844):

Brand (Larium): dark theme, Aubergine #160C24, frosted Plum Glass #25153C, Pearl #F4EFF8 text, Lilac Mist
#BCA9D5 secondary. Lantern Gold #F4B64C = next step, one gold button per screen. Amethyst #AB81F2 = James.
Celadon #90CEA8 = done/OK. Óxido #DB6D63 = failed only. Marcellus titles, Manrope rest. No emojis.

1. "Agrega tu propiedad": title, one Lilac Mist line "James aprende tu propiedad con tu anuncio de Airbnb y tus notas."
   Fields: "Link de Airbnb" (with paste button), "Nombre para ti (solo tú lo ves)". A drop zone "Sube tus
   notas: manual de la casa, reglas, capturas (PDF, fotos, audio)" with 2 files already added as small rows
   (name, size, ✕). Sticky bottom bar: gold button "Entrenar". If the Airbnb link is empty the button
   is disabled with the line "Pega el link de Airbnb para empezar".
2. Training: a calm progress screen, not a spinner. Steps with checks: "Leyendo tu anuncio ✓", "Leyendo tus
   notas (2 de 3)…", "Revisando que todo coincida", "Listo". A note "Puedes salir; te avisamos cuando
   termine." Secondary button "Seguir en segundo plano".
3. Done: title "James ya conoce Casita Costa". Summary of what he learned (topic rows with checks), one gold
   question card if something conflicts ("Tu anuncio dice salida 11:00 y tus notas 12:00. ¿Cuál es?" with
   two choices). Gold button "Enviar link a un huésped" (if no conflict) or "Guardar respuesta" (if one).

Navigation: these three screens are a focused flow, so no bottom bar; a back arrow top left and a quiet
"Cancelar" top right. Screen 2 (training) shows a small "Ir al inicio" link instead, since training keeps going.
After screen 3 the host lands back on Inicio with the bottom bar.
```

---

## Screen 6: New guest link

```
Use the exact style of the Larium Dashboard screen. Design the window a host uses to create a chat link for
a guest and send it. Phone 390 x 844, as a bottom sheet.

Brand (Larium): dark theme, Aubergine #160C24, frosted Plum Glass #25153C, Pearl #F4EFF8 text, Lilac Mist
#BCA9D5 secondary. Lantern Gold #F4B64C = next step, one gold button. Manrope; Marcellus for the title.

It opens from the gold centre button of the bottom bar (or the sidebar on desktop), sliding up over the
dimmed current screen; the bar stays behind the dim and is not usable while the sheet is open. A grab handle
and ✕ at the top.

1. Form: title "Nuevo link para tu huésped". First field "Propiedad" (a picker, pre-selected "Casita Costa"
   when opened from that home's page). Then "Nombre del huésped",
   "Llegada" and "Salida" (tap opens a calendar; times pre-filled 15:00 and 11:00 from the listing),
   a text link "Agregar fechas después". Gold button "Crear link".
2. Ready: title "Listo para Sofía". Three share rows, each with an icon, a label and a gold-outline "Copiar"
   button: WhatsApp, Telegram, Chat web. One gold primary button "Compartir por WhatsApp". A quiet line:
   "James contesta por el que use Sofía."
```

---

## Screen 7: Profile, alerts and language

```
Use the exact style of the Larium Dashboard screen. Design the host's settings screen. Phone 390 x 844.

Brand (Larium): dark theme, Aubergine #160C24, frosted Plum Glass #25153C, Pearl #F4EFF8 text, Lilac Mist
#BCA9D5 secondary. Lantern Gold #F4B64C = next step, one gold button. Celadon #90CEA8 = connected/OK.
Marcellus titles, Manrope rest. No emojis.

Sections as glass cards:
1. "Tu perfil": avatar, name "Ilse Martínez", "Cómo te llama James con tus huéspedes: Ilse".
1b. "James en números": 4 compact stats in a 2x2 grid, Marcellus number + Manrope caption: "596"
   Respuestas de James, "29.8 h" Horas ahorradas, "81%" En piloto automático, "160" Huéspedes atendidos
   (all-time totals), with a quiet line "Desde que empezaste".
2. "Idioma de la app": a segmented control "Español | English" (Español selected). Quiet line: "Más idiomas
   pronto." (design it so 4-6 languages fit later as a list).
3. "Cómo te avisamos": rows with switches and status: "Notificaciones en este dispositivo" (Celadon "Activas"),
   "Telegram" (Celadon "Conectado"), "Correo" (ilse@…), "WhatsApp" (gold-outline "Conectar"). Each row one
   line of help.
4. "Cuenta": "Cambiar contraseña", "Cerrar sesión", and a quiet Óxido text link "Eliminar mi cuenta".
Sticky gold "Guardar" appears just above the bar only when something changed (while it shows, the bar's
centre button turns to a quiet outline, so there is still one gold button).
Bottom navigation bar, same as the Dashboard (Inicio, Chats with gold badge "2", gold centre button,
Propiedades, Perfil), with Perfil active.
```

**B. Desktop:** "Desktop version: the same cards in a 2-column layout in the main content area, with the
left sidebar from the Dashboard (Perfil active)."

---

## Screen 8: Sign in and first run

```
Use the exact style of the Larium Dashboard screen. Two phone screens (390 x 844).

Brand (Larium): dark theme, Aubergine #160C24 with the soft ambient glow, frosted Plum Glass #25153C card,
Pearl #F4EFF8 text, Lilac Mist #BCA9D5 secondary, Lantern Gold #F4B64C primary button. Logo: pearl arch with a
gold door + "Larium" in Marcellus. No emojis.

1. Sign in: logo and wordmark centred above a glass card. Fields "Correo" and "Contraseña" (show/hide eye),
   gold "Entrar", Lilac links "¿Olvidaste tu contraseña?" and "Crear cuenta". A small "Español | English"
   switch at the top right. Errors appear under the field in plain words. No bottom bar on sign in.
2. First run (no homes yet): greeting "Bienvenida, Ilse", one sentence "Agrega tu primera propiedad y James
   empezará a atender a tus huéspedes.", a glass card illustrating the 3 steps (Agrega tu propiedad · James
   aprende · Envía el link), gold "Agregar mi primera propiedad". The bottom navigation bar from the Dashboard is shown (Inicio
   active), but its centre button is a quiet outline "+ Propiedad" so the card's button stays the one gold.
```

---

## Screen 9: Chats tab (all conversations)

```
Use the exact style of the Larium Dashboard screen. Design the "Chats" tab: every guest conversation across
all homes, so the host can find any chat in seconds. Phone 390 x 844.

Brand (Larium): dark theme, Aubergine #160C24, frosted Plum Glass #25153C, Pearl #F4EFF8 text, Lilac Mist
#BCA9D5 secondary. Lantern Gold #F4B64C = a person is needed. Amethyst #AB81F2 = James. Celadon #90CEA8 =
autopilot OK. Óxido #DB6D63 = emergency only, with icon + word. Marcellus titles, Manrope rest. No emojis.

1. Title "Chats" (Marcellus 28) and a search field "Busca un huésped o propiedad".
2. Filter chips: "Te necesitan (2)" (gold outline), "Activos", "Pasados" (past stays = chat history).
   "Todos" selected.
3. Rows (glass list, one per conversation): guest name, home name, last message preview (1 line), time, and
   a small status: Óxido "Urgente" chip / gold "Te necesita" chip / Amethyst writing dots "James responde" /
   Celadon dot "Piloto automático". Rows that need the host come first. Example rows: Daniel Ortega · Casa
   Jacaranda (Urgente); Marina López · Loft Roma Norte (Te necesita); Emma Ruiz · Casita Costa (James
   responde); Sofía y Tomás · Departamento Tulum (Piloto automático); Carlos Vega · Casa del Lago (Pasado, dimmed).
4. Empty state for "Te necesitan": "Nadie te necesita ahora. James tiene todo bajo control."
5. Bottom navigation bar, same as the Dashboard, with Chats active; the gold centre button is "Responder"
   (opens the most urgent chat).
```

**B. Desktop:** "Desktop version: a two-pane inbox in the main content area with the Dashboard's left sidebar
(Chats active): the list on the left (380px), the selected conversation (Screen 2 layout) on the right."

---

## Screen 10: Propiedades tab (all homes, incl. training states)

```
Use the exact style of the Larium Dashboard screen. Design the "Propiedades" tab: every home the host has,
including homes James is still learning or that need a fix. Phone 390 x 844.

Brand (Larium): dark theme, Aubergine #160C24, frosted Plum Glass #25153C, Pearl #F4EFF8 text, Lilac Mist
#BCA9D5 secondary. Lantern Gold #F4B64C = next step. Amethyst #AB81F2 = James. Celadon #90CEA8 = OK.
Óxido #DB6D63 = failed only, with icon + word. Marcellus titles, Manrope rest. No emojis.

1. Title "Propiedades" (Marcellus 28) with a Lilac text link "+ Agregar propiedad" on the right.
2. Compact rows (small square photo left, name, one status line, chevron right; whole row opens the home's
   page). Show every state a home can be in:
   - Casita Costa: Celadon dot "Lista · James la conoce bien".
   - Departamento Tulum: Celadon dot "Lista · huéspedes 14–18 dic".
   - Casa Nueva: small Amethyst progress ring "James está aprendiendo… 2 de 3 notas" and a quiet ✕ "Cancelar".
   - Loft Roma Norte: gold dot "Revisa 1 respuesta" (a conflict James needs the host to settle), text action
     "Revisar".
   - Casa del Mar: gold dot "El entrenamiento se detuvo", text action "Continuar", quiet ✕ "Eliminar".
   - Casa Jacaranda: Óxido icon + "No pudimos leer tu anuncio", text action "Reintentar".
3. Bottom navigation bar, same as the Dashboard, with Propiedades active; the gold centre button is
   "+ Nuevo link".
```

**B. Desktop:** "Desktop version: the same list as a 2-column grid of compact cards in the main content area,
with the Dashboard's left sidebar (Propiedades active)."

---

## Review checklist (each screen, before you pick it)

- [ ] Exactly one gold button, and it's the next step.
- [ ] Gold only means "a person is needed / next step"; red only with an icon and a word; purple only for James.
- [ ] The most urgent thing is the first thing you see.
- [ ] Phone: nothing important needs scrolling; targets look thumb-sized; the input/primary action is reachable.
- [ ] No technical words, ids or codes. Spanish reads natural (tú), and a longer English/Spanish label still fits.
- [ ] Glass looks frosted, not flat grey; text on glass is easy to read.
- [ ] No emojis, robot icons, purple buttons, neon, or a monogram.
- [ ] Empty, loading and error states exist where the screen has data.

---

## Already decided in the live app: Stitch must not reset these

Stitch is for layout and navigation only. These were decided and built in B3b/B3c (`4eca3a3`, `14d7057`)
and the build keeps them whatever a Stitch screen shows:
- **Whole-card state colour**, not an outline: the full card is washed in its state colour, with this
  priority: red (urgent) > amber/gold (needs you) > green (a guest is inside a confirmed stay = the home is in
  use) > messaged > neutral. Purple only on the pills while a guest waits ~30 s for James.
- **Guest chips on the card:** each active guest shows as a small chip with their initial and name, and a
  "N chat(s)" badge on the photo, so you see at a glance who is talking to James in that home.
- **Light theme = the one in the app today** (frosted, rich cards with the coloured wash), not Stitch's
  flat Bone version. Skip Stitch's light theme; I build it from the app's current light palette.
- Window headers: one title + one quiet line (DESIGN.md "Windows", LOCKED).

**Card fix prompt (dark screens, phone or desktop):** "Change the property cards: instead of a thin coloured
outline, wash the whole card in its state colour (dark, translucent, still frosted): Casa Jacaranda deep red,
Loft Roma Norte deep amber, Departamento Tulum deep green (a guest is staying), Casita Costa neutral with
purple pills, Casa del Lago neutral. On the photo, a small chip '1 chat'. Under the name, one chip per active
guest: a round initial + first name (e.g. 'D Daniel', 'M Marina', 'S Sofía'), coloured like the card's state.
Keep 'Abrir' and everything else."

---

## Founder decisions during the Stitch session (2026-12-17)

- Stitch project set up: DESIGN.stitch.md + brand-reference-sheet + both webapp-mockup images uploaded; Screen 1 A generated ('Larium — Inicio').
- Founder: first result copied the reference images too closely and does not feel like an app. Wants a **native-app feel with a bottom navigation bar** and **one obvious action in that bar** (like the founder's own older mockup: tabs Dashboard / Triage / Alfred / Knowledge with a floating action).
- Proposed bar: frosted floating pill, 4 tabs Inicio / Conversaciones (gold badge = chats that need you) / Propiedades / Perfil, plus one raised round gold centre button = the next step ('Nuevo link' by default; 'Responder' to the most urgent chat when someone needs the host). Reference images = style only, not layout.
- Applies to every screen prompt: add the bottom bar to all main screens (not to full-screen chat or sheets).
- Founder: stats are too big and read as the highlight. Decision: **stats move off the home screen into Perfil** (a 'Lo que James hizo por ti' card); the home keeps only one quiet line under the greeting ('Esta semana James respondió 47 mensajes y te ahorró 6 h'), so the value stays visible without competing with what needs the host.
- Feature coverage check against today's app (property card: + Guest, Details, Reservations, Chat History, Resume/Re-ingest/Resolve conflicts, cancel+delete; menu: Profile, Logout, New guest link): Details/Reservas/Historial/link now live on the home's page (Screen 3); training states on the Propiedades tab (Screen 10); chat history on the Chats tab "Pasados" filter (Screen 9). Every prompt now states its navigation explicitly (bar, sidebar, or why none).
- Stats card name: **"James en números"** (founder pick for now; the stats are all-time, not weekly, so "Tu semana con James" was wrong).
- Words: always **"este dispositivo"**, never "este teléfono" (hosts open the app on tablet, laptop or PC too). Founder has asked this several times.
- Guest chat: James must answer the WiFi question before the failed message (Stitch dropped it).
- Stitch screens are Spanish-only inspiration; the build ships every text in English and Spanish via the i18n plan.
- Tab "Conversaciones" renamed **"Chats"** (the bar overflowed at 390px, "Perfil" was cut off).
- Desktop: bottom bar becomes a **left sidebar** with the gold "+ Nuevo link" at the top; no top bar pill. Card actions all say **"Abrir"**.
- Screen 1 A and B prompts above rewritten to the final version (2026-12-17). For Stitch screens already generated from the old prompt, send the short fix prompt instead of regenerating:
  - Phone bar fix: "Fix the bottom bar spacing: 5 equal-width columns, the gold button centred in the middle column, its label 'Responder' in the same small size as the other tab labels, and at least 8px between every label. Nothing touches or is cut off. Keep everything else."
  - Desktop fix: "Update this desktop dashboard to match the phone version: 1) slim left frosted sidebar with logo, a gold '+ Nuevo link' button, then Inicio (active), Chats (gold badge 2), Propiedades, Perfil; remove the top bar pill, keep only the bell top right. 2) Remove the 4 stat tiles; under the greeting one quiet Lilac Mist line 'Esta semana James respondió 47 mensajes y te ahorró 6 h.' 3) 'Responder' in Atención becomes an outline button (urgent 'Ver' stays Óxido); exactly one gold button. 4) Every property card action says 'Abrir'. Keep everything else."
