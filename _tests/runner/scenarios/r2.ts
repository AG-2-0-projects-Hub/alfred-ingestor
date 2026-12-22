import { chromium, type Browser, type BrowserContext, type Page } from 'playwright';
import { fakeDashboard, at, type FakeData } from '../lib/fake-dashboard.ts';
import { hydratePage, loginAs, openTab, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { qaLocale } from './i1.ts';
import type { ScenarioResult } from '../run.ts';

// R2 — chats-tab-01 (S6)
// The Chats tab: every chat of every home, search that ignores accents and capitals, the filters
// "Active" / "Need you (n)" / "Past", the order (emergency, needs you, newest), the four empty states,
// and from 900 px the chat beside the list. Homes, guests, chats and the archived list are invented in
// the browser (fakeDashboard): no staging data is written. The only real write is the QA host's
// ui_locale (the Spanish case), reset to null.

const PHONE = { width: 390, height: 844 } as const;
const MIN = 60_000;
const ago = (minutes: number) => new Date(Date.now() - minutes * MIN).toISOString();
const inStay = { check_in: at(-1), check_out: at(2), stay_timezone: 'America/Mexico_City' };
const LONG_GUEST = 'Maximiliano Alejandro de la Santísima Trinidad Fernández-Ruiz';
const LONG_HOME = 'Departamento con vista al mar en la zona hotelera de Cancún';

export const chatsData = (): FakeData => ({
  properties: [
    { id: 'p1', name: 'Casa Jacaranda', status: 'Trained', master: true },
    { id: 'p2', name: 'Loft Roma Norte', status: 'Trained', master: true },
    { id: 'p3', name: 'Casita Costa', status: 'Trained', master: true },
    { id: 'p4', name: LONG_HOME, status: 'Trained', master: true },
  ],
  guests: [
    { property_id: 'p1', booking_id: 'b1', name: 'Daniel Ortega', ...inStay },
    { property_id: 'p2', booking_id: 'b2', name: 'Marina López', ...inStay },
    { property_id: 'p3', booking_id: 'b3', name: 'Emma Ruiz', ...inStay },
    { property_id: 'p1', booking_id: 'b4', name: 'Sofía y Tomás', ...inStay },
    { property_id: 'p1', booking_id: 'b5', name: 'Ana' },
    { property_id: 'p2', booking_id: 'b6', name: 'Ana' },
    { property_id: 'p3', booking_id: 'b7', name: 'Tomás Álvarez', check_in: at(3), check_out: at(6), stay_timezone: 'America/Mexico_City' },
    { property_id: 'p4', booking_id: 'b8', name: LONG_GUEST },
  ],
  conversations: [
    { id: 'c1', property_id: 'p1', booking_id: 'b1', requires_attention: true, escalation_reason: 'emergency_gas', has_guest_message: true, last_message_at: ago(2), last: { content: 'Huele a gas en la cocina', minutesAgo: 2 } },
    { id: 'c2', property_id: 'p2', booking_id: 'b2', mode: 'intervene', requires_attention: true, has_guest_message: true, last_message_at: ago(14), last: { content: '¿Podemos llegar a las 11 am?', minutesAgo: 14 } },
    { id: 'c3', property_id: 'p3', booking_id: 'b3', has_guest_message: true, last_message_at: ago(28), last: { content: '¿Dónde está el control del aire?', minutesAgo: 28 } },
    { id: 'c4', property_id: 'p1', booking_id: 'b4', has_guest_message: true, last_message_at: ago(180), last: { content: 'Gracias, ya pudimos entrar', minutesAgo: 180 } },
    { id: 'c5', property_id: 'p1', booking_id: 'b5', has_guest_message: true, last_message_at: ago(300), last: { content: 'Hola, buenas tardes', minutesAgo: 300 } },
    { id: 'c6', property_id: 'p2', booking_id: 'b6', has_guest_message: true, last_message_at: ago(600), last: { content: '[image]', type: 'image', minutesAgo: 600 } },
    { id: 'c7', property_id: 'p3', booking_id: 'b7' },
    { id: 'c8', property_id: 'p4', booking_id: 'b8', has_guest_message: true, last_message_at: ago(900), last: { content: 'Hola, queríamos preguntar si es posible hacer el check-in más temprano de lo normal por favor', minutesAgo: 900 } },
  ],
  past: [
    { id: 'pc1', property_id: 'p1', booking_id: 'bp1', name: 'Carlos Vega', archived_at: ago(60 * 24 * 9), check_in: at(-14), check_out: at(-10) },
    { id: 'pc2', property_id: 'p2', booking_id: 'bp2', name: 'María José Ñandú', archived_at: ago(60 * 24 * 20), check_in: null, check_out: null },
  ],
  host: { nickname: 'Quinn QA', display_name: null },
  archive: { calls: [] },
  lastMessageUrls: [],
  pastUrls: [],
});

export async function runR2(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'chats-tab-01';
  const name = 'R2: Chats tab (search, filters, order, empty states, past chats, chat beside the list), en + es';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const browser: Browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let page: Page | undefined;
  let session: Awaited<ReturnType<BrowserContext['storageState']>> | undefined;

  const open = async (data: FakeData, opts: { vp?: { width: number; height: number }; locale?: string; theme?: 'dark' | 'light' } = {}) => {
    const vp = opts.vp ?? PHONE;
    const ctx = await browser.newContext({ viewport: vp, storageState: session, locale: opts.locale ?? 'en-US', hasTouch: vp.width < 600 });
    await ctx.addInitScript({
      content: `localStorage.setItem('flutter.alfred_theme_mode', '"${opts.theme ?? 'dark'}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');`,
    });
    await fakeDashboard(ctx, data);
    // The chat's "who answers" switch writes the mode: swallow it, nothing reaches the database.
    // The chat window's own one-row reads (by booking) get the booking's row, not the whole list.
    const oneRow = (r: import('playwright').Route, rows: unknown[]) =>
      r.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(rows) });
    await ctx.route('**/rest/v1/conversations*', (r) => {
      const req = r.request();
      if (req.method() === 'PATCH') return r.fulfill({ status: 204, body: '' });
      const u = new URL(req.url());
      const b = u.searchParams.get('booking_id');
      const sel = u.searchParams.get('select') ?? '';
      if (req.method() === 'GET' && b?.startsWith('eq.') && !sel.includes('messages(') && !sel.includes('guests(')) {
        const c = data.conversations?.find((x) => x.booking_id === b.slice(3));
        return oneRow(r, c ? [{ mode: 'autopilot', escalation_reason: null, requires_attention: false, has_guest_message: false, last_message_at: null, archived_at: null, ...c, last: undefined }] : []);
      }
      return r.fallback();
    });
    await ctx.route('**/rest/v1/guests*', (r) => {
      const u = new URL(r.request().url());
      const b = u.searchParams.get('booking_id');
      if (r.request().method() === 'GET' && b?.startsWith('eq.') && (u.searchParams.get('select') ?? '').includes('guest_chat_url')) {
        const g = data.guests?.find((x) => x.booking_id === b.slice(3));
        return oneRow(r, g ? [{ ...g, guest_chat_url: null }] : []);
      }
      return r.fallback();
    });
    const p = await ctx.newPage();
    await hydratePage(p);
    await semantics(p);
    page = p;
    return { ctx, p };
  };
  const btn = (p: Page, n: string | RegExp) => p.getByRole('button', { name: n });
  const row = (p: Page, guest: string) => btn(p, new RegExp(`^${guest}, `)).first();
  const rows = (p: Page) => btn(p, /, [^.]+\. (Emergency|Needs you|Sebastian is active|Staying now|Has written|No messages yet|Past)/);
  const y = async (p: Page, guest: string) => (await row(p, guest).boundingBox())?.y ?? -1;
  const search = (p: Page) => p.getByRole('textbox', { name: /^(Search a guest or home|Busca un huésped o propiedad)/ }).first();
  const chip = (p: Page, label: string | RegExp) => p.getByRole('checkbox', { name: label }).first();
  const settle = async (p: Page, ms = 1_200) => {
    await p.waitForTimeout(ms);
    await semantics(p);
  };
  // The chat window (dialog or pane) has both a More and a Close button.
  const chatOpen = async (p: Page) => {
    await p.waitForTimeout(2_000);
    await semantics(p);
    return (await btn(p, 'More').count()) > 0 && (await btn(p, 'Close').count()) > 0;
  };
  const type = async (p: Page, text: string) => {
    await search(p).click();
    await p.keyboard.type(text, { delay: 25 });
    await settle(p, 800);
  };
  // Flutter keeps a text field's value in the page only while it is focused: click the reply box (the last
  // text box on screen), then read what the browser holds.
  const typedIn = async (p: Page) => {
    for (let i = 0; i < 4; i++) {
      await settle(p, 500);
      await p.getByRole('textbox').last().click();
      await p.waitForTimeout(500);
      const vals = await p.evaluate(() => Array.from(document.querySelectorAll('input,textarea')).map((e) => (e as HTMLInputElement).value));
      if (vals.includes('Sí, a las 11 está perfecto')) return true;
    }
    return false;
  };
  const clearSearch = async (p: Page) => {
    await btn(p, /^(Clear search|Borrar búsqueda)$/).first().click();
    await settle(p, 800);
  };

  try {
    await db.set('en');
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── Phone: the list, the order, the filters, the search ──
    {
      const data = chatsData();
      const { ctx, p } = await open(data);
      await openTab(p, 'chats');
      await settle(p);
      need('title and search box', (await p.getByRole('heading', { name: 'Chats' }).count()) > 0 && (await search(p).count()) > 0);
      const t = await screenText(p);
      need('filters: Active, Need you (2), Past', t.includes('Active') && t.includes('Need you (2)') && t.includes('Past'));
      need('the past list was not asked for yet', data.pastUrls!.length === 0, `${data.pastUrls!.length}`);
      const [yd, ym, ye, ys] = [await y(p, 'Daniel Ortega'), await y(p, 'Marina López'), await y(p, 'Emma Ruiz'), await y(p, 'Sofía y Tomás')];
      need('order: emergency, needs you, then newest', yd > 0 && yd < ym && ym < ye && ye < ys, `${yd}/${ym}/${ye}/${ys}`);
      const daniel = await row(p, 'Daniel Ortega').evaluate((e) => ((e.getAttribute('aria-label') ?? '') + ' ' + (e.textContent ?? '')));
      need('a row says guest, home, state, last message', /Casa Jacaranda\. Emergency\. Huele a gas en la cocina/.test(daniel ?? ''), `${daniel}`.slice(0, 120));
      need('a photo shows as "Photo", never the bracket text', (await screenText(p)).includes('Photo') && !t.includes('[image]'));
      await shot(p, 'r2-phone-list');
      need('the chosen chip says so (aria-checked)', (await chip(p, 'Active').getAttribute('aria-checked')) === 'true' && (await chip(p, 'Past').getAttribute('aria-checked')) === 'false');

      // Need you: the same two the bell and the tab badge count.
      await chip(p, 'Need you (2)').click();
      await settle(p);
      need('Need you shows exactly the two chats', (await row(p, 'Daniel Ortega').count()) > 0 && (await row(p, 'Marina López').count()) > 0 && (await row(p, 'Emma Ruiz').count()) === 0);
      const badge = await screenText(p);
      need('the tab badge says 2 chats need you', /2 chats need you/.test(badge));
      await chip(p, 'Active').click();
      await settle(p);

      // Search ignores accents and capitals, matches the home too.
      await type(p, 'LOPEZ');
      need('"LOPEZ" finds López', (await row(p, 'Marina López').count()) > 0 && (await row(p, 'Emma Ruiz').count()) === 0);
      await search(p).fill('');
      await type(p, 'jacaranda');
      need('the home name finds its chats', (await row(p, 'Daniel Ortega').count()) > 0 && (await row(p, 'Sofía y Tomás').count()) > 0 && (await row(p, 'Marina López').count()) === 0);
      await search(p).fill('');
      await type(p, 'ana');
      need('two guests with the same name are two rows', (await btn(p, /^Ana, /).count()) === 2, `${await btn(p, /^Ana, /).count()}`);
      await search(p).fill('');
      await type(p, 'zzz');
      need('nothing matches: the words and a way out', (await sees(p, 'Nothing matches “zzz”.', 3_000)) && (await btn(p, 'Clear search').count()) > 0);
      await clearSearch(p);
      need('Clear search brings the list back', (await row(p, 'Daniel Ortega').count()) > 0 && (await search(p).inputValue()) === '');

      // Phone: a tap opens the chat as a window, as today.
      await row(p, 'Marina López').click();
      need('phone: a tap opens the chat window', await chatOpen(p));
      await ctx.close();
    }

    // ── Past chats: asked for only when chosen; their own empty and error states ──
    {
      const data = chatsData();
      const { ctx, p } = await open(data);
      await openTab(p, 'chats');
      await settle(p);
      await chip(p, 'Past').click();
      await settle(p, 2_000);
      const yc = await y(p, 'Carlos Vega');
      need('Past: the archived chats, newest first', yc > 0 && yc < (await y(p, 'María José Ñandú')), `${yc}`);
      need('Past: asked once, for archived chats only', data.pastUrls!.length === 1 && data.pastUrls![0].includes('archived_at=not.is.null'), `${data.pastUrls!.length}`);
      const label = await row(p, 'Carlos Vega').evaluate((e) => ((e.getAttribute('aria-label') ?? '') + ' ' + (e.textContent ?? '')));
      need('Past: a row says home, Past and the stay', /Casa Jacaranda\. Past\. Stay /.test(label), label.slice(0, 120));
      need('Past: no active chat in the list', (await row(p, 'Daniel Ortega').count()) === 0);
      await shot(p, 'r2-phone-past');
      await type(p, 'NANDU');
      need('Past: search ignores accents and capitals', (await row(p, 'María José Ñandú').count()) > 0 && (await row(p, 'Carlos Vega').count()) === 0);
      await search(p).fill('');
      await chip(p, 'Active').click();
      await settle(p);
      need('Active again: the active chats are back', (await row(p, 'Daniel Ortega').count()) > 0);
      await ctx.close();

      // Fails, then works on "Try again".
      const bad = chatsData();
      bad.past = 'fail';
      const b = await open(bad);
      await openTab(b.p, 'chats');
      await settle(b.p);
      await chip(b.p, 'Past').click();
      await settle(b.p, 2_000);
      need('Past fails: the words and Try again', (await sees(b.p, /couldn.t load the past chats/, 4_000)) && (await btn(b.p, 'Try again').count()) > 0);
      need('Past fails: the filters and the search still work', (await chip(b.p, 'Active').count()) > 0 && (await search(b.p).count()) > 0);
      await shot(b.p, 'r2-phone-past-error');
      bad.past = chatsData().past;
      await btn(b.p, 'Try again').first().click();
      await settle(b.p, 2_000);
      need('Try again loads the list', (await row(b.p, 'Carlos Vega').count()) > 0);
      await b.ctx.close();

      // Slow: the tab does not freeze, then the rows arrive.
      const slow = chatsData();
      slow.pastDelayMs = 2_500;
      const s = await open(slow);
      await openTab(s.p, 'chats');
      await settle(s.p);
      await chip(s.p, 'Past').click();
      await s.p.waitForTimeout(600);
      need('Past is slow: no rows yet, the filters answer', (await row(s.p, 'Carlos Vega').count()) === 0 && (await chip(s.p, 'Active').count()) > 0);
      await settle(s.p, 3_000);
      need('Past is slow: the rows arrive', (await row(s.p, 'Carlos Vega').count()) > 0);
      await s.ctx.close();
    }

    // ── The empty states ──
    {
      const none = chatsData();
      none.properties = [];
      none.guests = [];
      none.conversations = [];
      const a = await open(none);
      await openTab(a.p, 'chats');
      need('no homes: the words, no search box', (await sees(a.p, 'You have no homes yet', 5_000)) && (await search(a.p).count()) === 0);
      await shot(a.p, 'r2-phone-empty-no-homes');
      await a.ctx.close();

      const quiet = chatsData();
      quiet.conversations = [{ id: 'c3', property_id: 'p3', booking_id: 'b3', has_guest_message: true, last_message_at: ago(28), last: { content: 'Hola', minutesAgo: 28 } }];
      quiet.past = [];
      const q = await open(quiet);
      await openTab(q.p, 'chats');
      await settle(q.p);
      await chip(q.p, /^Need you/).click();
      await settle(q.p);
      need('nobody needs you: the calm line', await sees(q.p, 'Nobody needs you right now', 4_000));
      await shot(q.p, 'r2-phone-empty-nobody');
      await chip(q.p, 'Past').click();
      await settle(q.p, 1_500);
      need('no past chats: the line', await sees(q.p, 'No past chats yet.', 4_000));
      await q.ctx.close();

      const empty = chatsData();
      empty.conversations = [];
      const e = await open(empty);
      await openTab(e.p, 'chats');
      need('homes but no chats yet: the line', await sees(e.p, 'No chats yet. They appear when a guest writes.', 5_000));
      await e.ctx.close();
    }

    // ── 360 px with long names; 200 chats ──
    {
      const { ctx, p } = await open(chatsData(), { vp: { width: 360, height: 800 } });
      await openTab(p, 'chats');
      await settle(p);
      const r = await row(p, LONG_GUEST).boundingBox();
      need('360 px: the long-named row fits the screen', !!r && r.x >= 0 && r.x + r.width <= 360.5, `${r?.x}/${r?.width}`);
      await shot(p, 'r2-360-long-names');
      await ctx.close();

      const big = chatsData();
      big.guests = [];
      big.conversations = [];
      big.past = [];
      for (let i = 0; i < 200; i++) {
        const prop = `p${(i % 4) + 1}`;
        big.guests!.push({ property_id: prop, booking_id: `bb${i}`, name: `Guest ${i}`, ...inStay });
        big.conversations!.push({
          id: `cc${i}`, property_id: prop, booking_id: `bb${i}`, requires_attention: i % 10 === 0, has_guest_message: true,
          last_message_at: ago(i + 1), last: { content: `Message number ${i}`, minutesAgo: i + 1 },
        });
      }
      const k = await open(big);
      const t0 = Date.now();
      await openTab(k.p, 'chats');
      need('200 chats: the first rows show quickly', (await sees(k.p, 'Need you (20)', 8_000)) && Date.now() - t0 < 9_000, `${Date.now() - t0} ms`);
      await settle(k.p, 1_500);
      const asked = Math.max(0, ...big.lastMessageUrls!.map((u) => (new URL(u).searchParams.get('id') ?? '').split(',').length));
      need('200 chats: the last-message query asks for fewer than 100 chats', asked > 0 && asked < 100, `${asked}`);
      await type(k.p, 'guest 19');
      need('200 chats: search finds Guest 19 and Guest 190', (await btn(k.p, /^Guest 19, /).count()) === 1 && (await btn(k.p, /^Guest 190, /).count()) === 1);
      await k.ctx.close();
    }

    // ── Desktop 1440: the list and the chat side by side ──
    {
      const data = chatsData();
      const DESK = { width: 1440, height: 900 };
      const { ctx, p } = await open(data, { vp: DESK });
      await openTab(p, 'chats');
      await settle(p);
      need('1440: list on the left, empty pane on the right', (await sees(p, 'Pick a chat to read it here.', 4_000)) && (await row(p, 'Daniel Ortega').count()) > 0);
      await shot(p, 'r2-1440-list-empty-pane');
      await row(p, 'Marina López').click();
      need('1440: a click opens the chat in the pane', await chatOpen(p));
      const rowBox = await row(p, 'Marina López').boundingBox();
      need('1440: the list stays where it was (a pane, not a window)', !!rowBox && rowBox.x < 500, `${rowBox?.x}`);
      const sel = await row(p, 'Marina López').evaluate((e) => e.getAttribute('aria-selected') ?? e.getAttribute('aria-current') ?? e.getAttribute('aria-pressed') ?? 'none');
      need('1440: the open row says it is selected', sel === 'true', sel);
      need('1440: the empty-pane text is gone', (await p.getByText('Pick a chat to read it here.').count()) === 0);
      await shot(p, 'r2-1440-chat-in-pane');
      // Switch to another row.
      await row(p, 'Emma Ruiz').click();
      await settle(p, 1_800);
      const selOf = (g: string) => row(p, g).evaluate((e) => e.getAttribute('aria-selected') ?? e.getAttribute('aria-current') ?? e.getAttribute('aria-pressed') ?? 'none');
      const [se, sm] = [await selOf('Emma Ruiz'), await selOf('Marina López')];
      need('1440: another row replaces the chat', se === 'true' && sm !== 'true', `emma ${se} marina ${sm}`);
      await row(p, 'Marina López').click();
      await settle(p, 1_800);

      // A typed reply survives the window being narrowed below 900 px and widened again.
      const reply = p.getByRole('textbox').last(); // the reply box sits under the chat, after the search box
      await reply.click();
      // Type only once the field really has focus: on a busy machine the first keys were lost.
      await p.waitForFunction(() => ['INPUT', 'TEXTAREA'].includes(document.activeElement?.tagName ?? ''), null, { timeout: 10_000 });
      await p.waitForTimeout(400);
      await p.keyboard.type('Sí, a las 11 está perfecto', { delay: 15 });
      need('1440: the reply box takes typing', (await typedIn(p)));
      await p.setViewportSize({ width: 800, height: 900 });
      await settle(p, 1_800);
      need('800: the chat fills the screen with a back row', (await btn(p, /Back to chats/).count()) > 0 && (await chip(p, 'Active').count()) === 0);
      await shot(p, 'r2-800-chat-full');
      need('800: the typed reply is still there', (await typedIn(p)));
      await p.setViewportSize(DESK);
      await settle(p, 1_800);
      need('1440 again: the reply is kept and the list is back', (await typedIn(p)) && (await chip(p, 'Active').count()) > 0);

      // 800 → Back to chats shows the list again, nothing selected.
      await p.setViewportSize({ width: 800, height: 900 });
      await settle(p, 1_500);
      await btn(p, /Back to chats/).first().click();
      await settle(p, 1_200);
      need('800: Back to chats shows the list', (await chip(p, 'Active').count()) > 0 && (await row(p, 'Daniel Ortega').count()) > 0);
      await p.setViewportSize(DESK);
      await settle(p, 1_500);
      need('back at 1440: the pane is empty again', await sees(p, 'Pick a chat to read it here.', 3_000));

      // Close clears the pane and puts the focus back on the row.
      await row(p, 'Emma Ruiz').click();
      need('1440: Emma opens', await chatOpen(p));
      await btn(p, 'Close').first().click();
      await settle(p, 1_200);
      need('1440: Close empties the pane', await sees(p, 'Pick a chat to read it here.', 3_000));
      const focused = await p.evaluate(() => `${document.activeElement?.tagName} ${document.activeElement?.getAttribute('aria-label') ?? ''} ${(document.activeElement?.textContent ?? '').slice(0, 60)}`);
      need('1440: the focus goes back to the Emma row', /Emma Ruiz, /.test(focused) && focused.length < 200, focused);

      // The order holds while searching: a newer message does not move the rows under the pointer.
      // "ma" keeps Marina, Emma and Sofía (Tomás) and drops Daniel: proof the letters arrived (the first key
      // after a focus move can be lost).
      for (let i = 0; i < 3 && (await row(p, 'Daniel Ortega').count()) > 0; i++) {
        await type(p, 'ma');
        if ((await row(p, 'Daniel Ortega').count()) > 0) {
          await p.keyboard.press('Control+A');
          await p.keyboard.press('Backspace');
          await settle(p, 500);
        }
      }
      need('hold: the search narrowed the list', (await row(p, 'Daniel Ortega').count()) === 0);
      await shot(p, 'r2-hold-before');
      const before = [await y(p, 'Emma Ruiz'), await y(p, 'Sofía y Tomás')];
      need('hold: Emma above Sofía before', before[0] > 0 && before[0] < before[1], `${before}`);
      data.conversations!.find((c) => c.id === 'c4')!.last_message_at = ago(0);
      await p.waitForTimeout(11_500);
      await semantics(p);
      await shot(p, 'r2-hold-after');
      const after = [await y(p, 'Emma Ruiz'), await y(p, 'Sofía y Tomás')];
      need('hold: a newer message does not reorder the rows while searching', after[0] > 0 && after[0] < after[1], `${after}`);
      await search(p).fill('');
      await settle(p);

      // Archived somewhere else: the open chat stays with a note.
      await row(p, 'Emma Ruiz').click();
      need('archived elsewhere: Emma opens', await chatOpen(p));
      data.conversations = data.conversations!.filter((c) => c.id !== 'c3');
      await p.waitForTimeout(11_500);
      await semantics(p);
      need('archived elsewhere: the pane keeps the chat and says why', await sees(p, 'This chat was archived.', 4_000));
      await shot(p, 'r2-1440-archived-note');
      await ctx.close();
    }

    // ── Around 900-1024 px: under 1024 the chat takes the tab (back row), from 1024 it sits beside a
    //    narrower list ──
    for (const width of [1000, 1100]) {
      const { ctx, p } = await open(chatsData(), { vp: { width, height: 800 } });
      await openTab(p, 'chats');
      await settle(p);
      await row(p, 'Daniel Ortega').click();
      need(`${width}: the chat opens`, await chatOpen(p));
      if (width < 1024) {
        need(`${width}: the chat fills the tab, with a back row`, (await btn(p, /Back to chats/).count()) > 0 && (await chip(p, 'Active').count()) === 0);
      } else {
        const rb = await row(p, 'Daniel Ortega').boundingBox();
        need(`${width}: the list is still beside it, narrower`, !!rb && rb.x + rb.width < 700 && rb.width < 340, `${rb?.x}/${rb?.width}`);
      }
      await shot(p, `r2-${width}-chat`);
      await ctx.close();
    }

    // ── Light theme, phone and desktop ──
    {
      const { ctx, p } = await open(chatsData(), { theme: 'light' });
      await openTab(p, 'chats');
      await settle(p);
      await shot(p, 'r2-phone-list-light');
      await chip(p, 'Past').click();
      await settle(p, 1_800);
      await shot(p, 'r2-phone-past-light');
      await ctx.close();
      const d = await open(chatsData(), { vp: { width: 1440, height: 900 }, theme: 'light' });
      await openTab(d.p, 'chats');
      await settle(d.p);
      await row(d.p, 'Marina López').click();
      await chatOpen(d.p);
      await shot(d.p, 'r2-1440-chat-in-pane-light');
      await d.ctx.close();
    }

    // ── Spanish ──
    {
      await db.set('es');
      const { ctx, p } = await open(chatsData(), { locale: 'es-MX' });
      await openTab(p, 'chats');
      await settle(p, 1_800);
      const t = await screenText(p);
      need('es: filters in Spanish', t.includes('Activos') && t.includes('Te necesitan (2)') && t.includes('Pasados'), t.slice(0, 160));
      need('es: the row names the state in Spanish', (await row(p, 'Daniel Ortega').evaluate((e) => (e.getAttribute('aria-label') ?? '') + (e.textContent ?? ''))).includes('Emergencia'));
      await shot(p, 'r2-phone-list-es');
      await chip(p, 'Pasados').click();
      await settle(p, 1_800);
      need('es: the past list in Spanish', (await row(p, 'Carlos Vega').count()) > 0 && (await screenText(p)).includes('Estancia'));
      await ctx.close();
      await db.set('en');
    }

    status = 'pass';
  } catch (err) {
    notes.push(`ERROR: ${(err as Error).message.split('\n')[0]}`);
    if (page && !page.isClosed()) await shot(page, 'r2-failure').catch(() => {});
  } finally {
    await db.set(null).catch(() => {});
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details: notes.join(' | '), artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/r2.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runR2().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
