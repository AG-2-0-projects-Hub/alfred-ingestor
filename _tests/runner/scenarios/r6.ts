import { chromium, type Browser, type BrowserContext, type Page, type Route } from 'playwright';
import { fakeDashboard, at, type FakeData } from '../lib/fake-dashboard.ts';
import { env } from '../lib/env.ts';
import { closeWindow, hydratePage, loginAs, openProfileSection, openTab, qaHost, recorder, sees, semantics, signOut, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// R6 — perfil-01
// The Perfil tab: the host's block, Sebastian's numbers and four rows that open windows. Every
// host_profiles read and write, the stats, the alert endpoints, the password update and the account
// delete are answered in the browser, so nothing on staging changes (the only real calls are the
// two sign-ins of the password window: one wrong, one right).

const PHONE = { width: 390, height: 844 } as const;

const rows: FakeData = {
  properties: [{ id: 'p1', name: 'Casita Costa', status: 'Trained', master: true }],
  guests: [{ property_id: 'p1', booking_id: 'b1', name: 'Ana', check_in: at(-1), check_out: at(2), stay_timezone: 'America/Mexico_City' }],
  conversations: [{ id: 'c1', property_id: 'p1', booking_id: 'b1', has_guest_message: true, last_message_at: at(0, 7) }],
};

const MONTH = { alfred_replies: 31, hours_saved: 2, autopilot_rate: 90, guests_helped: 4 };
const ALL = { alfred_replies: 900, hours_saved: 45, autopilot_rate: 88, guests_helped: 120 };

const CORS = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET,POST,PUT,PATCH,DELETE' };
const json = (r: Route, body: unknown, status = 200) =>
  r.fulfill({ status, contentType: 'application/json', headers: CORS, body: JSON.stringify(body) });

export type Fake = {
  // Only the screenshot script changes these three.
  locale: 'en' | 'es';
  displayName: string;
  emailPending: boolean;
  profileLoad: 'ok' | 'fail';
  write: 'ok' | 'fail' | 'hang';
  month: 'ok' | 'missing' | 'fail';
  all: 'ok' | 'fail';
  telegram: string | null;
  email: boolean;
  emailSend: 'ok' | 'fail';
  emailRead: 'ok' | 'fail';
  accountDelete: 'ok' | 'fail';
  // What the app sent: every host_profiles request URL and body, and the calls counted below.
  sent: string[];
  writes: string[];
  telegramPolls: number;
  passwordUpdates: number;
  deletes: number;
  pushCalls: number;
};

export const freshFake = (): Fake => ({
  locale: 'en', displayName: 'Marta Ruiz', emailPending: false,
  profileLoad: 'ok', write: 'ok', month: 'ok', all: 'ok', telegram: '123', email: true, emailSend: 'fail', emailRead: 'ok', accountDelete: 'fail',
  sent: [], writes: [], telegramPolls: 0, passwordUpdates: 0, deletes: 0, pushCalls: 0,
});

export async function fakeProfile(ctx: BrowserContext, fake: Fake) {
  await fakeDashboard(ctx, rows);
  await ctx.route('**/rest/v1/host_profiles**', async (r) => {
    const req = r.request();
    const method = req.method();
    if (method === 'OPTIONS') return r.fallback();
    const url = decodeURIComponent(req.url());
    fake.sent.push(url + ' ' + (req.postData() ?? ''));
    if (method !== 'GET') {
      fake.writes.push(req.postData() ?? '');
      if (fake.write === 'hang') return; // never answered
      return fake.write === 'fail' ? json(r, { message: 'down' }, 500) : json(r, [], 201);
    }
    const select = new URL(req.url()).searchParams.get('select') ?? '';
    const one = (row: object) => json(r, req.headers()['accept']?.includes('pgrst.object') ? row : [row]);
    if (select === 'ui_locale') return one({ ui_locale: fake.locale });
    if (select === 'display_name,nickname,avatar_url') {
      return fake.profileLoad === 'fail' ? json(r, { message: 'down' }, 500) : one({ display_name: fake.displayName, nickname: 'Marta', avatar_url: null });
    }
    if (select === 'telegram_chat_id') fake.telegramPolls++;
    if (select.startsWith('telegram_chat_id')) return one({ telegram_chat_id: fake.telegram, active_conversation_booking_id: null });
    if (select.startsWith('notification_email')) {
      if (fake.emailRead === 'fail') return json(r, { message: 'down' }, 500);
      const until = fake.emailPending ? new Date(Date.now() + 3_600_000).toISOString() : null;
      return one({ notification_email: fake.email || until ? 'host@example.com' : null, escalation_email_enabled: fake.email, escalation_email_confirm_expires_at: until });
    }
    return r.fallback();
  });
  await ctx.route(/\/rest\/v1\/rpc\/get_host_stats(\?|$)/, (r) =>
    r.request().method() === 'OPTIONS' ? r.fallback() : fake.all === 'ok' ? json(r, ALL) : json(r, { message: 'down' }, 500));
  await ctx.route(/\/rest\/v1\/rpc\/get_host_stats_since/, (r) =>
    r.request().method() === 'OPTIONS' ? r.fallback()
      : fake.month === 'ok' ? json(r, MONTH)
      : fake.month === 'missing' ? json(r, { code: 'PGRST202', message: 'not found' }, 404)
      : json(r, { message: 'down' }, 500));
  const preflight = (r: Route) => r.fulfill({ status: 204, headers: CORS });
  await ctx.route('**/api/host/telegram/link-code', (r) =>
    r.request().method() === 'OPTIONS' ? preflight(r) : json(r, { telegram_link: 'https://t.me/example_bot?start=r6test' }));
  await ctx.route('**/api/host/escalation-email', (r) =>
    r.request().method() === 'OPTIONS' ? preflight(r) : fake.emailSend === 'ok' ? json(r, { success: true }) : json(r, { detail: 'down' }, 500));
  // The QA account is shared: its password and the account itself are never touched.
  await ctx.route(/\/auth\/v1\/user(\?|$)/, async (r) => {
    const req = r.request();
    if (req.method() === 'OPTIONS') return r.fallback();
    if (req.method() === 'GET') return r.fallback();
    fake.passwordUpdates++;
    const h = req.headers();
    const me = await fetch(req.url(), { headers: { apikey: h['apikey'] ?? env.supabaseAnonKey, authorization: h['authorization'] ?? '' } });
    return json(r, await me.json());
  });
  await ctx.route('**/api/host/delete-account', (r) => {
    if (r.request().method() === 'OPTIONS') return preflight(r);
    fake.deletes++;
    return fake.accountDelete === 'ok' ? json(r, { success: true }) : json(r, { detail: 'blocked by the test' }, 500);
  });
  ctx.on('request', (req) => { if (req.url().includes('/api/push/') && req.method() !== 'OPTIONS') fake.pushCalls++; });
}

export async function runR6(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'perfil-01';
  const name = 'R6: Perfil tab — load and save failures, typed text survives every close, numbers toggle, alert switches ask first, blocked notice, password and delete windows, logout clears the draft';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const browser: Browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let page: Page | undefined;
  let session: Awaited<ReturnType<BrowserContext['storageState']>> | undefined;

  const open = async (fake: Fake, viewport: { width: number; height: number } = VP, permission: 'default' | 'denied' = 'default') => {
    // Service workers are blocked so no request can slip past the fakes.
    const ctx = await browser.newContext({ viewport, storageState: session, locale: 'en-US', serviceWorkers: 'block', hasTouch: viewport.width < 600 });
    await ctx.addInitScript({ content: `Object.defineProperty(Notification, 'permission', { configurable: true, get: () => '${permission}' });` });
    await fakeProfile(ctx, fake);
    const p = await ctx.newPage();
    await hydratePage(p);
    await semantics(p);
    page = p;
    return { ctx, p };
  };

  const button = (p: Page, n: string | RegExp) => p.getByRole('button', { name: n, exact: typeof n === 'string' }).last();
  const box = (p: Page, n: RegExp) => p.getByRole('textbox', { name: n }).last();
  // Flutter fills the semantics <input> only once the box is focused, so focus before reading.
  // The log line records what the unfocused element held.
  const valueOf = async (p: Page, n: RegExp) => {
    const before = await box(p, n).inputValue();
    await box(p, n).click();
    await p.waitForTimeout(500);
    const after = await box(p, n).inputValue();
    if (before !== after) console.log(`[box] ${n}: "${before}" before focus, "${after}" after`);
    return after;
  };
  const type = async (p: Page, n: RegExp, text: string) => {
    await box(p, n).click();
    await p.waitForTimeout(300);
    await p.keyboard.press('Control+A');
    await p.keyboard.type(text, { delay: 20 });
    await p.waitForTimeout(400);
  };
  const gone = async (p: Page, text: string) => {
    for (let i = 0; i < 10; i++) {
      if (!(await sees(p, text, 0))) return true;
      await p.waitForTimeout(500);
    }
    return false;
  };
  const windowOpen = (p: Page) => sees(p, 'Your name and photo', 1_500);
  const pick = async (p: Page, n: string) => {
    await p.getByRole('button', { name: n }).or(p.getByRole('radio', { name: n })).or(p.getByRole('checkbox', { name: n })).first().click();
    await p.waitForTimeout(800);
  };

  try {
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── A failed first load offers no empty fields ──
    {
      const fake: Fake = { ...freshFake(), profileLoad: 'fail' };
      const { ctx, p } = await open(fake);
      await openTab(p, 'profile');
      need('load failure says so', await sees(p, "We couldn't load your profile"));
      need('load failure offers no profile block to edit', (await p.getByRole('button', { name: /Edit profile/ }).count()) === 0 && !(await sees(p, 'Add your name', 0)));
      await shot(p, 'r6-load-failed');
      fake.profileLoad = 'ok';
      await button(p, 'Try again').click();
      need('retry brings the name', await sees(p, 'Marta Ruiz'));
      need('nothing was written', fake.writes.length === 0, String(fake.writes.length));
      await ctx.close();
    }

    // ── Numbers: toggle, month missing, both failing ──
    {
      const fake = freshFake();
      const { ctx, p } = await open(fake);
      await openTab(p, 'profile');
      need('numbers start on this month', await sees(p, /31 Sebastian's replies/));
      await pick(p, 'All time');
      need('All time shows the all-time numbers', await sees(p, /900 Sebastian's replies/));
      await shot(p, 'r6-1440-page');
      await ctx.close();
      for (const [month, all] of [['missing', 'ok'], ['fail', 'fail']] as const) {
        const f: Fake = { ...freshFake(), month, all };
        const o = await open(f);
        await openTab(o.p, 'profile');
        if (all === 'ok') {
          need('without the month function: all-time numbers, no toggle, no error',
            (await sees(o.p, /900 Sebastian's replies/)) && !(await sees(o.p, 'This month', 0)) && !(await sees(o.p, "We couldn't load your numbers", 0)));
        } else {
          need('both failing: says so and offers a retry', (await sees(o.p, "We couldn't load your numbers")) && (await o.p.getByRole('button', { name: 'Try again' }).count()) === 1);
          f.month = 'ok';
          f.all = 'ok';
          await button(o.p, 'Try again').click();
          need('retry brings the numbers', await sees(o.p, /31 Sebastian's replies/));
        }
        await o.ctx.close();
      }
    }

    // ── Your profile: typed text survives every way out, failed saves and a resize ──
    {
      const fake = freshFake();
      const { ctx, p } = await open(fake);
      await openProfileSection(p, 'profile');
      need('"Your profile" opens', await windowOpen(p));
      need('no Save until something changes', (await p.getByRole('button', { name: 'Save', exact: true }).count()) === 0);
      await type(p, /^Name/, 'Marta Lopez');
      await shot(p, 'r6-1440-about-dirty');

      await p.mouse.click(30, 450);
      await p.waitForTimeout(700);
      await p.keyboard.press('Escape');
      await p.waitForTimeout(700);
      need('a click beside the window and Esc do not close it', await windowOpen(p));

      await p.setViewportSize(PHONE);
      await p.waitForTimeout(1_500);
      need('resize to 390 keeps the window and the text', (await windowOpen(p)) && (await valueOf(p, /^Name/)) === 'Marta Lopez');
      await p.setViewportSize(VP);
      await p.waitForTimeout(1_500);
      need('resize back to 1440 keeps the text', (await valueOf(p, /^Name/)) === 'Marta Lopez');

      await closeWindow(p);
      need('closed with ✕: the page says "Unsaved changes"', (await gone(p, 'Your name and photo')) && (await sees(p, 'Unsaved changes')));
      await openTab(p, 'home');
      await openProfileSection(p, 'profile');
      need('after ✕ and another tab the text is still there', (await valueOf(p, /^Name/)) === 'Marta Lopez');

      await p.goBack();
      await p.waitForTimeout(1_200);
      await semantics(p);
      need('Back closes the window and stays on Perfil', (await gone(p, 'Your name and photo')) && (await sees(p, 'Sebastian in numbers')));
      await openProfileSection(p, 'profile');
      need('after Back the text is still there', (await valueOf(p, /^Name/)) === 'Marta Lopez');

      fake.write = 'fail';
      await button(p, 'Save').click();
      need('a failed save says so and keeps the text',
        (await sees(p, "We couldn't save your profile")) && (await valueOf(p, /^Name/)) === 'Marta Lopez');
      await shot(p, 'r6-1440-about-save-failed');

      fake.write = 'hang';
      await button(p, 'Save').click();
      await p.waitForTimeout(2_000);
      await closeWindow(p);
      await p.waitForTimeout(21_000); // the save gives up at 20 s
      await openProfileSection(p, 'profile');
      need('a save that hangs ends in the error, text kept',
        (await sees(p, "We couldn't save your profile")) && (await valueOf(p, /^Name/)) === 'Marta Lopez');

      await button(p, 'Discard changes').click();
      await p.waitForTimeout(800);
      need('"Discard changes" brings the saved name back', (await valueOf(p, /^Name/)) === 'Marta Ruiz');
      need('after discarding there is no Save', (await p.getByRole('button', { name: 'Save', exact: true }).count()) === 0);

      fake.write = 'ok';
      fake.writes.length = 0;
      await type(p, /What should we call you/, 'Tita');
      await button(p, 'Save').click();
      need('a good save says "Profile saved." and closes the window', (await sees(p, 'Profile saved.')) && (await gone(p, 'Your name and photo')));
      need('nothing is left unsaved', !(await sees(p, 'Unsaved changes', 0)));
      const saved = JSON.parse(fake.writes[0] ?? '{}');
      need('the save writes name and nickname only',
        Object.keys(saved).sort().join() === 'display_name,id,nickname,updated_at' && saved.nickname === 'Tita' && saved.display_name === 'Marta Ruiz',
        Object.keys(saved).join());
      need('bio is never read or written', !fake.sent.some((s) => /\bbio\b/.test(s)));
      await ctx.close();
    }

    // ── Settings: a switch off asks first; a failed disconnect leaves it on; polling stops ──
    {
      const fake = freshFake();
      const { ctx, p } = await open(fake);
      await openProfileSection(p, 'settings');
      const sw = (n: string) => p.getByRole('switch', { name: n });
      need('Telegram and email show as connected', (await sw('Telegram').isChecked()) && (await sw('Email').isChecked()));
      await shot(p, 'r6-1440-settings-connected');
      for (const [channel, title, error] of [
        ['Telegram', 'Disconnect Telegram?', "We couldn't disconnect it"],
        ['Email', 'Disconnect email?', ''],
      ] as const) {
        const before = fake.writes.length;
        await sw(channel).click();
        need(`${channel} off asks first`, await sees(p, title));
        await button(p, 'Cancel').click();
        await p.waitForTimeout(900);
        need(`${channel} Cancel leaves it on`, (await sw(channel).isChecked()) && fake.writes.length === before);
        fake.write = 'fail';
        await sw(channel).click();
        await p.waitForTimeout(700);
        await button(p, 'Disconnect').click();
        await p.waitForTimeout(2_000);
        need(`${channel} failed disconnect leaves it on`, await sw(channel).isChecked());
        if (error) need(`${channel} failed disconnect says so`, await sees(p, error));
        fake.write = 'ok';
      }
      await shot(p, 'r6-1440-settings-failed');
      await closeWindow(p);

      fake.telegram = null;
      await openProfileSection(p, 'settings');
      await button(p, 'Connect Telegram').click();
      await p.waitForTimeout(7_000);
      need('waiting for Telegram polls the row', fake.telegramPolls >= 1, String(fake.telegramPolls));
      await shot(p, 'r6-1440-settings-qr');
      await closeWindow(p);
      const atClose = fake.telegramPolls;
      await p.waitForTimeout(8_000);
      need('closing Settings stops the polling', fake.telegramPolls === atClose, `${atClose} -> ${fake.telegramPolls}`);
      await ctx.close();
    }

    // ── Blocked notifications: on the page first, then in the Settings row ──
    {
      const fake = freshFake();
      const { ctx, p } = await open(fake, PHONE, 'denied');
      await openTab(p, 'profile');
      need('the blocked notice is on the page', (await p.getByRole('button', { name: 'Dismiss', exact: true }).count()) === 1);
      await shot(p, 'r6-390-blocked-notice');
      await button(p, 'Dismiss').click();
      await p.waitForTimeout(900);
      need('after Dismiss the notice is gone and the Settings row says it',
        (await p.getByRole('button', { name: 'Dismiss', exact: true }).count()) === 0 && (await sees(p, 'Blocked on this device')));
      await ctx.close();
    }

    // ── Account: change password (update faked), delete stays locked until the word is typed ──
    {
      const fake = freshFake();
      const { ctx, p } = await open(fake);
      await openProfileSection(p, 'profile');
      await type(p, /^Name/, 'Sin guardar');
      await closeWindow(p);
      await openProfileSection(p, 'account');
      await button(p, 'Change password').click();
      await p.waitForTimeout(1_200);
      await type(p, /^Current password/, 'not-the-password-1A');
      await type(p, /^New password/, 'Another-Passw0rd');
      await type(p, /^Repeat/, 'Another-Passw0rd');
      const kinds = () => p.evaluate(() => Array.from(document.querySelectorAll('input')).map((e) => e.type).join());
      need('the password is hidden', (await kinds()).includes('password'), await kinds());
      await button(p, 'Show password').first().click();
      await p.waitForTimeout(700);
      need('the eye shows what was typed', !(await p.evaluate(() => Array.from(document.querySelectorAll('input')).slice(-3).map((e) => e.type).join())).includes('password'), await kinds());
      await shot(p, 'r6-1440-password-shown');
      await button(p, 'Hide password').first().click();
      await p.mouse.move(20, 20); // its tooltip covers the next button
      await p.waitForTimeout(500);
      await button(p, 'Change password').click();
      need('a wrong current password is said so', await sees(p, "The current password isn't right."));
      need('...and nothing was updated', fake.passwordUpdates === 0);
      await shot(p, 'r6-1440-password-wrong');
      await type(p, /^Current password/, env.testHostPassword);
      await button(p, 'Change password').click();
      need('the right current password changes it', await sees(p, 'Password changed.'));
      need('the update was the faked one', fake.passwordUpdates === 1, String(fake.passwordUpdates));
      await shot(p, 'r6-1440-password-changed');

      await button(p, /^Delete my account/).click();
      await p.waitForTimeout(1_200);
      const confirm = p.getByRole('button', { name: 'Delete my account', exact: true }).last();
      need('delete is locked before the word', await confirm.isDisabled());
      await type(p, /DELETE/, 'DELET');
      need('delete stays locked on a partial word', await confirm.isDisabled());
      await type(p, /DELETE/, 'delete');
      need('delete unlocks on the word', !(await confirm.isDisabled()));
      await shot(p, 'r6-1440-delete');
      await button(p, 'Cancel').click();
      await p.waitForTimeout(900);
      need('no delete was requested', fake.deletes === 0);

      await closeWindow(p);
      need('after the new sign-in: still on Perfil with the unsaved text', (await sees(p, 'Sebastian in numbers')) && (await sees(p, 'Unsaved changes')));
      need('the new sign-in made no push call', fake.pushCalls === 0, String(fake.pushCalls));

      // ── Log out with a draft, sign in again: the draft is gone ──
      await signOut(p);
      await p.waitForTimeout(4_000);
      need('logged out', !(await sees(p, 'Sebastian in numbers', 0)));
      await loginAs(p);
      await openProfileSection(p, 'profile');
      need('after signing in again the old draft is gone', (await valueOf(p, /^Name/)) === 'Marta Ruiz' && !(await sees(p, 'Unsaved changes', 0)));
      await ctx.close();
    }

    // ── The email went out but the row cannot be read back: pending, not "couldn't send" ──
    {
      const fake: Fake = { ...freshFake(), email: false, emailSend: 'ok' };
      const { ctx, p } = await open(fake);
      await openProfileSection(p, 'settings');
      await button(p, 'Connect Email').click();
      await p.waitForTimeout(900);
      await type(p, /^Email for alerts/, 'host@example.com');
      fake.emailRead = 'fail';
      await button(p, 'Send confirmation link').click();
      need('a sent email with an unreadable row shows as pending', await sees(p, 'Needs confirmation'));
      need('...and no "couldn\'t send" error', !(await sees(p, "We couldn't send the email", 0)));
      await ctx.close();
    }

    // ── An expired Telegram link gives the Connect button back (10 minutes, clock moved) ──
    {
      const fake: Fake = { ...freshFake(), telegram: null };
      const { ctx, p } = await open(fake);
      await openProfileSection(p, 'settings');
      await p.clock.install();
      await button(p, 'Connect Telegram').click();
      need('waiting for Telegram', await sees(p, 'Waiting'));
      need('one-tap Open Telegram button (phone: QR not scannable)', (await p.getByRole('button', { name: 'Open Telegram' }).count()) === 1);
      await p.clock.fastForward(601_000);
      await p.waitForTimeout(2_000);
      need('after 10 minutes the link is gone and Connect is back',
        (await gone(p, 'scan the QR code')) && (await p.getByRole('button', { name: 'Connect Telegram' }).count()) === 1);
      await ctx.close();
    }

    // ── Account deleted (faked) but the sign-out fails: still the sign-in screen ──
    {
      const fake: Fake = { ...freshFake(), accountDelete: 'ok' };
      const { ctx, p } = await open(fake);
      let logouts = 0;
      await ctx.route(/\/auth\/v1\/logout/, (r) => {
        if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: CORS });
        logouts++;
        return json(r, { message: 'down' }, 500);
      });
      await openProfileSection(p, 'account');
      await button(p, /^Delete my account/).click();
      await p.waitForTimeout(1_200);
      await type(p, /DELETE/, 'DELETE');
      await p.getByRole('button', { name: 'Delete my account', exact: true }).last().click();
      need('delete done, sign-out failing: the host lands on sign-in',
        (await gone(p, 'Password and sign-in')) && !(await sees(p, 'Sebastian in numbers', 0)) && (await sees(p, /Sign In/i)));
      need('...with no "couldn\'t delete" message', !(await sees(p, "We couldn't delete your account", 0)));
      need('both calls were the faked ones', fake.deletes === 1 && logouts >= 1, `${fake.deletes}/${logouts}`);
      await shot(p, 'r6-1440-deleted-signin');
      await ctx.close();
    }

    await qaHost(); // throws if the shared account's password no longer works
    notes.push('QA password still signs in: PASS');
    status = 'pass';
  } catch (e) {
    notes.push('ERROR: ' + String((e as Error).message ?? e).slice(0, 400));
    if (page) await shot(page, 'r6-failure').catch(() => {});
  } finally {
    await browser.close();
  }

  return { id, name, layer: 2, status, details: notes.join(' | '), duration_ms: Date.now() - start, artifacts };
}
