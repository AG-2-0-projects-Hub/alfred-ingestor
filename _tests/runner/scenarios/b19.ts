import { chromium, type BrowserContext, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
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
//   - on a phone the Open issue box is ONE row (the "Replies" caption stays) and the messages keep
//     room; on desktop it is the tall one in the side panel;
//   - on a wide desktop too, a chat opened on Home opens over Home; closing it is back on Home;
//   - light theme: the host's own bubble is a soft tint with a visible hairline, never solid ink;
//     dark keeps the solid pearl bubble;
//   - light theme: the popup is frosted glass, and muted text on it still reads at 4.5:1.
// The background's random spots are covered by T1 / T2 (muted text >= 4.5 on every load).
// Throwaway guest QA-B19-… on the QA property (staging), resolved + archived at the end.

const PROP = env.testPropertyId; // QA host's trained property (staging)
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const HOST_WORDS = 'I will check and come back to you';
const WINDOW = { width: 1000, height: 900 }; // narrower than the two-pane Chats tab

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
  // the middle of the message. The message's node spans its whole column and the host's bubble sits at
  // its right end, so the bubble's left edge is found by its padding: a short run of the fill that ends
  // in a letter (the glass around it can be nearly the same colour, but in long runs).
  const hostBubble = async (p: Page, where: string, theme: 'light' | 'dark') => {
    const r = await rectOf(p, [HOST_WORDS]);
    if (!r) return check(`${where}: host bubble found`, false);
    const want = theme === 'light' ? [225, 219, 220] : [244, 239, 248];
    const close = (px: number[], c: number[], t: number) => px.every((v, i) => Math.abs(v - c[i]) <= t);
    let row: number[][] = [];
    let first = -1;
    // A few rows around the middle: one can run between two lines of letters.
    for (const dy of [0, -4, 4, -8, 8]) {
      row = await pixels(p, { x: Math.round(r.x), y: Math.round(r.y + r.h / 2) + dy, width: Math.round(r.w), height: 1 });
      for (let i = 3; i < row.length && first < 0; i++) {
        if (close(row[i - 1], want, 5) || !close(row[i], want, 5)) continue;
        let end = i;
        while (end < row.length && close(row[end], want, 5)) end++;
        const padding = end - i;
        const letter = row.slice(end, end + 4).some((px) => Math.abs(luminance(px) - luminance(want)) > 0.1);
        if (padding >= 9 && padding <= 20 && letter) first = i;
      }
      if (first >= 0) break;
    }
    check(`${where}: the host's bubble is the ${theme === 'light' ? 'soft tint #E1DBDC' : 'solid pearl'}`, first >= 3, `first fill pixel at ${first}`);
    if (first < 3) return;
    const outside = luminance(row[Math.max(0, first - 6)]);
    const edge = Math.min(luminance(row[first - 1]), luminance(row[first - 2]));
    const inside = luminance(want);
    if (theme === 'light') {
      // Over a photo behind the glass the glass itself can be as dark as the line: then the fill must stand out.
      check(`${where}: the bubble has a visible hairline (darker than the fill, and the glass or a clearly lighter fill)`, edge < inside - 0.03 && (edge < outside - 0.03 || inside > outside + 0.1), `edge ${edge.toFixed(3)}, fill ${inside.toFixed(3)}, outside ${outside.toFixed(3)}`);
    } else {
      check(`${where}: no hairline on the solid bubble`, edge > inside - 0.03 || Math.abs(edge - outside) < 0.03, `edge ${edge.toFixed(3)}`);
    }
  };

  // One look at the header, on the page or in the popup: the guest's name, then the stay as its own button.
  const header = async (p: Page, where: string, opts: { logo: boolean; phone: boolean }) => {
    await semantics(p);
    const text = await screenText(p);
    check(`${where}: guest name in the header`, text.includes(guestName));
    check(`${where}: the stay as quiet dates "${stayText}"`, text.includes(stayText));
    check(`${where}: no booking id on screen`, !text.includes(booking));
    check(`${where}: no "Chat closes" line on screen`, !text.includes('Chat closes'));
    const g = await p.getByText(guestName, { exact: true }).first().boundingBox({ timeout: 4_000 }).catch(() => null);
    const d = await p.getByRole('button', { name: stayText, exact: true }).first().boundingBox({ timeout: 4_000 }).catch(() => null);
    check(`${where}: the dates button sits under the guest name`, !!g && !!d && d.y >= g.y + g.height - 4, g && d ? `guest y ${Math.round(g.y)}, dates y ${Math.round(d.y)}` : 'not found');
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
      await semantics(p);
      await p.setViewportSize(vp);
      await p.waitForTimeout(1_500);
    };

    // ── Light: the full page, desktop ──
    const light = await open('light');
    page = await light.newPage();
    await live(page, VP);
    await header(page, 'page desktop', { logo: true, phone: false });
    await hostBubble(page, 'page desktop', 'light');
    const tall = await rectOf(page, ['Open issue', 'Resolve']);
    check('page desktop: the Open issue box is the tall one in the side panel', !!tall && tall.h >= 100, tall ? `${Math.round(tall.h)} px` : 'not found');
    await shot(page, 'page-desktop-light');

    // The logo is the way back: it lands on the dashboard.
    await page.getByRole('button', { name: 'Back to dashboard', exact: true }).first().click();
    await page.waitForTimeout(5_000);
    check('logo: lands on the dashboard (not the chat)', await sees(page, /Your properties|New guest link|\+ Guest|Add Property/, 15_000), new URL(page.url()).pathname);
    check('logo: the dashboard no longer shows the chat header', !(await screenText(page)).includes('Replies'));
    await shot(page, 'logo-landed-on-dashboard');

    // ── Light: the full page, phone ──
    await live(page, { width: 390, height: 844 });
    await header(page, 'page phone', { logo: true, phone: true });
    await hostBubble(page, 'page phone', 'light');
    const one = await rectOf(page, ['Open issue', 'Resolve']);
    check('page phone: the Open issue box is ONE row', !!one && one.h <= 84, one ? `${Math.round(one.h)} px` : 'not found');
    check('page phone: the "Replies" caption stays', (await screenText(page)).includes('Replies'));
    await shot(page, 'page-phone-light');

    // ── Light: the popup window, then full screen on a phone ──
    await popup(page, WINDOW);
    await header(page, 'popup desktop', { logo: false, phone: false });
    await hostBubble(page, 'popup desktop', 'light');
    // Muted text on the frosted glass: the dates (their own button) and the side panel's caption.
    const dates = await page.getByRole('button', { name: stayText, exact: true }).first().boundingBox();
    const caption = await rectOf(page, ['Replies']);
    const reads: [string, Box | null][] = [
      ['stay dates', dates && { x: dates.x + 2, y: dates.y + 3, width: dates.width - 20, height: dates.height - 6 }],
      ['"Replies"', caption && caption.h < 30 ? { x: caption.x, y: caption.y, width: Math.min(caption.w, 90), height: caption.h } : null],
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
    await header(page, 'popup phone', { logo: false, phone: true });
    const oneP = await rectOf(page, ['Open issue', 'Resolve']);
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
    await popup(page, WINDOW);
    await header(page, 'popup desktop dark', { logo: false, phone: false });
    await shot(page, 'popup-desktop-dark');
    // A wide desktop: from Home the chat opens over Home too, not on the Chats tab.
    await popup(page, VP);
    await semantics(page);
    check('wide desktop: the chat is over Home, with no window logo',
      (await screenText(page)).includes('Replies') && !(await rectOf(page, ['Back to dashboard'])));
    await shot(page, 'wide-desktop-over-home-dark');
    await page.keyboard.press('Escape');
    await page.waitForTimeout(1_500);
    await semantics(page);
    check('wide desktop: closing it is back on Home', await sees(page, 'Your properties') && !(await screenText(page)).includes('Replies'));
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
