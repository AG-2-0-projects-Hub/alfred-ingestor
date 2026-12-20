import { chromium, type BrowserContext, type Locator, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, openTab, qaHost, recorder, semantics, screenText, VP, closeWindow, openProfileSection } from '../lib/playwright-helpers.ts';
import { fakeDashboard, at, type FakeData } from '../lib/fake-dashboard.ts';
import { chroma, family, pixelAt, pixels, strongest, type Box, type Family } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// T2 — guest-states-01
// Layer 2 (Playwright). The dashboard's guest colours (B3b): one colour per meaning, on the guest
// pill (Chats tab since R3) AND on the property row (Properties tab), in both themes:
//   red = emergency · amber = needs you · purple = Alfred is active (30 s) · green = in their stay
//   or has written · muted = nothing yet.
// Colour is never the only signal: each pill also says its state in its accessible name.
// The background's spots move on every load (B3c): every theme also asserts muted text >= 4.5:1.
//   1. invented rows (nothing written): every state, dark then light, read from the real pixels;
//   2. the purple clears by itself after 30 s (no realtime event: the poll seeded it), the dots
//      go with it, and flipping the theme in place keeps every colour right;
//   3. live: a real guest writes, Alfred answers over realtime: the pill goes purple with the dots,
//      then back to its stay colour. Throwaway guest QA-T2-… on the QA property, archived after.

const PROP = 'aebab5c1-4cf4-4e1d-a3d1-f7c4bc11ff2f'; // QA host's trained property (staging)
const P = (n: number) => `00000000-0000-4000-8000-0000000000d${n}`;
const stay = { check_in: at(-1), check_out: at(2), stay_timezone: 'UTC' };

const data: FakeData = {
  properties: [
    { id: P(1), name: 'QA T2 Roja', status: 'Trained', master: true },
    { id: P(2), name: 'QA T2 Ambar', status: 'Trained', master: true },
    { id: P(3), name: 'QA T2 Verde', status: 'Trained', master: true },
    { id: P(4), name: 'QA T2 Estancia', status: 'Trained', master: true },
    { id: P(5), name: 'QA T2 Mensaje', status: 'Trained', master: true },
    { id: P(6), name: 'QA T2 Tranquila', status: 'Trained', master: true },
    { id: P(7), name: 'QA T2 Orden', status: 'Trained', master: true },
  ],
  guests: [
    { property_id: P(1), booking_id: 'b1', name: 'Rojo Guest', ...stay },
    { property_id: P(2), booking_id: 'b2', name: 'Ambar Guest', ...stay },
    { property_id: P(3), booking_id: 'b3', name: 'Verde Guest', ...stay },
    { property_id: P(4), booking_id: 'b4', name: 'Estancia Guest', ...stay },
    { property_id: P(5), booking_id: 'b5', name: 'Mensaje Guest' },
    { property_id: P(6), booking_id: 'b6', name: 'Quiet Guest' },
    { property_id: P(7), booking_id: 'b7a', name: 'Orden Viejo' },
    { property_id: P(7), booking_id: 'b7b', name: 'Orden Medio' },
    { property_id: P(7), booking_id: 'b7c', name: 'Orden Nuevo' },
  ],
  conversations: [
    { id: 'c1', property_id: P(1), booking_id: 'b1', requires_attention: true, escalation_reason: 'emergency_fire', has_guest_message: true },
    { id: 'c2', property_id: P(2), booking_id: 'b2', requires_attention: true, escalation_reason: 'unknown_question', has_guest_message: true },
    { id: 'c3', property_id: P(3), booking_id: 'b3', has_guest_message: true },
    { id: 'c4', property_id: P(4), booking_id: 'b4', has_guest_message: false },
    { id: 'c5', property_id: P(5), booking_id: 'b5', has_guest_message: true },
    { id: 'c6', property_id: P(6), booking_id: 'b6', has_guest_message: false },
    // Three chats in one bucket (has written), handed over in a different order on every request.
    { id: 'c7a', property_id: P(7), booking_id: 'b7a', has_guest_message: true, last_message_at: at(-3, 8) },
    { id: 'c7b', property_id: P(7), booking_id: 'b7b', has_guest_message: true, last_message_at: at(-2, 8) },
    { id: 'c7c', property_id: P(7), booking_id: 'b7c', has_guest_message: true, last_message_at: at(-1, 8) },
  ],
  rotate: true,
  messages: [{ conversation_id: 'c3', sender_type: 'guest', secondsAgo: 2 }],
};

// What each guest must look like. `label` is the pill's own words; the families are pixels.
type Want = { property: string; guest: string; label: string; pill: Family; fill: Family; edge: Family | 'neutral' };
const WANT: Want[] = [
  { property: 'QA T2 Roja', guest: 'Rojo Guest', label: 'Emergency', pill: 'red', fill: 'red', edge: 'red' },
  { property: 'QA T2 Ambar', guest: 'Ambar Guest', label: 'Needs you', pill: 'amber', fill: 'amber', edge: 'amber' },
  { property: 'QA T2 Verde', guest: 'Verde Guest', label: 'Sebastian is active', pill: 'purple', fill: 'green', edge: 'green' },
  { property: 'QA T2 Estancia', guest: 'Estancia Guest', label: 'Staying now', pill: 'green', fill: 'green', edge: 'green' },
  { property: 'QA T2 Mensaje', guest: 'Mensaje Guest', label: 'Has written', pill: 'green', fill: 'plain', edge: 'green' },
  { property: 'QA T2 Tranquila', guest: 'Quiet Guest', label: 'No messages yet', pill: 'plain', fill: 'plain', edge: 'neutral' },
];

export async function runT2(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'guest-states-01';
  const name = 'T2: One colour per guest state on pill and card, purple lasts 30 s, both themes';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
  const setTheme = (ctx: BrowserContext, theme: string) =>
    ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true')` });

  // Every sampled spot, per theme and tab, to save a picture with them marked.
  const marks: Record<string, { x: number; y: number }[]> = {};
  const mark = (key: string, x: number, y: number) => (marks[key] ??= []).push({ x, y });
  const markedShot = async (p: Page, theme: string) => {
    for (const tab of ['chats', 'properties'] as const) {
      await openTab(p, tab);
      await p.evaluate(`for (const m of ${JSON.stringify(marks[`${theme} ${tab}`] ?? [])}) {
        const d = document.createElement('div'); d.className = 'qa-mark';
        d.style.cssText = 'position:fixed;z-index:99999;pointer-events:none;width:7px;height:7px;border:1px solid #00e5ff;left:' + (m.x - 4) + 'px;top:' + (m.y - 4) + 'px';
        document.body.appendChild(d); }`);
      await shot(p, `samples-${theme}-${tab}`);
      await p.evaluate(`document.querySelectorAll('.qa-mark').forEach((d) => d.remove())`);
    }
  };

  // The words in the guest's pill (Chats tab) and its outline, then the row's fill and rim (Properties).
  const read = async (p: Page, w: Want, theme: string, { skipPill = false } = {}) => {
    await openTab(p, 'chats');
    const pill = p.getByRole('button', { name: new RegExp(w.guest) }).first();
    const pb = await pill.boundingBox();
    check(`${theme} ${w.guest}: found the pill`, !!pb);
    if (!pb) return;
    const said = await nameOf(pill);
    check(`${theme} ${w.guest}: says "${w.label}"`, said.includes(w.label), said.slice(0, 60));
    // The pill is its own element, and the home's name is read beside it, not inside it.
    check(`${theme} ${w.guest}: the pill does not carry the home's name`, !said.includes(w.property), said.slice(0, 80));
    check(`${theme} ${w.guest}: the home's name is still on the Chats tab`, (await screenText(p)).includes(w.property));
    // Outline: the strongest pixel in a thin strip across the pill's top edge (inside its 3 px margin).
    // Read again right before sampling: the pill can still move after the tab switch.
    const now = (await pill.boundingBox()) ?? pb;
    const outPx = await strongest(p, { x: now.x + now.width / 2 - 20, y: now.y, width: 40, height: 9 });
    mark(`${theme} chats`, now.x + now.width / 2, now.y + 4);
    const outline = family(outPx, 28);
    // Only the quiet pill is 'plain': its edge is lilac ink by design, and on a plum spot it reads a faint
    // lilac (spread 30-31). The active purple spreads 85 and up, so it still fails here.
    const outOk = outline === w.pill || (w.pill === 'plain' && outline === 'purple' && chroma(outPx) < 40);
    check(`${theme} ${w.guest}: pill outline is ${w.pill}`, outOk, `${outline} ${outPx}`);
    // Row: its own rim on the left edge, and its fill just inside it. The named button starts 12 px
    // inside the row. A rim is one pixel of a partly transparent colour, so it is read from the
    // strongest pixel with a lower bar.
    await openTab(p, 'properties');
    const card = p.getByRole('button', { name: new RegExp(`^Open ${w.property}`) }).first();
    const cb = await card.boundingBox();
    check(`${theme} ${w.guest}: found the row`, !!cb);
    if (!cb) return;
    const rimPx = await strongest(p, { x: cb.x - 13, y: cb.y + 8, width: 4, height: 40 });
    mark(`${theme} properties`, cb.x - 11, cb.y + 28);
    mark(`${theme} properties`, cb.x + cb.width - 10, cb.y + cb.height + 6);
    const rim = family(rimPx, 12);
    // The neutral card's rim is a faint lilac line in light mode and white in dark: neither is a state colour.
    const rimOk = w.edge === 'neutral' ? rim === 'plain' || rim === 'purple' : rim === w.edge;
    check(`${theme} ${w.guest}: card rim is ${w.edge}`, rimOk, `${rim} ${rimPx}`);
    // Bottom right of the header, in the row's padding: the sheen whitens the left.
    const fillPx = await pixelAt(p, cb.x + cb.width - 10, cb.y + cb.height + 6);
    const fill = family(fillPx, 30);
    check(`${theme} ${w.guest}: card fill is ${w.fill}`, fill === w.fill, `${fill} ${fillPx}`);
  };

  // A button's accessible name: Flutter puts it in aria-label, or in the text when merged.
  const nameOf = async (l: Locator) =>
    ((await l.getAttribute('aria-label').catch(() => null)) ?? (await l.innerText().catch(() => ''))).replace(/\s+/g, ' ');

  // Chats in one bucket: the newest message on top, whatever order the rows arrive in.
  const orderIsNewestFirst = async (p: Page, where: string) => {
    const ys: number[] = [];
    for (const g of ['Orden Nuevo', 'Orden Medio', 'Orden Viejo']) ys.push((await p.getByRole('button', { name: new RegExp(g) }).first().boundingBox())?.y ?? -1);
    check(`${where}: newest message on top (Nuevo, Medio, Viejo)`, ys[0] > 0 && ys[0] < ys[1] && ys[1] < ys[2], ys.map(Math.round).join(' < '));
  };

  // A patch of bare page background, clear of the theme button's tooltip.
  const luminance = async (p: Page) => {
    const [r, g, b] = await pixelAt(p, 1000, 900);
    return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
  };

  // The background's spots land somewhere new on every load (B3c), so muted text must still read at 4.5:1
  // on THIS load. The text sits in a box of its own: the median pixel is the background, the pixel
  // furthest from it the solid core of a letter (the same method as T1).
  const mutedReads = async (p: Page, theme: string) => {
    const hit = p.getByText('with guests', { exact: false });
    let best: Box | null = null;
    for (let i = 0; i < (await hit.count()); i++) {
      const b = await hit.nth(i).boundingBox();
      if (b && b.width > 0 && (!best || b.width * b.height < best.width * best.height)) best = b;
    }
    if (!best) return check(`${theme}: muted text found for the contrast read`, false);
    const lum = (await pixels(p, best)).map(([r, g, b]) => {
      const [R, G, B] = [r, g, b].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; });
      return 0.2126 * R + 0.7152 * G + 0.0722 * B;
    }).sort((a, b) => a - b);
    const bg = lum[Math.floor(lum.length / 2)];
    const ink = bg < 0.2 ? lum[lum.length - 1] : lum[0];
    const value = (Math.max(ink, bg) + 0.05) / (Math.min(ink, bg) + 0.05);
    check(`${theme}: muted text on the dashboard at least 4.5:1`, value >= 4.5, value.toFixed(2));
  };

  try {
    const login = await browser.newContext({ viewport: VP });
    page = await login.newPage();
    await hydratePage(page);
    await loginAs(page);
    const session = await login.storageState();
    await login.close();

    // ── 1 + 2. Invented rows: dark (and the purple expiring), then light ──
    for (const theme of ['dark', 'light']) {
      const ctx = await browser.newContext({ viewport: { width: 1440, height: 1100 }, storageState: session });
      await setTheme(ctx, theme);
      await fakeDashboard(ctx, data);
      page = await ctx.newPage();
      await hydratePage(page);
      await semantics(page);
      const loaded = Date.now();
      await mutedReads(page, theme);
      // The pills are on the Chats tab and the rows on Properties; read() moves between them.
      // The purple one first: it only lasts 30 s from the seeded message.
      let dots = false;
      for (const w of [WANT[2], ...WANT.filter((x) => x !== WANT[2])]) {
        await read(page, w, theme);
        // The dots are looked for right after the purple card is read: the other reads take long enough
        // (screenshots at 1440x1100) for the 30 s of purple to be nearly over by the time they are done.
        if (w === WANT[2]) {
          await openTab(page, 'chats');
          dots = (await screenText(page)).includes('Sebastian is writing');
        }
      }
      await openTab(page, 'chats');
      await orderIsNewestFirst(page, `${theme} at load`);
      await shot(page, `states-${theme}`);
      await markedShot(page, theme);
      if (theme === 'dark') {
        check('dark: the writing dots show while Sebastian is active', dots);
        // The seeded message is only ever seen by the poll: no realtime event can end it, the clock does.
        let gone = false;
        // At least one look: on a slow machine the reads above alone can take 50 s.
        await openTab(page, 'chats');
        do {
          await sleep(2_000);
          gone = !(await screenText(page)).includes('Sebastian is active');
        } while (!gone && Date.now() - loaded < 60_000);
        const after = Date.now() - loaded;
        check('dark: purple ends by itself', gone, `${Math.round(after / 1000)} s after load`);
        check('dark: ... not before 15 s', after > 15_000, `${Math.round(after / 1000)} s`);
        check('dark: the dots go with it', !(await screenText(page)).includes('Sebastian is writing'));
        await openTab(page, 'chats');
        await orderIsNewestFirst(page, 'dark after several polls');
        const back = page.getByRole('button', { name: /Verde Guest/ }).first();
        check('dark: it falls back to the stay colour', (await nameOf(back)).includes('Staying now'));
        await read(page, { ...WANT[2], label: 'Staying now', pill: 'green' }, 'dark (after 30 s)');
        // The theme flipped in place: no stale colours.
        await semantics(page);
        // The theme switch moved into the Profile tab (R0); flip it there and come back to Home.
        await openProfileSection(page, 'appearance');
        await page.getByRole('button', { name: 'Light' }).or(page.getByRole('checkbox', { name: 'Light' })).first().click();
        await page.waitForTimeout(1_500);
        await closeWindow(page);
        await openTab(page, 'home');
        await page.waitForTimeout(1_000);
        await mutedReads(page, 'dark -> light in place');
        await openTab(page, 'properties');
        const flipped = await luminance(page);
        check('dark -> light in place: the page turned light', flipped > 0.6, flipped.toFixed(2));
        for (const w of WANT.filter((x) => x !== WANT[2])) await read(page, w, 'flipped to light');
        await shot(page, 'states-flipped-light');
      } else {
        check('light: the page is light', (await luminance(page)) > 0.6);
      }
      await ctx.close();
    }

    // ── 3. Live: a real message, Alfred's real answer, over realtime ──
    const host = await qaHost();
    const api = env.stagingBackend.replace(/\/$/, '');
    const guestName = `QA-T2-${Date.now().toString(36)}`;
    const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
    let booking = '';
    let conversation = '';
    try {
      const made = await host.api('/api/guests', {
        property_id: PROP, guest_name: guestName, check_in_date: day(-1), check_out_date: day(2),
        check_in_time: '15:00', check_out_time: '11:00', stay_timezone: 'America/Mexico_City',
      });
      booking = ((await made.json()) as { booking_id: string }).booking_id;
      need('live: guest created', made.ok && !!booking, String(made.status));
      conversation = ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id`)).json()) as { id: string }[])[0]?.id ?? '';
      const ctx = await browser.newContext({ viewport: { width: 1440, height: 2000 }, storageState: session });
      await setTheme(ctx, 'dark');
      page = await ctx.newPage();
      await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
      await page.waitForTimeout(8_000);
      await openTab(page, 'chats');
      const pill = () => page!.getByRole('button', { name: new RegExp(guestName) }).first();
      const said = () => nameOf(pill());
      check('live: before any message, the pill says its stay', (await said()).includes('Staying now'), (await said()).slice(0, 40));
      const sent = await fetch(`${api}/api/messages/web-incoming`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ booking_id: booking, message: 'qa-t2 hi, what time is check-out?' }),
      });
      check('live: the guest message was accepted', sent.ok, String(sent.status));
      let purple = false;
      let wrote = false;
      for (let i = 0; i < 20 && !purple; i++) {
        await sleep(1_000);
        await semantics(page);
        const s = await said();
        purple = s.includes('Sebastian is active');
        if (purple) wrote = (await screenText(page)).includes('Sebastian is writing');
      }
      check('live: the pill turned purple over realtime', purple);
      await shot(page, 'live-purple');
      // Alfred can answer between two looks, so the dots are noted, not required, on the live leg.
      notes.push(`live: writing dots ${wrote ? 'seen' : 'not caught (Sebastian answered between two looks)'}`);
      // Alfred's reply keeps it purple; 30 s after the last message it falls back.
      let back = false;
      for (let i = 0; i < 60 && !back; i++) {
        await sleep(1_000);
        back = (await said()).includes('Staying now');
      }
      check('live: purple clears on its own, back to the stay colour', back);
      await ctx.close();
    } finally {
      if (booking) {
        try {
          await host.api('/api/conversations/resolve', { booking_id: booking });
          await host.api('/api/conversations/archive', { conversation_id: conversation });
        } catch { /* cleanup is best effort */ }
      }
    }

    need('every check passed', bad.length === 0, bad.join('; '));
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/t2.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runT2().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
