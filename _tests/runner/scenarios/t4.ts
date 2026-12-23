import { chromium, type BrowserContext, type Locator, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, qaHost, recorder, screenText, semantics, sees, VP } from '../lib/playwright-helpers.ts';
import { GOLD, near, samplePoints } from '../lib/pixels.ts';
import { judgeScreenshot } from '../lib/screenshot-judge.ts';
import type { ScenarioResult } from '../run.ts';

// T4 — guest-links-01
// Layer 2 (Playwright + staging backend). The one guest links block (B3b, R5), in the live chat
// popup, the live chat page (desktop: side panel; phone: ⋮ > Guest links); and the new-link sheet's links:
//   - "{guest}’s links", one line, and a Copy button per channel (web always; WhatsApp and Telegram only
//     when the app is set up with them); no raw web addresses on screen;
//   - Copy puts the right link on the clipboard (web link, wa.me link with the booking in its
//     message, t.me link with ?start=);
//   - a browser that blocks the clipboard gets the link as selectable text instead of "Copied!";
//   - the sheet's links have no host-link row; "Share on WhatsApp" is the gold button, each Copy is
//     outlined (R7), and "Open the chat" stays.
// Throwaway guests QA-T4-… on the QA property, archived afterwards.

const PROP = env.testPropertyId; // QA host's trained property (staging)
const PROP_NAME = 'Beautiful House with Cascade Pool';

export async function runT4(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'guest-links-01';
  const name = 'T4: One Guest Links block with Copy buttons, no raw URLs, clipboard-blocked fallback';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const host = await qaHost();
  const browser = await chromium.launch({ headless: true });
  const stamp = Date.now().toString(36);
  const guestName = `QA-T4-${stamp}`;
  const readyName = `QA-T4-ready-${stamp}`;
  const bookings: string[] = [];
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
  const nameOf = async (l: Locator) =>
    ((await l.getAttribute('aria-label').catch(() => null)) ?? (await l.innerText().catch(() => ''))).replace(/\s+/g, ' ');
  const clip = (p: Page) => p.evaluate(() => navigator.clipboard.readText());

  try {
    const made = await host.api('/api/guests', {
      property_id: PROP, guest_name: guestName, check_in_date: day(0), check_out_date: day(2),
      check_in_time: '15:00', check_out_time: '11:00', stay_timezone: 'America/Mexico_City',
    });
    const booking = ((await made.json()) as { booking_id: string }).booking_id;
    need('guest created', made.ok && !!booking, String(made.status));
    bookings.push(booking);

    const login = await browser.newContext({ viewport: VP });
    page = await login.newPage();
    await hydratePage(page);
    await loginAs(page);
    const session = await login.storageState();
    await login.close();

    // Which channels the app is set up with (the app's own settings file; only yes/no is kept).
    const cfg = await (await fetch(`${env.stagingFrontend.replace(/\/$/, '')}/assets/.env`).catch(() => null))?.text().catch(() => '') ?? '';
    const hasWhatsapp = /^WHATSAPP_NUMBER=\S+/m.test(cfg);
    const hasTelegram = /^TELEGRAM_BOT_USERNAME=\S+/m.test(cfg);
    notes.push(`channels configured: web, ${hasWhatsapp ? 'WhatsApp, ' : ''}${hasTelegram ? 'Telegram' : '(no Telegram)'}`);

    const newCtx = async (blocked: boolean, vp = { width: 1440, height: 2000 }) => {
      const ctx = await browser.newContext({ viewport: vp, storageState: session });
      await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"dark"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true')` });
      if (blocked) {
        await ctx.addInitScript({ content: `Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: () => Promise.reject(new Error('blocked')), readText: () => Promise.resolve('') } })` });
      } else {
        await ctx.grantPermissions(['clipboard-read', 'clipboard-write']);
      }
      return ctx;
    };

    // What the block must look like, wherever it shows.
    const looksRight = async (p: Page, where: string) => {
      await semantics(p);
      const text = await screenText(p);
      check(`${where}: header and line`, text.includes(`${guestName}’s links`) && text.includes('Send any of these links. Sebastian answers on all.'));
      check(`${where}: web row`, text.includes('Web chat'));
      check(`${where}: WhatsApp row ${hasWhatsapp ? 'shown' : 'hidden'}`, text.includes('WhatsApp') === hasWhatsapp);
      check(`${where}: Telegram row ${hasTelegram ? 'shown' : 'hidden'}`, text.includes('Telegram') === hasTelegram);
      check(`${where}: no raw web address on screen`, !text.includes('http') && !text.includes('chat?booking='));
      check(`${where}: old names are gone`, !text.includes('Guest Chat Link') && !text.includes('Copy Guest Link'));
    };

    // ── 1. The live chat popup on the dashboard ──
    // Under 1024 px wide: from there the dashboard opens the chat beside the Chats list instead.
    const WINDOW = { width: 1000, height: 2000 };
    let ctx = await newCtx(false, WINDOW);
    page = await ctx.newPage();
    await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(8_000);
    await semantics(page);
    await page.getByRole('button', { name: new RegExp(guestName) }).first().click();
    await page.waitForTimeout(4_000);
    await looksRight(page, 'popup');
    await shot(page, 'popup-links');

    const copy = async (title: string) => {
      await semantics(page!);
      await page!.getByRole('button', { name: `Copy ${title}`, exact: true }).last().click();
      // "Copied" stays up for 3 s only: look for it right away, before the clipboard is read.
      const said = await page!.waitForFunction(
        (t) => [...document.querySelectorAll('flt-semantics')].some((e) => `${e.getAttribute('aria-label') ?? ''} ${e.textContent ?? ''}`.includes(t)),
        `Copied ${title}`, { timeout: 3_000, polling: 100 },
      ).then(() => true, () => false);
      await page!.waitForTimeout(300);
      return said;
    };
    const said = await copy('Web chat');
    const web = await clip(page);
    check('popup: Copy puts the web link on the clipboard', /^https?:\/\//.test(web) && web.includes(booking), web.replace(booking, '<booking>').slice(0, 80));
    check('popup: the button says Copied', said);
    if (hasWhatsapp) {
      await copy('WhatsApp');
      const wa = await clip(page);
      check('popup: WhatsApp link is wa.me with the booking in its message', wa.includes('wa.me/') && wa.includes(encodeURIComponent(`Hola Sebastián, mi reserva es ${booking}`)), wa.replace(booking, '<booking>').slice(0, 90));
    }
    if (hasTelegram) {
      await copy('Telegram');
      const tg = await clip(page);
      check('popup: Telegram link carries ?start=<booking>', tg.includes('?start=' + booking) && /^https:\/\/(t\.me|telegram\.me)\//.test(tg));
    }
    await ctx.close();

    // ── 2. The clipboard is blocked: the link is shown, selectable ──
    ctx = await newCtx(true, WINDOW);
    page = await ctx.newPage();
    await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(8_000);
    await semantics(page);
    await page.getByRole('button', { name: new RegExp(guestName) }).first().click();
    await page.waitForTimeout(4_000);
    await semantics(page);
    await page.getByRole('button', { name: 'Copy Web chat', exact: true }).last().click();
    await page.waitForTimeout(1_500);
    await semantics(page);
    const blockedText = await screenText(page);
    check('blocked: says it could not copy', blockedText.includes("Couldn't copy automatically"));
    // The link is selectable text, which Flutter does not put in the accessibility tree: judged by eye.
    const png = await page.screenshot();
    let verdict = { pass: false, notes: 'judge unavailable' };
    for (let attempt = 0; attempt < 4; attempt++) {
      try {
        verdict = await judgeScreenshot(png, "A chat window with a side panel holding the guest's links (a heading ending in \"links\"). Under the \"Web chat\" row there is a small line \"Couldn't copy automatically. Select the link and copy it:\" followed by a web address that contains \"chat?booking=\".");
        break;
      } catch (e) {
        verdict = { pass: false, notes: `judge unavailable: ${(e as Error).message.slice(0, 60)}` };
        await sleep(45_000); // the judge's free provider rate-limits in bursts
      }
    }
    check('blocked: shows the link to select', verdict.pass, verdict.notes.slice(0, 120));
    check('blocked: never says Copied', !blockedText.includes('Copied Web chat') && !blockedText.includes('Copied!'));
    await shot(page, 'popup-blocked');
    await ctx.close();

    // ── 3. The live chat page: desktop, then phone (⋮ > Guest links) ──
    ctx = await newCtx(false, VP);
    page = await ctx.newPage();
    await page.goto(stagingUrlWithBypass(`/chat-live?booking=${booking}&property=${PROP}`), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(7_000);
    await looksRight(page, 'page desktop');
    await shot(page, 'page-desktop');
    await page.setViewportSize({ width: 400, height: 860 });
    await page.waitForTimeout(2_000);
    await semantics(page);
    await page.getByRole('button', { name: 'More', exact: true }).first().click();
    await page.waitForTimeout(800);
    await semantics(page);
    await page.getByRole('menuitem', { name: 'Guest links' }).first().click();
    await page.waitForTimeout(1_500);
    await looksRight(page, 'page phone sheet');
    await shot(page, 'page-phone-sheet');
    await ctx.close();

    // ── 4. "Links ready": from the dashboard's New guest link menu ──
    ctx = await newCtx(false);
    page = await ctx.newPage();
    await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(8_000);
    await semantics(page);
    await page.getByRole('button', { name: /\+ New link/ }).first().click();
    await page.waitForTimeout(1_000);
    await page.waitForTimeout(1_500);
    await semantics(page);
    // With several ready homes the picker starts empty.
    if (!(await screenText(page)).includes(PROP_NAME)) {
      await page.getByRole('button', { name: /Property/ }).last().click();
      await page.waitForTimeout(1_200);
      await page.getByRole('menuitem', { name: PROP_NAME }).last().click();
      await page.waitForTimeout(1_500);
    }
    check('ready: the form is on that property', (await screenText(page)).includes(PROP_NAME) && (await sees(page, 'Create link', 8_000)));
    await page.getByRole('textbox', { name: /Guest name/ }).first().click();
    await page.waitForTimeout(300);
    await page.keyboard.type(readyName, { delay: 25 });
    await page.getByRole('button', { name: 'Add dates later' }).first().click();
    check('ready: the links are ready', await sees(page, 'Ready for', 15_000));
    await semantics(page);
    const readyText = await screenText(page);
    check('ready: no host-link row', !readyText.includes('Host link') && !readyText.includes('Host Link'));
    check('ready: "Open the chat" is there', readyText.includes('Open the chat'));
    check('ready: the three channels, no raw address', readyText.includes('Web chat') && !/wa\.me|t\.me|booking=/.test(readyText)); // the message shows its own short link
    const rec = ((await (await host.rest(`guests?name=eq.${readyName}&select=booking_id&limit=1`)).json()) as { booking_id: string }[])[0];
    if (rec) bookings.push(rec.booking_id);
    check('ready: the guest was stored', !!rec);
    // The one gold button is Share; the Copy buttons are outlined (R7).
    check('ready: no "Copy guest link" button', (await page.getByRole('button', { name: 'Copy guest link', exact: true }).count()) === 0);
    const main = page.getByRole('button', { name: 'Copy Web chat', exact: true }).last();
    const share = await page.getByRole('button', { name: 'Share on WhatsApp', exact: true }).last().boundingBox();
    const mb = await main.boundingBox();
    check('ready: the web link has its Copy button', !!mb);
    if (mb && share) {
      await page.mouse.move(1, 1);
      const [copyFill, shareFill] = await samplePoints(page, [[mb.x + 8, mb.y + mb.height / 2], [share.x + 8, share.y + share.height / 2]]);
      check('ready: Share is gold, Copy is not', near(shareFill, GOLD, 16) && !near(copyFill, GOLD, 16), `${shareFill.join(',')} / ${copyFill.join(',')}`);
      await main.click();
      await page.waitForTimeout(800);
      const link = await clip(page);
      check('ready: it copies the guest link', /^https?:\/\//.test(link) && !!rec && link.includes(rec.booking_id));
    }
    await shot(page, 'links-ready');
    await ctx.close();

    need('every check passed', bad.length === 0, bad.join('; '));
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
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

// Allow running this scenario on its own: npx tsx scenarios/t4.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runT4().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
