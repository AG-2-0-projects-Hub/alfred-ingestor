import { chromium, type Browser, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { judgeScreenshot } from '../lib/screenshot-judge.ts';
import { hydratePage, loginAs, saveScreenshot, VP, openFirstHomeCard } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// P13 — guest-stay-dates-ui-01 (Stay moved from the side panel into the header line 2026-12-04, see P14)
// Layer 2 (Playwright UI + REST ground truth). Item C UI (2026-11-12): the host types the stay in
//   1. the new guest link sheet (R7): check-in/out DATES (empty at first, picked in the calendar) + TIMES (pre-filled
//      from the listing, editable); no time zone field (it is the listing's); "Add dates later" makes a link
//      without dates; a check-out before check-in shows an error and keeps Create off; the very first
//      link's walkthrough opens with the dates filled so its tip ("hit Create link") still works
//   2. the live-chat screen's stay words (the alert link /chat-live) and the dashboard's live-chat
//      dialog: quiet dates, "Dates not set" (tap it) -> editor -> Save, and "Stay ended" (B3c, 2026-12-09)
// Ground truth is the guests row read back over REST (exact UTC instants, zone, provisional end), not the
// pixels. Needs a backend that has the stay-defaults / stay endpoints (local or deployed staging).

const PROP = env.testPropertyId; // QA host's trained property (Mexico City, 15:00 / 11:00)
const API = env.stagingBackend.replace(/\/$/, '');
const MX_OFFSET_H = 6; // Mexico City is UTC-6 all year since 2022

// Coordinates measured on a real 1440x900 screenshot (2026-11-12).
// The popup's rows shift with the number of conversations, so the first conversation row's y is computed
// from the active-chat count (measured: 1 chat -> 440, each extra row moves it up 30).
const firstRowY = (activeChats: number) => 440 - 30 * (activeChats - 1);
// The new-link sheet (R7) is driven by its names; "PROP" is picked when several homes are ready.
const PROP_NAME = 'Beautiful House with Cascade Pool';
// The stay lives in the live-chat header since 2026-12-04 (quiet words after the property since B3c);
// tapping them opens a small centred "Stay" dialog (fields measured on a real 1440x900 screenshot). Buttons are tapped through
// Flutter's semantics tree (enabled after each page load).
const STAY_DLG = { inDate: { x: 640, y: 415 }, outDate: { x: 640, y: 463 } };
const semantics = async (page: Page) => {
  await page.evaluate(() => (document.querySelector('flt-semantics-placeholder') as HTMLElement | null)?.click());
  await page.waitForTimeout(1_000);
};
const tap = async (page: Page, name: string) => {
  await page.getByRole('button', { name, exact: true }).last().click();
  await page.waitForTimeout(1_500);
};

const localDay = (offset: number) => {
  const d = new Date(Date.now() + offset * 86_400_000);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};
const day = (offset: number) => new Date(Date.now() + offset * 86_400_000);
// The range picker's day-cell label, e.g. "20, Wednesday, January 20, 2027".
const dayLabel = (d: Date) =>
  `${d.getDate()}, ${d.toLocaleDateString('en-US', { weekday: 'long' })}, ${d.toLocaleDateString('en-US', { month: 'long' })} ${d.getDate()}, ${d.getFullYear()}`;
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
// Tap a date field (it opens the calendar), pick check-in then check-out, Done.
const pickRange = async (page: Page, field: { x: number; y: number }, a: Date, b: Date) => {
  await page.mouse.click(field.x, field.y);
  await page.waitForTimeout(1_500);
  await semantics(page);
  await pickDay(page, a);
  await pickDay(page, b);
  await tap(page, 'Done');
};
// The sheet's tiles are buttons named "Check-in date: …" / "Check-out time: …".
const pickTiles = async (page: Page, a: Date, b: Date) => {
  await page.getByRole('button', { name: /^Check-in date:/ }).first().click();
  await page.waitForTimeout(1_500);
  await semantics(page);
  await pickDay(page, a);
  await pickDay(page, b);
  await tap(page, 'Done');
};
// The time picker's type-in mode.
const setTime = async (page: Page, tile: RegExp, hh: string, mm: string) => {
  await page.getByRole('button', { name: tile }).first().click();
  await page.waitForTimeout(1_200);
  await semantics(page);
  await tap(page, 'Switch to text input mode');
  for (const [field, value] of [['Hour', hh], ['Minute', mm]] as const) {
    // By name: the name field's hidden typing input can stay in the page behind the picker.
    await page.getByRole('textbox', { name: field }).click();
    await page.waitForTimeout(250);
    await page.keyboard.press('Control+A');
    await page.keyboard.type(value, { delay: 40 });
  }
  await tap(page, 'OK');
};
const mxInstant = (date: string, hhmm: string) => Date.parse(`${date}T${hhmm}:00Z`) + MX_OFFSET_H * 3_600_000;
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export async function runP13(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'guest-stay-dates-ui-01';
  const name = 'P13: New Guest Link takes dates + times (listing zone); Stay block in the live chat';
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
  const rest = (path: string) =>
    fetch(`${env.supabaseUrl}/rest/v1/${path}`, { headers: { apikey: env.supabaseAnonKey, Authorization: `Bearer ${token}` } })
      .then((r) => r.json() as Promise<any[]>);
  const post = (path: string, body: unknown) => fetch(`${API}${path}`, { method: 'POST', headers: H, body: JSON.stringify(body) });
  // Only guests created by THIS run (earlier runs / other scenarios may use the same names).
  const since = encodeURIComponent(new Date(start - 5_000).toISOString());
  const guestNamed = async (n: string, wantStayChange = false) => {
    for (let i = 0; i < 12; i++) {
      const row = (await rest(`guests?name=eq.${encodeURIComponent(n)}&created_at=gte.${since}&order=created_at.desc&limit=1&select=booking_id,check_in,check_out,stay_timezone`))[0];
      // after an edit the row already exists: wait until a zone is stored (provisional rows have none)
      if (row && (!wantStayChange || row.stay_timezone)) return row;
      await sleep(1500);
    }
    return undefined;
  };

  const cleanup: string[] = [];
  const browser: Browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';

  const openDialog = async (walkthroughSeen: boolean): Promise<Page> => {
    const ctx = await browser.newContext({ viewport: VP });
    if (walkthroughSeen) await ctx.addInitScript(() => localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true'));
    const page = await ctx.newPage();
    await hydratePage(page);
    await loginAs(page);
    await semantics(page);
    await page.getByRole('button', { name: /\+ New link/ }).first().click(); // the gold button
    await page.waitForTimeout(1_500);
    await semantics(page);
    // With several ready homes the picker starts empty.
    if ((await page.getByRole('button', { name: PROP_NAME }).count()) === 0) {
      await page.getByRole('button', { name: /Property/ }).last().click();
      await page.waitForTimeout(1_200);
      await page.getByRole('menuitem', { name: PROP_NAME }).last().click();
      await page.waitForTimeout(2_000);
    }
    await semantics(page);
    return page;
  };
  const typeName = async (page: Page, text: string) => {
    await page.getByRole('textbox', { name: /Guest name/ }).first().click();
    await page.waitForTimeout(250);
    await page.keyboard.press('Control+A');
    await page.keyboard.type(text, { delay: 25 });
    await page.waitForTimeout(250);
  };
  const judge = async (page: Page, label: string, expected: string) => {
    const shot = await page.screenshot({ fullPage: true });
    artifacts[label] = shot.toString('base64');
    const v = await judgeScreenshot(shot, expected);
    notes.push(`${label}: ${v.pass ? 'PASS' : 'FAIL'} — ${v.notes}`);
    if (!v.pass) {
      notes.push(`screenshot: ${await saveScreenshot(page, `p13-${label}`)}`);
      throw new Error(`${label} judge failed: ${v.notes}`);
    }
  };

  try {
    // Sweep: archive stray conversations of earlier (failed) runs, so the popup/dialog layout is stable.
    for (const g of await rest(`guests?property_id=eq.${PROP}&or=(name.eq.Test walkthrough,name.like.QA-P13-*)&select=booking_id`)) {
      await post('/api/conversations/resolve', { booking_id: g.booking_id });
      const cid = (await rest(`conversations?booking_id=eq.${g.booking_id}&select=id`))[0]?.id;
      if (cid) await post('/api/conversations/archive', { conversation_id: cid });
    }

    // ── A. The very first link (walkthrough): dates pre-filled, Generate works ──
    let page = await openDialog(false);
    await judge(page, 'walkthrough-dialog',
      'A "New link for your guest" window with the property name in a picker, a Guest name field containing "Test walkthrough", a "Check-in" and a "Check-out" tile that each show a day and a time (15:00 and 11:00), a faded "Add dates later" link and a highlighted gold "Create link" button. A small tip panel on the right says "Create a guest link".');
    await tap(page, 'Create link');
    const wt = await guestNamed('Test walkthrough');
    need('walkthrough guest created', !!wt);
    cleanup.push(wt!.booking_id);
    need('walkthrough stay = today..+2, 15:00 / 11:00 listing times, listing zone',
      new Date(wt!.check_in).getTime() === mxInstant(localDay(0), '15:00')
      && new Date(wt!.check_out).getTime() === mxInstant(localDay(2), '11:00')
      && wt!.stay_timezone === 'America/Mexico_City', `${wt!.check_in} / ${wt!.check_out} / ${wt!.stay_timezone}`);
    await page.context().close();

    // ── B. Picked dates + a customised time, with the error state ──
    page = await openDialog(true);
    await judge(page, 'empty-dialog',
      'A "New link for your guest" window with an empty Guest name field, a "Check-in" and a "Check-out" tile that each say "Choose" next to a calendar icon and show a time (15:00 and 11:00), an "Add dates later" link and a GREYED-OUT / disabled-looking "Create link" button. There is NO time zone field.');
    const inTime = (await page.getByRole('button', { name: /^Check-in time:/ }).first().boundingBox())!;
    await page.mouse.move(inTime.x + inTime.width / 2, inTime.y + inTime.height / 2);
    await page.waitForTimeout(1_200);
    await judge(page, 'time-tooltip', 'A small dark tooltip bubble near the check-in tile that mentions times coming from the listing.');
    await typeName(page, 'QA-P13-dates');
    // The calendar can't give a check-out before the check-in any more; the same day with check-out
    // 11:00 after check-in 15:00 still can.
    await pickTiles(page, day(10), day(10));
    await judge(page, 'order-error',
      'A "New link for your guest" window with a RED error line reading "Check-out is before check-in." under the two date tiles, and a greyed-out / disabled "Create link" button.');
    await pickTiles(page, day(10), day(12));
    await setTime(page, /^Check-out time:/, '15', '30');
    await page.mouse.move(5, 5); // off the tile, or its tooltip is in the picture
    await page.waitForTimeout(600);
    await judge(page, 'valid-dialog',
      'A "New link for your guest" window with Guest name "QA-P13-dates", a Check-in and a Check-out tile that both show a day and a time (15:00 and 15:30), NO red error text anywhere, and an enabled (solid gold) "Create link" button.');
    await tap(page, 'Create link');
    const typed = await guestNamed('QA-P13-dates');
    need('typed guest created', !!typed);
    cleanup.push(typed!.booking_id);
    need('typed stay stored exactly (day+10 15:00 -> day+12 15:30, listing zone)',
      new Date(typed!.check_in).getTime() === mxInstant(localDay(10), '15:00')
      && new Date(typed!.check_out).getTime() === mxInstant(localDay(12), '15:30')
      && typed!.stay_timezone === 'America/Mexico_City', `${typed!.check_in} / ${typed!.check_out}`);
    await page.context().close();

    // ── C. "Add later" ──
    page = await openDialog(true);
    await typeName(page, 'QA-P13-later');
    await tap(page, 'Add dates later');
    const later = await guestNamed('QA-P13-later');
    need('add-later guest created', !!later);
    cleanup.push(later!.booking_id);
    const days = (new Date(later!.check_out).getTime() - Date.now()) / 86_400_000;
    need('add-later = provisional (no zone, ends ~7 d out)', later!.stay_timezone === null && days > 6.9 && days < 7.1, `${days.toFixed(2)} d, tz ${later!.stay_timezone}`);
    await page.context().close();

    // ── D. Live-chat screen (alert link): "dates not set" -> Set dates -> Save ──
    const ctx = await browser.newContext({ viewport: VP });
    // Both tips seen: while the first tip shows, "Open" on Home leads to the details, not the chats.
    await ctx.addInitScript(() => {
      localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');
      localStorage.setItem('flutter.post_training_walkthrough_seen', 'true');
    });
    page = await ctx.newPage();
    await hydratePage(page);
    await loginAs(page);
    const live = async (b: string) => {
      await page.goto(stagingUrlWithBypass(`/chat-live?booking=${b}&property=${PROP}`), { waitUntil: 'networkidle', timeout: 60_000 });
      await page.waitForTimeout(6_000);
      await semantics(page);
    };
    await live(later!.booking_id);
    await judge(page, 'panel-not-set',
      'A live chat screen whose header, under the guest name, shows the property name, a dot and the AMBER/yellow words "Dates not set" (no "Chat closes" line and no "Set dates" link; a "Stay" box with "Edit" in the right-hand panel is correct).');
    await tap(page, 'Dates not set');
    await pickRange(page, STAY_DLG.inDate, day(20), day(22));
    await judge(page, 'panel-editing',
      'A small "Stay" dialog with Check-in and Check-out date fields filled in, Time fields (15:00 and 11:00), and "Cancel" and "Save dates" buttons, the Save button enabled (gold).');
    await tap(page, 'Save dates');
    await page.waitForTimeout(3_000);
    const saved = await guestNamed('QA-P13-later', true);
    need('panel save stored (day+20 15:00 -> day+22 11:00, listing zone)',
      new Date(saved!.check_in).getTime() === mxInstant(localDay(20), '15:00')
      && new Date(saved!.check_out).getTime() === mxInstant(localDay(22), '11:00')
      && saved!.stay_timezone === 'America/Mexico_City', `${saved!.check_in} / ${saved!.check_out} / ${saved!.stay_timezone}`);
    await judge(page, 'panel-set',
      'A live chat screen, no dialog open. The top bar shows the guest name and, on the small grey line under it, the property name, a dot, the stay dates and a small calendar icon. Any day range is correct, with or without a year. The dates are the same small grey as the property name, which is correct (they are only wrong if yellow or red). The top bar has no arrow, no times, no "Chat closes" and no "Edit" link; a "Stay" box with "Edit" in the right-hand panel is correct.');

    // ── F. The dashboard's live-chat dialog shows the same block ──
    await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(6_000);
    await openFirstHomeCard(page);
    const active = (await rest(`conversations?property_id=eq.${PROP}&archived_at=is.null&select=id`)).length;
    await page.mouse.click(720, firstRowY(active));
    await page.waitForTimeout(3_500);
    await judge(page, 'dialog-panel',
      'A large live-chat dialog: the header has the guest name and, under it, the property name, a dot and the stay (quiet dates like "12–14 Dec", or "Dates not set", any colour; a small calendar icon after them is correct); the conversation on the left and a right-hand panel containing the guest\'s links.');

    // ── E. Stay ended: the host sees it ──
    const past = await post(`/api/guests/${later!.booking_id}/stay`, {
      check_in_date: localDay(-6), check_out_date: localDay(-4), stay_timezone: 'America/Mexico_City', check_in_time: '14:00', check_out_time: '11:00',
    });
    need('move the stay into the past (API)', past.ok, String(past.status));
    await live(later!.booking_id);
    await judge(page, 'panel-ended',
      'A live chat screen whose header line under the guest name shows the property name, a dot and the RED words "Stay ended" (no "Chat closed" line and no "Edit" link in the header; a "Stay" box with "Edit" in the right-hand panel is correct).');
    await page.context().close();

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    await browser.close();
    for (const b of cleanup) {
      try {
        await post('/api/conversations/resolve', { booking_id: b });
        const cid = (await rest(`conversations?booking_id=eq.${b}&select=id`))[0]?.id;
        if (cid) await post('/api/conversations/archive', { conversation_id: cid });
      } catch { /* best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: STAGING_FRONTEND_URL=http://localhost:3000 npx tsx scenarios/p13.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runP13().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
