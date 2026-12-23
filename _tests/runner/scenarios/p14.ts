import { chromium, type Browser, type Page } from 'playwright';
import { mkdirSync, writeFileSync } from 'node:fs';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { judgeScreenshot } from '../lib/screenshot-judge.ts';
import { hydratePage, loginAs, VP, tapFirstCardGuest } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// P14 — live-chat-layout-01
// Layer 2 (Playwright UI + REST ground truth). The 2026-12-04 Live Chat layout fix:
//   1. the reply box sits UNDER the conversation (never in the side panel), so it is visible in
//      every mode (R5) at desktop (1440 px) AND phone (400 px) width, on the /chat-live page and the popup
//   2. the guest's stay is a few quiet words after the property name in the header (B3c, 2026-12-09:
//      "10–12 Dec" / "Dates not set" amber / "Stay ended" red); tapping them opens a small dialog;
//      a save updates the header
//   3. /chat-live on a phone: conversation full width (no side panel), links under ⋮ > Guest links
//   4. the date fields open ONE range calendar (check-in -> check-out, days between highlighted)
// Every mode is screenshotted at both widths: Automatic, Manual, escalated (Manual + Resolve),
// needs attention (Automatic + open issue), stay not set, stay ended.
// Buttons are found through Flutter's semantics tree (enabled per page load), not pixel guesses.
// Screenshots are judged for layout only; stored dates are checked over REST (the vision judge
// can't do date arithmetic, lesson 2026-11-12).

const PROP = env.testPropertyId; // QA host's trained property (Mexico City)
const API = env.stagingBackend.replace(/\/$/, '');
const SHOTS = process.env.P14_SHOTS_DIR; // debug: also write every screenshot here
const NO_JUDGE = process.env.P14_NO_JUDGE === '1'; // debug: screenshots only
const PHONE = { width: 400, height: 860 } as const;
const MX_OFFSET_H = 6; // Mexico City is UTC-6 all year since 2022

const ymd = (d: Date) =>
  `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const nextMonth = (day: number) => {
  const n = new Date();
  return new Date(n.getFullYear(), n.getMonth() + 1, day);
};
const localDay = (offset: number) => ymd(new Date(Date.now() + offset * 86_400_000));
const mxInstant = (date: string, hhmm: string) => Date.parse(`${date}T${hhmm}:00Z`) + MX_OFFSET_H * 3_600_000;
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
// The range picker's day-cell label, e.g. "20, Wednesday, January 20, 2027".
const dayLabel = (d: Date) =>
  `${d.getDate()}, ${d.toLocaleDateString('en-US', { weekday: 'long' })}, ${d.toLocaleDateString('en-US', { month: 'long' })} ${d.getDate()}, ${d.getFullYear()}`;

// Flutter renders to a canvas; its semantics tree (role/name per widget) is created on demand.
const semantics = async (page: Page) => {
  await page.evaluate(() => (document.querySelector('flt-semantics-placeholder') as HTMLElement | null)?.click());
  await page.waitForTimeout(1_000);
};
const tap = async (page: Page, name: string | RegExp) => {
  await page.getByRole('button', { name, exact: typeof name === 'string' }).last().click();
  await page.waitForTimeout(1_200);
};
// The date fields' calendar icons are unlabelled icon buttons; the first one (top-left) is check-in's.
const tapCheckInCalendar = async (page: Page) => {
  const boxes: { x: number; y: number }[] = [];
  for (const b of await page.getByRole('button').all()) {
    if ((await b.textContent())?.trim()) continue;
    const bb = await b.boundingBox();
    if (bb) boxes.push({ x: bb.x + bb.width / 2, y: bb.y + bb.height / 2 });
  }
  boxes.sort((a, b) => a.y - b.y || a.x - b.x);
  if (!boxes.length) throw new Error('no calendar icon found');
  await page.mouse.click(boxes[0].x, boxes[0].y);
  await page.waitForTimeout(1_500);
};
// The range calendar (2026-12-10: the only way to set a date; the fields can't be typed into).
// It builds only the months near the screen: wheel down until the day is there, then tap it.
const pickDay = async (page: Page, d: Date) => {
  const cell = page.getByRole('button', { name: dayLabel(d) });
  for (let i = 0; i < 10; i++) {
    const bb = (await cell.count()) ? await cell.boundingBox() : null;
    if (bb && bb.y + bb.height < 740) break;
    await page.mouse.move(720, 500);
    await page.mouse.wheel(0, 200);
    await page.waitForTimeout(600);
  }
  await cell.click();
  await page.waitForTimeout(500);
};
// Tap check-in, then check-out in the range calendar, then "Done".
const pickRange = async (page: Page, a: Date, b: Date) => {
  await pickDay(page, a);
  await pickDay(page, b);
  await tap(page, 'Done');
};

export async function runP14(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'live-chat-layout-01';
  const name = 'P14: Live chat reply box visible in every mode at desktop + phone; Stay in the header; range calendar';
  console.log(`[${id}] starting...`);

  const notes: string[] = [];
  const artifacts: ScenarioResult['artifacts'] = {};
  const need = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) throw new Error(`${label} failed${extra ? ` (${extra})` : ''}`);
  };

  const auth = await fetch(`${env.supabaseUrl}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey: env.supabaseAnonKey, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
  });
  if (!auth.ok) throw new Error(`QA host sign-in failed: ${auth.status}`);
  const token = ((await auth.json()) as any).access_token as string;
  const H = { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' };
  const RH = { apikey: env.supabaseAnonKey, Authorization: `Bearer ${token}` };
  const rest = (path: string) => fetch(`${env.supabaseUrl}/rest/v1/${path}`, { headers: RH }).then((r) => r.json() as Promise<any[]>);
  const post = (path: string, body: unknown) => fetch(`${API}${path}`, { method: 'POST', headers: H, body: JSON.stringify(body) });
  const stay = (checkIn: string, checkOut: string) => ({
    check_in_date: checkIn, check_out_date: checkOut, stay_timezone: 'America/Mexico_City',
    check_in_time: '15:00', check_out_time: '11:00',
  });
  const newGuest = async (label: string, s?: object) => {
    const r = await post('/api/guests', { property_id: PROP, guest_name: label, ...(s ?? {}) });
    if (!r.ok) throw new Error(`create guest ${r.status}`);
    return ((await r.json()) as any).booking_id as string;
  };
  const conv = async (b: string) => (await rest(`conversations?booking_id=eq.${b}&select=id,mode,escalation_reason`))[0];
  const setMode = async (b: string, mode: string) => {
    const r = await fetch(`${env.supabaseUrl}/rest/v1/conversations?booking_id=eq.${b}`, {
      method: 'PATCH', headers: { ...RH, 'Content-Type': 'application/json', Prefer: 'return=minimal' }, body: JSON.stringify({ mode }),
    });
    if (!r.ok) throw new Error(`set mode ${mode}: ${r.status}`);
  };
  const modeIs = async (b: string, want: string) => {
    for (let i = 0; i < 10; i++) {
      if ((await conv(b))?.mode === want) return true;
      await sleep(1_000);
    }
    return false;
  };

  const cleanup: string[] = [];
  const browser: Browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';

  const shot = async (page: Page, label: string) => {
    const png = await page.screenshot();
    artifacts[label] = png.toString('base64');
    if (SHOTS) { mkdirSync(SHOTS, { recursive: true }); writeFileSync(`${SHOTS}/${label}.png`, png); }
    return png;
  };
  const judge = async (page: Page, label: string, expected: string) => {
    const png = await shot(page, label);
    if (NO_JUDGE) return;
    // One re-judge of the SAME screenshot on a fail: the vision model occasionally misreads a
    // correct screen (seen 2026-12-04 on phone-autopilot); a real layout bug fails both reads.
    let v = await judgeScreenshot(png, expected);
    if (!v.pass) v = await judgeScreenshot(png, expected);
    notes.push(`${label}: ${v.pass ? 'PASS' : 'FAIL'} — ${v.notes}`);
    if (!v.pass) throw new Error(`${label} judge failed: ${v.notes}`);
  };

  try {
    // Sweep stray QA-P14 guests of earlier (failed) runs.
    for (const g of await rest(`guests?property_id=eq.${PROP}&name=like.QA-P14-*&select=booking_id`)) {
      await post('/api/conversations/resolve', { booking_id: g.booking_id });
      const cid = (await conv(g.booking_id))?.id;
      if (cid) await post('/api/conversations/archive', { conversation_id: cid });
    }

    // ── Fixtures ──
    const SET = await newGuest('QA-P14-set', stay(localDay(3), localDay(5))); cleanup.push(SET);
    const PROV = await newGuest('QA-P14-later'); cleanup.push(PROV);
    const ESC = await newGuest('QA-P14-esc', stay(localDay(1), localDay(4))); cleanup.push(ESC);
    await fetch(`${API}/api/messages/web-incoming`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ booking_id: ESC, message: 'There is a fire in the kitchen! Emergency, please help right now!' }),
    });
    let esc: any;
    for (let i = 0; i < 20; i++) {
      esc = await conv(ESC);
      if (esc?.mode === 'intervene' && esc?.escalation_reason) break;
      await sleep(3_000);
    }
    need('fixture: ESC is escalated + intervene (DB)', esc?.mode === 'intervene' && !!esc?.escalation_reason);
    need('fixture: SET has a conversation (DB)', !!(await conv(SET)));

    const ctx = await browser.newContext({ viewport: VP });
    await ctx.addInitScript(() => localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true'));
    const page = await ctx.newPage();
    await hydratePage(page);
    await loginAs(page);
    const live = async (b: string) => {
      await page.goto(stagingUrlWithBypass(`/chat-live?booking=${b}&property=${PROP}`), { waitUntil: 'networkidle', timeout: 60_000 });
      await page.waitForTimeout(7_000);
      await semantics(page);
    };

    // ── A. /chat-live: every mode, desktop then phone (the mode toggle is clicked, like a host) ──
    // No example booking id here: the judge reads a quoted one back as if it were on the screen.
    const header = 'The top bar shows the guest name and, on the small line under it, the property name "Beautiful House with Cascade Pool", a dot, the stay dates and a small calendar icon. Any day range is correct, with or without a year. The guest name is';
    // Counted in the page: the picture judge has misread an empty strip as a text box (2026-12-22).
    const noBox = async () => {
      for (let i = 0; i < 8 && (await page.getByRole('textbox').count()) > 0; i++) await sleep(500);
      return (await page.getByRole('textbox').count()) === 0;
    };
    const matrix = async (w: 'desk' | 'phone') => {
      const layout = w === 'desk'
        ? 'A dot between the property name and the dates in the header is correct. The conversation is on the left and a right-hand panel holds a "Replies" switch ("Automatic" / "Manual"), the guest\'s links and a "Stay" box that repeats the property and dates (that box is not part of the header).'
        : 'Phone-width screen: the conversation fills the full width (messages are normal readable lines, NOT squeezed into a narrow column one letter per line); the "Automatic" / "Manual" switch is under the header; a three-dot menu is in the header; there is NO side panel.';
      const box = (placeholder: string) => `A rounded text box with the placeholder "${placeholder}" and a round gold send button is fully visible at the BOTTOM of the conversation${w === 'desk' ? ' (left column, not in the right panel)' : ''}.`;
      const reply = box('Reply to …');

      await setMode(SET, 'autopilot');
      await live(SET);
      need(`${w}: no reply box on Automatic`, await noBox());
      await judge(page, `${w}-autopilot`,
        `${header} "QA-P14-set". The dates look the same as the property name, which is correct (they are only wrong if yellow or red). A small calendar icon after them is correct; there is no arrow and no "Chat closes" text. ${layout} In the switch the "Automatic" half is the selected one.`);

      await tap(page, 'Manual');
      need(`${w}: "Manual" click stored (DB)`, await modeIs(SET, 'intervene'));
      need(`${w}: reply box on Manual`, (await page.getByRole('textbox').count()) > 0);
      await judge(page, `${w}-intervene`, `${header} "QA-P14-set". ${layout} "Manual" is the selected half of the switch. ${reply}`);

      await setMode(ESC, 'intervene');
      await live(ESC);
      await judge(page, `${w}-escalated`,
        `${header} "QA-P14-esc". The conversation shows a red-outlined guest message about a fire and a red EMERGENCY reply. "Manual" is the selected half of the switch. There is a red-tinted box titled "Open issue" (under the switch in the side panel, or one row under the header on a narrow screen) with one plain sentence (no code words, no underscores) and an outlined "Resolve" button. ${reply}`);

      await tap(page, 'Automatic');
      need(`${w}: "Automatic" click stored (DB)`, await modeIs(ESC, 'autopilot'));
      need(`${w}: no reply box after handing back`, await noBox());
      await judge(page, `${w}-needs-attention`,
        `${header} "QA-P14-esc". "Automatic" is the selected half of the switch and a tinted box titled "Open issue" with one plain sentence and an outlined "Resolve" button is visible.`);

      await live(PROV);
      await judge(page, `${w}-not-set`,
        `The top bar shows the guest name "QA-P14-later" and, on the small line under it, the property name "Beautiful House with Cascade Pool", a dot, the AMBER/yellow words "Dates not set" and a small calendar icon. This guest has no stay dates, so no dates anywhere is correct. No "Chat closes" and no "Set dates" link. ${layout}`);
    };
    await matrix('desk');
    await page.setViewportSize(PHONE);
    await matrix('phone');

    // Stay ended (both widths).
    const past = await post(`/api/guests/${SET}/stay`, stay(localDay(-6), localDay(-4)));
    need('move SET into the past (API)', past.ok, String(past.status));
    await setMode(SET, 'intervene');
    await live(SET);
    await judge(page, 'phone-ended',
      'Phone-width live chat: under the guest name, after the property name and a dot, the RED words "Stay ended" (the property name may be cut with "…", but nothing overlaps). A "Reply to …" text box is fully visible at the bottom.');
    await tap(page, 'More');
    await page.getByRole('menuitem', { name: 'Guest links' }).first().click();
    await page.waitForTimeout(1_200);
    await judge(page, 'phone-links-sheet',
      'A window over a phone-width screen titled "Guest links", with a heading ending in "links" and a "Web chat" row with a "Copy" button (WhatsApp and Telegram rows appear only when those channels are set up, so they may be absent; no raw web addresses shown).');
    await page.setViewportSize(VP);
    await live(SET);
    await judge(page, 'desk-ended',
      'A live chat screen: under the guest name, after the property name and a dot, the RED words "Stay ended". "Manual" is selected in the switch and a "Reply to …" text box is fully visible at the bottom of the left conversation column.');

    // ── B. Stay dates in the header -> dialog -> range calendar -> Done -> Save -> header updates ──
    // Stay = next month 10 -> 12, so the calendar opens on next month (always in the future).
    const moved = await post(`/api/guests/${SET}/stay`, stay(ymd(nextMonth(10)), ymd(nextMonth(12))));
    need('move SET to next month 10 -> 12 (API)', moved.ok, String(moved.status));
    await live(SET);
    await tap(page, /^10–12 /); // the quiet dates in the header open the Stay dialog
    await judge(page, 'stay-edit-dialog',
      'A small "Stay" dialog in the middle of the screen with Check-in and Check-out date fields filled in (each with a calendar icon), Time fields 15:00 and 11:00, and "Cancel" / "Save dates" buttons.');
    await tapCheckInCalendar(page);
    await judge(page, 'range-picker',
      'A date-range calendar window titled "Select check-in and check-out", sized like a dialog in the middle of the screen (NOT covering the whole screen), showing a month where two dates and the day between them are highlighted together as one band, with a "Done" button at the top.');
    await pickRange(page, nextMonth(20), nextMonth(23));
    await judge(page, 'range-filled',
      'The "Stay" dialog with both Check-in and Check-out date fields filled in (YYYY-MM-DD), no red error text, and an enabled gold "Save dates" button.');
    await tap(page, 'Save dates');
    await sleep(2_000);
    const row = (await rest(`guests?booking_id=eq.${SET}&select=check_in,check_out`))[0];
    need('range save stored (next month 20 15:00 -> 23 11:00)',
      new Date(row.check_in).getTime() === mxInstant(ymd(nextMonth(20)), '15:00')
      && new Date(row.check_out).getTime() === mxInstant(ymd(nextMonth(23)), '11:00'), `${row.check_in} / ${row.check_out}`);
    const mon = nextMonth(1).toLocaleDateString('en-US', { month: 'short' });
    await judge(page, 'header-updated',
      `A live chat screen, no dialog open. The line under the guest name shows the property name, a dot, then the dates "20–23 ${mon}" (no weekday names, no times, no arrow, no "Chat closes").`);

    // ── C. The dashboard popup (New Guest Link with the range calendar -> Open Host Chat) ──
    await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(6_000);
    await tapFirstCardGuest(page); // "+ Guest"
    await semantics(page);
    await page.getByRole('textbox', { name: /Guest name/ }).first().click();
    await page.keyboard.type('QA-P14-popup', { delay: 25 });
    await tap(page, /^Check-in date:/);
    await pickRange(page, nextMonth(14), nextMonth(16));
    await judge(page, 'new-link-range',
      'A "New link for your guest" window with Guest name "QA-P14-popup", Check-in and Check-out tiles that each show a date and a time, no red error, and an enabled gold "Create link" button.');
    await tap(page, 'Create link');
    await sleep(2_000);
    const pop = (await rest(`guests?name=eq.QA-P14-popup&order=created_at.desc&limit=1&select=booking_id,check_in,check_out`))[0];
    need('popup guest stored with the picked range (next month 14 15:00 -> 16 11:00)', !!pop
      && new Date(pop.check_in).getTime() === mxInstant(ymd(nextMonth(14)), '15:00')
      && new Date(pop.check_out).getTime() === mxInstant(ymd(nextMonth(16)), '11:00'), JSON.stringify(pop));
    cleanup.push(pop.booking_id);
    await tap(page, 'Open the chat');
    await page.waitForTimeout(3_000);
    await semantics(page);
    await tap(page, 'Manual');
    need('popup: "Manual" click stored (DB)', await modeIs(pop.booking_id, 'intervene'));
    await judge(page, 'popup-desk-intervene',
      'A large live-chat dialog: header with the guest name "QA-P14-popup" and, under it, the property name, a dot and the dates (like "14–16 Dec", no arrow; a small calendar icon is correct). The conversation is on the left with a "Reply to …" text box and send button fully visible at the bottom of the LEFT column; a right panel with the "Automatic" / "Manual" switch ("Manual" selected) and the guest\'s links.');
    await page.setViewportSize(PHONE);
    await page.waitForTimeout(2_000);
    await judge(page, 'popup-phone-intervene',
      'A phone-width full-screen chat: header with guest "QA-P14-popup" and a dates line; the switch with "Manual" selected; the conversation full width; a "Reply to …" text box with a send button fully visible at the bottom.');
    await ctx.close();

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    await browser.close();
    for (const b of cleanup) {
      try {
        await post('/api/conversations/resolve', { booking_id: b });
        const cid = (await conv(b))?.id;
        if (cid) await post('/api/conversations/archive', { conversation_id: cid });
      } catch { /* best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: STAGING_FRONTEND_URL=http://localhost:3000 npx tsx scenarios/p14.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runP14().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
