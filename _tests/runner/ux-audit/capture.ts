// UX audit capture: every screen and state of the deployed staging app, dark + light,
// 1280 px + 400 px, as JPEGs with a manifest.json (screen, state, theme, width, how reached,
// plus the accessibility tree of each shot).
//
//   npx tsx ux-audit/capture.ts train     one REAL Train now run that creates the throwaway property
//   npx tsx ux-audit/capture.ts seed      throwaway guests + conversations on that property
//   npx tsx ux-audit/capture.ts shots     all screens (writes NOTHING: every write is faked in the browser)
//   npx tsx ux-audit/capture.ts shots --only=dashboard,chat-live   a subset (manifest is merged)
//   npx tsx ux-audit/capture.ts cleanup   archive + delete the throwaway data, drop the saved session
//
// Staging only (STAGING_FRONTEND_URL), QA host only.
import { chromium, type Browser, type BrowserContext, type Page, type Route } from 'playwright';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs } from '../lib/playwright-helpers.ts';

const DIR = resolve(fileURLToPath(import.meta.url), '../../../reports/ux_audit_B1');
const AUTH_STATE = `${DIR}/.state.json`;
const FIXTURES = `${DIR}/fixtures.json`;
const MANIFEST = `${DIR}/manifest.json`;
const API = env.stagingBackend.replace(/\/$/, '');
const NICKNAME = 'ux-b1-casa-prueba';
const LISTING = 'https://www.airbnb.com/rooms/781332019922885278'; // the QA host's own test listing
mkdirSync(DIR, { recursive: true });

// Playwright's error text includes request headers (the session token). Print one line only.
const oneLine = (e: unknown) => String((e as Error)?.message ?? e).split('\n')[0].slice(0, 160);
process.on('uncaughtException', (e) => { console.error(oneLine(e)); process.exit(1); });
process.on('unhandledRejection', (e) => { console.error(`(ignored) ${oneLine(e)}`); });

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
type Fixtures = { property?: string; guests?: Record<string, string> };
const fixtures = (): Fixtures => (existsSync(FIXTURES) ? JSON.parse(readFileSync(FIXTURES, 'utf8')) : {});
const saveFixtures = (f: Fixtures) => writeFileSync(FIXTURES, JSON.stringify(f, null, 2));

// ── QA host over REST/API (train check, seed, cleanup) ──
async function host() {
  const r = await fetch(`${env.supabaseUrl}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey: env.supabaseAnonKey, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
  });
  if (!r.ok) throw new Error(`QA host sign-in failed: ${r.status}`);
  const token = ((await r.json()) as any).access_token as string;
  const RH = { apikey: env.supabaseAnonKey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' };
  return {
    rest: async (path: string) => (await fetch(`${env.supabaseUrl}/rest/v1/${path}`, { headers: RH })).json() as Promise<any[]>,
    patch: (path: string, body: object) =>
      fetch(`${env.supabaseUrl}/rest/v1/${path}`, { method: 'PATCH', headers: { ...RH, Prefer: 'return=minimal' }, body: JSON.stringify(body) }),
    api: async (path: string, body: object) => {
      const res = await fetch(`${API}${path}`, { method: 'POST', headers: RH, body: JSON.stringify(body) });
      const json: any = await res.json().catch(() => ({}));
      if (!res.ok) console.log(`  ! ${path} -> ${res.status} ${JSON.stringify(json).slice(0, 200)}`);
      return json;
    },
  };
}

// ── Browser helpers ──
type Variant = { theme: 'dark' | 'light'; width: 1280 | 400; height: number };
const VARIANTS: Variant[] = [
  { theme: 'dark', width: 1280, height: 800 },
  { theme: 'light', width: 1280, height: 800 },
  { theme: 'dark', width: 400, height: 860 },
  { theme: 'light', width: 400, height: 860 },
];

const semantics = async (page: Page) => {
  await page.evaluate(() => (document.querySelector('flt-semantics-placeholder') as HTMLElement | null)?.click());
  await page.waitForTimeout(800);
};

type Node = { role: string; label: string; x: number; y: number; w: number; h: number; disabled?: boolean };
// A string on purpose: tsx rewrites named functions in a way the browser can't run.
const tree = (page: Page) => page.evaluate(`
  Array.from(document.querySelectorAll('flt-semantics, flt-semantics input, flt-semantics textarea')).map((e) => {
    const r = e.getBoundingClientRect();
    const own = Array.from(e.childNodes).filter((n) => n.nodeType === 3 || n.tagName === 'SPAN').map((n) => n.textContent).join('');
    const tag = e.tagName === 'INPUT' || e.tagName === 'TEXTAREA' ? e.tagName.toLowerCase() : '';
    return { role: e.getAttribute('role') || tag, label: (e.getAttribute('aria-label') || own).trim(),
      x: Math.round(r.x), y: Math.round(r.y), w: Math.round(r.width), h: Math.round(r.height),
      disabled: e.getAttribute('aria-disabled') === 'true' || undefined };
  }).filter((n) => n.role || n.label)`) as Promise<Node[]>;

const button = (page: Page, name: string | RegExp) => page.getByRole('button', { name, exact: typeof name === 'string' });
const tap = async (page: Page, name: string | RegExp, role: 'button' | 'tab' = 'button') => {
  await page.getByRole(role, { name, exact: typeof name === 'string' }).last().click({ timeout: 8_000 });
  await page.waitForTimeout(1_500);
};
// Flutter fields: click the field, then type (fill() does not reach the framework).
const type = async (page: Page, name: string | RegExp, text: string) => {
  await page.getByRole('textbox', { name }).first().click({ timeout: 8_000 });
  await page.waitForTimeout(300);
  await page.keyboard.type(text, { delay: 10 });
  await page.waitForTimeout(500);
};
const scroll = async (page: Page, dy: number) => {
  const vp = page.viewportSize()!;
  await page.mouse.move(vp.width / 2, vp.height / 2);
  await page.mouse.wheel(0, dy);
  await page.waitForTimeout(900);
};

const json = (route: Route, body: unknown, status = 200) =>
  route.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

// Nothing a shot does may change staging: every write is answered here, in the browser.
async function readOnly(ctx: BrowserContext) {
  const preflightOrRead = (route: Route) => ['GET', 'HEAD', 'OPTIONS'].includes(route.request().method());
  await ctx.route('**/rest/v1/**', (route) => {
    if (preflightOrRead(route) || route.request().url().includes('/rpc/get_host_stats')) return route.fallback();
    return json(route, [], 201);
  });
  await ctx.route('**/storage/v1/object/**', (route) => (preflightOrRead(route) ? route.fallback() : json(route, { Key: 'ux-b1' })));
  await ctx.route(`${API}/**`, (route) => {
    if (preflightOrRead(route) || route.request().url().endsWith('/api/guest-token')) return route.fallback();
    return json(route, {});
  });
  await ctx.route('**/auth/v1/logout**', (route) => (route.request().method() === 'OPTIONS' ? route.fallback() : route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } })));
  await ctx.route('**/auth/v1/user**', (route) => (preflightOrRead(route) ? route.fallback() : json(route, { msg: 'blocked by audit' }, 400)));
}

type Flow = {
  id: string;
  screen: string;
  state: string;
  how: string;
  anon?: boolean;
  path?: () => string | null; // null = fixture missing, skip
  init?: string;
  permissions?: string[];
  seenWalkthroughs?: boolean; // default true
  widths?: number[];
  routes?: (ctx: BrowserContext) => Promise<unknown>;
  settle?: number;
  run?: (page: Page, snap: (suffix: string, how?: string) => Promise<void>) => Promise<unknown>;
};

// ── Fake data shapes (browser only) ──
const rows = (change: (row: any) => void) => async (ctx: BrowserContext) =>
  ctx.route('**/rest/v1/properties?**', async (route) => {
    if (route.request().method() !== 'GET') return route.fallback();
    try {
      const res = await route.fetch();
      const body = await res.json();
      if (Array.isArray(body)) body.forEach(change);
      await route.fulfill({ response: res, json: body });
    } catch { /* the page was closed while the request was in flight */ }
  });
const empty = async (ctx: BrowserContext) => {
  await ctx.route(/\/rest\/v1\/(properties|conversations)\?/, (route) => (route.request().method() === 'GET' ? json(route, []) : route.fallback()));
  await ctx.route('**/rpc/get_host_stats', (route) => json(route, { alfred_replies: 0, hours_saved: 0, autopilot_rate: null, guests_helped: 0 }));
};
const CONFLICTS = [
  { id: 'checkout_time', question: 'What time is check-out?', context: 'Your listing says 11:00. Your house notes say 14:00.', options: ['11:00 (listing)', '14:00 (your notes)', 'other'] },
  { id: 'pets', question: 'Are pets allowed?', context: 'Your listing says no pets. Your house notes say pets are welcome.', options: ['No pets (listing)', 'Pets welcome (your notes)', 'other'] },
];
const fakeRow = (id: string, status: string) => ({
  id, name: 'ux-b1 Casa de Prueba', status, airbnb_url: LISTING, ingest_heartbeat_at: new Date().toISOString(),
  ingest_files: {}, scrape_retry: {}, master_json: status === 'Conflict_Pending' ? { conflict_report: CONFLICTS } : { property_name: 'Casa de Prueba' },
});

// Add Property: Train now never reaches the backend; the "training result" is a fake row.
const fakeTraining = (outcome: 'waiting' | 'Merged' | 'Conflict_Pending' | 'down') => async (ctx: BrowserContext) => {
  let id = '';
  await ctx.route(`${API}/api/ingest`, (route) => {
    if (route.request().method() === 'OPTIONS') return route.fallback();
    if (outcome === 'down') return json(route, { detail: 'Could not start ingestion' }, 500);
    id = route.request().postDataJSON().property_id;
    return json(route, { property_id: id, run_id: 'ux-b1' });
  });
  await ctx.route(/\/rest\/v1\/properties\?.*id=eq\./, (route) => {
    if (route.request().method() !== 'GET' || !id) return route.fallback();
    return json(route, outcome === 'waiting' ? [fakeRow(id, 'Ingesting')] : [fakeRow(id, outcome)]);
  });
};

const NOTES = `Casa de Prueba - house notes
Check-out is at 14:00 and check-in from 13:00.
Pets are welcome, up to two dogs.
WiFi network: ux-b1-net  password: prueba1234
Parking: one car in the driveway.
Towels are in the hall closet. The washer is next to the kitchen.
`;

const addProperty = async (page: Page) => {
  await tap(page, /^Add (Your First )?Property/);
  await page.waitForTimeout(1_500);
};
const attachNotes = async (page: Page) => {
  const chooser = page.waitForEvent('filechooser', { timeout: 10_000 });
  await tap(page, /^Upload files/);
  await (await chooser).setFiles({ name: 'ux-b1-house-notes.txt', mimeType: 'text/plain', buffer: Buffer.from(NOTES) });
  await page.waitForTimeout(2_000);
};
const fillProperty = async (page: Page) => {
  await type(page, /Your name for it/, NICKNAME);
  await type(page, /Airbnb URL/, LISTING);
};
const toTrain = async (page: Page) => {
  await fillProperty(page);
  await scroll(page, 2_000);
  await tap(page, 'TRAIN NOW');
  await page.waitForTimeout(4_000);
};

const guest = (key: string) => fixtures().guests?.[key];
const liveUrl = (key: string) => () => (guest(key) ? `/chat-live?booking=${guest(key)}&property=${fixtures().property}` : null);
const chatUrl = (key: string) => () => (guest(key) ? `/chat?booking=${guest(key)}` : null);

// The QA host's first property card is the long-standing trained one; the throwaway card is second.
const CARD_DETAILS = /^Details$/;
const openDrawer = async (page: Page) => { await button(page, CARD_DETAILS).first().click(); await page.waitForTimeout(2_500); };
const openGuestDialog = async (page: Page) => { await button(page, '+ Guest').first().click(); await page.waitForTimeout(2_000); };
const openProfile = async (page: Page) => {
  if (page.viewportSize()!.width < 480) {
    await tap(page, /Account/);
    await page.getByRole('menuitem', { name: 'Profile' }).click();
  } else {
    await tap(page, 'Profile');
  }
  await page.waitForTimeout(2_500);
};
// A card shows three conversations; the rest are behind a tap on the card.
const openFromCard = async (page: Page, name: RegExp) => {
  let hit = page.getByRole('button', { name });
  if (!(await hit.count())) {
    await button(page, new RegExp(`^Open ${NICKNAME}`)).first().click({ timeout: 8_000, force: true });
    await page.waitForTimeout(2_500);
    hit = page.getByRole('button', { name });
  }
  await hit.last().click({ timeout: 8_000, force: true });
  await page.waitForTimeout(4_000);
};

const FLOWS: Flow[] = [
  // ── Sign in / sign up ──
  { id: 'auth-signin', screen: 'Sign in', state: 'default', how: 'open the app signed out', anon: true },
  { id: 'auth-signin-empty', screen: 'Sign in', state: 'submit with empty fields', how: 'press Sign In with nothing typed', anon: true,
    run: async (p) => tap(p, /^(Sign In|Sign in|Log In)$/i) },
  { id: 'auth-signin-wrong', screen: 'Sign in', state: 'wrong password', how: 'unknown email + password', anon: true,
    run: async (p) => { await type(p, /Email/i, 'ux-b1-nobody@example.com'); await type(p, /Password/i, 'not-the-password'); await tap(p, /^(Sign In|Sign in|Log In)$/i); await p.waitForTimeout(2_000); } },
  { id: 'auth-signup', screen: 'Sign up', state: 'default', how: 'sign-in screen, switch to sign up', anon: true,
    run: async (p) => tap(p, /sign up|create (an )?account/i) },
  { id: 'auth-signup-sent', screen: 'Sign up', state: 'check your email', how: 'sign up (request faked)', anon: true,
    routes: (c) => c.route('**/auth/v1/signup**', (r) => (r.request().method() === 'OPTIONS' ? r.fallback() : json(r, { id: '00000000-0000-0000-0000-000000000000', aud: 'authenticated', email: 'ux-b1@example.com', identities: [{ id: 'x', identity_id: 'x', user_id: 'x', provider: 'email', identity_data: {}, created_at: '2026-01-01T00:00:00Z', updated_at: '2026-01-01T00:00:00Z' }], app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' }))),
    run: async (p, snap) => {
      await tap(p, /sign up|create (an )?account/i);
      const boxes = p.getByRole('textbox');
      const n = await boxes.count();
      for (let i = 0; i < n; i++) {
        await boxes.nth(i).click(); await p.waitForTimeout(200);
        const label = (await boxes.nth(i).getAttribute('aria-label')) ?? '';
        await p.keyboard.type(/password/i.test(label) ? 'Prueba-1234!' : /email/i.test(label) ? 'ux-b1@example.com' : 'UX Prueba');
      }
      await snap('filled', 'sign-up form filled');
      await tap(p, /^(Sign Up|Sign up|Create Account|Create account)$/i); await p.waitForTimeout(2_000);
    } },
  { id: 'auth-forgot', screen: 'Forgot password', state: 'default', how: 'sign-in screen, Forgot password', anon: true,
    run: async (p) => tap(p, /forgot/i) },
  { id: 'auth-link-expired', screen: 'Sign in', state: 'reset link expired', how: 'open /?flow=recovery signed out', anon: true, path: () => '/?flow=recovery' },
  { id: 'auth-confirmed', screen: 'Sign in', state: 'after email confirmation link', how: 'open /?confirmed=1', anon: true, path: () => '/?confirmed=1' },
  { id: 'reset-password', screen: 'Reset password', state: 'default', how: 'open /?flow=recovery with a session', path: () => '/?flow=recovery',
    run: async (p, snap) => {
      await snap('empty', 'reset-link page');
      const boxes = p.getByRole('textbox');
      for (let i = 0; i < (await boxes.count()); i++) { await boxes.nth(i).click(); await p.waitForTimeout(200); await p.keyboard.type(i === 0 ? 'abc' : 'abd'); }
      await tap(p, /update|reset|save|set (new )?password/i);
      await snap('mismatch', 'two different short passwords, then submit');
    } },

  // ── Dashboard ──
  { id: 'dashboard', screen: 'Dashboard', state: 'with properties and live conversations', how: 'sign in', seenWalkthroughs: false,
    run: async (p, snap) => { await snap('default'); await scroll(p, 600); await snap('scrolled', 'scroll down'); } },
  { id: 'dashboard-empty', screen: 'Dashboard', state: 'first run (no property)', how: 'account with no property (data faked)', routes: async (c) => {
      await empty(c);
      await c.route('**/rest/v1/host_profiles?**', (r) => (r.request().method() === 'GET' ? json(r, { avatar_url: null, is_dev: false, welcome_modal_seen: false }) : r.fallback()));
    },
    run: async (p, snap) => {
      await snap('welcome', 'first sign-in welcome dialog');
      for (let i = 0; i < 4; i++) {
        const next = p.getByRole('button', { name: /^(Next|Continue)$/i });
        if (!(await next.count())) break;
        await next.last().click(); await p.waitForTimeout(1_200); await snap(`welcome-${i + 2}`, 'welcome dialog, next step');
      }
      await tap(p, /skip|close|not now|maybe later|explore/i).catch(() => p.keyboard.press('Escape'));
      await snap('empty', 'welcome dialog closed');
    } },
  { id: 'dashboard-loading', screen: 'Dashboard', state: 'loading', how: 'properties request held back', settle: 2_000,
    routes: (c) => c.route('**/rest/v1/properties?**', async (r) => { await sleep(40_000); await r.fallback().catch(() => {}); }) },
  { id: 'dashboard-load-error', screen: 'Dashboard', state: 'could not load properties', how: 'properties request fails (500)', settle: 8_000,
    routes: (c) => c.route('**/rest/v1/properties?**', (r) => (r.request().method() === 'GET' ? json(r, { message: 'boom' }, 500) : r.fallback())) },
  { id: 'dashboard-card-training', screen: 'Dashboard', state: 'property training', how: 'property status faked to Ingesting',
    routes: rows((r) => { r.status = 'Ingesting'; r.ingest_heartbeat_at = new Date().toISOString(); }),
    run: async (p, snap) => {
      await snap('default');
      const x = p.getByRole('button', { name: /(cancel|stop|delete)/i });
      if (await x.count()) { await x.first().click(); await p.waitForTimeout(1_500); await snap('delete-confirm', 'the card\'s stop/delete button'); }
    } },
  { id: 'dashboard-card-stalled', screen: 'Dashboard', state: 'training stalled', how: 'Ingesting with an old heartbeat',
    routes: rows((r) => { r.status = 'Ingesting'; r.ingest_heartbeat_at = '2026-01-01T00:00:00Z'; }) },
  { id: 'dashboard-card-conflict', screen: 'Dashboard', state: 'property has questions (conflicts)', how: 'status faked to Conflict_Pending',
    routes: rows((r) => { r.status = 'Conflict_Pending'; r.master_json = { ...(r.master_json ?? {}), conflict_report: CONFLICTS }; }) },
  { id: 'dashboard-card-error', screen: 'Dashboard', state: 'training failed', how: 'status faked to Ingest_Error',
    routes: rows((r) => { r.status = 'Ingest_Error'; }) },
  { id: 'dashboard-menu', screen: 'Dashboard', state: 'account menu', how: 'avatar button (phone width)', widths: [400],
    run: async (p) => tap(p, /Account/) },
  { id: 'dashboard-reservations', screen: 'Dashboard', state: 'reservations icon', how: 'calendar icon on a property card',
    run: async (p) => { await button(p, 'Reservations').first().click(); await p.waitForTimeout(1_500); } },

  // ── Property ──
  { id: 'property-expanded', screen: 'Property overview (card tap)', state: 'default', how: 'tap the property card',
    run: async (p, snap) => {
      await button(p, new RegExp(`^Open .*${NICKNAME}`)).first().click().catch(async () => button(p, /^Open /).first().click());
      await p.waitForTimeout(2_500); await snap('default');
    } },
  { id: 'drawer', screen: 'Property details', state: 'tabs', how: 'Details button on the card',
    run: async (p, snap) => {
      await openDrawer(p);
      await snap('overview'); await scroll(p, 900); await snap('overview-bottom', 'scroll down in Overview'); await scroll(p, -2_000);
      await tap(p, 'Knowledge', 'tab'); await snap('knowledge', 'Knowledge tab'); await scroll(p, 900); await snap('knowledge-bottom', 'scroll down'); await scroll(p, -3_000);
      await tap(p, /Resolve/, 'tab'); await snap('resolve', 'Resolve tab');
    } },
  { id: 'drawer-hostchat', screen: 'Property details', state: 'Host Chat', how: 'Details → Host Chat button',
    run: async (p, snap) => { await openDrawer(p); await tap(p, 'Host Chat'); await p.waitForTimeout(2_000); await snap('default'); } },
  { id: 'drawer-conflict', screen: 'Property details', state: 'conflict questions', how: 'status faked to Conflict_Pending → Details → Resolve',
    routes: rows((r) => { r.status = 'Conflict_Pending'; r.master_json = { ...(r.master_json ?? {}), conflict_report: CONFLICTS }; }),
    run: async (p, snap) => {
      await openDrawer(p); await snap('landing', 'drawer opened');
      await tap(p, /Resolve/, 'tab').catch(() => {}); await snap('questions', 'Resolve tab');
      await scroll(p, 900); await snap('questions-bottom', 'scroll to submit');
    } },
  { id: 'edit-property', screen: 'Edit property (files)', state: 'default', how: 'Details → Manage',
    run: async (p, snap) => { await openDrawer(p); await tap(p, 'Manage'); await p.waitForTimeout(3_000); await snap('default'); await scroll(p, 900); await snap('bottom', 'scroll down'); } },

  // ── Guest link ──
  { id: 'guest-link', screen: 'New guest link', state: 'form', how: '+ Guest on the card',
    run: async (p, snap) => {
      await openGuestDialog(p); await snap('default');
      await type(p, /Guest name/, 'Maria'); await snap('name-only', 'name typed, no dates');
    } },
  { id: 'guest-link-calendar', screen: 'New guest link', state: 'date picker', how: '+ Guest → check-in field',
    run: async (p, snap) => { await openGuestDialog(p); await p.getByRole('textbox', { name: /Check-in/ }).first().click(); await p.waitForTimeout(2_000); await snap('default'); } },
  { id: 'guest-link-ready', screen: 'New guest link', state: 'links ready', how: '+ Guest → Add later (create faked)',
    routes: (c) => c.route(`${API}/api/guests`, (r) => (r.request().method() === 'OPTIONS' ? r.fallback() : json(r, {
      booking_id: 'ux-b1-casa-prueba-abc123xyz', guest_chat_url: 'https://alwaysalfred.vercel.app/chat?booking=ux-b1-casa-prueba-abc123xyz',
      host_chat_url: 'https://alwaysalfred.vercel.app/chat-live?booking=ux-b1-casa-prueba-abc123xyz&property=00000000',
      telegram_link: 'https://t.me/alfred_bot?start=ux-b1-casa-prueba-abc123xyz', whatsapp_link: 'https://wa.me/520000000000?text=ux-b1-casa-prueba-abc123xyz' }))),
    run: async (p, snap) => { await openGuestDialog(p); await tap(p, 'Add later'); await snap('default'); } },
  { id: 'guest-link-walkthrough', screen: 'New guest link', state: 'first-time walkthrough', how: '+ Guest with walkthrough not yet seen', seenWalkthroughs: false,
    run: async (p, snap) => { await openGuestDialog(p); await snap('default'); } },

  // ── Conversations (host) ──
  { id: 'livechat-popup-needs', screen: 'Live chat popup', state: 'needs you (escalated)', how: 'dashboard → conversation of ux-b1 Diego',
    run: async (p, snap) => { await openFromCard(p, /ux-b1 Diego/); await snap('default'); } },
  { id: 'livechat-popup-auto', screen: 'Live chat popup', state: 'autopilot', how: 'dashboard → conversation of ux-b1 Maria',
    run: async (p, snap) => { await openFromCard(p, /ux-b1 Maria/); await snap('default'); } },
  { id: 'livechat-popup-stepin', screen: 'Live chat popup', state: 'step in', how: 'dashboard → conversation of ux-b1 Ana',
    run: async (p, snap) => { await openFromCard(p, /ux-b1 Ana/); await snap('default'); } },
  { id: 'chatlive-auto', screen: 'Live chat page', state: 'autopilot', how: '/chat-live link', path: liveUrl('maria'), settle: 8_000 },
  { id: 'chatlive-stepin', screen: 'Live chat page', state: 'step in', how: '/chat-live link', path: liveUrl('ana'), settle: 8_000,
    run: async (p, snap) => {
      await snap('default');
      await type(p, /Reply to guest/, 'On my way, give me ten minutes.'); await snap('typed', 'reply typed');
    } },
  { id: 'chatlive-needs', screen: 'Live chat page', state: 'needs you (escalated)', how: 'the link in the alert', path: liveUrl('diego'), settle: 8_000 },
  { id: 'chatlive-attention', screen: 'Live chat page', state: 'unresolved question (autopilot)', how: '/chat-live link', path: liveUrl('luis'), settle: 8_000 },
  { id: 'chatlive-nodates', screen: 'Live chat page', state: 'dates not set + long names', how: '/chat-live link', path: liveUrl('long'), settle: 8_000,
    run: async (p, snap) => { await snap('default'); await tap(p, /Edit/); await snap('stay-dialog', 'Edit on the stay line'); } },
  { id: 'chatlive-ended', screen: 'Live chat page', state: 'stay ended', how: '/chat-live link', path: liveUrl('ended'), settle: 8_000 },
  { id: 'chatlive-send-failed', screen: 'Live chat page', state: 'reply fails to send', how: 'send a reply while the server is down', path: liveUrl('ana'), settle: 8_000,
    routes: async (c) => {
      await c.route(`${API}/api/messages/host-send`, (r) => (r.request().method() === 'OPTIONS' ? r.fallback() : json(r, { detail: 'down' }, 503)));
      await c.route('**/rest/v1/messages**', (r) => (r.request().method() === 'POST' ? json(r, { message: 'down' }, 503) : r.fallback()));
    },
    run: async (p, snap) => { await type(p, /Reply to guest/, 'On my way'); await p.keyboard.press('Enter'); await p.waitForTimeout(5_000); await snap('default'); } },
  { id: 'chatlive-signedout', screen: 'Live chat page', state: 'opened signed out (from an alert)', how: '/chat-live link with no session', anon: true, path: liveUrl('diego') },
  { id: 'archived', screen: 'Chat history', state: 'list and transcript', how: 'history icon on the card',
    run: async (p, snap) => {
      await button(p, 'Chat History').last().click(); await p.waitForTimeout(3_000); await snap('list');
      await button(p, /ux-b1 Vieja|booking|·/).first().click(); await p.waitForTimeout(3_000); await snap('transcript', 'open one');
    } },
  { id: 'archived-empty', screen: 'Chat history', state: 'empty', how: 'no archived chats (faked)',
    routes: (c) => c.route(/\/rest\/v1\/conversations\?.*archived_at=not/, (r) => (r.request().method() === 'GET' ? json(r, []) : r.fallback())),
    run: async (p, snap) => { await button(p, 'Chat History').last().click(); await p.waitForTimeout(3_000); await snap('default'); } },

  // ── Guest chat ──
  { id: 'guest-new', screen: 'Guest chat', state: 'first open (no messages)', how: 'guest opens the web link', anon: true, path: chatUrl('nuevo'), settle: 8_000 },
  { id: 'guest-auto', screen: 'Guest chat', state: 'conversation with the AI', how: 'guest link', anon: true, path: chatUrl('maria'), settle: 8_000,
    run: async (p, snap) => {
      await snap('default');
      await type(p, /message|type|ask/i, 'Is there a hair dryer?'); await snap('typed', 'question typed');
    } },
  { id: 'guest-stepin', screen: 'Guest chat', state: 'host stepped in', how: 'guest link', anon: true, path: chatUrl('ana'), settle: 8_000 },
  { id: 'guest-needs', screen: 'Guest chat', state: 'after an emergency message', how: 'guest link', anon: true, path: chatUrl('diego'), settle: 8_000 },
  { id: 'guest-ended', screen: 'Guest chat', state: 'stay ended', how: 'guest link after check-out', anon: true, path: chatUrl('ended'), settle: 8_000 },
  { id: 'guest-invalid', screen: 'Guest chat', state: 'broken link', how: '/chat?booking=does-not-exist', anon: true, path: () => '/chat?booking=ux-b1-does-not-exist', settle: 8_000 },
  { id: 'guest-send-failed', screen: 'Guest chat', state: 'message fails to send', how: 'send while the server is down', anon: true, path: chatUrl('maria'), settle: 8_000,
    routes: async (c) => {
      await c.route(`${API}/api/messages/web-incoming`, (r) => (r.request().method() === 'OPTIONS' ? r.fallback() : json(r, { detail: 'down' }, 503)));
      await c.route('**/rest/v1/messages**', (r) => (r.request().method() === 'POST' ? json(r, { message: 'down' }, 503) : r.fallback()));
    },
    run: async (p, snap) => { await type(p, /message|type|ask/i, 'Hello?'); await p.keyboard.press('Enter'); await p.waitForTimeout(6_000); await snap('default'); } },

  // ── Profile, settings, feedback, sign out ──
  { id: 'profile', screen: 'Profile', state: 'default', how: 'profile button', permissions: ['notifications'],
    run: async (p, snap) => {
      await openProfile(p); await snap('top');
      await scroll(p, 330); await snap('alerts', 'scroll: phone alerts, Telegram, email');
      await scroll(p, 2_000); await snap('bottom', 'scroll to the end');
      await tap(p, 'Delete account'); await snap('delete-confirm', 'Delete account');
    } },
  { id: 'profile-push-blocked', screen: 'Profile', state: 'notifications blocked', how: 'browser notifications denied',
    run: async (p, snap) => { await openProfile(p); await scroll(p, 330); await snap('default'); } },
  { id: 'profile-telegram', screen: 'Profile', state: 'Telegram link ready', how: 'Connect Telegram (faked)',
    routes: (c) => c.route(`${API}/api/host/telegram/link-code`, (r) => (r.request().method() === 'OPTIONS' ? r.fallback() : json(r, { telegram_link: 'https://t.me/alfred_bot?start=host_ux-b1' }))),
    run: async (p, snap) => { await openProfile(p); await scroll(p, 330); await tap(p, 'Connect Telegram'); await p.waitForTimeout(1_500); await snap('default'); } },
  { id: 'profile-email', screen: 'Profile', state: 'email alerts requested', how: 'type email, turn on (faked)',
    run: async (p, snap) => {
      await openProfile(p); await scroll(p, 2_000);
      await tap(p, /Send escalation alerts via email/).catch(() => {}); await snap('no-email', 'switch on with no email typed');
      await type(p, /Notification email/, 'ux-b1@example.com'); await tap(p, /Send escalation alerts via email/); await snap('requested', 'switch on with an email');
    } },
  { id: 'settings', screen: 'Settings', state: 'default', how: 'gear button', run: async (p, snap) => { await tap(p, 'Settings'); await snap('default'); } },
  { id: 'feedback', screen: 'Feedback', state: 'form and sent', how: 'feedback button',
    run: async (p, snap) => {
      await tap(p, 'Send feedback'); await snap('default');
      await type(p, /What happened/, 'ux-b1 test, not sent'); await snap('typed', 'text typed');
      await tap(p, 'Send'); await snap('sent', 'Send (faked)');
    } },
  { id: 'signout', screen: 'Sign out', state: 'after Logout', how: 'Logout button (server call faked)', widths: [1280],
    run: async (p, snap) => { await tap(p, 'Logout'); await p.waitForTimeout(3_000); await snap('default'); } },

  // ── Add property + Train now (nothing reaches the backend here) ──
  { id: 'add', screen: 'Add property', state: 'empty form', how: 'Add Property card',
    run: async (p, snap) => { await addProperty(p); await snap('default'); await scroll(p, 500); await snap('middle', 'scroll'); await scroll(p, 2_000); await snap('bottom', 'scroll to Train now'); } },
  { id: 'add-walkthrough', screen: 'Add property', state: 'first-time walkthrough', how: 'first property (empty account faked)', seenWalkthroughs: false,
    routes: async (c) => { await empty(c); await c.route('**/rest/v1/host_profiles?**', (r) => (r.request().method() === 'GET' ? json(r, { avatar_url: null, is_dev: false, welcome_modal_seen: true }) : r.fallback())); },
    run: async (p, snap) => { await addProperty(p); await snap('step-1'); await fillProperty(p); await snap('step-url', 'URL typed'); await scroll(p, 2_000); await snap('bottom', 'scroll down'); } },
  { id: 'add-filled', screen: 'Add property', state: 'bad link / ready to train', how: 'type into the form',
    run: async (p, snap) => {
      await addProperty(p); await type(p, /Airbnb URL/, 'booking.com/hotel/123'); await snap('bad-url', 'a non-Airbnb link');
      await scroll(p, 2_000); await snap('bad-url-bottom', 'Train now with a non-Airbnb link'); await scroll(p, -3_000);
    } },
  { id: 'add-files', screen: 'Add property', state: 'file added', how: 'URL + one text file',
    run: async (p, snap) => { await addProperty(p); await fillProperty(p); await scroll(p, 2_000); await attachNotes(p); await scroll(p, 2_000); await snap('default'); } },
  { id: 'train-waiting', screen: 'Train now', state: 'waiting', how: 'Train now (faked run)', routes: fakeTraining('waiting'),
    run: async (p, snap) => {
      await addProperty(p); await toTrain(p); await snap('default'); await p.waitForTimeout(12_000); await snap('later', '16 s later');
      await tap(p, /background/i); await snap('background', 'Continue in background');
      await tap(p, 'Back').catch(() => {}); await snap('leave', 'back arrow while training');
    } },
  { id: 'train-done', screen: 'Train now', state: 'finished', how: 'Train now (faked result)', routes: fakeTraining('Merged'),
    run: async (p, snap) => { await addProperty(p); await toTrain(p); await p.waitForTimeout(3_000); await snap('default'); } },
  { id: 'train-conflict', screen: 'Train now', state: 'has questions', how: 'Train now (faked conflicts)', routes: fakeTraining('Conflict_Pending'),
    run: async (p, snap) => {
      await addProperty(p); await toTrain(p); await p.waitForTimeout(3_000); await snap('popup');
      await tap(p, /review|answer|resolve/i); await snap('questions', 'close the popup'); await scroll(p, 600); await snap('questions-more', 'scroll'); await scroll(p, 2_000); await snap('submit', 'scroll to the end');
    } },
  { id: 'train-down', screen: 'Train now', state: 'server unreachable', how: 'Train now with the server failing', routes: fakeTraining('down'),
    run: async (p, snap) => { await addProperty(p); await toTrain(p); await snap('default'); } },
];

// Do controls answer? Keyboard focus, hover and press, one shot each, to compare by eye.
const focusAfter = (tabs: number) => async (p: Page, snap: (s: string, h?: string) => Promise<void>) => {
  for (let i = 0; i < tabs; i++) { await p.keyboard.press('Tab'); await p.waitForTimeout(200); }
  await p.waitForTimeout(800);
  await snap('default', `${tabs} Tab presses`);
};
const hoverAndPress = (name: string | RegExp) => async (p: Page, snap: (s: string, h?: string) => Promise<void>) => {
  const box = (await button(p, name).first().boundingBox())!;
  await snap('rest');
  await p.mouse.move(box.x + box.width / 2, box.y + box.height / 2); await p.waitForTimeout(600); await snap('hover', 'mouse over');
  await p.mouse.down(); await p.waitForTimeout(100); await snap('pressed', '100 ms after mouse down'); await p.mouse.up();
};
FLOWS.push(
  { id: 'focus-signin', screen: 'Sign in', state: 'keyboard focus', how: 'Tab key', anon: true, widths: [1280], run: focusAfter(3) },
  { id: 'focus-dashboard', screen: 'Dashboard', state: 'keyboard focus', how: 'Tab key', widths: [1280], run: focusAfter(9) },
  { id: 'focus-guestchat', screen: 'Guest chat', state: 'keyboard focus', how: 'Tab key', anon: true, widths: [1280], path: chatUrl('maria'), settle: 8_000, run: focusAfter(2) },
  { id: 'press-guestbutton', screen: 'Dashboard', state: 'hover and press on + Guest', how: 'mouse', widths: [1280], run: hoverAndPress('+ Guest') },
);

type Entry = { file: string; id: string; screen: string; state: string; theme: string; width: number; how: string; tree: Node[] };

async function runFlow(browser: Browser, flow: Flow, v: Variant, out: Entry[], failures: string[]) {
  if (flow.widths && !flow.widths.includes(v.width)) return;
  const path = flow.path ? flow.path() : '';
  if (path === null) return failures.push(`${flow.id}: skipped, fixture missing`);
  const ctx = await browser.newContext({
    viewport: { width: v.width, height: v.height }, colorScheme: v.theme, hasTouch: v.width < 600,
    permissions: flow.permissions ?? [], storageState: flow.anon ? undefined : AUTH_STATE,
  });
  let page: Page | undefined;
  let shots = 0;
  const snap = async (suffix: string, how?: string) => {
    const file = `${flow.id}--${suffix}--${v.theme}-${v.width}.jpg`;
    await page!.screenshot({ path: `${DIR}/${file}`, type: 'jpeg', quality: 75 });
    out.push({ file, id: `${flow.id}--${suffix}`, screen: flow.screen, state: suffix === 'default' ? flow.state : `${flow.state}: ${suffix}`,
      theme: v.theme, width: v.width, how: how ? `${flow.how} → ${how}` : flow.how, tree: await tree(page!) });
    shots++;
  };
  try {
    if (flow.seenWalkthroughs !== false) {
      await ctx.addInitScript(() => {
        localStorage.setItem('flutter.post_training_walkthrough_seen', 'true');
        localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');
      });
    }
    if (flow.init) await ctx.addInitScript({ content: flow.init });
    await readOnly(ctx);
    await flow.routes?.(ctx); // later routes win over readOnly's
    page = await ctx.newPage();
    await page.goto(stagingUrlWithBypass(path), { waitUntil: flow.settle ? 'load' : 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(flow.settle ?? 6_000);
    await semantics(page);
    await flow.run?.(page, snap);
    if (!shots) await snap('default');
  } catch (err) {
    failures.push(`${flow.id} ${v.theme}-${v.width}: ${(err as Error).message.split('\n')[0].slice(0, 160)}`);
    try { await snap('stuck', 'the step after this screen could not be found'); } catch { /* page gone */ }
  } finally {
    await ctx.unrouteAll({ behavior: 'ignoreErrors' });
    await ctx.close();
  }
}

async function login(browser: Browser) {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await ctx.newPage();
  await hydratePage(page);
  await loginAs(page);
  if (!(await page.evaluate(() => Object.keys(localStorage).some((k) => k.includes('auth-token'))))) throw new Error('login did not stick');
  await ctx.storageState({ path: AUTH_STATE });
  await ctx.close();
}

async function shots(only: string[]) {
  const browser = await chromium.launch({ headless: true });
  await login(browser);
  const flows = only.length ? FLOWS.filter((f) => only.some((o) => f.id === o || (o.endsWith('*') && f.id.startsWith(o.slice(0, -1))))) : FLOWS;
  const widths = process.env.UX_VARIANTS?.split(',');
  const out: Entry[] = [];
  const failures: string[] = [];
  await Promise.all(VARIANTS.filter((v) => !widths || widths.includes(`${v.theme}-${v.width}`)).map(async (v) => {
    for (const flow of flows) {
      await runFlow(browser, flow, v, out, failures);
      process.stdout.write('.');
    }
  }));
  await browser.close();
  const kept: Entry[] = existsSync(MANIFEST) ? JSON.parse(readFileSync(MANIFEST, 'utf8')) : [];
  const redone = new Set(out.map((e) => e.file));
  const touched = (e: Entry) => flows.some((f) => e.id.startsWith(`${f.id}--`)) && (!widths || widths.includes(`${e.theme}-${e.width}`));
  const stale = kept.filter((e) => touched(e) && !redone.has(e.file));
  stale.forEach((e) => rmSync(`${DIR}/${e.file}`, { force: true }));
  const merged = [...kept.filter((e) => !redone.has(e.file) && !touched(e)), ...out].sort((a, b) => a.file.localeCompare(b.file));
  writeFileSync(MANIFEST, JSON.stringify(merged));
  console.log(`\n${out.length} shots this run, ${merged.length} in the manifest`);
  if (failures.length) console.log(`PROBLEMS:\n${failures.join('\n')}`);
}

// One real run: it costs one scrape + one file + one merge.
async function train() {
  const h = await host();
  const find = () => h.rest(`properties?name=eq.${NICKNAME}&deleted_at=is.null&select=id,status`);
  if ((await find()).length) return console.log('throwaway property already exists', (await find())[0]);
  const browser = await chromium.launch({ headless: true });
  await login(browser);
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, colorScheme: 'dark', storageState: AUTH_STATE });
  const page = await ctx.newPage();
  const started = Date.now();
  const shot = (n: string) => page.screenshot({ path: `${DIR}/real-train--${n}--dark-1280.jpg`, type: 'jpeg', quality: 75 });
  await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle' });
  await page.waitForTimeout(6_000);
  await semantics(page);
  await addProperty(page);
  await fillProperty(page);
  await scroll(page, 2_000);
  await attachNotes(page);
  await scroll(page, 2_000);
  await shot('ready');
  await tap(page, 'TRAIN NOW');
  await page.waitForTimeout(8_000);
  await shot('waiting-10s');
  let status = '';
  for (let i = 0; i < 60; i++) {
    status = (await find())[0]?.status ?? '';
    console.log(`${Math.round((Date.now() - started) / 1000)}s status=${status}`);
    if (['Merged', 'Trained', 'Conflict_Pending', 'Ingest_Error', 'Error'].includes(status)) break;
    if (i === 6) await shot('waiting-70s');
    await page.waitForTimeout(10_000);
  }
  await page.waitForTimeout(8_000);
  await shot('result');
  console.log(`real train finished in ${Math.round((Date.now() - started) / 1000)}s with ${status}`);
  const row = (await find())[0];
  saveFixtures({ ...fixtures(), property: row?.id });
  await browser.close();
}

// Answer the throwaway property's real conflict questions the way a host would (one merge call).
async function resolveConflicts() {
  const browser = await chromium.launch({ headless: true });
  await login(browser);
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, colorScheme: 'dark', storageState: AUTH_STATE });
  const page = await ctx.newPage();
  const shot = (n: string) => page.screenshot({ path: `${DIR}/real-resolve--${n}--dark-1280.jpg`, type: 'jpeg', quality: 75 });
  await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle' });
  await page.waitForTimeout(7_000);
  await semantics(page);
  await shot('dashboard');
  // A property with open questions offers only this link on its card.
  const link = (await tree(page)).find((n) => /Resolve conflicts/.test(n.label) && n.h < 60)!;
  console.log('card link as the accessibility tree sees it:', link);
  await page.mouse.click(link.x + link.w / 2, link.y + link.h / 2);
  await page.waitForTimeout(3_000);
  await shot('drawer');
  const tab = page.getByRole('tab', { name: /Resolve/ });
  if (await tab.count()) await tab.click();
  await page.waitForTimeout(2_000);
  await shot('questions');
  for (let i = 0; i < 12; i++) {
    const groups = new Set<number>();
    for (const r of await page.getByRole('radio').all()) {
      const bb = await r.boundingBox();
      if (!bb || (await r.getAttribute('aria-checked')) === 'true') continue;
      const g = [...groups].some((y) => Math.abs(y - bb.y) < 90);
      if (!g) { await r.click(); groups.add(bb.y); await page.waitForTimeout(500); }
    }
    const submit = button(page, /SUBMIT RESOLUTIONS/);
    if ((await submit.count()) && (await submit.getAttribute('aria-disabled')) !== 'true') break;
    await scroll(page, 300);
  }
  await shot('answered');
  await tap(page, /SUBMIT RESOLUTIONS/);
  await shot('saving');
  await page.waitForTimeout(45_000);
  await shot('result');
  const h = await host();
  console.log(await h.rest(`properties?name=eq.${NICKNAME}&select=status`));
  await browser.close();
}

const STAY = (inDays: number, outDays: number) => {
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
  return { check_in_date: day(inDays), check_out_date: day(outDays), stay_timezone: 'America/Mexico_City', check_in_time: '15:00', check_out_time: '11:00' };
};

async function seed() {
  const h = await host();
  const f = fixtures();
  if (!f.property) throw new Error('run `train` first');
  const guests: Record<string, string> = f.guests ?? {};
  const make = async (key: string, name: string, stay: object | null, message?: string) => {
    if (!guests[key]) {
      guests[key] = (await h.api('/api/guests', { property_id: f.property, guest_name: name, ...(stay ?? {}) })).booking_id;
      saveFixtures({ ...f, guests });
      if (message) {
        await fetch(`${API}/api/messages/web-incoming`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ booking_id: guests[key], message }) });
        await sleep(12_000);
      }
    }
    return guests[key];
  };
  const conv = async (b: string) => (await h.rest(`conversations?booking_id=eq.${b}&select=id,mode,requires_attention,escalation_reason`))[0];

  await make('maria', 'ux-b1 Maria', STAY(1, 4), 'Hi! What time is check-in, and is there parking?');
  await make('diego', 'ux-b1 Diego', STAY(0, 3), 'There is a strong smell of gas in the kitchen, please help right now!');
  const ana = await make('ana', 'ux-b1 Ana', STAY(0, 2), 'Could we check out a little later on Sunday?');
  await make('luis', 'ux-b1 Luis', STAY(2, 5), 'Do you have a baby crib?');
  await make('long', 'ux-b1 María Fernanda de la Santísima Trinidad Rodríguez-Villaseñor', null, 'Hola, buenas tardes. Quería preguntar varias cosas antes de llegar: si hay estacionamiento techado para dos camionetas, si la alberca tiene calefacción, a qué hora podemos llegar el viernes y si el supermercado más cercano está a una distancia que se pueda caminar con niños pequeños.');
  const ended = await make('ended', 'ux-b1 Pedro', STAY(1, 2), 'Thanks for everything!');
  const old = await make('vieja', 'ux-b1 Vieja', STAY(0, 1), 'What is the WiFi password?');
  await make('nuevo', 'ux-b1 Sofia', STAY(3, 6));

  const a = await conv(ana);
  // Ana = the host stepped in by hand (no open alert).
  await h.patch(`conversations?id=eq.${a.id}`, { mode: 'intervene', requires_attention: false, escalation_reason: null });
  await h.api('/api/messages/host-send', { conversation_id: a.id, message: 'Hi Ana, this is your host. Let me check with the cleaners and get back to you.' });
  const l = await conv(guests.luis);
  await h.patch(`conversations?id=eq.${l.id}`, { mode: 'autopilot', requires_attention: true, escalation_reason: 'unknown_question' });
  await h.api(`/api/guests/${ended}/stay`, STAY(-6, -3));
  await h.api('/api/conversations/archive', { conversation_id: (await conv(old)).id });
  for (const [key, b] of Object.entries(guests)) console.log(key, await conv(b));
}

async function cleanup() {
  const h = await host();
  const f = fixtures();
  const mine = await h.rest(`properties?name=like.ux-b1*&deleted_at=is.null&select=id,name`);
  for (const b of Object.values(f.guests ?? {})) {
    const c = (await h.rest(`conversations?booking_id=eq.${b}&select=id,archived_at`))[0];
    if (c && !c.archived_at) {
      await h.api('/api/conversations/resolve', { booking_id: b });
      await h.api('/api/conversations/archive', { conversation_id: c.id });
    }
  }
  for (const p of mine) console.log('delete', p.name, await h.api(`/api/property/${p.id}/soft-delete`, {}));
  console.log('left:', await h.rest(`properties?name=like.ux-b1*&deleted_at=is.null&select=id,name`));
  if (existsSync(AUTH_STATE)) {
    // Sign the saved browser session out before dropping the file.
    const stored = JSON.parse(readFileSync(AUTH_STATE, 'utf8')).origins.flatMap((o: any) => o.localStorage).find((e: any) => e.name.includes('auth-token'))?.value;
    let session = JSON.parse(stored ?? 'null');
    if (typeof session === 'string') session = JSON.parse(session);
    if (session) await fetch(`${env.supabaseUrl}/auth/v1/logout?scope=local`, { method: 'POST', headers: { apikey: env.supabaseAnonKey, Authorization: `Bearer ${session.access_token}` } });
    rmSync(AUTH_STATE, { force: true });
  }
  rmSync(FIXTURES, { force: true }); // ids of deleted data: a re-run must seed fresh
}

const [cmd, ...rest] = process.argv.slice(2);
const only = rest.find((a) => a.startsWith('--only='))?.slice(7).split(',') ?? [];
if (cmd === 'train') await train();
else if (cmd === 'resolve') await resolveConflicts();
else if (cmd === 'seed') await seed();
else if (cmd === 'shots') await shots(only);
else if (cmd === 'cleanup') await cleanup();
else console.log('usage: capture.ts train | seed | shots [--only=id,id*] | cleanup');
