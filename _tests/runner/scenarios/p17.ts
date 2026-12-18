import { chromium, type Browser, type Page } from 'playwright';
import { createECDH, randomBytes, randomUUID } from 'node:crypto';
import { hydratePage, loginAs, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { qaLocale } from './i1.ts';
import type { ScenarioResult } from '../run.ts';

// P17 — web-push-02
// Layer 2 (Playwright). Device alerts when the BROWSER refuses its push sign-up (F1, 2026-12-18):
// Brave does while "Use Google services for push messaging" is off, and the app used to say
// "Check your connection". Now: Brave -> a note with the 3 steps and a Copy button for
// brave://settings/privacy; any other browser -> "try Chrome or Edge"; the switch stays usable
// and a retry works once the browser agrees. The server is never reached on a refusal.
//
// STUBS: `pushManager.subscribe` rejects (an init script flips it to accept for the retry),
// `navigator.brave` exists only in the Brave cases, and /api/push/** is answered in the browser
// (a refusal must never reach the server; the retry's answer is test_sent: true).
//   STAGING_FRONTEND_URL=http://localhost:3000 npx tsx scenarios/p17.ts   (local release build)
//   SHOTS_DIR=…  also writes the screenshots there (desktop dark + phone light, per state)
// Uses the QA host's ui_locale (set per case) and leaves it null.

const PUBLIC_KEY = 'BGghPKFRTNTJGTZuj5mlvJmEsRKfOBepUM3aCT8ikXsxAls3gG-m81cJyfQEbYikXjEZzoIdJPvAms1QddbmQvs';
const ADDRESS = 'brave://settings/privacy';

// Init scripts are strings on purpose: tsx rewrites named functions in a way the browser can't run.
const fakePush = (brave: boolean, endpoint: string, p256dh: string, auth: string) => `
  (() => {
    ${brave ? `Object.defineProperty(navigator, 'brave', { value: { isBrave: () => Promise.resolve(true) }, configurable: true });` : ''}
    if (!window.PushManager) return;
    window.__reject = true;
    const sub = () => ({
      endpoint: ${JSON.stringify(endpoint)},
      toJSON: () => ({ endpoint: ${JSON.stringify(endpoint)}, keys: { p256dh: ${JSON.stringify(p256dh)}, auth: ${JSON.stringify(auth)} } }),
      unsubscribe: () => { localStorage.removeItem('qa_p17_sub'); return Promise.resolve(true); },
    });
    PushManager.prototype.subscribe = () => {
      window.__subscribeTries = (window.__subscribeTries || 0) + 1;
      if (window.__reject) return Promise.reject(new DOMException('Registration failed - push service error', 'AbortError'));
      localStorage.setItem('qa_p17_sub', '1');
      return Promise.resolve(sub());
    };
    PushManager.prototype.getSubscription = () => Promise.resolve(localStorage.getItem('qa_p17_sub') ? sub() : null);
  })();
`;

// Which of [texts] are not on screen (all must be, so the failure names the missing one).
const missing = async (page: Page, texts: string[]) => {
  const out: string[] = [];
  for (const t of texts) if (!(await sees(page, t))) out.push(t);
  return out;
};

const tap = async (page: Page, name: string) => {
  await page.getByRole('button', { name, exact: true }).last().click();
  await page.waitForTimeout(1_200);
};

export async function runP17(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'web-push-02';
  const name = 'P17: device alerts when the browser refuses push (Brave steps + Copy, other browser, retry, Spanish)';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const browser: Browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let page: Page | undefined;

  const ecdh = createECDH('prime256v1');
  ecdh.generateKeys();
  const endpoint = `https://fcm.googleapis.com/fcm/send/qa-p17-${randomUUID()}`;
  const p256dh = ecdh.getPublicKey().toString('base64url');
  const authKey = randomBytes(16).toString('base64url');

  try {
    await db.set('en');
    // Sign in once; every case reuses the session (no second sign-in per context).
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    const session = await first.storageState();
    await first.close();

    type Case = {
      label: string; brave: boolean; locale: string; viewport: { width: number; height: number };
      theme: 'dark' | 'light'; switchName: RegExp;
    };
    const en = /Get guest alerts on this device/;
    const es = /Recibir notificaciones de huéspedes en este dispositivo/;
    const phone = { width: 390, height: 844 };

    const open = async (c: Case) => {
      const ctx = await browser.newContext({
        viewport: c.viewport, locale: c.locale, storageState: session, hasTouch: c.viewport.width < 600,
        permissions: ['notifications', 'clipboard-read', 'clipboard-write'],
      });
      await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${c.theme}"')` });
      await ctx.addInitScript({ content: fakePush(c.brave, endpoint, p256dh, authKey) });
      const calls: string[] = [];
      await ctx.route('**/api/push/**', (route) => {
        const path = new URL(route.request().url()).pathname.split('/api/push/')[1];
        calls.push(path);
        const json = path === 'public-key' ? { public_key: PUBLIC_KEY }
          : path === 'subscribe' ? { status: 'subscribed', test_sent: true } : { status: 'unsubscribed' };
        return route.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(json) });
      });
      page = await ctx.newPage();
      await hydratePage(page);
      await semantics(page);
      if (c.viewport.width < 600) {
        // Phone width: the app bar has only an Account menu, Profile is inside it.
        await tap(page, 'Account');
        await page.mouse.click(260, 104); // the "Profile" row of that menu at 390x844
        await page.waitForTimeout(1_200);
      } else {
        await tap(page, 'Profile');
      }
      await page.waitForTimeout(1_500);
      return { ctx, p: page, calls };
    };

    // ── Brave, English ──
    {
      const c: Case = { label: 'brave-desktop-dark', brave: true, locale: 'en-US', viewport: VP, theme: 'dark', switchName: en };
      const { ctx, p, calls } = await open(c);
      const toggle = p.getByRole('switch', { name: c.switchName });
      need('Brave: section title is "Alerts on this device"', await sees(p, 'Alerts on this device'));
      need('Brave: no "Phone alerts" anywhere', !(await screenText(p)).includes('Phone alerts'));
      await toggle.click();
      const gone = await missing(p, ['Brave is blocking alerts on this device. To fix it:', `1. Open ${ADDRESS}`,
        '2. Turn on "Use Google services for push messaging"', '3. Fully close and reopen Brave, then try again.']);
      need('Brave: the note names Brave and gives the 3 steps', gone.length === 0, `missing: ${gone.join(' // ')}`);
      need('Brave: not the connection message', !(await screenText(p)).includes('Check your connection'));
      need('Brave: switch is off and still usable', (await toggle.getAttribute('aria-checked')) === 'false' && (await toggle.getAttribute('aria-disabled')) !== 'true');
      need('Brave: the server never got a subscribe', !calls.includes('subscribe'), calls.join(','));
      await shot(p, c.label);
      await tap(p, 'Copy address');
      const copied = await p.evaluate(() => navigator.clipboard.readText());
      need('Brave: Copy puts the address on the clipboard', copied === ADDRESS, copied);
      need('Brave: the button reads "Copied"', await sees(p, 'Copied'));
      // The retry: Brave setting fixed -> the same switch now works.
      await p.evaluate(() => { (window as any).__reject = false; });
      await toggle.click();
      need('Brave: after the setting is fixed, the retry turns it on',
        (await sees(p, 'On for this device. A test alert was just sent.')) && (await toggle.getAttribute('aria-checked')) === 'true' && calls.includes('subscribe'));
      await ctx.close();
    }

    // ── Another browser, English ──
    {
      const c: Case = { label: 'browser-desktop-dark', brave: false, locale: 'en-US', viewport: VP, theme: 'dark', switchName: en };
      const { ctx, p, calls } = await open(c);
      const toggle = p.getByRole('switch', { name: c.switchName });
      await toggle.click();
      need('Other browser: "use another browser, such as Chrome or Edge"',
        await sees(p, "This browser couldn't turn on alerts. Try again, or use another browser, such as Chrome or Edge."));
      const text = await screenText(p);
      need('Other browser: no Brave steps and no connection blame', !text.includes('Brave') && !text.includes('Check your connection'));
      need('Other browser: switch off and usable, server not reached', (await toggle.getAttribute('aria-checked')) === 'false'
        && (await toggle.getAttribute('aria-disabled')) !== 'true' && !calls.includes('subscribe'));
      await shot(p, c.label);
      await ctx.close();
    }

    // ── Phone width, light: both new states ──
    for (const brave of [true, false]) {
      const c: Case = { label: `${brave ? 'brave' : 'browser'}-phone-light`, brave, locale: 'en-US', viewport: phone, theme: 'light', switchName: en };
      const { ctx, p } = await open(c);
      await p.getByRole('switch', { name: c.switchName }).click();
      need(`Phone width: ${brave ? 'Brave' : 'other browser'} note shows`,
        await sees(p, brave ? 'Brave is blocking alerts on this device. To fix it:' : 'such as Chrome or Edge'));
      await shot(p, c.label);
      await ctx.close();
    }

    // ── Brave, Spanish ──
    {
      await db.set('es');
      const c: Case = { label: 'brave-es-desktop-dark', brave: true, locale: 'es-MX', viewport: VP, theme: 'dark', switchName: es };
      const { ctx, p } = await open(c);
      need('Spanish: section title', await sees(p, 'Notificaciones en este dispositivo'));
      await p.getByRole('switch', { name: es }).click();
      const gone = await missing(p, ['Brave está bloqueando las notificaciones en este dispositivo. Para arreglarlo:', `1. Abre ${ADDRESS}`,
        '2. Activa "Utiliza los servicios de Google para la mensajería push"', '3. Cierra Brave por completo, ábrelo de nuevo e inténtalo otra vez.']);
      need('Spanish: the Brave note and its 3 steps', gone.length === 0, `missing: ${gone.join(' // ')}`);
      await shot(p, c.label);
      await tap(p, 'Copiar dirección');
      need('Spanish: Copy works and reads "Copiado"', (await p.evaluate(() => navigator.clipboard.readText())) === ADDRESS && (await sees(p, 'Copiado')));
      await ctx.close();
    }

    status = 'pass';
  } catch (err) {
    notes.push(`ERROR: ${(err as Error).message.split('\n')[0]}`);
    if (page && !page.isClosed()) await shot(page, 'p17-failure').catch(() => {});
  } finally {
    await db.set(null).catch(() => {});
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details: notes.join(' | '), artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/p17.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runP17().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
