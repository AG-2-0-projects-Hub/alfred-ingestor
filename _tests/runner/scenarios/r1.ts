import { chromium, type Browser, type BrowserContext, type Page } from 'playwright';
import { fakeDashboard, at, type FakeData } from '../lib/fake-dashboard.ts';
import { hydratePage, loginAs, openTab, qaHost, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { qaLocale } from './i1.ts';
import type { ScenarioResult } from '../run.ts';

// R1 — home-01
// Home and the bell. Homes, guests, chats, the host's name, the month's numbers, each chat's newest
// message and the archive call are invented in the browser (fakeDashboard): no staging data is written.
// The one thing a fake cannot prove, that the "newest guest message" query gives every chat its own,
// is replayed on the real database with the app's own URL (read only). The only real write is the QA
// host's ui_locale (Spanish case, reset to null).

const PHONE = { width: 390, height: 844 } as const;
const HOUR = 3_600_000;
const ago = (hours: number) => new Date(Date.now() - hours * HOUR).toISOString();
const inStay = { check_in: at(-1), check_out: at(2), stay_timezone: 'America/Mexico_City' };
const endedStay = (hours: number) => ({ check_in: at(-6), check_out: ago(hours), stay_timezone: 'America/Mexico_City' });

// Everything at once: two chats that need the host, each home problem, and one of each ended stay
// (Sofia archived, Pablo ended today, Rita ended yesterday and archivable).
export const busy = (): FakeData => ({
  properties: [
    { id: 'p1', name: 'Casita Costa', status: 'Trained', master: true },
    { id: 'p2', name: 'Loft Centro', status: 'Trained', master: true },
    { id: 'p9', name: 'Casa Fin', status: 'Trained', master: true },
    { id: 'p3', name: 'Villa Los Arcos', status: 'Conflict_Pending', master: true, conflict: 'pending' },
    { id: 'p4', name: 'Cabaña Sur', status: 'Ingest_Error' },
    { id: 'p5', name: 'Depa Norte', status: 'Training', heartbeat: ago(2) },
    { id: 'p6', name: 'Casa Link', status: 'Trained', master: true, scrape_retry: { attempts: 3, next_retry_at: null } },
    { id: 'p7', name: 'Nido Nuevo', status: 'Trained', master: true },
    { id: 'p8', name: 'Ático Sol', status: 'Training', heartbeat: new Date().toISOString() },
  ],
  guests: [
    { property_id: 'p1', booking_id: 'b1', name: 'Ana', ...inStay },
    { property_id: 'p1', booking_id: 'b2', name: 'Luis' },
    { property_id: 'p2', booking_id: 'b3', name: 'Marta', ...inStay },
    { property_id: 'p2', booking_id: 'bC', name: 'Rita', ...endedStay(30) },
    { property_id: 'p9', booking_id: 'bB', name: 'Pablo', ...endedStay(6) },
    { property_id: 'p9', booking_id: 'bA', name: 'Sofia', ...endedStay(5) },
  ],
  conversations: [
    { id: 'c1', property_id: 'p1', booking_id: 'b1', requires_attention: true, escalation_reason: 'emergency_fire', has_guest_message: true, last_message_at: at(0, 9), last: { content: 'There is smoke in the kitchen', minutesAgo: 3 } },
    { id: 'c2', property_id: 'p1', booking_id: 'b2', requires_attention: true, has_guest_message: true, last_message_at: at(0, 8), last: { content: '[image]', type: 'image', minutesAgo: 20 } },
    { id: 'c3', property_id: 'p2', booking_id: 'b3', has_guest_message: true, last_message_at: at(0, 7), last: { content: 'Thanks!', minutesAgo: 90 } },
    { id: 'cC', property_id: 'p2', booking_id: 'bC', has_guest_message: true, last_message_at: ago(31) },
    { id: 'cB', property_id: 'p9', booking_id: 'bB', has_guest_message: true, last_message_at: ago(7) },
  ],
  archived: [{ booking_id: 'bA', archived_at: ago(2) }],
  host: { nickname: 'Quinn QA', display_name: null },
  stats: { alfred_replies: 42, hours_saved: 1.4 },
  archive: { calls: [] },
  lastMessageUrls: [],
});

const calm = (): FakeData => ({
  properties: [{ id: 'p1', name: 'Casita Costa', status: 'Trained', master: true }],
  guests: [{ property_id: 'p1', booking_id: 'b1', name: 'Ana' }],
  conversations: [{ id: 'c1', property_id: 'p1', booking_id: 'b1' }],
  host: { nickname: null, display_name: null },
  stats: 'fail',
});

export async function runR1(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'home-01';
  const name = 'R1: Home (greeting, summary, attention, home cards) and the bell (chats, homes, ended stays, Archive), en + es';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const browser: Browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let page: Page | undefined;
  let session: Awaited<ReturnType<BrowserContext['storageState']>> | undefined;

  const open = async (data: FakeData, opts: { vp?: { width: number; height: number }; locale?: string; walkthrough?: boolean } = {}) => {
    const vp = opts.vp ?? PHONE;
    const ctx = await browser.newContext({ viewport: vp, storageState: session, locale: opts.locale ?? 'en-US', hasTouch: vp.width < 600 });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"dark"');` + (opts.walkthrough ? '' : `localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');`) });
    await fakeDashboard(ctx, data);
    const p = await ctx.newPage();
    await hydratePage(p);
    await semantics(p);
    page = p;
    return { ctx, p };
  };
  const btn = (p: Page, n: string) => p.getByRole('button', { name: n, exact: true });
  const has = async (p: Page, n: string) => (await btn(p, n).count()) > 0;
  const bell = (p: Page) => p.getByRole('button', { name: /^(Notifications|Notificaciones)/ }).first();
  const bellName = async (p: Page) => `${(await bell(p).getAttribute('aria-label').catch(() => '')) ?? ''} ${await bell(p).innerText().catch(() => '')}`.trim();
  const openBell = async (p: Page) => {
    await bell(p).click();
    await p.waitForTimeout(1_200);
  };
  // The chat window is the only place with both a More and a Close button.
  const chatOpen = async (p: Page) => {
    await p.waitForTimeout(2_500);
    await semantics(p);
    return (await has(p, 'More')) && (await has(p, 'Close'));
  };
  const drawerOpen = async (p: Page) => {
    await p.waitForTimeout(2_000);
    await semantics(p);
    return (await p.getByRole('tab', { name: /^(Knowledge|Conocimiento)/ }).count()) > 0;
  };
  const popupOpen = async (p: Page) => {
    await p.waitForTimeout(2_000);
    await semantics(p);
    return (await has(p, 'New Guest Link')) && (await p.getByRole('tab', { name: /^Knowledge/ }).count()) === 0;
  };
  // The card's photo, above its name: nothing there but the card itself.
  const tapPhoto = async (p: Page, home: string) => {
    const n = (await p.getByText(home, { exact: true }).first().boundingBox())!;
    await p.mouse.click(n.x + 20, n.y - 60);
  };
  // A Properties row is one button holding its photo, name and status line.
  const tapFullCard = async (p: Page, home: string) => {
    const c = (await p.getByRole('button', { name: new RegExp(`^Open ${home}`) }).last().boundingBox())!;
    await p.mouse.click(c.x + c.width / 2, c.y + c.height / 2);
  };
  // Is the text within [px] rows of the button: the same row or card.
  const beside = async (p: Page, text: string, button: string, px = 60) => {
    const t = await p.getByText(text, { exact: true }).first().boundingBox();
    const b = await btn(p, button).first().boundingBox();
    return !!t && !!b && Math.abs(t.y + t.height / 2 - (b.y + b.height / 2)) <= px;
  };

  try {
    await db.set('en');
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    const data = busy();
    // ── Phone, everything at once ──
    {
      const { ctx, p } = await open(data, { vp: { width: 390, height: 2600 } });
      need('greeting uses the first name', await sees(p, /Good (morning|afternoon|evening), Quinn(?! QA)/));
      need('summary line', await sees(p, '1 urgent · 1 needs you · 2 homes with guests'));
      need('value line', await sees(p, 'This month Sebastian answered 42 messages and saved you 1.4 h'));
      need('Attention heading and both chats', (await sees(p, 'Attention')) && (await has(p, 'View the chat with Ana')) && (await has(p, 'Reply to Luis')));
      const ana = await btn(p, 'View the chat with Ana').boundingBox();
      const luis = await btn(p, 'Reply to Luis').boundingBox();
      need('the emergency comes first', !!ana && !!luis && ana.y < luis.y);
      need('each row has its own message (text / photo)', (await beside(p, 'There is smoke in the kitchen', 'View the chat with Ana')) && (await beside(p, 'Photo', 'Reply to Luis')));
      need('emergency card line quotes the guest', await sees(p, 'Ana wrote: There is smoke in the kitchen'));
      need('in-stay card: line and Automatic tag', (await sees(p, /Guest: Marta · /)) && (await sees(p, 'Automatic')));
      need('card chat counts', (await sees(p, '2 chats')) && (await sees(p, '1 chat')));
      need('ended-only card says so', await sees(p, "Pablo's stay ended"));
      need('home without guests says so', await sees(p, 'No guests right now'));
      need('conflict home: line and Review', (await sees(p, "Some details don't match")) && (await has(p, 'Review: Villa Los Arcos')));
      need('failed home: line and Retry', (await sees(p, 'Training failed')) && (await has(p, 'Retry: Cabaña Sur')));
      need('stopped home: line and Continue', (await sees(p, 'Training stopped')) && (await has(p, 'Continue training: Depa Norte')));
      need('unreadable link home: tag, line and Fix link', (await sees(p, 'Check the link')) && (await sees(p, "Sebastian couldn't open your Airbnb link")) && (await has(p, 'Fix link: Casa Link')));
      need('training home: line, no button', (await sees(p, 'Sebastian is training…')) && !(await has(p, 'Open Ático Sol')));
      need('homes without a chip offer the guest link', (await btn(p, 'Guest link').count()) >= 2);
      need('phone: "+ Add property" by the heading, no tile', (await has(p, '+ Add property')) && !(await sees(p, 'Connect your Airbnb listing', 500)));
      need('bell has the dot', (await bellName(p)).includes('something needs you'), await bellName(p));
      await shot(p, 'r1-390-busy-full');
      await ctx.close();
    }

    // ── Ways in: row and chip open the chat; Home's button and card body open the guest popup (a home
    //    that needs a setup step: the details); the Properties card opens the details ──
    for (const [label, go, check] of [
      ['a row opens its chat', async (p: Page) => btn(p, 'Reply to Luis').click(), chatOpen],
      ['the guest chip opens the chat', async (p: Page) => btn(p, 'Open the chat with Marta').click(), chatOpen],
      ['"Open" opens the guest popup', async (p: Page) => btn(p, 'Open Loft Centro').click(), popupOpen],
      ['a setup step opens the details', async (p: Page) => btn(p, 'Retry: Cabaña Sur').click(), drawerOpen],
      ['the card itself opens the guest popup', async (p: Page) => tapPhoto(p, 'Casa Fin'), popupOpen],
      ['a home with conflicts opens the details', async (p: Page) => tapPhoto(p, 'Villa Los Arcos'), drawerOpen],
      ['the Properties card opens the details', async (p: Page) => {
        await openTab(p, 'properties');
        await tapFullCard(p, 'Loft Centro');
      }, drawerOpen],
      ['... also with conflicts', async (p: Page) => {
        await openTab(p, 'properties');
        await tapFullCard(p, 'Villa Los Arcos');
      }, drawerOpen],
    ] as const) {
      const { ctx, p } = await open(busy(), { vp: { width: 390, height: 2600 } });
      await go(p);
      need(label, await check(p));
      await ctx.close();
    }

    // On a desktop too, a chat opened on Home opens over Home, not on the Chats tab.
    for (const [label, name] of [['the guest chip', 'Open the chat with Marta'], ['an Attention row', 'Reply to Luis']] as const) {
      const { ctx, p } = await open(busy(), { vp: { width: 1440, height: 900 } });
      await btn(p, name).click();
      need(`1440: ${label} opens the chat`, await chatOpen(p));
      await shot(p, `r1-1440-home-chat-${name.split(' ')[0].toLowerCase()}`);
      await p.keyboard.press('Escape');
      await p.waitForTimeout(1_000);
      await semantics(p);
      need(`1440: ${label}: closing it is back on Home`, (await sees(p, 'Attention')) && (await has(p, name)));
      await ctx.close();
    }

    // ── The bell: every group, Archive failing then working ──
    {
      const d = busy();
      const { ctx, p } = await open(d);
      await openBell(p);
      need('bell opens', await sees(p, 'What needs you right now'));
      need('bell: the chats', (await sees(p, 'Chats')) && (await has(p, 'Reply to Luis')));
      await shot(p, 'r1-390-bell');
      await p.mouse.move(195, 500);
      await p.mouse.wheel(0, 2000);
      await p.waitForTimeout(800);
      await semantics(p);
      need('bell: a home with no guest link yet', await sees(p, 'No guest link yet'));
      need('bell: ended today (B) and yesterday (C)', (await sees(p, "Pablo's stay ended")) && (await sees(p, "Rita's stay ended")));
      need('bell: archived (A)', await sees(p, "Sofia's stay ended · chat archived"));
      need('only the day-old stay has Archive', (await has(p, 'Archive: Rita')) && !(await has(p, 'Archive: Pablo')) && !(await has(p, 'Archive: Sofia')));
      await shot(p, 'r1-390-bell-ended');

      d.archive!.fail = true;
      await btn(p, 'Archive: Rita').click();
      need('a failed Archive says so', await sees(p, "We couldn't archive it. Try again."));
      need('the row and its button stay', (await has(p, 'Archive: Rita')) && (await btn(p, 'Archive: Rita').isEnabled()));
      d.archive!.fail = false;
      d.archive!.delayMs = 2_000;
      const before = d.archive!.calls.length;
      const spot = (await btn(p, 'Archive: Rita').boundingBox())!;
      await p.mouse.click(spot.x + spot.width / 2, spot.y + spot.height / 2);
      await p.waitForTimeout(300);
      await p.mouse.click(spot.x + spot.width / 2, spot.y + spot.height / 2);
      await p.waitForTimeout(3_500);
      need('a double tap sends one request, for that chat', d.archive!.calls.length === before + 1 && d.archive!.calls.at(-1) === 'cC', d.archive!.calls.join(','));
      need('the archived row goes at once', !(await sees(p, "Rita's stay ended", 500)));
      await p.waitForTimeout(13_000); // the 10 s poll still returns the old row
      need('... and does not come back on the next poll', !(await sees(p, "Rita's stay ended", 500)) && !(await has(p, 'Archive: Rita')));
      need('no archive error left', !(await sees(p, "We couldn't archive it", 500)));

      await btn(p, 'Close').last().click();
      await p.waitForTimeout(800);
      need('✕ closes the bell', !(await sees(p, 'What needs you right now', 500)));
      await openBell(p);
      await p.goBack();
      await p.waitForTimeout(1_200);
      await semantics(p);
      need('Back closes the bell, staying on Home', !(await sees(p, 'What needs you right now', 500)) && (await sees(p, 'Your properties')));
      await openBell(p);
      await p.mouse.move(195, 500);
      await p.mouse.wheel(0, 2000);
      await p.waitForTimeout(800);
      await semantics(p);
      await p.getByRole("button", { name: /Pablo.s stay ended/ }).first().click({ timeout: 10_000 });
      need('an ended row (B) opens its chat', await chatOpen(p));
      await ctx.close();
    }

    // ── Only ended stays: no dot, nothing counted, panel not "empty" ──
    {
      const d = busy();
      d.properties = d.properties.filter((x) => x.id === 'p9');
      d.guests = d.guests!.filter((g) => g.property_id === 'p9');
      d.conversations = d.conversations!.filter((c) => c.property_id === 'p9');
      const { ctx, p } = await open(d);
      need('ended stays only: no dot', !(await bellName(p)).includes('something needs you'), await bellName(p));
      need('ended stays only: summary stays quiet', await sees(p, 'All quiet.'));
      await openBell(p);
      need('ended stays only: rows, not "nothing pending"', (await sees(p, "Pablo's stay ended")) && !(await sees(p, 'Nothing pending', 500)));
      await ctx.close();
    }

    // ── Calm: no name, no numbers, nobody needs the host, empty bell ──
    {
      const { ctx, p } = await open(calm());
      need('no name: the greeting stands alone', (await sees(p, /Good (morning|afternoon|evening)/)) && !/Good (morning|afternoon|evening),/.test(await screenText(p)));
      need('quiet summary', await sees(p, 'All quiet.'));
      need('failed numbers: no value line', !(await sees(p, 'This month Sebastian', 500)));
      need('no Attention section', !(await sees(p, 'Attention', 500)));
      need('no dot', !(await bellName(p)).includes('something needs you'), await bellName(p));
      await openBell(p);
      need('empty bell', await sees(p, 'All quiet. Nothing pending.'));
      await shot(p, 'r1-390-bell-empty');
      await ctx.close();
    }

    // ── One chat needs the host, no message to quote ──
    {
      const d = calm();
      d.conversations![0].requires_attention = true;
      const { ctx, p } = await open(d);
      need('one attention row', (await has(p, 'Reply to Ana')) && (await sees(p, '1 needs you')));
      need('one row only', (await p.getByRole('button', { name: /^(Reply to|View the chat)/ }).count()) === 1);
      await ctx.close();
    }

    // ── The walkthrough's first tip: the first ready home shows both buttons it names ──
    {
      const d = calm();
      d.host = undefined;
      const { ctx, p } = await open(d, { walkthrough: true });
      need('Step 0 tip', await sees(p, 'STEP 0'));
      need('the hinted home has both Guest link and Open', (await has(p, 'Guest link')) && (await has(p, 'Open Casita Costa')));
      await shot(p, 'r1-390-step0');
      await ctx.close();
    }

    // ── Desktop: add tile, bell in the corner ──
    {
      const { ctx, p } = await open(busy(), { vp: { width: 1280, height: 900 } });
      need('desktop: Add property tile, no "+" link', (await sees(p, 'Connect your Airbnb listing')) && !(await has(p, '+ Add property')));
      const b = await bell(p).boundingBox();
      need('desktop: bell top right', !!b && b.x > 1180 && b.y < 90, b ? `${Math.round(b.x)},${Math.round(b.y)}` : 'none');
      await openBell(p);
      need('desktop bell opens', (await sees(p, 'What needs you right now')) && (await sees(p, 'No guest link yet')));
      await shot(p, 'r1-1280-bell');
      await btn(p, 'Close').last().click();
      await p.waitForTimeout(800);
      need('desktop bell closes', !(await sees(p, 'What needs you right now', 500)));
      await ctx.close();
    }

    // ── Spanish ──
    {
      await db.set('es');
      const d = busy();
      const { ctx, p } = await open(d, { locale: 'es-MX', vp: { width: 390, height: 2600 } });
      need('es greeting', await sees(p, /(Buenos días|Buenas tardes|Buenas noches), Quinn/));
      need('es summary', await sees(p, '1 urgente · 1 te necesita · 2 propiedades con huéspedes'));
      need('es value line', await sees(p, /Este mes Sebastián respondió 42 mensajes y te ahorró 1[.,]4 h/));
      need('es sections', (await sees(p, 'Atención')) && (await sees(p, 'Tus propiedades')) && (await has(p, '+ Agregar propiedad')));
      need('es row buttons', (await has(p, 'Ver el chat de Ana')) && (await has(p, 'Responder a Luis')) && (await sees(p, 'Foto')));
      need('es home problems', (await has(p, 'Revisar: Villa Los Arcos')) && (await has(p, 'Reintentar: Cabaña Sur')) && (await has(p, 'Continuar entrenamiento: Depa Norte')) && (await has(p, 'Corregir link: Casa Link')));
      need('es card lines', (await sees(p, 'La estancia de Pablo terminó')) && (await sees(p, 'Sin huéspedes ahora')) && (await sees(p, /Huésped: Marta · /)));
      await shot(p, 'r1-390-es-full');
      await ctx.close();

      const e = busy();
      e.archive!.fail = true;
      const two = await open(e, { locale: 'es-MX', vp: { width: 390, height: 1600 } });
      need('es bell has the dot', (await bellName(two.p)).includes('algo te espera'), await bellName(two.p));
      await openBell(two.p);
      need('es bell', (await sees(two.p, 'Lo que necesita tu atención')) && (await sees(two.p, 'Aún sin link para huéspedes')) && (await sees(two.p, 'La estancia de Sofia terminó · chat archivado')));
      await btn(two.p, 'Archivar: Rita').click();
      need('es archive error', await sees(two.p, 'No se pudo archivar. Inténtalo de nuevo.'));
      await shot(two.p, 'r1-390-es-bell');
      await two.ctx.close();
      await db.set(null);
    }

    // ── The app's own "newest guest message" query, on the real database ──
    {
      need('the app asked for the newest messages', data.lastMessageUrls!.length > 0);
      const host = await qaHost();
      const all = (await (await host.rest('conversations?select=id,messages(content,created_at)&messages.sender_type=eq.guest&messages.order=created_at.desc&order=created_at.desc&limit=200')).json()) as { id: string; messages: { content: string; created_at: string }[] }[];
      const two = all.filter((c) => c.messages.length >= 2).slice(0, 2);
      need('two real chats with several guest messages', two.length === 2, `${two.length}`);
      const url = new URL(data.lastMessageUrls![0]);
      url.searchParams.set('id', `in.(${two.map((c) => c.id).join(',')})`);
      const got = (await (await host.rest(url.pathname.split('/rest/v1/')[1] + url.search)).json()) as { id: string; messages: { created_at: string }[] }[];
      need('each chat gets exactly its own newest', got.length === 2 && two.every((c) => {
        const mine = got.find((g) => g.id === c.id)?.messages;
        return mine?.length === 1 && mine[0].created_at === c.messages[0].created_at;
      }), `${got.map((g) => g.messages?.length).join('/')}`);
    }
    status = 'pass';
  } catch (err) {
    notes.push(`ERROR: ${(err as Error).message.split('\n')[0]}`);
    if (page && !page.isClosed()) await shot(page, 'r1-failure').catch(() => {});
  } finally {
    await db.set(null).catch(() => {});
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details: notes.join(' | '), artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/r1.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runR1().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
