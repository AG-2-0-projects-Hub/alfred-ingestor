import { chromium, type Browser, type BrowserContext, type Page, type Route } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { loginAs, qaHost, recorder, screenText, sees, semantics, typeSignIn } from '../lib/playwright-helpers.ts';
import { watchAppErrors } from '../lib/app-errors.ts';
import { pixels, type Box } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// S10 — entrada-01 (R9, 2026-12-22)
// Layer 2: the first screens people see. Sign-in, sign-up, forgot and reset password (e-mails and
// the password change are faked, nothing is sent or changed), then the guest chat on a throwaway
// guest of the QA home: header, sent / not sent / retry, photos (all, and half), hand-over told
// once, reload, closed, long name, phone, landscape. Contrast of the new text is measured.

const PHONE = { width: 390, height: 844 };
const SMALL = { width: 360, height: 740 };
const SIDE = { width: 932, height: 340 };
const DESK = { width: 1440, height: 900 };
const PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAEAAAAAwCAIAAAAuKetIAAAAQ0lEQVR42u3PQQkAAAgEsItoWIMZwQp+hcEKLNP1WgQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQErhb/HnFaMY3AtAAAAABJRU5ErkJggg==',
  'base64',
);

const luminance = ([r, g, b]: number[]) => {
  const [R, G, B] = [r, g, b].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; });
  return 0.2126 * R + 0.7152 * G + 0.0722 * B;
};
// The background is the median pixel of a box that holds only this text; the ink is the pixel
// furthest from it (as in t1).
async function textContrast(page: Page, box: Box): Promise<number> {
  const lum = (await pixels(page, box)).map(luminance).sort((a, b) => a - b);
  const back = lum[Math.floor(lum.length / 2)];
  const ink = back < 0.2 ? lum[lum.length - 1] : lum[0];
  return (Math.max(ink, back) + 0.05) / (Math.min(ink, back) + 0.05);
}
async function textBox(page: Page, text: string): Promise<Box | null> {
  const found = page.getByText(text, { exact: false });
  let best: Box | null = null;
  for (let i = 0; i < (await found.count()); i++) {
    const b = await found.nth(i).boundingBox();
    if (b && b.width > 0 && (!best || b.width * b.height < best.width * best.height)) best = b;
  }
  return best;
}

const fake = (status: number, body: unknown) => (r: Route) =>
  r.request().method() === 'OPTIONS'
    ? r.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET,POST,PUT,PATCH,DELETE' } })
    : r.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

const appErrors: string[][] = [];
async function context(browser: Browser, o: { vp?: typeof PHONE; theme?: 'light' | 'dark'; locale?: string } = {}) {
  const ctx = await browser.newContext({ viewport: o.vp ?? PHONE, locale: o.locale ?? 'en-US' });
  if (o.theme === 'light') await ctx.addInitScript({ content: `try { localStorage.setItem('flutter.alfred_theme_mode', '"light"') } catch {}` });
  appErrors.push(await watchAppErrors(ctx));
  return ctx;
}
async function open(ctx: BrowserContext, path = '') {
  const page = await ctx.newPage();
  await page.goto(stagingUrlWithBypass(path), { waitUntil: 'load', timeout: 60_000 });
  await page.waitForTimeout(7_000);
  await semantics(page);
  return page;
}

export async function runS10(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'entrada-01';
  const name = 'S10: Sign-in, password screens and the guest chat (Larium look)';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  let booking = '';
  let host: Awaited<ReturnType<typeof qaHost>> | undefined;
  const conversationOf = async (b: string) =>
    ((await (await host!.rest(`conversations?booking_id=eq.${b}&select=id`)).json()) as { id: string }[])[0]?.id ?? '';

  const contrast = async (p: Page, where: string, text: string) => {
    const box = await textBox(p, text);
    need(`${where}: found "${text}"`, !!box);
    const value = await textContrast(p, box!);
    need(`${where}: "${text}" at least 4.5:1`, value >= 4.5, value.toFixed(2));
  };
  const button = (p: Page, n: string | RegExp) => p.getByRole('button', { name: n, exact: typeof n === 'string' });
  // Every password field has its own eye, and any of them shows all the fields.
  const eyes = async (p: Page, where: string) => {
    need(`${where}: both password fields have the eye`, (await button(p, /^Show password/).count()) === 2);
    await button(p, /^Show password/).last().click();
    await p.waitForTimeout(600);
    need(`${where}: the second eye shows them`, (await button(p, /^Hide password/).count()) === 2);
    await button(p, /^Hide password/).last().click();
    await p.waitForTimeout(600);
    need(`${where}: ...and hides them`, (await button(p, /^Show password/).count()) === 2);
  };
  const tap = async (p: Page, n: string | RegExp) => {
    await button(p, n).last().click();
    await p.waitForTimeout(1_200);
  };

  try {
    // ── Sign-in: looks, contrast, errors ──
    for (const [theme, vp, label] of [['light', PHONE, 'phone-light'], ['dark', DESK, 'desktop-dark']] as const) {
      const ctx = await context(browser, { theme, vp });
      page = await open(ctx);
      need(`sign-in ${label}: heading`, await sees(page, 'Welcome back'));
      await shot(page, `signin-${label}`);
      await contrast(page, `sign-in ${label}`, 'Sign in to manage your properties');
      await contrast(page, `sign-in ${label}`, 'Forgot password?');
      await contrast(page, `sign-in ${label}`, "Don't have an account?");
      await tap(page, 'Sign up');
      need(`sign-up ${label}: heading`, await sees(page, 'Create your account'));
      await eyes(page, `sign-up ${label}`);
      await shot(page, `signup-${label}`);
      await contrast(page, `sign-up ${label}`, 'At least 8 characters');
      await tap(page, 'Sign in');
      await tap(page, 'Forgot password?');
      need(`forgot ${label}: heading`, await sees(page, 'Reset your password'));
      await shot(page, `forgot-${label}`);
      await ctx.close();
    }

    for (const [vp, label] of [[SMALL, '360'], [SIDE, 'landscape']] as const) {
      const ctx = await context(browser, { vp });
      page = await open(ctx);
      await shot(page, `signin-${label}`);
      await ctx.close();
    }
    const es = await context(browser, { locale: 'es-MX' });
    page = await open(es);
    need('Spanish browser: Spanish sign-in', (await sees(page, 'Qué gusto verte')) && (await button(page, 'Iniciar sesión').count()) === 1);
    await shot(page, 'signin-es');
    await es.close();

    // Three wrong passwords: the same words, under the form, still on the page.
    let ctx = await context(browser);
    page = await open(ctx);
    await typeSignIn(page, env.testHostEmail, 'WRONG_PASSWORD_QA_1');
    need('wrong password: said under the form', await sees(page, 'Invalid login credentials', 20_000));
    for (let i = 0; i < 2; i++) {
      await tap(page, 'Sign In');
      need(`wrong password again (${i + 2}): still said`, await sees(page, 'Invalid login credentials', 20_000));
    }
    need('...and still on sign-in', (await screenText(page)).includes('Welcome back'));
    await shot(page, 'signin-wrong-password');
    await contrast(page, 'error line', 'Invalid login credentials');
    await ctx.route('**/auth/v1/token**', (r) => r.abort());
    await tap(page, 'Sign In');
    need('no connection: says so', await sees(page, 'Check your connection and try again.', 30_000));
    await shot(page, 'signin-offline');
    await ctx.close();

    // Forgot and sign-up answers, faked so nothing is e-mailed.
    ctx = await context(browser);
    await ctx.route('**/auth/v1/recover**', fake(200, {}));
    page = await open(ctx);
    await tap(page, 'Forgot password?');
    await tap(page, 'Send reset link');
    need('forgot without an e-mail: asks for it', await sees(page, 'Enter your email address.'));
    // Clicked by place: clicking its semantics node is intercepted. The card
    // moves a little to make room for the error line: wait, or the click lands beside the field.
    await page.waitForTimeout(1_200);
    const mail = (await page.getByRole('textbox').last().boundingBox())!; // first() is the engine's own input, parked off screen while nothing is focused
    await page.mouse.click(mail.x + mail.width / 2, mail.y + mail.height / 2);
    await page.waitForFunction(() => document.activeElement?.tagName === 'INPUT');
    await page.waitForTimeout(400);
    await page.keyboard.type('qa-nobody@example.com', { delay: 30 });
    await tap(page, 'Send reset link');
    need('reset link sent panel', (await sees(page, 'Check your email')) && (await sees(page, 'qa-nobody@example.com')));
    await shot(page, 'reset-sent');
    await ctx.close();

    // ── Sign in for real, then the two e-mail links ──
    ctx = await context(browser, { theme: 'light' });
    page = await open(ctx);
    await loginAs(page);
    await page.goto(stagingUrlWithBypass('/?flow=recovery'), { waitUntil: 'load' });
    await page.waitForTimeout(7_000);
    await semantics(page);
    need('recovery link with a session: set-a-password screen', await sees(page, 'Set a new password'));
    await shot(page, 'reset-phone-light');
    await eyes(page, 'reset');
    await contrast(page, 'reset', 'Choose a new password for your account');
    // The password is never really changed: the PUT is answered here.
    let puts = 0;
    let answer: 'refuse' | 'accept' = 'refuse';
    await ctx.route('**/auth/v1/user**', async (r) => {
      if (r.request().method() !== 'PUT') return r.fallback();
      puts++;
      if (answer === 'refuse') return fake(422, { code: 'same_password', error_code: 'same_password', msg: 'New password should be different from the old password.' })(r);
      const real = await r.fetch({ method: 'GET', postData: '' });
      return r.fulfill({ response: real });
    });
    await tap(page, 'Set new password');
    need('empty new password: too short', await sees(page, 'Use at least 8 characters.'));
    const typePasswords = async (p: Page, value: string) => {
      for (const n of ['New password', 'Confirm password']) {
        await p.getByRole('textbox', { name: n }).click();
        await p.waitForTimeout(500);
        await p.keyboard.press('Control+A');
        await p.keyboard.type(value, { delay: 15 });
      }
    };
    await typePasswords(page, 'QaNeverSaved1');
    const autofill = await page.evaluate(() => Array.from(document.querySelectorAll('form input')).map((i) => i.getAttribute('autocomplete')));
    need('reset: the fields are new-password inside a form', autofill.filter((a) => a === 'new-password').length >= 1, autofill.join(','));
    await tap(page, 'Set new password');
    need('refused: the words under the form', await sees(page, 'should be different', 15_000));
    await shot(page, 'reset-refused');
    answer = 'accept';
    await tap(page, 'Set new password');
    await page.waitForTimeout(5_000);
    need('accepted: into the app', (await sees(page, 'Properties')) && puts >= 2, `${puts} PUTs`);

    await page.goto(stagingUrlWithBypass('/?confirmed=1'), { waitUntil: 'load' });
    await page.waitForTimeout(7_000);
    await semantics(page);
    need('confirmation link does not sign in', await sees(page, 'Welcome back'));
    need('...and says the e-mail is confirmed', await sees(page, 'Email confirmed. Sign in to continue.', 3_000));
    await shot(page, 'signin-confirmed');
    await ctx.close();
    ctx = await context(browser, { theme: 'dark', vp: DESK });
    page = await open(ctx);
    await loginAs(page);
    await page.goto(stagingUrlWithBypass('/?flow=recovery'), { waitUntil: 'load' });
    await page.waitForTimeout(7_000);
    await semantics(page);
    await shot(page, 'reset-desktop-dark');
    await tap(page, 'Cancel and sign in');
    need('cancel goes back to sign-in', await sees(page, 'Welcome back', 15_000));
    await ctx.close();
    ctx = await context(browser);
    page = await open(ctx, '/?flow=recovery&code=expired-qa-code');
    need('a dead recovery link says so', await sees(page, 'That reset link is invalid or has expired.'));
    await shot(page, 'signin-link-expired');
    await ctx.close();

    // ── The guest chat ──
    host = await qaHost();
    const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
    const made = await host.api('/api/guests', {
      property_id: env.testPropertyId, guest_name: 'QA-S10', check_in_date: day(0), check_out_date: day(2),
      stay_timezone: 'America/Mexico_City',
    });
    booking = ((await made.json()) as { booking_id: string }).booking_id;
    need('guest created', made.ok && !!booking, String(made.status));
    const path = `/chat?booking=${booking}`;

    ctx = await context(browser);
    // web-incoming is answered here unless a step lets it through.
    let incoming: 'down' | 'count' = 'down';
    const sentBodies: { message?: string; media_items?: unknown[] }[] = [];
    await ctx.route('**/api/messages/web-incoming', (r) => {
      if (r.request().method() === 'OPTIONS') return r.fallback();
      if (incoming === 'down') return fake(503, { detail: 'down' })(r);
      sentBodies.push(r.request().postDataJSON());
      return fake(200, { status: 'ok' })(r);
    });
    page = await open(ctx, path);
    need('header: who answers', await sees(page, /· your assistant/));
    need('...never "Concierge"', !(await screenText(page)).includes('Concierge'));
    const input = () => page!.getByRole('button', { name: 'Send', exact: true });
    need('composer: send, photo, voice', (await input().count()) === 1
      && (await button(page, 'Send a photo').count()) === 1 && (await button(page, 'Record a voice note').count()) === 1);

    const typeAndSend = async (text: string) => {
      const vp = page!.viewportSize()!;
      await page!.mouse.click(150, vp.height - 38);
      await page!.waitForTimeout(600);
      await page!.keyboard.type(text, { delay: 10 });
      await page!.keyboard.press('Enter');
    };
    const question = 'qa-s10 where do I park?';
    await typeAndSend(question);
    need('not sent: says so under the words', (await sees(page, 'Not sent · Tap to retry')) && (await sees(page, question)));
    await shot(page, 'guest-not-sent');
    await contrast(page, 'guest', 'Not sent · Tap to retry');
    incoming = 'count';
    await button(page, /Tap to retry/).click();
    await page.waitForTimeout(2_000);
    need('retry sends it once', sentBodies.filter((b) => b.message === question).length === 1);

    // Two photos, both upload.
    const choose = async (n: number) => {
      const chooser = page!.waitForEvent('filechooser');
      await button(page!, 'Send a photo').click();
      await (await chooser).setFiles(Array.from({ length: n }, (_, i) => ({ name: `qa-${i}.png`, mimeType: 'image/png', buffer: PNG })));
      // Leave the button: its hover tooltip changes the name the next pick looks for.
      await page!.mouse.move(200, 300);
    };
    await choose(2);
    for (let i = 0; i < 40 && !sentBodies.some((b) => b.media_items); i++) await page.waitForTimeout(500);
    need('two photos are one turn', sentBodies.filter((b) => b.media_items).at(-1)?.media_items?.length === 2, JSON.stringify(sentBodies.length));
    // They arrive, but the request to answer them does not: said under them, and a tap asks again.
    incoming = 'down';
    await choose(1);
    need('photo without its request: says so', await sees(page, 'Not sent · Tap to retry', 30_000));
    await shot(page, 'guest-photo-unasked');
    incoming = 'count';
    const asked = sentBodies.length;
    await button(page, /Tap to retry/).last().click();
    await page.waitForTimeout(2_000);
    need('a tap asks for that photo once, and the line goes', sentBodies.length === asked + 1
      && sentBodies.at(-1)!.media_items?.length === 1 && !(await screenText(page)).includes('Tap to retry'));
    // The second upload fails: the first is still answered for.
    let uploads = 0;
    await ctx.route('**/storage/v1/object/chat_media/**', (r) =>
      r.request().method() === 'POST' && ++uploads === 2 ? fake(500, { message: 'down' })(r) : r.fallback());
    const before = sentBodies.filter((b) => b.media_items).length;
    await choose(2);
    need('half sent: says it could not send', await sees(page, "Couldn't send that image.", 20_000));
    for (let i = 0; i < 20 && sentBodies.filter((b) => b.media_items).length === before; i++) await page.waitForTimeout(500);
    const half = sentBodies.filter((b) => b.media_items);
    need('...and asks for the answer to the one that arrived', half.length === before + 1 && half.at(-1)!.media_items!.length === 1);
    await ctx.unroute('**/storage/v1/object/chat_media/**');
    await page.waitForTimeout(3_000);
    await shot(page, 'guest-photos');

    // Hand-over: told once.
    const conversation = await conversationOf(booking);
    await host.rest(`conversations?id=eq.${conversation}`, 'PATCH', { mode: 'intervene' });
    await host.rest('messages', 'POST', { conversation_id: conversation, sender_type: 'system', content: '__SYS_INTERVENE__' });
    need('host alerted is said', await sees(page, 'has been alerted and will reply here', 20_000));
    await page.waitForTimeout(3_000);
    const times = (await page.getByText('has been alerted and will reply here').count());
    // Counted by node: screenText repeats a child's words in its parent.
    need('...once', times === 1, `${times} nodes`);
    await shot(page, 'guest-alerted');
    const reply = await host.api('/api/messages/host-send', { conversation_id: conversation, message: 'qa-s10 on my way' });
    need('host replied', reply.ok, String(reply.status));
    need('"speaking with your host" after the reply', await sees(page, 'You are now speaking with your host', 20_000));
    await shot(page, 'guest-host-joined');

    // Reload halfway: everything is still there.
    await page.reload({ waitUntil: 'load' });
    await page.waitForTimeout(8_000);
    await semantics(page);
    // Not the guest's question: web-incoming was answered here, so it was never saved.
    need('after a reload: the thread is back', (await sees(page, 'qa-s10 on my way')) && (await sees(page, 'You are now speaking with your host')));
    await shot(page, 'guest-thread-phone-dark');
    await contrast(page, 'guest dark', '· your assistant');
    await contrast(page, 'guest dark', 'You are now speaking with your host');
    await ctx.close();

    for (const [o, label] of [
      [{ theme: 'light' as const, vp: PHONE }, 'thread-phone-light'],
      [{ theme: 'dark' as const, vp: DESK }, 'thread-desktop-dark'],
      [{ theme: 'light' as const, vp: DESK }, 'thread-desktop-light'],
      [{ vp: SMALL }, 'thread-360'],
      [{ vp: SIDE }, 'thread-landscape'],
    ] as const) {
      ctx = await context(browser, o);
      page = await open(ctx, path);
      need(`${label}: opens`, await sees(page, '· your assistant'));
      await shot(page, `guest-${label}`);
      const last = await page.getByText('qa-s10 on my way').first().boundingBox({ timeout: 5_000 }).catch(() => null);
      need(`${label}: opens at the newest message`, !!last && last.y + last.height < o.vp.height - 50, JSON.stringify(last));
      // The host's message has the same soft grey the host sees (light), pearl on dark; never near-black.
      const light = 'theme' in o && o.theme === 'light';
      const want = light ? [225, 219, 220] : [244, 239, 248];
      const px = await pixels(page, { x: Math.round(last!.x), y: Math.round(last!.y), width: 150, height: Math.round(last!.height) });
      const hits = px.filter((c) => want.every((v, i) => Math.abs(v - c[i]) <= 5)).length;
      need(`${label}: the host's message is ${light ? 'soft grey' : 'pearl'}`, hits > 2_000, `${hits}/${px.length}`);
      if (label === 'thread-phone-light') {
        await contrast(page, 'guest light', '· your assistant');
        await contrast(page, 'guest light', 'You are now speaking with your host');
      }
      await ctx.close();
    }

    // Spanish phone, long home name (the answer is rewritten on the way; the home is untouched).
    ctx = await context(browser, { vp: SMALL, locale: 'es-MX' });
    await ctx.route('**/api/guest-token', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fallback();
      const real = await r.fetch();
      const body = await real.json();
      return r.fulfill({ response: real, json: { ...body, language: null, property_name: 'Casa Jacaranda de los Arcos con Alberca Privada, Terraza y Vista al Mar' } });
    });
    page = await open(ctx, path);
    need('long name, Spanish: header and line', (await sees(page, '· tu asistente')) && (await sees(page, 'Casa Jacaranda')));
    need('...system line in Spanish', (await screenText(page)).includes('Ahora estás hablando con tu anfitrión'));
    await shot(page, 'guest-long-name-es');
    await ctx.close();

    // Closed, broken, could not open.
    for (const [locale, closed, broken] of [
      ['en-US', 'This conversation has ended', "This link doesn't work."],
      ['es-MX', 'Esta conversación terminó', 'Este link no funciona.'],
    ]) {
      ctx = await context(browser, { locale });
      await ctx.route('**/api/guest-token', fake(410, { detail: 'closed' }));
      page = await open(ctx, path);
      need(`closed (${locale})`, (await sees(page, closed)) && (await page.getByRole('textbox').count()) === 0);
      await shot(page, `guest-closed-${locale}`);
      await ctx.unroute('**/api/guest-token');
      await ctx.close();
      ctx = await context(browser, { locale });
      page = await open(ctx, '/chat?booking=qa-s10-no-such-link');
      need(`broken link (${locale})`, await sees(page, broken));
      await shot(page, `guest-broken-${locale}`);
      await ctx.close();
    }

    // Known, before R9 too: Supabase reports a reset link opened without its verifier (the dead-link
    // step above). Queued; drop this filter when that is fixed.
    const unknown = appErrors.flat().filter((e) => !e.includes('Code verifier could not be found'));
    notes.push(`known dead-link reports: ${appErrors.flat().length - unknown.length}`);
    need('no uncaught app error', unknown.length === 0, unknown.slice(0, 3).join(' || '));

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
    // Also after a failed run: the throwaway chat must not stay on the QA dashboard.
    const left = booking && host ? await conversationOf(booking) : '';
    if (left) {
      await host!.api('/api/conversations/resolve', { booking_id: booking });
      await host!.api('/api/conversations/archive', { conversation_id: left });
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/s10.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runS10().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
