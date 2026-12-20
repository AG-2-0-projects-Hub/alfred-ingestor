import { chromium, type Browser, type BrowserContext, type Page } from 'playwright';
import { fakeDashboard, at, type FakeData } from '../lib/fake-dashboard.ts';
import { stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, openTab, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { qaLocale } from './i1.ts';
import type { ScenarioResult } from '../run.ts';

// R0 — shell-01
// The host app's frame: 4 tabs (Home, Chats, Properties, Profile), a floating bottom bar with a raised
// centre button below 900 px, a left sidebar from 900 px up, and every old top-bar action now a row of
// the Profile tab. Rows are invented in the browser (fakeDashboard), so no staging data is written;
// the only real writes are the QA host's ui_locale (Spanish case, reset to null) and the sign-out.

const PHONE = { width: 390, height: 844 } as const;
const SMALL = { width: 360, height: 740 } as const;

const rowsFor = (): FakeData => ({
  properties: [
    { id: 'p1', name: 'Casita Costa', status: 'Trained', master: true },
    { id: 'p2', name: 'Loft Centro', status: 'Training', heartbeat: new Date().toISOString() },
    { id: 'p3', name: 'Villa Los Arcos', status: 'Trained', master: true },
  ],
  guests: [
    { property_id: 'p1', booking_id: 'b1', name: 'Ana', check_in: at(-1), check_out: at(2), stay_timezone: 'America/Mexico_City' },
    { property_id: 'p1', booking_id: 'b2', name: 'Luis' },
    { property_id: 'p3', booking_id: 'b3', name: 'Marta' },
  ],
  conversations: [
    { id: 'c1', property_id: 'p1', booking_id: 'b1', requires_attention: true, escalation_reason: 'emergency_fire', has_guest_message: true, last_message_at: at(0, 9) },
    { id: 'c2', property_id: 'p1', booking_id: 'b2', requires_attention: true, has_guest_message: true, last_message_at: at(0, 8) },
    { id: 'c3', property_id: 'p3', booking_id: 'b3', has_guest_message: true, last_message_at: at(0, 7) },
  ],
});

export async function runR0(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'shell-01';
  const name = 'R0: app frame — tabs at 390/360/1440, state kept, badge, Reply vs + New link, back button, Profile rows, no shell on /chat and /chat-live, Spanish';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const browser: Browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let page: Page | undefined;
  let session: Awaited<ReturnType<BrowserContext['storageState']>> | undefined;

  const open = async (viewport: { width: number; height: number }, data: FakeData, opts: { theme?: 'dark' | 'light'; locale?: string } = {}) => {
    const ctx = await browser.newContext({ viewport, storageState: session, locale: opts.locale ?? 'en-US', hasTouch: viewport.width < 600 });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${opts.theme ?? 'dark'}"')` });
    await fakeDashboard(ctx, data);
    const p = await ctx.newPage();
    await hydratePage(p);
    await semantics(p);
    page = p;
    return { ctx, p };
  };
  const tabBtn = (p: Page, n: string) => p.getByRole('button', { name: n, exact: true });
  const heading = async (p: Page, n: string) => (await p.getByRole('heading', { name: n, exact: true }).count()) > 0;

  try {
    await db.set('en');
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── Desktop 1440: sidebar, no top bar, gold "+ New link" ──
    {
      const { ctx, p } = await open(VP, rowsFor());
      for (const t of ['Home', 'Chats', 'Properties', 'Profile']) need(`1440 sidebar has ${t}`, (await tabBtn(p, t).count()) === 1);
      need('1440 sidebar has the "+ New link" button', (await p.getByRole('button', { name: /\+ New link/ }).count()) >= 1);
      need('1440 has no bottom-bar Reply button', (await tabBtn(p, 'Reply').count()) === 0);
      need('1440 badge says 2 chats need you', await sees(p, '2 chats need you'));
      need('Home is first (its homes)', await sees(p, 'Your properties'));
      await shot(p, 'r0-1440-home');
      await tabBtn(p, 'Chats').click();
      await p.waitForTimeout(1_200);
      need('Chats tab shows the three chats', (await heading(p, 'Chats')) && (await sees(p, 'Ana')) && (await sees(p, 'Marta')));
      await tabBtn(p, 'Properties').click();
      await p.waitForTimeout(1_200);
      need('Properties tab shows the homes', (await heading(p, 'Properties')) && (await sees(p, 'Casita Costa')));
      await tabBtn(p, 'Profile').click();
      await p.waitForTimeout(1_200);
      need('Profile tab shows the email and every row', (await sees(p, 'Signed in as')) && (await sees(p, 'Edit profile')) && (await sees(p, 'Settings')) && (await sees(p, 'Host setup guide')) && (await sees(p, 'Send feedback')) && (await sees(p, /Switch to (Daylight|Midnight)/)) && (await sees(p, 'Logout')));
      await shot(p, 'r0-1440-profile');
      await ctx.close();
    }

    // ── Phone 390 and 360: bar, state kept between tabs, Reply sheet ──
    for (const vp of [PHONE, SMALL]) {
      const data = rowsFor();
      const { ctx, p } = await open(vp, data);
      const w = vp.width;
      for (const t of ['Home', 'Chats', 'Properties', 'Profile']) need(`${w} bar has ${t}`, (await tabBtn(p, t).count()) === 1);
      need(`${w} gold button says Reply (2 chats need the host)`, (await tabBtn(p, 'Reply').count()) === 1);
      need(`${w} no generic "+ New link" next to Reply`, (await p.getByRole('button', { name: /\+ New link/ }).count()) === 0);
      // The bar's labels do not touch: each button's box keeps an 8 px gap to the next.
      const boxes: { x: number; width: number }[] = [];
      for (const t of ['Home', 'Chats', 'Reply', 'Properties', 'Profile']) {
        const b = await tabBtn(p, t).first().boundingBox();
        if (!b) throw new Error(`no box for ${t}`);
        boxes.push(b);
      }
      const gaps = boxes.slice(1).map((b, i) => b.x - (boxes[i].x + boxes[i].width));
      need(`${w} bar items keep a gap`, gaps.every((g) => g >= 4), gaps.map((g) => g.toFixed(1)).join('/'));
      await shot(p, `r0-${w}-home`);

      if (w === PHONE.width) {
        // State kept: scroll Home, visit Chats, come back, same place.
        const y0 = (await p.getByRole('button', { name: 'Open Casita Costa', exact: true }).first().boundingBox())?.y ?? -1;
        await p.mouse.move(w / 2, 400);
        await p.mouse.wheel(0, 250);
        await p.waitForTimeout(800);
        const y1 = (await p.getByRole('button', { name: 'Open Casita Costa', exact: true }).first().boundingBox())?.y ?? -1;
        need('Home scrolls', y1 < y0 - 100, `${y0} -> ${y1}`);
        await tabBtn(p, 'Chats').click();
        await p.waitForTimeout(1_200);
        need('Chats tab opened', await heading(p, 'Chats'));
        await tabBtn(p, 'Home').click();
        await p.waitForTimeout(1_200);
        const y2 = (await p.getByRole('button', { name: 'Open Casita Costa', exact: true }).first().boundingBox())?.y ?? -1;
        need('Home keeps its scroll position after another tab', Math.abs(y2 - y1) < 4, `${y1} -> ${y2}`);

        // Reply with 2 chats needing the host: a sheet with both, in the Chats order.
        await tabBtn(p, 'Reply').click();
        await p.waitForTimeout(1_200);
        need('Reply (2 chats) opens the sheet', await sees(p, 'These chats need you'));
        await shot(p, 'r0-390-reply-sheet');
        // Resolved while open: drop one, the poll (10 s) takes it out of the sheet; drop both, the sheet closes.
        data.conversations!.find((c) => c.id === 'c2')!.requires_attention = false;
        await p.waitForTimeout(13_000);
        need('sheet still open with one chat left', await sees(p, 'These chats need you'));
        data.conversations!.find((c) => c.id === 'c1')!.requires_attention = false;
        await p.waitForTimeout(13_000);
        need('sheet closes itself when nobody needs the host', !(await sees(p, 'These chats need you', 1_000)));
        need('the centre button is now "+ New link"', (await p.getByRole('button', { name: /\+ New link/ }).count()) === 1 && (await tabBtn(p, 'Reply').count()) === 0);
        await shot(p, 'r0-390-newlink');
        // Two ready homes: "+ New link" opens a list of homes.
        await p.getByRole('button', { name: /\+ New link/ }).first().click();
        await p.waitForTimeout(1_200);
        need('+ New link with 2 ready homes asks which one', await sees(p, 'New link for'));
        await p.keyboard.press('Escape');
        await p.waitForTimeout(600);
      }
      await ctx.close();
    }

    // ── One chat needs the host: Reply opens it directly ──
    {
      const data = rowsFor();
      data.conversations!.find((c) => c.id === 'c2')!.requires_attention = false;
      const { ctx, p } = await open(PHONE, data);
      need('one chat needing the host: Reply', (await tabBtn(p, 'Reply').count()) === 1);
      await semantics(p);
      need('no chat window before the tap', (await p.getByRole('button', { name: 'Close', exact: true }).count()) === 0);
      await tabBtn(p, 'Reply').click();
      await p.waitForTimeout(2_500);
      need('Reply opens the chat itself, not a sheet', !(await sees(p, 'These chats need you', 1_000)));
      await semantics(p);
      // The chat window exposes its "More" and "Close" buttons (the Mode switch has no semantics label); Home has neither.
      const chatButtons = async () => (await p.getByRole('button', { name: 'More', exact: true }).count()) + (await p.getByRole('button', { name: 'Close', exact: true }).count());
      need('the chat window is open (its More and Close buttons are there)', (await chatButtons()) >= 2);
      await shot(p, 'r0-390-reply-direct');
      await ctx.close();
    }

    // ── Back button: previous tab first, a dialog before that ──
    {
      const { ctx, p } = await open(PHONE, rowsFor());
      await tabBtn(p, 'Chats').click();
      await p.waitForTimeout(900);
      await tabBtn(p, 'Properties').click();
      await p.waitForTimeout(900);
      await p.goBack();
      await p.waitForTimeout(1_200);
      await semantics(p);
      need('Back from Properties lands on Chats', await heading(p, 'Chats'));
      await p.goBack();
      await p.waitForTimeout(1_200);
      await semantics(p);
      need('Back from Chats lands on Home', (await sees(p, 'Your properties')) && !(await heading(p, 'Chats')));
      // A sheet closes before the tab changes.
      await tabBtn(p, 'Profile').click();
      await p.waitForTimeout(900);
      await p.getByRole('button', { name: 'Edit profile', exact: true }).click();
      await p.waitForTimeout(1_500);
      need('Edit profile dialog is open', await sees(p, 'Cancel'));
      await p.goBack();
      await p.waitForTimeout(1_200);
      await semantics(p);
      need('Back closes the dialog first', !(await sees(p, 'Cancel', 1_000)) && (await sees(p, 'Signed in as')));
      await ctx.close();
    }

    // ── Profile rows (desktop, so every row is on screen) ──
    {
      const { ctx, p } = await open(VP, rowsFor());
      await openTab(p, 'profile');
      await p.getByRole('button', { name: 'Edit profile', exact: true }).click();
      await p.waitForTimeout(1_500);
      need('Edit profile opens the profile dialog', await sees(p, 'App language'));
      await p.getByRole('button', { name: 'Cancel', exact: true }).last().click();
      await p.waitForTimeout(900);
      await p.getByRole('button', { name: 'Settings', exact: true }).click();
      await p.waitForTimeout(1_500);
      need('Settings opens the settings dialog (its Close button)', (await p.getByRole('button', { name: 'Close', exact: true }).count()) > 0);
      await p.keyboard.press('Escape');
      await p.waitForTimeout(800);
      const popup = ctx.waitForEvent('page', { timeout: 8_000 }).catch(() => null);
      await p.getByRole('button', { name: 'Host setup guide', exact: true }).click();
      const guide = await popup;
      need('Host setup guide opens guide.html in a new tab', !!guide && /guide\.html/.test(guide.url()), guide?.url());
      await guide?.close();
      await p.getByRole('button', { name: 'Send feedback', exact: true }).first().click();
      await p.waitForTimeout(1_500);
      need('Send feedback opens its dialog', (await p.getByRole('textbox').count()) > 0);
      await p.keyboard.press('Escape');
      await p.waitForTimeout(800);
      const themeRow = p.getByRole('button', { name: /^Switch to (Daylight|Midnight)$/ });
      const before = (await themeRow.innerText()).trim();
      await themeRow.click();
      await p.waitForTimeout(1_000);
      const after = (await themeRow.innerText()).trim();
      need('theme row flips the app theme', !!before && !!after && before !== after, `${before} to ${after}`);
      await ctx.close();
    }

    // ── /chat and /chat-live are full screens, with no shell ──
    {
      const ctx = await browser.newContext({ viewport: PHONE, storageState: session, hasTouch: true });
      await fakeDashboard(ctx, rowsFor());
      const p = await ctx.newPage();
      page = p;
      await hydratePage(p, '/chat?booking=r0-nobody');
      await semantics(p);
      need('/chat has no tab bar', (await tabBtn(p, 'Properties').count()) === 0 && (await tabBtn(p, 'Profile').count()) === 0);
      await shot(p, 'r0-chat-no-shell');
      await p.goto(stagingUrlWithBypass('/chat-live?booking=b1&property=p1'), { waitUntil: 'load', timeout: 60_000 });
      await p.waitForTimeout(7_000);
      await semantics(p);
      need('an alert link (/chat-live) lands in the chat with no shell and no sign-in', (await tabBtn(p, 'Properties').count()) === 0 && !(await sees(p, 'Welcome back', 1_000)) && (await sees(p, /conversation|Autopilot/)));
      await shot(p, 'r0-chat-live-no-shell');
      await ctx.close();
    }

    // ── Spanish: tabs, centre button, sidebar ──
    {
      await db.set('es');
      const data = rowsFor();
      const { ctx, p } = await open(PHONE, data, { locale: 'es-MX' });
      for (const t of ['Inicio', 'Chats', 'Propiedades', 'Perfil']) need(`es bar has ${t}`, (await tabBtn(p, t).count()) === 1);
      need('es gold button says Responder', (await tabBtn(p, 'Responder').count()) === 1);
      await shot(p, 'r0-390-es');
      await ctx.close();
      const wide = await open(VP, data, { locale: 'es-MX' });
      for (const t of ['Inicio', 'Chats', 'Propiedades', 'Perfil']) need(`es sidebar has ${t}`, (await tabBtn(wide.p, t).count()) === 1);
      need('es sidebar has "+ Nuevo link"', (await wide.p.getByRole('button', { name: /\+ Nuevo link/ }).count()) >= 1);
      await shot(wide.p, 'r0-1440-es');
      await wide.ctx.close();
      await db.set(null);
    }

    // ── Logout (last: it ends the session) ──
    {
      const { ctx, p } = await open(VP, rowsFor());
      await openTab(p, 'profile');
      await p.getByRole('button', { name: 'Logout', exact: true }).click();
      await p.waitForTimeout(3_000);
      need('Logout lands on sign-in', await sees(p, 'Welcome back'));
      await ctx.close();
    }
    status = 'pass';
  } catch (err) {
    notes.push(`ERROR: ${(err as Error).message.split('\n')[0]}`);
    if (page && !page.isClosed()) await shot(page, 'r0-failure').catch(() => {});
  } finally {
    await db.set(null).catch(() => {});
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details: notes.join(' | '), artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/r0.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runR0().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
