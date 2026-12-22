import { chromium, type Browser, type BrowserContext, type Locator, type Page, type Route } from 'playwright';
import { watchAppErrors } from '../lib/app-errors.ts';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { fakeDashboard, type FakeData } from '../lib/fake-dashboard.ts';
import { hydratePage, loginAs, openTab, qaHost, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { qaLocale } from './i1.ts';
import { chatsData } from './r2.ts';
import type { ScenarioResult } from '../run.ts';

// S9 — host-chat-01 (restyle R5: the host's chat window)
// Part A-C: homes, chats, messages and every backend call of the chat are invented in the browser
// (nothing is written): the reply box in every mode at 360 / 390 / 932x340 / 1000 / 1440, the
// separator, the draft kept across rows, closing and crossing 900 px, a failed send and its one
// retry, taking the chat over by sending, the WhatsApp refusal, the menu, Spanish; a 360 px phone with
// the keyboard open, and a chat of 500 messages.
// Part D: one real QA guest (archived afterwards): a guest message arriving while the host types,
// the mode changed from another device, a real take-over by sending.

const PROP = env.testPropertyId;
const WARNING = 'WhatsApp did not deliver this: the guest last wrote more than 24 hours ago.';
const DRAFT = 'Sí, a las 11 está perfecto';
const uuid = (n: string) => `00000000-0000-4000-8000-0000000000${n}`;
const day = (offset: number) => new Date(Date.now() + offset * 86_400_000).toISOString().slice(0, 10);
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

type Calls = {
  send: string[]; patch: string[]; announce: string[]; resolve: number; marks: string[];
  failSends: number; delivery?: string; stayFails?: boolean; long?: number; announceMs?: number;
};

export const chatData = (): FakeData => {
  const data = chatsData();
  // Realtime rejects a filter on a conversation id that is not a uuid.
  for (const c of data.conversations!) c.id = uuid(c.id);
  return data;
};

const thread = (conversationId: string) => {
  const m = (i: number, sender: string, content: string, more: object = {}) => ({
    id: uuid(`a${i}`), conversation_id: conversationId, sender_type: sender, content, message_type: 'text', status: 'delivered',
    created_at: new Date(Date.now() - (30 - i) * 60_000).toISOString(), is_escalated_interaction: false, resolution_status: null, ...more,
  });
  return conversationId === uuid('c2')
    ? [
      m(1, 'guest', 'Hola, llegamos el viernes.'),
      m(2, 'ai', '¡Qué gusto! El registro es a las 3 pm.'),
      m(3, 'guest', '¿Podemos llegar a las 11 am?'),
      m(4, 'ai', 'Eso lo confirma tu anfitrión, ya le avisé.', { is_escalated_interaction: true }),
      m(5, 'system', '__SYS_INTERVENE__'),
    ]
    : [m(1, 'guest', '¿Dónde está el control del aire?'), m(2, 'ai', 'Está en el cajón junto a la cama.')];
};

const longThread = (conversationId: string, n: number) => Array.from({ length: n }, (_, i) => ({
  id: uuid(`a${i}`), conversation_id: conversationId, sender_type: i % 2 ? 'ai' : 'guest', content: `Mensaje ${i + 1} de ${n}`,
  message_type: 'text', status: 'delivered', created_at: new Date(Date.now() - (n - i) * 60_000).toISOString(),
  is_escalated_interaction: false, resolution_status: null,
}));

const json = (r: Route, body: unknown, status = 200) =>
  r.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

// Everything the chat itself reads and writes, on top of fakeDashboard.
export async function fakeChat(ctx: BrowserContext, data: FakeData, calls: Calls) {
  await fakeDashboard(ctx, data);
  await ctx.route('**/rest/v1/conversations*', (r) => {
    const req = r.request();
    const u = new URL(req.url());
    if (req.method() === 'PATCH') {
      const mode = req.postDataJSON().mode as string;
      calls.patch.push(mode);
      const c = data.conversations!.find((x) => `eq.${x.id}` === u.searchParams.get('id'));
      if (c) c.mode = mode as 'autopilot' | 'intervene';
      return r.fulfill({ status: 204, body: '' });
    }
    const booking = u.searchParams.get('booking_id');
    const select = u.searchParams.get('select') ?? '';
    if (req.method() === 'GET' && booking?.startsWith('eq.') && !select.includes('messages(') && !select.includes('guests(')) {
      const c = data.conversations!.find((x) => x.booking_id === booking.slice(3));
      return json(r, c ? [{ mode: 'autopilot', escalation_reason: null, requires_attention: false, has_guest_message: false, last_message_at: null, archived_at: null, ...c, last: undefined }] : []);
    }
    return r.fallback();
  });
  await ctx.route('**/rest/v1/guests*', (r) => {
    const u = new URL(r.request().url());
    const booking = u.searchParams.get('booking_id');
    if (r.request().method() === 'GET' && booking?.startsWith('eq.') && (u.searchParams.get('select') ?? '').includes('guest_chat_url')) {
      const g = data.guests!.find((x) => x.booking_id === booking.slice(3));
      return json(r, g ? [{ ...g, guest_chat_url: 'https://example.test/guest-chat?b=fake' }] : []);
    }
    return r.fallback();
  });
  await ctx.route('**/rest/v1/properties*', (r) => {
    const u = new URL(r.request().url());
    const id = u.searchParams.get('id');
    if (r.request().method() === 'GET' && u.searchParams.get('select') === 'name' && id) {
      return json(r, data.properties.filter((p) => `eq.${p.id}` === id).map((p) => ({ name: p.name })));
    }
    return r.fallback();
  });
  await ctx.route('**/rest/v1/messages*', (r) => {
    const req = r.request();
    const u = new URL(req.url());
    const c = u.searchParams.get('conversation_id');
    if (req.method() === 'POST') {
      calls.marks.push(req.postDataJSON().content);
      return r.fulfill({ status: 201, body: '' });
    }
    if (req.method() === 'GET' && c?.startsWith('eq.')) return json(r, calls.long ? longThread(c.slice(3), calls.long) : thread(c.slice(3)));
    return r.fallback();
  });
  await ctx.route('**/api/guests/*/stay', (r) => (calls.stayFails
    ? json(r, { detail: 'down' }, 500)
    : json(r, { provisional: false, ended: false, check_in_date: day(-1), check_out_date: day(2), check_in_time: '15:00', check_out_time: '11:00', closes_date: day(3), closes_time: '11:00', timezone: 'America/Mexico_City' })));
  await ctx.route('**/api/messages/host-send', (r) => {
    calls.send.push(r.request().postDataJSON().message);
    if (calls.failSends > 0) {
      calls.failSends--;
      return r.abort('connectionreset');
    }
    return json(r, { success: true, ...(calls.delivery ? { delivery: calls.delivery } : {}) });
  });
  await ctx.route('**/api/conversations/announce-transition', async (r) => {
    calls.announce.push(r.request().postDataJSON().kind);
    if (calls.announceMs) await sleep(calls.announceMs);
    return json(r, { success: true });
  });
  await ctx.route('**/api/conversations/resolve', (r) => {
    calls.resolve++;
    return json(r, { success: true });
  });
}

export const freshCalls = (): Calls => ({ send: [], patch: [], announce: [], resolve: 0, marks: [], failSends: 0 });

export async function runS9(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'host-chat-01';
  const name = 'S9: the host chat: reply box in every mode and width, drafts, send failures, take-over, live updates';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const host = await qaHost();
  const browser: Browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  let session: Awaited<ReturnType<BrowserContext['storageState']>> | undefined;
  let booking: string | undefined;
  // One list per browser context; any uncaught app error fails the run (lib/app-errors.ts).
  const watched: string[][] = [];
  const noAppError = () => need('no uncaught app error', watched.flat().length === 0, watched.flat().slice(0, 2).join(' / '));

  type Opts = { vp?: { width: number; height: number }; theme?: 'dark' | 'light'; data?: FakeData; calls?: Calls; fake?: boolean };
  const open = async (o: Opts = {}) => {
    const vp = o.vp ?? { width: 390, height: 844 };
    const theme = o.theme ?? (vp.width < 600 ? 'light' : 'dark');
    const ctx = await browser.newContext({ viewport: vp, storageState: session, locale: 'en-US', hasTouch: vp.width < 600 });
    // The blank first page has no storage, and the app-error catcher would count the throw.
    await ctx.addInitScript({
      content: `try { localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true'); } catch {}`,
    });
    const data = o.data ?? chatData();
    const calls = o.calls ?? freshCalls();
    if (o.fake !== false) await fakeChat(ctx, data, calls);
    watched.push(await watchAppErrors(ctx));
    const p = await ctx.newPage();
    await hydratePage(p);
    await semantics(p);
    page = p;
    return { ctx, p, data, calls };
  };
  const settle = async (p: Page, ms = 1_500) => {
    await p.waitForTimeout(ms);
    if (watched.flat().length) noAppError(); // stop at the step that raised it
    await semantics(p);
  };
  const live = async (p: Page, bookingId: string, propertyId: string) => {
    await p.goto(stagingUrlWithBypass(`/chat-live?booking=${bookingId}&property=${propertyId}`), { waitUntil: 'networkidle', timeout: 60_000 });
    await settle(p, 6_000);
  };
  const btn = (p: Page, n: string | RegExp) => p.getByRole('button', { name: n, exact: typeof n === 'string' });
  const row = (p: Page, guest: string) => p.getByRole('button', { name: new RegExp(`^${guest}, `) }).first();
  // The reply box is the last text box of the page (the Chats search box comes before it).
  const box = (p: Page) => p.getByRole('textbox').last();
  const focusBox = async (p: Page) => {
    await box(p).click();
    await p.waitForFunction(() => /^(INPUT|TEXTAREA)$/.test(document.activeElement?.tagName ?? ''), null, { timeout: 10_000 });
    await p.waitForTimeout(400);
  };
  const type = async (p: Page, text: string) => {
    await focusBox(p);
    await p.keyboard.type(text, { delay: 20 });
    await p.waitForTimeout(500);
  };
  // Flutter holds a text box's value in the page only while it is focused.
  const typed = async (p: Page) => {
    await settle(p, 500);
    await focusBox(p);
    return p.evaluate(() => (document.activeElement as HTMLInputElement | null)?.value ?? '');
  };
  const inView = async (p: Page, l: Locator) => {
    const b = (await l.count()) ? await l.boundingBox() : null;
    const vp = p.viewportSize()!;
    return !!b && b.width > 0 && b.x >= 0 && b.y >= 0 && b.x + b.width <= vp.width + 1 && b.y + b.height <= vp.height + 1;
  };
  const isOn = (p: Page, n: string) => btn(p, n).first().evaluate((e) =>
    ['aria-selected', 'aria-current', 'aria-pressed', 'aria-checked'].some((a) => e.getAttribute(a) === 'true'));
  const click = async (p: Page, n: string | RegExp) => {
    await btn(p, n).last().click();
    await settle(p);
  };

  try {
    await db.set('en');
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── A. Phone: header, open issue, drafts, failed send, take-over, the menu ──
    {
      const { ctx, p, calls } = await open();
      await openTab(p, 'chats');
      await settle(p);
      await row(p, 'Marina López').click();
      await settle(p, 2_500);
      let text = await screenText(p);
      // The " · " itself is not in the accessibility tree: see the screenshots.
      need('header: guest, home, dates', text.includes('Marina López') && /Loft Roma Norte \d+–\d+ [A-Z]/.test(text), text.slice(0, 200));
      need('phone: the chat is the whole screen with a back arrow', (await btn(p, 'Close').count()) === 1 && (await row(p, 'Emma Ruiz').count()) === 0);
      need('I answer is on', (await isOn(p, 'I answer')) && !(await isOn(p, 'Sebastian answers')));
      need('open issue row with Resolve', text.includes('Open issue') && (await inView(p, btn(p, 'Resolve').first())));
      need('reply box and Send on screen', (await inView(p, box(p))) && (await inView(p, btn(p, 'Send').first())));
      await shot(p, 's9-390-light-i-answer');

      await type(p, DRAFT);
      await click(p, 'Close');
      await row(p, 'Emma Ruiz').click();
      await settle(p, 2_500);
      need('another chat starts with an empty box', (await typed(p)) === '');
      need('Sebastian answers is on, the box is there too', (await isOn(p, 'Sebastian answers')) && (await inView(p, box(p))));
      text = await screenText(p);
      need('no open issue row when there is none', !text.includes('Open issue'));
      await shot(p, 's9-390-light-sebastian');
      await click(p, 'Close');
      await row(p, 'Marina López').click();
      await settle(p, 2_500);
      need('the unsent words are still there after closing and reopening', (await typed(p)) === DRAFT);

      // Send fails: the words stay, one request; Retry sends once more.
      calls.failSends = 1;
      await click(p, 'Send');
      await settle(p, 3_000);
      need('failed send: the bubble says so, one request only', (await sees(p, 'Not sent · Tap to retry', 5_000)) && calls.send.length === 1, `${calls.send.length}`);
      await shot(p, 's9-390-light-not-sent');
      await p.waitForTimeout(4_000);
      need('no retry on its own', calls.send.length === 1, `${calls.send.length}`);
      await click(p, /Not sent/);
      await settle(p, 2_500);
      need('Retry: exactly one more request, the failure is gone', calls.send.length === 2 && calls.send[1] === DRAFT && !(await screenText(p)).includes('Not sent'), `${calls.send.length}`);
      need('answering already: the mode is not written again', calls.patch.length === 0, calls.patch.join());
      await click(p, 'Resolve');
      await settle(p, 2_000);
      need('Resolve: one call, Sebastian answers again', calls.resolve === 1 && (await isOn(p, 'Sebastian answers')) && (await sees(p, 'Issue resolved', 3_000)));
      await click(p, 'Close');

      // Writing while Sebastian answers takes the chat, then sends.
      await row(p, 'Emma Ruiz').click();
      await settle(p, 2_500);
      calls.delivery = WARNING;
      await type(p, 'Ya te ayudo.');
      await p.keyboard.press('Enter');
      await settle(p, 3_000);
      need('take-over: mode written, guest told, message sent once', calls.patch.join() === 'intervene' && calls.announce.join() === 'intervene' && calls.marks.join() === '__SYS_INTERVENE__' && calls.send.length === 3, `${calls.patch}|${calls.announce}|${calls.send.length}`);
      need('the switch moved to I answer and says how to go back', (await isOn(p, 'I answer')) && (await sees(p, /You're answering now/, 3_000)) && (await inView(p, btn(p, 'Let Sebastian answer').first())));
      need('the WhatsApp refusal is shown', (await screenText(p)).includes('WhatsApp did not deliver this'));
      await shot(p, 's9-390-light-took-over');
      await click(p, 'Let Sebastian answer');
      need('one tap hands it back', calls.patch.join() === 'intervene,autopilot' && calls.announce.join() === 'intervene,resume' && (await isOn(p, 'Sebastian answers')), calls.patch.join());

      // A switch stays in flight while the guest is told (slow on purpose): typing must still work.
      calls.announceMs = 8_000;
      await btn(p, 'I answer').last().click();
      await type(p, 'Ya voy');
      const during = await p.evaluate(() => (document.activeElement as HTMLInputElement | null)?.value ?? '');
      need('words typed while a switch is saving are kept', during === 'Ya voy', JSON.stringify(during));
      await settle(p, 8_000);
      need('and they are still in the box once the switch is done', (await typed(p)) === 'Ya voy');
      await p.keyboard.press('Control+A');
      await p.keyboard.press('Backspace');
      calls.announceMs = 0;

      await click(p, 'More');
      const menu = (n: string) => p.getByRole('menuitem', { name: n });
      need('menu: guest links, copy booking id, archive', (await menu('Guest links').count()) > 0 && (await menu('Copy booking id').count()) > 0 && (await menu('Archive conversation').count()) > 0);
      await menu('Guest links').click();
      await settle(p);
      need('guest links window', (await sees(p, 'Web chat', 3_000)) && (await btn(p, /^Copy /).count()) > 0);
      await shot(p, 's9-390-light-links');
      await ctx.close();
    }

    // The dates cannot be loaded: still a separator, and a Retry.
    {
      const calls = freshCalls();
      calls.stayFails = true;
      const { ctx, p } = await open({ calls });
      await live(p, 'b2', 'p2');
      const text = await screenText(p);
      need('dates fail: home, then "Stay dates unavailable" and Retry', /Loft Roma Norte .*Stay dates unavailable/.test(text) && (await btn(p, 'Retry').count()) > 0, text.slice(0, 200));
      await shot(p, 's9-390-light-dates-fail');
      await ctx.close();
    }

    // A 360 px phone with the keyboard open: what is left of the screen.
    {
      const { ctx, p } = await open({ vp: { width: 360, height: 740 }, theme: 'light' });
      await live(p, 'b2', 'p2');
      await focusBox(p);
      await p.setViewportSize({ width: 360, height: 400 });
      await settle(p);
      need('360 keyboard open: reply box and Send on screen', (await inView(p, box(p))) && (await inView(p, btn(p, 'Send').first())));
      await shot(p, 's9-360x400-light-keyboard');
      await ctx.close();
    }

    // 500 messages: it opens at the newest one.
    {
      const calls = freshCalls();
      calls.long = 500;
      const { ctx, p } = await open({ calls });
      await live(p, 'b3', 'p3');
      need('500 messages: the newest is on screen, with the reply box', (await sees(p, 'Mensaje 500 de 500', 10_000)) && (await inView(p, box(p))));
      await shot(p, 's9-390-light-500');
      await ctx.close();
    }

    // ── B. Every width: the reply box and the switch stay on screen ──
    for (const [w, h] of [[360, 740], [390, 844], [932, 340], [1000, 800], [1440, 900]]) {
      for (const theme of ['light', 'dark'] as const) {
        const { ctx, p } = await open({ vp: { width: w, height: h }, theme });
        for (const [b, prop, mode] of [['b2', 'p2', 'i-answer'], ['b3', 'p3', 'sebastian']]) {
          await live(p, b, prop);
          const label = `${w}x${h} ${theme} ${mode}`;
          need(`${label}: reply box, Send and switch on screen`, (await inView(p, box(p))) && (await inView(p, btn(p, 'Send').first())) && (await inView(p, btn(p, 'I answer').first())) && (await inView(p, btn(p, 'Sebastian answers').first())));
          if (mode === 'i-answer') need(`${label}: Resolve on screen`, await inView(p, btn(p, 'Resolve').first()));
          const two = (await screenText(p)).includes('Stay') && (await btn(p, /^Copy /).count()) > 0;
          need(`${label}: side panel only from 700 px`, two === w >= 700, `${two}`);
          await shot(p, `s9-${w}x${h}-${theme}-${mode}`);
        }
        await ctx.close();
      }
    }

    // ── Desktop: Home opens the chat beside the list; the words survive a resize ──
    {
      const { ctx, p } = await open({ vp: VP });
      await settle(p, 2_000);
      await p.getByRole('button', { name: /Marina López/ }).first().click();
      await settle(p, 3_000);
      need('1440: from Home the Chats tab opens with the chat beside the list', (await row(p, 'Emma Ruiz').count()) > 0 && (await btn(p, 'Send').count()) === 1 && (await btn(p, 'Close').count()) === 1);
      await type(p, DRAFT);
      await shot(p, 's9-1440-dark-pane');
      await p.setViewportSize({ width: 960, height: 800 });
      await settle(p, 2_000);
      need('960: the chat fills the tab with a way back, words kept', (await btn(p, /Back to chats/).count()) > 0 && (await typed(p)) === DRAFT);
      await shot(p, 's9-960-dark-fill');
      await p.setViewportSize({ width: 800, height: 800 });
      await settle(p, 2_000);
      need('800: the same chat, words kept', (await typed(p)) === DRAFT);
      await click(p, /Back to chats/);
      await row(p, 'Marina López').click();
      await settle(p, 2_500);
      need('800: opened again as a window, words kept', (await typed(p)) === DRAFT);
      await ctx.close();
    }

    // ── C. Spanish ──
    {
      await db.set('es');
      for (const vp of [{ width: 390, height: 844 }, VP]) {
        const { ctx, p } = await open({ vp });
        await live(p, 'b2', 'p2');
        const text = await screenText(p);
        need(`es ${vp.width}: the switch and the issue row are Spanish`, (await btn(p, 'Responde Sebastián').count()) > 0 && (await btn(p, 'Respondo yo').count()) > 0 && text.includes('Pendiente') && (await btn(p, 'Resolver').count()) > 0);
        need(`es ${vp.width}: no English left`, !/Sebastian answers|I answer|Open issue|Resolve\b|Guest links|Reply to|New messages|Who answers|Nothing pending/.test(text), text.slice(0, 300));
        await shot(p, `s9-${vp.width}-es`);
        await ctx.close();
      }
      await db.set('en');
    }

    // ── D. A real guest: a message arriving while typing, a change from elsewhere, a real take-over ──
    {
      const created = await host.api('/api/guests', { property_id: PROP, guest_name: 'QA-S9-live' });
      need('real guest created', created.ok, `${created.status}`);
      booking = ((await created.json()) as { booking_id: string }).booking_id;
      const conv = async () => ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id,mode`)).json()) as { id: string; mode: string }[])[0];
      const setMode = (mode: string) => host.rest(`conversations?booking_id=eq.${booking}`, 'PATCH', { mode });
      need('real guest has a conversation', !!(await conv()));
      need('start with the host answering', (await setMode('intervene')).ok);

      const { ctx, p } = await open({ vp: VP, fake: false });
      await live(p, booking, PROP);
      await type(p, 'Un momento');
      const incoming = await fetch(`${env.stagingBackend.replace(/\/$/, '')}/api/messages/web-incoming`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ booking_id: booking, message: 'QA-S9 la puerta no abre' }),
      });
      need('guest message accepted', incoming.ok, `${incoming.status}`);
      need('the guest message arrives on its own', await sees(p, 'QA-S9 la puerta no abre', 15_000));
      const focused = await p.evaluate(() => ({ tag: document.activeElement?.tagName, value: (document.activeElement as HTMLInputElement | null)?.value }));
      need('the typed words and the cursor did not move', focused.value === 'Un momento', `${focused.tag} ${focused.value}`);

      need('another device hands it to Sebastian', (await setMode('autopilot')).ok);
      let moved = false;
      for (let i = 0; i < 15 && !moved; i++) {
        await settle(p, 500);
        moved = await isOn(p, 'Sebastian answers');
      }
      need('the switch follows without a reload', moved);
      await click(p, 'Send');
      let mode = '';
      for (let i = 0; i < 15 && mode !== 'intervene'; i++) {
        await sleep(1_000);
        mode = (await conv())?.mode ?? '';
      }
      need('real take-over stored', mode === 'intervene', mode);
      let rows: { sender_type: string; content: string }[] = [];
      for (let i = 0; i < 15 && !rows.some((m) => m.sender_type === 'host'); i++) {
        await sleep(1_000);
        rows = (await (await host.rest(`messages?conversation_id=eq.${(await conv()).id}&select=sender_type,content&order=created_at.asc`)).json()) as typeof rows;
      }
      need('the message is stored once, after the take-over marker', rows.filter((m) => m.sender_type === 'host' && m.content === 'Un momento').length === 1 && rows.findIndex((m) => m.content === '__SYS_INTERVENE__') < rows.findIndex((m) => m.sender_type === 'host'));
      need('it reads as your own on screen', await sees(p, 'Un momento', 5_000));
      await shot(p, 's9-1440-dark-real');
      await ctx.close();
    }

    noAppError();
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    if (page) await shot(page, 's9-failure').catch(() => {});
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    await browser.close();
    await db.set(null).catch(() => {});
    if (booking) {
      try {
        await host.api('/api/conversations/resolve', { booking_id: booking });
        const rows = (await (await host.rest(`conversations?booking_id=eq.${booking}&select=id`)).json()) as { id: string }[];
        if (rows[0]) await host.api('/api/conversations/archive', { conversation_id: rows[0].id });
      } catch { /* best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  runS9().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
