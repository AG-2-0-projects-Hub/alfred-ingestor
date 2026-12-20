import { chromium, type BrowserContext, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, qaHost, recorder, screenText, sees, VP } from '../lib/playwright-helpers.ts';
import { GOLD, near, samplePoints } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// T6 — guest-link-dialog-01
// Layer 2 (Playwright + staging backend). The New Guest Link dialog after the founder's 2026-12-10
// feedback:
//   1. phone with the keyboard open: the buttons never cover a field (the form scrolls);
//   2. tapping a date FIELD opens the range calendar; a date cannot be typed; same in the Stay editor;
//   3. the calendar has rounded corners like the other pop-ups (pixel check on desktop);
//   4. the links view's one gold button is Share; the Copy buttons are outlined and copy the right
//      links; in the live chat they stay outlined.
// The keyboard is mimicked by shrinking the viewport of a touch context with an Android user agent.
// Not a real keyboard: a real phone is still the founder's check.
// T6_THEME=dark runs it in dark; SHOTS_DIR=… also writes the screenshots there.

const PROP = 'aebab5c1-4cf4-4e1d-a3d1-f7c4bc11ff2f'; // QA host's trained property (staging)
const PROP_NAME = 'Beautiful House with Cascade Pool';
const PHONE = { width: 390, height: 844 };
const DESK = { width: 1280, height: 800 };
const CALENDAR = 'Select check-in and check-out';

const day = (offset: number) => new Date(Date.now() + offset * 86_400_000);
// The range picker's day-cell label, e.g. "20, Wednesday, January 20, 2027".
const dayLabel = (d: Date) =>
  `${d.getDate()}, ${d.toLocaleDateString('en-US', { weekday: 'long' })}, ${d.toLocaleDateString('en-US', { month: 'long' })} ${d.getDate()}, ${d.getFullYear()}`;
const ymd = (d: Date) =>
  `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

export async function runT6(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'guest-link-dialog-01';
  const name = 'T6: New guest link on a phone keyboard, tap-to-open calendar, one gold button';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const theme = process.env.T6_THEME === 'dark' ? 'dark' : 'light';

  const host = await qaHost();
  const browser = await chromium.launch({ headless: true });
  const stamp = Date.now().toString(36);
  const bookings: string[] = [];
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };

  // A touch context's semantics tree is only built when the placeholder is clicked in its middle.
  const semantics = async (p: Page) => {
    await p.evaluate(() => {
      const el = document.querySelector('flt-semantics-placeholder') as HTMLElement | null;
      if (!el) return;
      const r = el.getBoundingClientRect();
      el.dispatchEvent(new MouseEvent('click', { bubbles: true, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 }));
    });
    await p.waitForTimeout(1_200);
  };
  const button = (p: Page, n: string | RegExp) => p.getByRole('button', { name: n, exact: typeof n === 'string' });
  const press = async (p: Page, n: string | RegExp) => {
    await button(p, n).last().click();
    await p.waitForTimeout(1_500);
  };
  // The dialog's text fields as the browser sees them (label + box). Their DOM values go stale once a
  // field loses focus, so stored dates are checked over REST instead.
  const fields = (p: Page) => p.evaluate(() => Array.from(document.querySelectorAll('input[aria-label],textarea[aria-label]')).map((e) => {
    const r = e.getBoundingClientRect();
    return { label: e.getAttribute('aria-label') ?? '', x: r.left + r.width / 2, y: r.top + r.height / 2, bottom: r.bottom };
  }));
  const tapField = async (p: Page, label: string) => {
    const f = (await fields(p)).find((x) => x.label.startsWith(label));
    need(`the "${label}" field is on screen`, !!f);
    await p.mouse.click(f!.x, f!.y);
    await p.waitForTimeout(1_500);
  };
  const calendarOpen = async (p: Page) => (await screenText(p)).includes(CALENDAR);
  const closeCalendar = async (p: Page) => {
    await p.keyboard.press('Escape');
    await p.waitForTimeout(1_500);
  };
  // Gold = the fill just inside the button's left edge (button boxes are CSS px; pixels are device px).
  const isGold = async (p: Page, n: string) => {
    const bb = await button(p, n).last().boundingBox();
    if (!bb) return { gold: false, rgb: 'no such button' };
    const dpr = await p.evaluate(() => window.devicePixelRatio);
    await p.mouse.move(1, 1);
    await p.waitForTimeout(400);
    const [px] = await samplePoints(p, [[(bb.x + 8) * dpr, (bb.y + bb.height / 2) * dpr]]);
    return { gold: near(px, GOLD, 16), rgb: px.join(',') };
  };

  const openForm = async (p: Page) => {
    await p.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
    await p.waitForTimeout(9_000);
    await semantics(p);
    await button(p, /\+ New link/).first().click();
    await p.waitForTimeout(1_500);
    await semantics(p);
    // With several ready homes the picker starts empty.
    if (!(await screenText(p)).includes(PROP_NAME)) {
      await button(p, /Property/).last().click();
      await p.waitForTimeout(1_200);
      await p.getByRole('menuitem', { name: PROP_NAME }).last().click();
      await p.waitForTimeout(2_000);
    }
    need('the new link sheet opened on the QA property', (await screenText(p)).includes(PROP_NAME) && (await sees(p, 'Create link', 8_000)));
  };

  // After a link is made: one gold Share, an outlined Copy per channel, each copies its own link.
  const linksReady = async (p: Page, where: string, made: Record<string, string | null>) => {
    need(`${where}: the links are ready`, await sees(p, 'Ready for', 15_000));
    await semantics(p);
    check(`${where}: no "Copy guest link" button`, (await button(p, 'Copy guest link').count()) === 0);
    check(`${where}: Close and Open the chat are there`, (await button(p, 'Close').count()) > 0 && (await button(p, 'Open the chat').count()) > 0);
    await shot(p, `${where}-ready-${theme}`);
    const share = await isGold(p, 'Share on WhatsApp');
    check(`${where}: Share is gold`, share.gold, share.rgb);
    const rows: [string, string | null][] = [['Web chat', made.guest_chat_url], ['WhatsApp', made.whatsapp_link], ['Telegram', made.telegram_link]];
    for (const [title, url] of rows) {
      if (!url) {
        check(`${where}: ${title} not configured, no row`, (await button(p, `Copy ${title}`).count()) === 0);
        continue;
      }
      const g = await isGold(p, `Copy ${title}`);
      check(`${where}: Copy ${title} is not gold`, !g.gold, g.rgb);
      await press(p, `Copy ${title}`);
      check(`${where}: Copy ${title} copies that link`, (await p.evaluate(() => navigator.clipboard.readText())) === url);
    }
  };

  try {
    const login = await browser.newContext({ viewport: VP });
    page = await login.newPage();
    await hydratePage(page);
    await loginAs(page);
    const session = await login.storageState();
    await login.close();

    const newContext = async (phone: boolean): Promise<BrowserContext> => {
      const ctx = await browser.newContext(phone
        ? { viewport: PHONE, deviceScaleFactor: 2, isMobile: true, hasTouch: true, storageState: session,
            userAgent: 'Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36' }
        : { viewport: DESK, storageState: session });
      await ctx.grantPermissions(['clipboard-read', 'clipboard-write']);
      await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true')` });
      return ctx;
    };
    // Generates and returns the links the backend made (and remembers the guest for cleanup).
    const generate = async (p: Page, label: 'Create link' | 'Add dates later') => {
      const answer = p.waitForResponse((r) => r.url().endsWith('/api/guests') && r.request().method() === 'POST', { timeout: 30_000 });
      await button(p, label).first().click();
      const r = await answer;
      need(`guest made with "${label}"`, r.ok(), String(r.status()));
      const made = (await r.json()) as Record<string, string | null>;
      bookings.push(made.booking_id!);
      return made;
    };

    // ── 1. Phone: keyboard room, calendar, Links ready ──
    let ctx = await newContext(true);
    page = await ctx.newPage();
    await openForm(page);
    await shot(page, `phone-form-${theme}`);

    // The whole sheet scrolls under its header: nothing is painted over the fields, and both buttons
    // can be reached.
    for (const h of [508, 420]) {
      await page.setViewportSize({ width: PHONE.width, height: h });
      await page.waitForTimeout(2_000);
      await semantics(page);
      await shot(page, `phone-form-keyboard${h}-${theme}`);
      await page.mouse.move(PHONE.width / 2, h - 80);
      await page.mouse.wheel(0, 2_000);
      await page.waitForTimeout(1_200);
      await semantics(page);
      const tile = await button(page, /^Check-out time:/).first().boundingBox();
      const gen = await button(page, 'Create link').first().boundingBox();
      check(`keyboard ${h}: Create link sits below the fields`, !!tile && !!gen && tile.y + tile.height <= gen.y, `tile ends ${tile ? Math.round(tile.y + tile.height) : '-'}, button starts ${gen ? Math.round(gen.y) : '-'}`);
      for (const n of ['Create link', 'Add dates later']) {
        const b = await button(page, n).first().boundingBox();
        check(`keyboard ${h}: ${n} can be scrolled to`, !!b && b.y >= 0 && b.y + b.height <= h);
      }
      await shot(page, `phone-form-keyboard${h}-end-${theme}`);
      await page.mouse.wheel(0, -2_000);
      await page.waitForTimeout(800);
    }
    await page.setViewportSize(PHONE);
    await page.waitForTimeout(2_000);
    await semantics(page);

    // The dates are buttons, not text fields: nothing can be typed into them.
    check('phone: the only text field is the guest name', (await fields(page)).length === 1, String((await fields(page)).length));
    await button(page, /^Check-in date:/).first().click();
    await page.waitForTimeout(1_500);
    check('phone: tapping the check-in date opens the calendar', await calendarOpen(page));
    await shot(page, `phone-calendar-${theme}`);
    await closeCalendar(page);
    check('phone: one Escape closes the calendar, not the sheet', !(await calendarOpen(page)) && (await screenText(page)).includes('Create link'));
    await button(page, /^Check-out date:/).first().click();
    await page.waitForTimeout(1_500);
    check('phone: tapping the check-out date opens the calendar', await calendarOpen(page));
    await closeCalendar(page);
    await semantics(page);
    check('phone: without dates Create link stays off', await button(page, 'Create link').first().isDisabled());

    const [inDay, outDay] = [day(1), day(3)];
    await button(page, /^Check-in date:/).first().click();
    await page.waitForTimeout(1_500);
    for (const d of [inDay, outDay]) {
      await button(page, dayLabel(d)).click();
      await page.waitForTimeout(500);
    }
    await press(page, 'Done');
    await shot(page, `phone-form-filled-${theme}`);
    await tapField(page, 'Guest name');
    await page.keyboard.type(`QA-T6-${stamp}`, { delay: 25 });
    await page.waitForTimeout(500);
    const made = await generate(page, 'Create link');
    // What was stored is the proof of what was picked (listing times 15:00 / 11:00, Mexico City = UTC-6).
    const [row] = (await (await host.rest(`guests?booking_id=eq.${made.booking_id}&select=check_in,check_out`)).json()) as { check_in: string; check_out: string }[];
    check('phone: the picked range is what was stored',
      Date.parse(row.check_in) === Date.parse(`${ymd(inDay)}T21:00:00Z`) && Date.parse(row.check_out) === Date.parse(`${ymd(outDay)}T17:00:00Z`),
      `${row.check_in} / ${row.check_out}`);
    await linksReady(page, 'phone', made);
    await ctx.close();

    // ── 2. Desktop: rounded calendar, Links ready ──
    ctx = await newContext(false);
    page = await ctx.newPage();
    await openForm(page);
    await shot(page, `desktop-form-${theme}`);
    await button(page, /^Check-in date:/).first().click();
    await page.waitForTimeout(1_500);
    check('desktop: tapping the check-in date opens the calendar', await calendarOpen(page));
    await shot(page, `desktop-calendar-${theme}`);
    // The calendar is 420x600 in the middle of the screen. Rounded: its very corner shows what is
    // behind, so it differs from the calendar's own surface 40 px along the same row.
    const left = (DESK.width - 420) / 2, top = (DESK.height - 600) / 2;
    const [corner, along] = await samplePoints(page, [[left + 2, top + 2], [left + 40, top + 2]]);
    check('desktop: the calendar corner is rounded', !near(corner, along, 8), `corner ${corner.join(',')} vs ${along.join(',')}`);
    await closeCalendar(page);
    const later = await generate(page, 'Add dates later');
    await linksReady(page, 'desktop', later);
    await ctx.close();

    // ── 3. Live chat: Copy stays outlined; the Stay editor behaves like the dialog ──
    for (const phone of [false, true]) {
      const where = phone ? 'phone' : 'desktop';
      ctx = await newContext(phone);
      page = await ctx.newPage();
      await page.goto(stagingUrlWithBypass(`/chat-live?booking=${made.booking_id}&property=${PROP}`), { waitUntil: 'networkidle', timeout: 60_000 });
      await page.waitForTimeout(8_000);
      await semantics(page);
      if (!phone) {
        const g = await isGold(page, 'Copy Guest chat web link');
        check('desktop chat: Copy is NOT gold', !g.gold, g.rgb);
        await shot(page, `desktop-chat-${theme}`);
      }
      await press(page, /^\d{1,2}( \w{3})?–\d{1,2} \w{3}/); // the quiet dates in the header
      await tapField(page, 'Check-in');
      check(`${where} Stay editor: tapping the field opens the calendar`, await calendarOpen(page));
      await shot(page, `${where}-stay-calendar-${theme}`);
      await closeCalendar(page);
      check(`${where} Stay editor: back to the editor`, !(await calendarOpen(page)) && (await screenText(page)).includes('Save dates'));
      await shot(page, `${where}-stay-editor-${theme}`);
      await ctx.close();
    }

    need('every check passed', bad.length === 0, bad.join('; '));
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, `failure-${theme}`); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
    for (const b of bookings) {
      try {
        const c = ((await (await host.rest(`conversations?booking_id=eq.${b}&select=id`)).json()) as { id: string }[])[0];
        await host.api('/api/conversations/resolve', { booking_id: b });
        if (c) await host.api('/api/conversations/archive', { conversation_id: c.id });
      } catch { /* cleanup is best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: STAGING_FRONTEND_URL=http://localhost:3000 npx tsx scenarios/t6.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runT6().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
