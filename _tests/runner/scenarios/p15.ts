import { chromium, type BrowserContext, type Page } from 'playwright';
import { createECDH, randomBytes, randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { closeWindow, hydratePage, loginAs, openProfileSection, signOut, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// P15 — web-push-01
// Layer 2 (Playwright). Web push "Phone alerts" (contract: _Context/WEB_PUSH_CONTRACT_2026-12-07.md):
// the Profile switch and its states, the subscribe / unsubscribe requests, "ON only on
// test_sent: true", the push worker itself, no second in-tab alert, and sign-out.
//
// STUBS, and why: headless Chromium has no push service, so `pushManager.subscribe` and
// `getSubscription` are replaced in an init script (the fake subscription lives in localStorage).
// Permission, the worker registration and push_sw.js are real; pushes are delivered to it over
// CDP. The fake subscription can never receive a real test alert, so the ON steps answer
// `subscribe` in the browser with test_sent: true. The test_sent: false step goes to the REAL
// backend (a made-up FCM endpoint it cannot deliver to).
//   P15_STUB_API=1   also answer public-key / unsubscribe / test_sent:false in the browser, to run
//                    against a local build before the backend is deployed:
//                    STAGING_FRONTEND_URL=http://localhost:3000 P15_STUB_API=1 npx tsx scenarios/p15.ts
//   P15_SHOTS_DIR=…  also write the screenshots there

const STUB_API = process.env.P15_STUB_API === '1';
const SHOTS = process.env.P15_SHOTS_DIR;
const PUBLIC_KEY = 'BGghPKFRTNTJGTZuj5mlvJmEsRKfOBepUM3aCT8ikXsxAls3gG-m81cJyfQEbYikXjEZzoIdJPvAms1QddbmQvs';
const SWITCH = /Notifications on this device/;

type Call = { path: string; auth: string; body: any; status?: number; answer?: any };

// Init scripts are strings on purpose: tsx rewrites named functions in a way the browser can't run.
const fakePush = (endpoint: string, p256dh: string, auth: string) => `
  (() => {
    // Count the app's own in-tab notifications.
    window.__inTab = [];
    if (window.Notification) {
      window.Notification = new Proxy(window.Notification, {
        construct: (_, args) => { window.__inTab.push(args[0]); return { close() {} }; },
      });
    }
    if (!window.PushManager) return;
    const sub = () => ({
      endpoint: ${JSON.stringify(endpoint)},
      toJSON: () => ({ endpoint: ${JSON.stringify(endpoint)}, keys: { p256dh: ${JSON.stringify(p256dh)}, auth: ${JSON.stringify(auth)} } }),
      unsubscribe: () => { localStorage.removeItem('qa_p15_sub'); return Promise.resolve(true); },
    });
    PushManager.prototype.subscribe = (options) => {
      // qa_p15_refuse = how many more times the browser refuses (Chrome on a phone did, 2026-12-21).
      const refuse = Number(localStorage.getItem('qa_p15_refuse') || '0');
      if (refuse > 0) {
        localStorage.setItem('qa_p15_refuse', String(refuse - 1));
        return Promise.reject(new DOMException('Registration failed - push service error', 'AbortError'));
      }
      window.__subscribeOptions = { visible: options.userVisibleOnly, keyBytes: options.applicationServerKey.byteLength };
      localStorage.setItem('qa_p15_sub', '1');
      return Promise.resolve(sub());
    };
    PushManager.prototype.getSubscription = () => Promise.resolve(localStorage.getItem('qa_p15_sub') ? sub() : null);
  })();
`;

// Flutter renders to a canvas; its semantics tree (role/name per widget) is created on demand.
const semantics = async (page: Page) => {
  await page.evaluate(() => (document.querySelector('flt-semantics-placeholder') as HTMLElement | null)?.click());
  await page.waitForTimeout(1_000);
};
const screenText = (page: Page) =>
  page.evaluate(() =>
    Array.from(document.querySelectorAll('flt-semantics'))
      .map((e) => `${e.getAttribute('aria-label') ?? ''} ${(e as HTMLElement).innerText ?? ''}`)
      .join(' ')
      .replace(/\s+/g, ' '));
const sees = async (page: Page, text: string) => {
  for (let i = 0; i < 20; i++) {
    if ((await screenText(page)).includes(text)) return true;
    await page.waitForTimeout(500);
  }
  return false;
};
const tap = async (page: Page, name: string | RegExp) => {
  await page.getByRole('button', { name, exact: typeof name === 'string' }).last().click();
  await page.waitForTimeout(1_200);
};

export async function runP15(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'web-push-01';
  const name = 'P15: Phone alerts switch (on/off/blocked/unsupported/not confirmed), push worker, no double alert, sign-out';
  console.log(`[${id}] starting...`);

  const notes: string[] = [];
  const artifacts: ScenarioResult['artifacts'] = {};
  const need = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) throw new Error(`${label} failed${extra ? ` (${extra})` : ''}`);
  };
  const shot = async (page: Page, label: string) => {
    const png = await page.screenshot();
    artifacts[label] = png.toString('base64');
    if (SHOTS) { mkdirSync(SHOTS, { recursive: true }); writeFileSync(`${SHOTS}/${label}.png`, png); }
  };

  const ecdh = createECDH('prime256v1');
  ecdh.generateKeys();
  const endpoint = `https://fcm.googleapis.com/fcm/send/qa-p15-${randomUUID()}`;
  const p256dh = ecdh.getPublicKey().toString('base64url');
  const authKey = randomBytes(16).toString('base64url');

  // How the next `subscribe` is answered: a fixed test_sent, or 'real' (the deployed backend).
  let testSent: boolean | 'real' = true;
  const calls: Call[] = [];
  const mine = (path: string) => calls.filter((c) => c.path === path);
  const waitCalls = async (path: string, count: number) => {
    for (let i = 0; i < 60 && mine(path).length < count; i++) await new Promise((r) => setTimeout(r, 500));
    await new Promise((r) => setTimeout(r, 1_500)); // let the app act on the answer
    return mine(path).length >= count;
  };

  const routePush = async (ctx: BrowserContext) => {
    await ctx.route('**/api/push/**', async (route) => {
      const req = route.request();
      const call: Call = {
        path: new URL(req.url()).pathname.split('/api/push/')[1],
        auth: req.headers()['authorization'] ?? '',
        body: req.postData() ? JSON.parse(req.postData()!) : null,
      };
      const answer = (json: object) => {
        call.status = 200;
        call.answer = json;
        calls.push(call);
        return route.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(json) });
      };
      if (call.path === 'subscribe' && testSent !== 'real') return answer({ status: 'subscribed', test_sent: testSent });
      if (!STUB_API) {
        const res = await route.fetch();
        call.status = res.status();
        call.answer = await res.json().catch(() => null);
        calls.push(call);
        return route.fulfill({ response: res });
      }
      if (call.path === 'public-key') return answer({ public_key: PUBLIC_KEY });
      if (call.path === 'subscribe') return answer({ status: 'subscribed', test_sent: false });
      return answer({ status: 'unsubscribed' });
    });
  };

  const browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;

  try {
    const ctx = await browser.newContext({ viewport: VP, permissions: ['notifications'] });
    await ctx.addInitScript({ content: fakePush(endpoint, p256dh, authKey) });
    await routePush(ctx);

    // ── Served files (the app's catch-all rewrite must not swallow them) ──
    page = await ctx.newPage();
    const get = (path: string) => page!.request.get(stagingUrlWithBypass(path));
    const sw = await get('/push_sw.js');
    need('push_sw.js is served as a script', (sw.headers()['content-type'] ?? '').includes('javascript'), sw.headers()['content-type']);
    const manifest = (await (await get('/manifest.json')).json()) as { icons: { src: string }[] };
    for (const src of [...manifest.icons.map((i) => i.src), 'icons/badge-96.png']) {
      const res = await get(`/${src}`);
      need(`${src} is served as a PNG`, (res.headers()['content-type'] ?? '').includes('image/png'), res.headers()['content-type']);
    }

    await hydratePage(page);
    await loginAs(page);
    const openProfile = (p: Page) => openProfileSection(p, 'settings'); // Profile tab > Settings (R6)
    await openProfile(page);
    const toggle = page.getByRole('switch', { name: SWITCH });
    const checked = () => toggle.getAttribute('aria-checked');
    const flip = async () => { await toggle.click(); };
    const hasSub = () => page!.evaluate(() => localStorage.getItem('qa_p15_sub') !== null);

    // ── Off → On (rows 1, 7) ──
    need('starts off', (await checked()) === 'false' && (await sees(page, 'Arrives even when the app is closed. On a computer, keep your browser running.')));
    await shot(page, 'off');
    await flip();
    need('turning on calls subscribe', await waitCalls('subscribe', 1));
    const first = mine('subscribe')[0];
    need('subscribe carries endpoint + both keys + host token',
      first.body?.endpoint === endpoint && first.body?.keys?.p256dh === p256dh && first.body?.keys?.auth === authKey
      && /^Bearer .{20,}/.test(first.auth) && typeof first.body?.user_agent === 'string' && first.body.user_agent.length <= 300);
    need('public key fetched', mine('public-key')[0]?.status === 200, String(mine('public-key')[0]?.status));
    const options = await page.evaluate(() => (window as any).__subscribeOptions);
    need('browser subscribe: userVisibleOnly + 65-byte server key', options?.visible === true && options?.keyBytes === 65, JSON.stringify(options));
    need('switch is on and says so', (await checked()) === 'true' && (await sees(page, 'On for this device. A test alert was just sent.')));
    await shot(page, 'on');
    const hostId = JSON.parse(Buffer.from(first.auth.split('.')[1], 'base64url').toString()).sub as string;
    const owner = () => page!.evaluate(() => localStorage.getItem('push_owner'));
    need('this device is remembered as this host\'s', (await owner()) === hostId);

    await tap(page, 'Send a test alert');
    need('"Send a test alert" saves the same device again', (await waitCalls('subscribe', 2)) && mine('subscribe')[1].body?.endpoint === endpoint);

    // ── Off (row 18) ──
    await flip();
    need('turning off calls unsubscribe', await waitCalls('unsubscribe', 1));
    need('unsubscribe carries this endpoint + host token', mine('unsubscribe')[0].body?.endpoint === endpoint && /^Bearer /.test(mine('unsubscribe')[0].auth));
    need('switch off, browser subscription dropped', (await checked()) === 'false' && !(await hasSub()) && (await owner()) === null);

    // ── test_sent: false = not confirmed ──
    testSent = 'real';
    await flip();
    need('subscribe answered', await waitCalls('subscribe', 3));
    const refused = mine('subscribe')[2];
    need('answer is 200 with test_sent false', refused.status === 200 && refused.answer?.test_sent === false, `${refused.status} ${JSON.stringify(refused.answer)}`);
    need('not confirmed: unsubscribed on the server', (await waitCalls('unsubscribe', 2)) && mine('unsubscribe')[1].body?.endpoint === endpoint);
    need('not confirmed: switch off, subscription dropped, "Couldn\'t turn on"',
      (await checked()) === 'false' && !(await hasSub()) && (await sees(page, "Couldn't turn on alerts on this device. Check your connection and try again.")));
    await shot(page, 'not-confirmed');
    testSent = true;
    await flip();
    need('retry turns it on', (await waitCalls('subscribe', 4)) && (await checked()) === 'true');

    // ── The browser refuses its own sign-up (no request reaches us) ──
    const refuse = (n: number) => page!.evaluate((k) => localStorage.setItem('qa_p15_refuse', String(k)), n);
    await flip();
    need('off again', await waitCalls('unsubscribe', 3));
    await refuse(1);
    await flip();
    need('one refusal: old sign-up dropped, asked again, switch on',
      (await waitCalls('subscribe', 5)) && (await checked()) === 'true' && (await page.evaluate(() => localStorage.getItem('qa_p15_refuse'))) === '0');
    await flip();
    need('off again (2)', await waitCalls('unsubscribe', 4));
    await refuse(2);
    await flip();
    await page.waitForTimeout(3_000);
    need('two refusals: nothing sent, switch off, "This browser couldn\'t turn on alerts"',
      mine('subscribe').length === 5 && (await checked()) === 'false' && (await sees(page, "This browser couldn't turn on alerts.")));
    await shot(page, 'browser-refused');
    await refuse(0);
    await flip();
    need('and the switch still works after that', (await waitCalls('subscribe', 6)) && (await checked()) === 'true');

    // ── The push worker itself (rows 13, 15) ──
    const cdp = await ctx.newCDPSession(page);
    let registrationId = '';
    cdp.on('ServiceWorker.workerRegistrationUpdated', (e: any) => {
      for (const r of e.registrations) if (r.scopeURL.endsWith('/push/') && !r.isDeleted) registrationId = r.registrationId;
    });
    await cdp.send('ServiceWorker.enable');
    await page.waitForTimeout(1_000);
    need('worker registered at scope /push/', !!registrationId);
    const origin = new URL(page.url()).origin;
    const push = async (data: string) => {
      await cdp.send('ServiceWorker.deliverPushMessage', { origin, registrationId, data });
      await page!.waitForTimeout(1_500);
    };
    const shown = () => page!.evaluate(async () =>
      (await (await navigator.serviceWorker.getRegistration('/push/'))!.getNotifications())
        .map((n) => ({ title: n.title, body: n.body, tag: n.tag, url: n.data?.url as string })));
    const chat = `${origin}/chat-live?booking=qa-p15&property=qa-p15`;
    const alert = (body: string) => JSON.stringify({ kind: 'escalation', title: '🔔 Maria · Bungalow', body, url: chat, tag: 'qa-p15-conv' });
    await push(alert('Reason: check in question'));
    let list = await shown();
    need('a push shows the alert as sent', list.length === 1 && list[0].title === '🔔 Maria · Bungalow'
      && list[0].body === 'Reason: check in question' && list[0].url === chat, JSON.stringify(list));
    await push(alert('Reason: wifi not working'));
    list = await shown();
    need('same guest again replaces, never stacks', list.length === 1 && list[0].body === 'Reason: wifi not working', JSON.stringify(list));
    await push('not json');
    list = await shown();
    need('a broken payload still shows "A guest needs you"', list.some((n) => n.title === 'A guest needs you'), JSON.stringify(list));

    const worker = ctx.serviceWorkers().find((w) => w.url().endsWith('/push_sw.js'));
    need('worker reachable', !!worker);
    // A script-made event can't waitUntil, but the handler has already started by then.
    const opened = await worker!.evaluate(`(async () => {
      let url = null;
      clients.openWindow = (u) => { url = u; return Promise.resolve(null); };
      const note = (await self.registration.getNotifications()).find((n) => n.tag === 'qa-p15-conv');
      self.dispatchEvent(new NotificationEvent('notificationclick', { notification: note }));
      await new Promise((r) => setTimeout(r, 1000));
      return url;
    })()`);
    need('tapping the alert opens that guest\'s chat', opened === chat, String(opened));
    await closeWindow(page);

    // ── Dashboard: no second, in-tab alert while phone alerts are on (row 14) ──
    let needsAttention = false;
    const conversations = /\/rest\/v1\/conversations\?/;
    await page.route(conversations, (route) => route.fulfill({
      status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' },
      body: JSON.stringify([{
        id: 'qa-p15-conv', property_id: 'qa-p15', booking_id: 'qa-p15', mode: 'autopilot', has_guest_message: true,
        requires_attention: needsAttention, escalation_reason: needsAttention ? 'check_in_question' : null, archived_at: null,
      }]),
    }));
    // A subscription on this browser, owned by `who` (null = none).
    const setDevice = (who: string | null) => page!.evaluate((id) => {
      if (id) { localStorage.setItem('qa_p15_sub', '1'); localStorage.setItem('push_owner', id); }
      else { localStorage.removeItem('qa_p15_sub'); localStorage.removeItem('push_owner'); }
    }, who);
    const inTabAfterEscalation = async (pushOn: boolean) => {
      needsAttention = false;
      await setDevice(pushOn ? hostId : null);
      await page!.reload({ waitUntil: 'networkidle' });
      await page!.waitForTimeout(8_000); // first load seeds "no attention"
      needsAttention = true;
      await page!.waitForTimeout(14_000); // the 10 s refresh sees the change
      return page!.evaluate(() => (window as any).__inTab.length as number);
    };
    const without = await inTabAfterEscalation(false);
    need('control: phone alerts off → one in-tab alert', without === 1, `${without}`);
    const withPush = await inTabAfterEscalation(true);
    need('phone alerts on → no in-tab alert', withPush === 0, `${withPush}`);
    await page.unroute(conversations);

    // ── Blocked (row 2) and unsupported (row 3): same session, another tab ──
    const variant = async (script: string, label: string, text: string) => {
      const p = await ctx.newPage();
      await p.addInitScript({ content: script });
      await p.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
      await p.waitForTimeout(6_000);
      await openProfile(p);
      const s = p.getByRole('switch', { name: SWITCH });
      need(`${label}: switch off, greyed, explained`,
        (await s.getAttribute('aria-checked')) === 'false' && (await s.getAttribute('aria-disabled')) === 'true' && (await sees(p, text)));
      await shot(p, label);
      await p.close();
    };
    await variant(`Object.defineProperty(Notification, 'permission', { get: () => 'denied' });`,
      'blocked', 'Notifications are blocked for this site.');
    await variant(`delete window.PushManager;`, 'unsupported', "This browser can't show alerts with the app closed.");

    // ── Another host's leftover subscription is dropped (their session ended without a sign-out) ──
    const reload = async () => {
      await page!.reload({ waitUntil: 'networkidle' });
      await page!.waitForTimeout(6_000);
    };
    let before = mine('unsubscribe').length;
    await reload();
    need('app start by the same host keeps the device on', (await hasSub()) && mine('unsubscribe').length === before);
    await setDevice('qa-p15-another-host');
    await reload();
    need('app start by a different host unsubscribes', (await waitCalls('unsubscribe', before + 1)) && !(await hasSub()) && (await owner()) === null);
    await openProfile(page);
    need('...and their switch reads Off', (await checked()) === 'false');
    await flip();
    need('they can turn it on for themselves', (await waitCalls('subscribe', 7)) && (await checked()) === 'true' && (await owner()) === hostId);
    await closeWindow(page);

    // ── Sign-out stops this device (row 17) ──
    before = mine('unsubscribe').length;
    need('device is on before signing out', await hasSub());
    await signOut(page);
    need('sign-out unsubscribes this device', (await waitCalls('unsubscribe', before + 1)) && !(await hasSub()) && (await owner()) === null);

    // Same check on the sign-in path (not only app start).
    await setDevice('qa-p15-another-host');
    await reload();
    before = mine('unsubscribe').length;
    await loginAs(page);
    need('signing in over another host\'s subscription unsubscribes', (await waitCalls('unsubscribe', before + 1)) && !(await hasSub()));

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/p15.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runP15().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
