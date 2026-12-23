import { chromium, type BrowserContext, type Locator, type Page, type Route } from 'playwright';
import { fakeDashboard, type FakeData, type FakeProp } from '../lib/fake-dashboard.ts';
import { stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, openFirstHomeCard, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { GOLD, near, pixels, samplePoints, type Box } from '../lib/pixels.ts';
import { qaLocale } from './i1.ts';
import type { ScenarioResult } from '../run.ts';

// R7 — new-link-sheet-01 (S5)
// Layer 2 (Playwright). The new guest link sheet: bottom sheet under 900 px, window from 900.
// Homes, listing times and the create call are all answered in the browser (fakeDashboard + routes),
// so no guest is ever written. The one real write is the QA host's ui_locale (reset at the end).

const PHONE = { width: 390, height: 844 };
const SMALL = { width: 360, height: 740 };
const LANDSCAPE = { width: 932, height: 340 };
const A: FakeProp = { id: '00000000-0000-4000-8000-0000000000f1', name: 'Casita Costa', status: 'Trained', master: true };
const B: FakeProp = { id: '00000000-0000-4000-8000-0000000000f2', name: 'Villa Los Arcos', status: 'Trained', master: true };
const C: FakeProp = { id: '00000000-0000-4000-8000-0000000000f3', name: 'Loft Centro', status: 'Training' };
const LINKS = {
  booking_id: 'R7FAKE01',
  guest_chat_url: 'https://app.example/chat?booking=R7FAKE01',
  host_chat_url: 'https://app.example/chat-live?booking=R7FAKE01',
  telegram_link: 'https://t.me/example_bot?start=R7FAKE01',
  whatsapp_link: 'https://wa.me/520000000000?text=R7FAKE01',
};

const WARM = "Meet Sebastian, my assistant. He's available any time for anything you need during your stay: check-in, Wi-Fi, local tips… Message him here:";
const MESSAGE = (guest: string, words: string) =>
  `Hi${guest && ` ${guest}`}! ${words} ${new URL(stagingUrlWithBypass()).origin}/g/${LINKS.booking_id}\nJust send the message that appears when it opens.`;

const two = (): FakeData => ({ properties: [A, B, { ...C, heartbeat: new Date().toISOString() }] });
const one = (): FakeData => ({ properties: [A] });
const day = (offset: number) => new Date(Date.now() + offset * 86_400_000);
// The range picker's day-cell label, e.g. "20, Wednesday, January 20, 2027".
const dayLabel = (d: Date) =>
  `${d.getDate()}, ${d.toLocaleDateString('en-US', { weekday: 'long' })}, ${d.toLocaleDateString('en-US', { month: 'long' })} ${d.getDate()}, ${d.getFullYear()}`;

const LONG: FakeProp = { id: '00000000-0000-4000-8000-0000000000f4', name: 'Casa de Huéspedes con Alberca y Terraza en la Montaña', status: 'Trained', master: true };

const luminance = ([r, g, b]: number[]) => {
  const c = (v: number) => (v / 255 <= 0.03928 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4);
  return 0.2126 * c(r) + 0.7152 * c(g) + 0.0722 * c(b);
};
// Contrast of the text inside a box that holds only that text (as T1 measures it): the background is
// the median pixel, the text the pixel furthest from it.
async function contrast(page: Page, box: Box): Promise<number> {
  const lum = (await pixels(page, box)).map(luminance).sort((a, b) => a - b);
  const bg = lum[lum.length >> 1];
  const text = bg < 0.2 ? lum[lum.length - 1] : lum[0];
  return (Math.max(bg, text) + 0.05) / (Math.min(bg, text) + 0.05);
}
// The smallest on-screen node carrying this text.
async function textBox(page: Page, text: string): Promise<Box | null> {
  const found = page.getByText(text, { exact: false });
  let best: Box | null = null;
  for (let i = 0; i < (await found.count()); i++) {
    const b = await found.nth(i).boundingBox();
    if (b && b.width > 0 && (!best || b.width * b.height < best.width * best.height)) best = b;
  }
  return best;
}

type Create = 'ok' | 'slow' | 'drop' | 'error500' | 'not-trained';
type Server = { create: Create; posts: Record<string, string>[]; saved?: Record<string, string>; saveFails?: boolean; noTimezone?: boolean; slowDefaultsFor?: string };

const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET,POST' };
const answer = (r: Route, body: unknown, status = 200) =>
  r.fulfill({ status, contentType: 'application/json', headers: cors, body: JSON.stringify(body) });

// `**/api/**`: the local release build asks its own origin, not the staging backend.
async function fakeBackend(ctx: BrowserContext, s: Server) {
  await ctx.route('**/api/properties/*/stay-defaults*', async (r) => {
    if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
    const isA = r.request().url().includes(A.id);
    if (s.slowDefaultsFor && r.request().url().includes(s.slowDefaultsFor)) await new Promise((ok) => setTimeout(ok, 3_000));
    return answer(r, {
      timezone: s.noTimezone ? null : 'America/Mexico_City', timezone_source: 'listing',
      check_in_time: isA ? '15:00' : '14:00', check_out_time: isA ? '11:00' : '10:00',
    });
  });
  await ctx.route('**/api/guests', async (r) => {
    if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
    s.posts.push(r.request().postDataJSON());
    if (s.create === 'drop') return r.abort('connectionfailed');
    if (s.create === 'error500') return answer(r, { detail: 'boom' }, 500);
    if (s.create === 'not-trained') return answer(r, { detail: "This property hasn't finished training yet — merge it before creating a guest link." }, 422);
    if (s.create === 'slow') await new Promise((ok) => setTimeout(ok, 1_500));
    return answer(r, LINKS);
  });
  // How the message to guests is worded lives in the account: answered here, so the QA host's is never written.
  await ctx.route('**/auth/v1/user*', async (r) => {
    if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: { ...cors, 'access-control-allow-methods': 'GET,PUT' } });
    if (r.request().method() !== 'PUT') return r.fallback();
    if (s.saveFails) return answer(r, { msg: 'boom' }, 500);
    s.saved = r.request().postDataJSON().data;
    const token = r.request().headers().authorization.split('.')[1];
    const { sub, email } = JSON.parse(Buffer.from(token, 'base64url').toString());
    return answer(r, { id: sub, aud: 'authenticated', role: 'authenticated', email, app_metadata: {}, user_metadata: s.saved, created_at: '2026-01-01T00:00:00Z' });
  });
}

export async function runR7(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'new-link-sheet-01';
  const name = 'R7: new guest link sheet — home picker, listing times, one create, share, failures, Back, resize, Spanish';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const before = await db.get();
  const browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };

  let session: Awaited<ReturnType<BrowserContext['storageState']>>;
  const open = async (
    viewport: { width: number; height: number }, data: FakeData, server: Server,
    opts: { theme?: 'dark' | 'light'; walkthrough?: boolean } = {},
  ) => {
    await page?.context().close();
    const ctx = await browser.newContext({ viewport, storageState: session, locale: 'en-US', hasTouch: viewport.width < 600 });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${opts.theme ?? 'light'}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true');`
      + (opts.walkthrough ? '' : ` localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true')`) });
    await ctx.grantPermissions(['clipboard-read', 'clipboard-write']);
    await ctx.route('https://wa.me/**', (r) => r.fulfill({ status: 200, contentType: 'text/html', body: 'wa' }));
    await fakeDashboard(ctx, data);
    await fakeBackend(ctx, server);
    page = await ctx.newPage();
    await hydratePage(page);
    await semantics(page);
    return page;
  };

  const button = (p: Page, n: string | RegExp) => p.getByRole('button', { name: n, exact: typeof n === 'string' });
  const press = async (p: Page, n: string | RegExp, wait = 1_200) => {
    await button(p, n).last().click();
    await p.waitForTimeout(wait);
  };
  const newLink = (p: Page) => press(p, /\+ New link|\+ Nuevo link/);
  const isOpen = async (p: Page) => (await screenText(p)).includes('New link for your guest');
  const disabled = async (l: Locator) => (await l.getAttribute('aria-disabled')) === 'true' || (await l.isDisabled());
  const create = (p: Page) => button(p, 'Create link').last();
  // The home picker is the one button that shows a home name or the field's label.
  const openPicker = async (p: Page, shows: RegExp = /Property|Casita Costa|Villa Los Arcos/) => press(p, shows);
  const pickHome = async (p: Page, home: string, shows?: RegExp) => {
    await openPicker(p, shows);
    await p.getByRole('menuitem', { name: home }).last().click();
    await p.waitForTimeout(1_200);
  };
  // The calendar builds only the months near the screen: wheel down until the day is there.
  const tapDay = async (p: Page, d: Date) => {
    const vp = p.viewportSize()!;
    const cell = button(p, dayLabel(d));
    for (let i = 0; i < 12; i++) {
      const bb = (await cell.count()) ? await cell.boundingBox() : null;
      if (bb && bb.y >= 0 && bb.y + bb.height < vp.height - 60) break;
      await p.mouse.move(vp.width / 2, vp.height / 2);
      await p.mouse.wheel(0, 200);
      await p.waitForTimeout(600);
    }
    await cell.click();
    await p.waitForTimeout(500);
  };
  const pickDates = async (p: Page, from: number, to: number) => {
    await press(p, /^Check-in date:/, 1_800);
    await semantics(p);
    await tapDay(p, day(from));
    await tapDay(p, day(to));
    await press(p, 'Done');
  };
  const readable = async (p: Page, label: string, box: Box | null) => {
    const value = box ? await contrast(p, box) : 0;
    check(`${label}: at least 4.5:1`, value >= 4.5, value.toFixed(2));
  };
  const nameField = (p: Page) => p.getByRole('textbox', { name: /Guest name|Nombre del huésped/ }).first();
  const typeName = async (p: Page, text: string) => {
    await nameField(p).click();
    await p.waitForTimeout(300);
    await p.keyboard.type(text, { delay: 30 });
    await p.waitForTimeout(500);
  };
  // Gold = the fill just inside the button's left edge.
  const isGold = async (p: Page, n: string) => {
    const bb = await button(p, n).last().boundingBox();
    if (!bb) return false;
    await p.mouse.move(1, 1);
    await p.waitForTimeout(400);
    const [px] = await samplePoints(p, [[bb.x + 8, bb.y + bb.height / 2]]);
    return near(px, GOLD, 16);
  };
  const wheelToEnd = async (p: Page) => {
    const vp = p.viewportSize()!;
    await p.mouse.move(vp.width / 2, vp.height - 60);
    await p.mouse.wheel(0, 2_000);
    await p.waitForTimeout(1_000);
  };
  const onScreen = async (p: Page, l: Locator) => {
    const bb = await l.boundingBox();
    return !!bb && bb.y >= 0 && bb.y + bb.height <= p.viewportSize()!.height + 1;
  };

  try {
    await db.set('en');
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── A. Phone, two ready homes: empty picker, late times ignored, one create, the links ──
    {
      const s: Server = { create: 'slow', posts: [], slowDefaultsFor: A.id };
      const p = await open(PHONE, two(), s);
      await newLink(p);
      await semantics(p);
      need('A the sheet opens', await isOpen(p));
      check('A two ready homes: no times until one is picked', (await button(p, 'Check-in time: --:--').count()) > 0);
      check('A no home picked: Create link is off', await disabled(create(p)));
      await shot(p, 'r7-390-light-empty');

      await openPicker(p, /Property/);
      const menu = await screenText(p);
      check('A picker lists both ready homes and the training one with its reason',
        menu.includes(A.name) && menu.includes(B.name) && menu.includes(C.name) && menu.includes('Still training'), menu.slice(0, 300));
      await shot(p, 'r7-390-light-picker');
      await p.getByRole('menuitem', { name: A.name }).last().click();
      await p.waitForTimeout(600); // its times are still on the way
      await pickHome(p, B.name);
      await p.waitForTimeout(3_500); // Casita Costa's late answer arrives now
      check('A the late answer of the first home is ignored',
        (await button(p, 'Check-in time: 14:00').count()) === 1 && (await button(p, 'Check-out time: 10:00').count()) === 1);

      await typeName(p, 'Sofia');
      await pickDates(p, 10, 14);
      await shot(p, 'r7-390-light-form');
      check('A Create link is gold', await isGold(p, 'Create link'));
      await create(p).click();
      await create(p).click({ force: true, timeout: 2_000 }).catch(() => {});
      await p.waitForTimeout(3_000);
      await semantics(p);
      check('A a double tap sends one create', s.posts.length === 1, String(s.posts.length));
      const body = s.posts[0] ?? {};
      check('A what was sent: the picked home, name, dates and times',
        body.property_id === B.id && body.guest_name === 'Sofia' && body.check_in_time === '14:00' && body.check_out_time === '10:00' && !!body.check_in_date,
        JSON.stringify(body));

      const links = await screenText(p);
      check('A title, home and the closing line', links.includes('Ready for Sofia') && links.includes(B.name) && links.includes('Send any of these links. Sebastian answers on all.'), links.slice(0, 400));
      check('A no long address on screen, only the short link in the message', !/wa\.me|t\.me|booking=/.test(links));
      check('A the first link shows the message and asks if they like it', links.includes('Do you like this message?') && links.replace(/\s+/g, ' ').includes(MESSAGE('Sofia', WARM).replace(/\s+/g, ' ')));
      check('A the one gold button is Share', (await isGold(p, 'Share on WhatsApp')) && !(await isGold(p, 'Copy WhatsApp')));
      await shot(p, 'r7-390-light-links');
      for (const [n, url] of [['WhatsApp', LINKS.whatsapp_link], ['Telegram', LINKS.telegram_link], ['Web chat', LINKS.guest_chat_url]]) {
        await press(p, `Copy ${n}`, 600);
        check(`A Copy ${n} copies that link and says so`,
          (await p.evaluate(() => navigator.clipboard.readText())) === url && (await button(p, `Copied ${n}`).count()) === 1);
      }
      const popup = p.context().waitForEvent('page', { timeout: 8_000 });
      await press(p, 'Share on WhatsApp', 500);
      const wa = await popup;
      const text = new URL(wa.url()).searchParams.get('text') ?? '';
      check('A Share opens WhatsApp with the message and no contact', wa.url().startsWith('https://wa.me/?text=')
        && text === MESSAGE('Sofia', WARM), text);
      await wa.close();
      await semantics(p);
      check('A shared as it was: kept, and the question is gone', s.saved?.guest_message_style === 'warm'
        && !(await screenText(p)).includes('Do you like this message?') && (await screenText(p)).includes('Message for your guest') && (await button(p, 'Edit message').count()) === 1, JSON.stringify(s.saved));
      await p.mouse.click(195, 30); // above the sheet
      await p.waitForTimeout(1_200);
      check('A a tap outside closes it', !(await screenText(p)).includes('Ready for Sofia'));
    }

    // ── M. The message: short, their own words, kept for the next guest, a failed save still shares ──
    {
      const s: Server = { create: 'ok', posts: [] };
      const p = await open(PHONE, one(), s);
      const makeLink = async () => {
        await newLink(p);
        await semantics(p);
        await press(p, 'Add dates later', 2_000);
        await semantics(p);
      };
      const shared = async () => {
        const popup = p.context().waitForEvent('page', { timeout: 8_000 });
        await press(p, 'Share on WhatsApp', 500);
        const wa = await popup;
        const text = new URL(wa.url()).searchParams.get('text') ?? '';
        await wa.close();
        await semantics(p);
        return text;
      };
      await makeLink();
      await press(p, 'Edit message', 1_000);
      await semantics(p);
      await shot(p, 'r7-390-light-message-choices');
      await p.getByRole('radio', { name: /In my own words/ }).click();
      await p.waitForTimeout(800);
      check('M own words, still empty: cannot be saved', await disabled(button(p, 'Use this message').last()));
      await p.getByRole('textbox').last().click();
      await p.waitForTimeout(400);
      await p.keyboard.type('Ask Sebastian anything, day or night:', { delay: 15 });
      await p.waitForTimeout(500);
      await wheelToEnd(p);
      await semantics(p);
      await shot(p, 'r7-390-light-message-own');
      await press(p, 'Use this message', 1_500);
      await semantics(p);
      check('M own words are kept', s.saved?.guest_message_own === 'Ask Sebastian anything, day or night:' && s.saved?.guest_message_style === 'own', JSON.stringify(s.saved));
      const own = await shared();
      check('M own words are what is shared, with greeting and link', own === MESSAGE('', 'Ask Sebastian anything, day or night:'), own);
      await press(p, 'Copy message', 600);
      check('M Copy message copies the whole message and says so', (await p.evaluate(() => navigator.clipboard.readText())) === own && (await button(p, 'Message copied').count()) === 1);
      await press(p, 'Close');
      await makeLink();
      check('M the next guest: no question, their words again', !(await screenText(p)).includes('Do you like this message?')
        && (await shared()) === own);
      await press(p, 'Edit message', 1_000);
      await semantics(p);
      s.saveFails = true;
      await p.getByRole('radio', { name: /^Short/ }).click();
      await press(p, 'Use this message', 1_000);
      check('M a failed save says so', await sees(p, "Your changes weren't saved", 4_000));
      await shot(p, 'r7-390-light-message-not-kept');
      check('M and the new wording is shared anyway', (await shared()) === MESSAGE('', 'For anything about your stay, message Sebastian, my assistant, here:'));
    }

    // ── S. The short link itself: opens WhatsApp with the booking typed; a broken one says so ──
    for (const lang of ['es-MX', 'en-US']) {
      const ctx = await browser.newContext({ viewport: PHONE, locale: lang });
      let asked = '';
      // Held back, so the page itself can be read.
      await ctx.route(/wa\.me|\/chat\?booking=/, (r) => { asked = r.request().url(); return r.fulfill({ status: 204 }); });
      const p = await ctx.newPage();
      const url = new URL(stagingUrlWithBypass());
      url.pathname = '/g/casita-costa-ab12cd34ef';
      await p.goto(url.href, { waitUntil: 'commit' });
      await p.waitForTimeout(1_500);
      check(`S ${lang}: goes to WhatsApp (or the web chat) with the booking`,
        asked.includes('wa.me/') ? new URL(asked).searchParams.get('text') === 'Hola Sebastián, mi reserva es casita-costa-ab12cd34ef' : asked.endsWith('/chat?booking=casita-costa-ab12cd34ef'), asked);
      const said = await p.locator('main').innerText();
      check(`S ${lang}: a button in that language if it did not open by itself`, /Abrir/.test(said) === (lang === 'es-MX') && (await p.locator('#go').getAttribute('href')) === asked.replace(new URL(url.href).origin, ''), said);
      await shot(p, `r7-short-link-${lang}`);
      asked = '';
      url.pathname = '/g/%22%3E%3Cscript%3E';
      await p.goto(url.href, { waitUntil: 'commit' });
      await p.waitForTimeout(1_500);
      check(`S ${lang}: a broken link says so and goes nowhere`, asked === '' && /no funciona|doesn't work/.test(await p.locator('main').innerText()) && !(await p.locator('#go').isVisible()));
      await ctx.close();
    }

    // ── B. A lost or bad answer: one create, the form keeps its text, the line says what to do ──
    for (const [mode, want] of [
      ['drop', 'Check Chats before trying again'],
      ['error500', 'Check Chats before trying again'],
      ['not-trained', "Sebastian hasn't finished learning this home."],
    ] as const) {
      const s: Server = { create: mode, posts: [] };
      const p = await open(PHONE, one(), s);
      await newLink(p);
      await semantics(p);
      check(`B ${mode}: one ready home is already picked`, (await button(p, 'Check-in time: 15:00').count()) === 1);
      await typeName(p, 'Ana');
      await pickDates(p, 5, 7);
      await create(p).click();
      await p.waitForTimeout(5_000); // past ApiClient's 1.5 s retry
      await semantics(p);
      check(`B ${mode}: exactly one create was sent`, s.posts.length === 1, String(s.posts.length));
      check(`B ${mode}: the line is in the sheet`, await sees(p, want, 3_000));
      check(`B ${mode}: the form is still there and can be retried`, (await isOpen(p)) && !(await disabled(create(p))));
      await shot(p, `r7-390-light-${mode}`);
    }

    // ── C. No time zone; Add dates later; Back; drag the handle down ──
    {
      const s: Server = { create: 'ok', posts: [], noTimezone: true };
      const p = await open(PHONE, one(), s);
      await newLink(p);
      await semantics(p);
      await pickDates(p, 5, 7);
      await create(p).click();
      await p.waitForTimeout(2_000);
      check('C no time zone: nothing sent, the line points to Add dates later', s.posts.length === 0 && (await sees(p, 'Use “Add dates later”', 3_000)));
      await press(p, 'Add dates later', 2_000);
      await semantics(p);
      check('C add later: no dates sent', s.posts.length === 1 && !s.posts[0].check_in_date, JSON.stringify(s.posts[0]));
      check('C add later: "Ready for your guest · No dates yet"', (await sees(p, 'Ready for your guest')) && (await sees(p, 'No dates yet')));
      await shot(p, 'r7-390-light-links-nodates');
      await press(p, 'Close');

      await newLink(p);
      await semantics(p);
      await press(p, /^Check-in date:/, 1_800);
      await p.goBack();
      await p.waitForTimeout(1_200);
      await semantics(p);
      check('C Back closes the calendar first', (await isOpen(p)) && !(await screenText(p)).includes('Select check-in and check-out'));
      await p.goBack();
      await p.waitForTimeout(1_200);
      await semantics(p);
      check('C Back closes the sheet and stays in the app', !(await isOpen(p)) && (await button(p, /\+ New link/).count()) > 0);

      await newLink(p);
      await semantics(p);
      // The header is the drag area; ✕ sits in it, the title to its left.
      const x = await button(p, 'Close').last().boundingBox();
      need('C the header has a box', !!x);
      await p.mouse.move(150, x!.y + 20);
      await p.mouse.down();
      await p.mouse.move(150, x!.y + 280, { steps: 12 });
      await p.mouse.up();
      await p.waitForTimeout(1_200);
      check('C dragging the header down closes it', !(await isOpen(p)));
    }

    // ── D. Desktop dark: window, resize keeps the text, the home card's popup leads here too ──
    {
      const s: Server = { create: 'ok', posts: [] };
      const p = await open(VP, two(), s, { theme: 'dark' });
      await newLink(p);
      await semantics(p);
      need('D the window opens from the sidebar', await isOpen(p));
      await shot(p, 'r7-1440-dark-empty');
      await pickHome(p, A.name, /Property/);
      await typeName(p, 'Marta');
      await pickDates(p, 3, 6);
      await shot(p, 'r7-1440-dark-form');
      await p.setViewportSize(PHONE);
      await p.waitForTimeout(2_000);
      await semantics(p);
      check('D still open after the resize', await isOpen(p));
      await create(p).click();
      await p.waitForTimeout(2_000);
      check('D the name, home and dates survived the resize',
        s.posts[0]?.guest_name === 'Marta' && s.posts[0]?.property_id === A.id && !!s.posts[0]?.check_out_date, JSON.stringify(s.posts[0]));
      await p.setViewportSize(VP);
      await p.waitForTimeout(2_000);
      await semantics(p);
      await shot(p, 'r7-1440-dark-links');
      await p.keyboard.press('Escape');
      await p.waitForTimeout(1_200);
      check('D Esc closes it', !(await screenText(p)).includes('Ready for Marta'));

      await openFirstHomeCard(p);
      await semantics(p);
      await press(p, 'New Guest Link', 2_500);
      await semantics(p);
      check('D from a home card popup: that home, its times', (await isOpen(p)) && (await button(p, /^Check-in time: 1[45]:00/).count()) === 1);
      await shot(p, 'r7-1440-dark-from-card');
    }

    // ── E. Narrow and short screens: everything can be reached ──
    for (const [label, vp] of [['360', SMALL], ['932x340', LANDSCAPE]] as const) {
      const s: Server = { create: 'ok', posts: [] };
      const p = await open(vp, one(), s, { theme: label === '360' ? 'light' : 'dark' });
      await newLink(p);
      await semantics(p);
      await shot(p, `r7-${label}-form-top`);
      await wheelToEnd(p);
      await semantics(p);
      check(`E ${label}: Create link can be scrolled to`, await onScreen(p, create(p)));
      await shot(p, `r7-${label}-form-bottom`);
      await press(p, 'Add dates later', 2_000);
      await semantics(p);
      await shot(p, `r7-${label}-links-top`);
      await wheelToEnd(p);
      await semantics(p);
      check(`E ${label}: Open the chat can be scrolled to`, await onScreen(p, button(p, 'Open the chat').last()));
      await shot(p, `r7-${label}-links-bottom`);
    }

    // ── F. Walkthrough at 1000 px: waits for a home, tip beside the window, ✕ locked ──
    {
      const s: Server = { create: 'ok', posts: [] };
      const p = await open({ width: 1000, height: 800 }, two(), s, { walkthrough: true, theme: 'dark' });
      await newLink(p);
      await semantics(p);
      check('F no home yet: no tip, ✕ works', !(await screenText(p)).includes('Create a guest link') && !(await disabled(button(p, 'Close').last())));
      await pickHome(p, A.name, /Property/);
      await p.waitForTimeout(2_000);
      await semantics(p);
      check('F the tip starts once a home is picked', await sees(p, 'Create a guest link'));
      check('F ✕ and Add dates later are locked', (await disabled(button(p, 'Close').last())) && (await disabled(button(p, 'Add dates later').last())));
      await shot(p, 'r7-1000-dark-walkthrough');
      await p.keyboard.press('Escape');
      await p.mouse.click(20, 400);
      await p.waitForTimeout(1_000);
      check('F neither Esc nor a click outside closes it', await isOpen(p));
      // Under 1000 px the tip is hidden, so nothing may stay locked.
      await p.setViewportSize({ width: 990, height: 800 });
      await p.waitForTimeout(2_000);
      await semantics(p);
      check('F narrower than 1000: no tip, ✕ and Add dates later work again',
        !(await screenText(p)).includes('Create a guest link') && !(await disabled(button(p, 'Close').last())) && !(await disabled(button(p, 'Add dates later').last())));
      await p.setViewportSize({ width: 1000, height: 800 });
      await p.waitForTimeout(2_000);
      await semantics(p);
      check('F back at 1000: tip and lock return', (await sees(p, 'Create a guest link', 3_000)) && (await disabled(button(p, 'Close').last())));
      await create(p).click();
      await p.waitForTimeout(2_500);
      await semantics(p);
      check('F the walkthrough name and dates were filled in', s.posts[0]?.guest_name === 'Test walkthrough' && !!s.posts[0]?.check_in_date, JSON.stringify(s.posts[0]));
      await shot(p, 'r7-1000-dark-walkthrough-links');
    }

    // ── H. 360, a long home name, a check-out next year; contrast of the small coloured text ──
    for (const theme of ['light', 'dark'] as const) {
      const s: Server = { create: 'not-trained', posts: [] };
      const p = await open(SMALL, { properties: [LONG, B, { ...C, heartbeat: new Date().toISOString() }] }, s, { theme });
      await newLink(p);
      await semantics(p);
      await openPicker(p, /Property/);
      // The item is one node, so measure its lower line: the grey reason under the name.
      const greyed = await p.getByRole('menuitem', { name: new RegExp(C.name) }).last().boundingBox();
      await readable(p, `H ${theme} reason under the greyed home`, greyed && { x: greyed.x + 16, y: greyed.y + greyed.height / 2 + 3, width: 90, height: 15 });
      await shot(p, `r7-360-${theme}-picker-long`);
      await p.getByRole('menuitem', { name: LONG.name }).last().click();
      await p.waitForTimeout(1_500);
      await typeName(p, 'Maria Fernanda');
      const newYear = new Date(new Date().getFullYear() + 1, 0, 1);
      const toNextYear = Math.ceil((newYear.getTime() - Date.now()) / 86_400_000) + 4;
      await pickDates(p, 8, Math.max(toNextYear, 12));
      // A check-out next year: both times drop under their date, and Create stays as wide as the fields.
      for (const width of [360, 390]) {
        await p.setViewportSize({ width, height: SMALL.height });
        await p.waitForTimeout(1_500);
        await semantics(p);
        const box = async (name: RegExp) => (await button(p, name).first().boundingBox())!;
        const inDate = await box(/^Check-in date:/);
        const inTime = await box(/^Check-in time:/);
        const outDate = await box(/^Check-out date:/);
        const outTime = await box(/^Check-out time:/);
        check(`H ${theme} ${width}: both times on their own line, the tiles level`,
          inTime.y >= inDate.y + inDate.height - 1 && outTime.y >= outDate.y + outDate.height - 1 && Math.abs(inTime.y - outTime.y) < 1,
          JSON.stringify([inDate.y, inTime.y, outDate.y, outTime.y]));
        const field = await box(/Property/);
        const go = (await create(p).boundingBox())!;
        check(`H ${theme} ${width}: Create link is as wide as the fields`,
          Math.abs(field.x - go.x) < 1 && Math.abs(field.width - go.width) < 1, JSON.stringify([field.x, field.width, go.x, go.width]));
        await shot(p, `r7-${width}-${theme}-form-long`);
      }
      await p.setViewportSize(SMALL);
      await p.waitForTimeout(1_500);
      await semantics(p);
      await create(p).click();
      await p.waitForTimeout(2_500);
      await semantics(p);
      await wheelToEnd(p);
      await semantics(p);
      await readable(p, `H ${theme} error line`, await textBox(p, "Sebastian hasn't finished learning this home."));
      await shot(p, `r7-360-${theme}-error-long`);
      s.create = 'ok';
      await create(p).click();
      await p.waitForTimeout(2_500);
      await semantics(p);
      await shot(p, `r7-360-${theme}-links-long`);
      await press(p, 'Copy WhatsApp', 600);
      const copied = await button(p, 'Copied WhatsApp').last().boundingBox();
      // Inside the outline, so only the green word is measured.
      await readable(p, `H ${theme} "Copied!"`, copied && { x: copied.x + 6, y: copied.y + 8, width: copied.width - 12, height: copied.height - 16 });
      await shot(p, `r7-360-${theme}-copied`);
    }

    // ── G. Spanish ──
    {
      await db.set('es');
      const s: Server = { create: 'ok', posts: [] };
      const p = await open(PHONE, one(), s, { theme: 'dark' });
      await newLink(p);
      await semantics(p);
      const form = await screenText(p);
      check('G form in Spanish', form.includes('Nuevo link para tu huésped') && (await button(p, 'Agregar fechas después').count()) > 0 && (await button(p, 'Crear link').count()) > 0, form.slice(0, 300));
      await typeName(p, 'Sofia');
      await shot(p, 'r7-390-dark-es-form');
      await press(p, 'Agregar fechas después', 2_000);
      await semantics(p);
      const links = await screenText(p);
      check('G links in Spanish', links.includes('Listo para Sofia') && links.includes('Sin fechas todavía') && links.includes('Manda cualquiera de estos links. Sebastián contesta en todos.'), links.slice(0, 300));
      await shot(p, 'r7-390-dark-es-links');
      const popup = p.context().waitForEvent('page', { timeout: 8_000 });
      await press(p, 'Compartir por WhatsApp', 500);
      const wa = await popup;
      check('G the Spanish message', (new URL(wa.url()).searchParams.get('text') ?? '').startsWith('¡Hola, Sofia! Te presento a Sebastián, mi asistente.'));
    }

    need('every check passed', bad.length === 0, bad.join('; '));
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
    await db.set(before);
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: STAGING_FRONTEND_URL=http://localhost:3978 npx tsx scenarios/r7.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runR7().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
