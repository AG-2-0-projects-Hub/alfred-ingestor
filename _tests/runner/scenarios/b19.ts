import { chromium, type BrowserContext, type Page } from 'playwright';
import { stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, qaHost, recorder, screenText, semantics, sees, VP } from '../lib/playwright-helpers.ts';
import { pixels, type Box } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// B19 — chat-window-b3c-01
// Layer 2 (Playwright + staging data). The live-chat window after B3c, popup on the dashboard and full
// page at /chat-live, desktop and phone:
//   - the header is guest first, then ONE quiet line "property · dates"; the booking id and the
//     "Chat closes" line are gone from it (the id is in the ⋮ menu: "Copy booking id");
//   - the full page has a logo that is the way back to the dashboard: mark + word on desktop, the mark
//     alone on a phone; the dashboard popup has none (it has its own close button);
//   - on a phone the Open issue box is ONE row (the "Mode" caption stays) and the messages keep room;
//     on desktop the box is the tall one it was;
//   - light theme: the host's own bubble is a soft tint with a visible hairline, never solid ink;
//     dark keeps the solid pearl bubble;
//   - light theme: the popup is frosted glass, and muted text on it still reads at 4.5:1.
// The background's random spots are covered by T1 / T2 (muted text >= 4.5 on every load).
// Throwaway guest QA-B19-… on the QA property (staging), resolved + archived at the end.

const PROP = 'aebab5c1-4cf4-4e1d-a3d1-f7c4bc11ff2f'; // QA host's trained property (staging)
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const HOST_WORDS = 'I will check and come back to you';

// The same words the header shows: "5–7 Dec", "30 Nov–2 Dec", and the year when it is not this one.
const range = (a: string, b: string) => {
  const x = new Date(a + 'T00:00:00Z'), y = new Date(b + 'T00:00:00Z');
  const yr = x.getUTCFullYear() === new Date().getFullYear() && y.getUTCFullYear() === new Date().getFullYear() ? '' : ` ${y.getUTCFullYear()}`;
  return x.getUTCMonth() === y.getUTCMonth() && x.getUTCFullYear() === y.getUTCFullYear()
    ? `${x.getUTCDate()}–${y.getUTCDate()} ${MON[y.getUTCMonth()]}${yr}`
    : `${x.getUTCDate()} ${MON[x.getUTCMonth()]}–${y.getUTCDate()} ${MON[y.getUTCMonth()]}${yr}`;
};

const luminance = ([r, g, b]: number[]) => {
  const [R, G, B] = [r, g, b].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; });
  return 0.2126 * R + 0.7152 * G + 0.0722 * B;
};
const ratio = (a: number, b: number) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);

// Contrast of the text inside a box that holds only that text (the median pixel is the background, the
// pixel furthest from it the solid core of a letter), as T1 does it.
async function textContrast(page: Page, box: Box): Promise<number> {
  const lum = (await pixels(page, box)).map(luminance).sort((a, b) => a - b);
  const background = lum[Math.floor(lum.length / 2)];
  return ratio(background < 0.2 ? lum[lum.length - 1] : lum[0], background);
}

type R = { x: number; y: number; w: number; h: number };
// The smallest semantics node whose text holds every needle (null when none is on screen).
const rectOf = (p: Page, needles: string[]) =>
  p.evaluate((ns) => {
    let best: { x: number; y: number; w: number; h: number } | null = null;
    for (const e of Array.from(document.querySelectorAll('flt-semantics'))) {
      const text = `${e.getAttribute('aria-label') ?? ''} ${(e as HTMLElement).innerText ?? ''}`.replace(/\s+/g, ' ');
      if (!ns.every((n) => text.includes(n))) continue;
      const r = e.getBoundingClientRect();
      if (r.width && r.height && (!best || r.width * r.height < best.w * best.h)) best = { x: r.x, y: r.y, w: r.width, h: r.height };
    }
    return best;
  }, needles) as Promise<R | null>;

// The text of that same smallest node (its children's text included), in reading order.
const textOf = (p: Page, needles: string[]) =>
  p.evaluate((ns) => {
    let best = ''; let area = Infinity;
    for (const e of Array.from(document.querySelectorAll('flt-semantics'))) {
      const text = `${e.getAttribute('aria-label') ?? ''} ${(e as HTMLElement).innerText ?? ''}`.replace(/\s+/g, ' ');
      if (!ns.every((n) => text.includes(n))) continue;
      const r = e.getBoundingClientRect();
      if (r.width && r.height && r.width * r.height < area) { area = r.width * r.height; best = text; }
    }
    return best;
  }, needles) as Promise<string>;

export async function runB19(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'chat-window-b3c-01';
  const name = 'B19: Live chat window: guest-first header, logo back to the dashboard, one-row issue box on a phone, soft host bubble, frosted popup';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const host = await qaHost();
  const browser = await chromium.launch({ headless: true });
  const guestName = `QA-B19-${Date.now().toString(36)}`;
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
  const stayIn = day(3), stayOut = day(5);
  const stayText = range(stayIn, stayOut);
  let booking = '';
  let conversation = '';
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
  const flags = (f: object) => host.rest(`conversations?booking_id=eq.${booking}`, 'PATCH', f);

  // The host's bubble: its soft tint, and (light) a hairline just outside it. Reads one pixel row through
  // the middle of the bubble, from well left of it into it.
  const hostBubble = async (p: Page, where: string, theme: 'light' | 'dark') => {
    const r = await rectOf(p, [HOST_WORDS]);
    if (!r) return check(`${where}: host bubble found`, false);
    const row = await pixels(p, { x: Math.round(r.x) - 40, y: Math.round(r.y + r.h / 2), width: 60, height: 1 });
    const want = theme === 'light' ? [225, 219, 220] : [244, 239, 248];
    const close = (px: number[], c: number[], t: number) => px.every((v, i) => Math.abs(v - c[i]) <= t);
    // The bubble starts at the LAST long run of its fill (its 12 px padding): on the popup the glass
    // itself can come out as nearly the same colour (2026-12-20).
    const runs = row.map((_, i) => i).filter((i) => i > 0 && i + 8 <= row.length && !close(row[i - 1], want, 5)
      && row.slice(i, i + 8).every((px) => close(px, want, 5)));
    const first = runs.at(-1) ?? -1;
    check(`${where}: the host's bubble is the ${theme === 'light' ? 'soft tint #E1DBDC' : 'solid pearl'}`, first >= 3, `first fill pixel at ${first}`);
    if (first < 3) return;
    const outside = luminance(row[Math.max(0, first - 6)]);
    const edge = Math.min(luminance(row[first - 1]), luminance(row[first - 2]));
    const inside = luminance(want);
    if (theme === 'light') {
      check(`${where}: the bubble has a visible hairline (darker than both the fill and the glass)`, edge < inside - 0.03 && edge < outside - 0.03, `edge ${edge.toFixed(3)}, fill ${inside.toFixed(3)}, outside ${outside.toFixed(3)}`);
    } else {
      check(`${where}: no hairline on the solid bubble`, edge > inside - 0.03 || Math.abs(edge - outside) < 0.03, `edge ${edge.toFixed(3)}`);
    }
  };

  // One look at the header, on the page or in the popup. On the page the app bar is one merged semantics
  // node (guest, property · dates in reading order); the popup's header text is not in the semantics tree
  // at all (it was not before B3c either — only its buttons are), so there the guest name is not read and
  // the dates are found as their own button.
  const header = async (p: Page, where: string, opts: { logo: boolean; phone: boolean; popup?: boolean }) => {
    await semantics(p);
    const text = await screenText(p);
    if (!opts.popup) check(`${where}: guest name in the header`, text.includes(guestName));
    check(`${where}: the stay as quiet dates "${stayText}"`, text.includes(stayText));
    check(`${where}: no booking id on screen`, !text.includes(booking));
    check(`${where}: no "Chat closes" line on screen`, !text.includes('Chat closes'));
    if (opts.popup) {
      const d = await rectOf(p, [stayText]);
      check(`${where}: the dates sit in the header band`, !!d && d.y < 170, d ? `dates y ${Math.round(d.y)}` : 'not found');
    } else {
      const bar = await textOf(p, [guestName, stayText]);
      const i = bar.indexOf(guestName), j = bar.indexOf(stayText);
      check(`${where}: reading order is guest, then the dates`, i >= 0 && j > i, bar.slice(0, 120));
      // The dates are their own button, under the guest name (the property line).
      const g = await rectOf(p, [guestName]);
      const d = await rectOf(p, [stayText]);
      check(`${where}: the dates button sits under the guest name`, !!g && !!d && d.y >= g.y + g.h - 4, g && d ? `guest y ${Math.round(g.y)}, dates y ${Math.round(d.y)}` : 'not found');
    }
    const logo = await rectOf(p, ['Back to dashboard']);
    if (opts.logo) {
      check(`${where}: logo "Back to dashboard" is there`, !!logo);
      if (logo) {
        if (opts.phone) check(`${where}: phone logo is the mark alone`, logo.w <= 64 && logo.w >= 44, `${Math.round(logo.w)} px wide`);
        else check(`${where}: desktop logo is mark + word`, logo.w >= 100, `${Math.round(logo.w)} px wide`);
        check(`${where}: logo is at least 44 px tall`, logo.h >= 44, `${Math.round(logo.h)} px`);
      }
    } else {
      check(`${where}: no logo in the popup`, !logo);
    }
  };

  try {
    const made = await host.api('/api/guests', {
      property_id: PROP, guest_name: guestName, check_in_date: stayIn, check_out_date: stayOut,
      check_in_time: '15:00', check_out_time: '11:00', stay_timezone: 'America/Mexico_City',
    });
    booking = ((await made.json()) as { booking_id: string }).booking_id;
    need('guest created', made.ok && !!booking, String(made.status));
    conversation = ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id`)).json()) as { id: string }[])[0]?.id ?? '';
    await flags({ mode: 'intervene', requires_attention: true, escalation_reason: 'unknown_question' });
    await host.api('/api/messages/host-send', { conversation_id: conversation, message: `QA-B19: ${HOST_WORDS} in a minute.` });
    await sleep(1_500);

    const login = await browser.newContext({ viewport: VP });
    page = await login.newPage();
    await hydratePage(page);
    await loginAs(page);
    const session = await login.storageState();
    await login.close();

    const open = async (theme: 'light' | 'dark'): Promise<BrowserContext> => {
      const c = await browser.newContext({ viewport: VP, storageState: session });
      await c.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: new URL(stagingUrlWithBypass('')).origin });
      await c.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true')` });
      return c;
    };
    const url = `/chat-live?booking=${booking}&property=${PROP}`;
    const live = async (p: Page, vp: { width: number; height: number }) => {
      await p.setViewportSize(vp);
      await p.goto(stagingUrlWithBypass(url), { waitUntil: 'networkidle', timeout: 60_000 });
      await p.waitForTimeout(7_000);
    };
    const popup = async (p: Page, vp: { width: number; height: number }) => {
      await p.setViewportSize({ width: vp.width, height: 2000 });
      await p.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
      await p.waitForTimeout(8_000);
      await semantics(p);
      await p.getByRole('button', { name: new RegExp(guestName) }).first().click();
      await p.waitForTimeout(4_000);
      await p.setViewportSize(vp);
      await p.waitForTimeout(1_500);
    };

    // ── Light: the full page, desktop ──
    const light = await open('light');
    page = await light.newPage();
    await live(page, VP);
    await header(page, 'page desktop', { logo: true, phone: false });
    await hostBubble(page, 'page desktop', 'light');
    const tall = await rectOf(page, ['Open issue', 'Mark as Resolved']);
    check('page desktop: the Open issue box is the tall one in the side panel', !!tall && tall.h >= 100, tall ? `${Math.round(tall.h)} px` : 'not found');
    await shot(page, 'page-desktop-light');

    // The logo is the way back: it lands on the dashboard.
    await page.getByRole('button', { name: 'Back to dashboard', exact: true }).first().click();
    await page.waitForTimeout(5_000);
    check('logo: lands on the dashboard (not the chat)', await sees(page, /Your properties|New guest link|\+ Guest|Add Property/, 15_000), new URL(page.url()).pathname);
    check('logo: the dashboard no longer shows the chat header', !(await screenText(page)).includes('Mark as Resolved'));
    await shot(page, 'logo-landed-on-dashboard');

    // ── Light: the full page, phone ──
    await live(page, { width: 390, height: 844 });
    await header(page, 'page phone', { logo: true, phone: true });
    await hostBubble(page, 'page phone', 'light');
    const one = await rectOf(page, ['Open issue', 'Mark as Resolved']);
    check('page phone: the Open issue box is ONE row', !!one && one.h <= 84, one ? `${Math.round(one.h)} px` : 'not found');
    check('page phone: the "Mode" caption stays', (await screenText(page)).includes('Mode'));
    await shot(page, 'page-phone-light');

    // ── Light: the popup, desktop then phone ──
    await popup(page, VP);
    await header(page, 'popup desktop', { logo: false, phone: false, popup: true });
    await hostBubble(page, 'popup desktop', 'light');
    // Muted text on the frosted glass: the dates (their own button) and the "Conversation" bar (not in the
    // semantics tree, so its box is placed from the first message and the Guest Links panel: the bar sits
    // just above the first message, centred between the window's left edge and that panel).
    const dates = await rectOf(page, [stayText]);
    const first = await rectOf(page, ['Sebastian Bienvenido']);
    const panel = await rectOf(page, ['Guest Links', 'Mode']);
    const reads: [string, Box | null][] = [
      ['stay dates', dates && { x: dates.x + 2, y: dates.y + 3, width: dates.w - 4, height: dates.h - 6 }],
      ['"Conversation"', first && panel && { x: (first.x - 16 + panel.x) / 2 - 45, y: first.y - 44, width: 90, height: 16 }],
    ];
    for (const [label, box] of reads) {
      if (!box) { check(`popup desktop: muted ${label} found for the contrast read`, false); continue; }
      const c = await textContrast(page, box);
      check(`popup desktop: muted ${label} on the frosted glass reads at 4.5:1`, c >= 4.5, c.toFixed(2));
    }
    await shot(page, 'popup-desktop-light');

    // The ⋮ menu copies the booking id (the header no longer shows it).
    const more = await rectOf(page, ['More']);
    if (!more) throw new Error('the ⋮ "More" button is not on screen');
    await page.mouse.click(more.x + more.w / 2, more.y + more.h / 2);
    await page.waitForTimeout(800);
    await semantics(page);
    const copy = await rectOf(page, ['Copy booking id']);
    if (!copy) throw new Error('the ⋮ menu has no "Copy booking id" item');
    await page.mouse.click(copy.x + copy.w / 2, copy.y + copy.h / 2);
    await page.waitForTimeout(800);
    const copied = await page.evaluate('navigator.clipboard.readText()').catch(() => '') as string;
    check('popup: ⋮ > Copy booking id puts the id on the clipboard', copied === booking, copied === booking ? 'the exact id' : copied ? 'a different value' : 'empty');
    await page.keyboard.press('Escape');

    await popup(page, { width: 390, height: 844 });
    await header(page, 'popup phone', { logo: false, phone: true, popup: true });
    const oneP = await rectOf(page, ['Open issue', 'Mark as Resolved']);
    check('popup phone: the Open issue box is ONE row', !!oneP && oneP.h <= 84, oneP ? `${Math.round(oneP.h)} px` : 'not found');
    await shot(page, 'popup-phone-light');
    await light.close();

    // ── Dark: nothing regressed ──
    const dark = await open('dark');
    page = await dark.newPage();
    await live(page, VP);
    await header(page, 'page desktop dark', { logo: true, phone: false });
    await hostBubble(page, 'page desktop dark', 'dark');
    await shot(page, 'page-desktop-dark');
    await live(page, { width: 390, height: 844 });
    await header(page, 'page phone dark', { logo: true, phone: true });
    await shot(page, 'page-phone-dark');
    await popup(page, VP);
    await header(page, 'popup desktop dark', { logo: false, phone: false, popup: true });
    await shot(page, 'popup-desktop-dark');
    await dark.close();

    need('every check passed', bad.length === 0, bad.join('; '));
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
    if (booking) {
      try {
        await host.api('/api/conversations/resolve', { booking_id: booking });
        if (conversation) await host.api('/api/conversations/archive', { conversation_id: conversation });
      } catch { /* cleanup is best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/b19.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runB19().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
