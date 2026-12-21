import { chromium } from 'playwright';
import { env } from '../lib/env.ts';
import { judgeScreenshot } from '../lib/screenshot-judge.ts';
import { closeWindow, hydratePage, loginAs, openProfileSection, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// P1 — tgh-connect-01
// Layer 2: the "Connect Telegram" UI in the profile dialog (host-side
// Telegram escalation feature, 2026-09-22/23) -- link/QR generation and the
// "How to use" help panel. Deliberately does NOT attempt a real Telegram
// link (would need an actual Telegram client tapping Start, which
// Playwright can't drive) -- that mechanic is proven live by the founder
// (see _tests/scenarios.md P1's own note) and by the backend logic itself,
// unchanged this session. This scenario only verifies the UI renders and
// behaves correctly up to generating the link/QR and showing/hiding the
// help panel, handling both the unlinked and already-linked account states.

async function getAccessToken(): Promise<string> {
  const res = await fetch(`${env.supabaseUrl}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey: env.supabaseAnonKey, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
  });
  const json = await res.json();
  if (!res.ok) throw new Error(`auth failed: ${JSON.stringify(json)}`);
  return json.access_token as string;
}

async function getUserId(token: string): Promise<string> {
  const res = await fetch(`${env.supabaseUrl}/auth/v1/user`, {
    headers: { apikey: env.supabaseAnonKey, Authorization: `Bearer ${token}` },
  });
  const json = await res.json();
  if (!res.ok) throw new Error(`auth/v1/user failed: ${JSON.stringify(json)}`);
  return json.id as string;
}

async function getProfile(
  token: string,
  userId: string,
): Promise<{ telegram_chat_id: string | number | null; telegram_link_code: string | null } | null> {
  const res = await fetch(
    `${env.supabaseUrl}/rest/v1/host_profiles?id=eq.${userId}&select=telegram_chat_id,telegram_link_code`,
    { headers: { apikey: env.supabaseAnonKey, Authorization: `Bearer ${token}` } },
  );
  const rows = await res.json();
  return rows[0] ?? null;
}

async function clearLinkCode(token: string, userId: string): Promise<void> {
  await fetch(`${env.supabaseUrl}/rest/v1/host_profiles?id=eq.${userId}`, {
    method: 'PATCH',
    headers: {
      apikey: env.supabaseAnonKey,
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
      Prefer: 'return=minimal',
    },
    body: JSON.stringify({ telegram_link_code: null, telegram_link_code_expires_at: null }),
  });
}

export async function runP1(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'tgh-connect-01';
  const name = 'P1: Connect-Telegram UI (link/QR) + How-to-use help panel';
  console.log(`[${id}] starting...`);

  const browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({ viewport: VP });
  const page = await context.newPage();

  const notes: string[] = [];
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  const artifacts: ScenarioResult['artifacts'] = {};
  const token = await getAccessToken();
  const userId = await getUserId(token);

  try {
    await hydratePage(page);
    await loginAs(page);
    notes.push('logged in');

    await openProfileSection(page, 'settings'); // Profile tab > Settings (R6)
    // The row spins until the host's settings arrive.
    await page.getByRole('button', { name: 'Connect Telegram' }).or(page.getByRole('switch', { name: /Telegram/ }))
      .first().waitFor({ timeout: 15_000 });

    const profileShot = await page.screenshot({ fullPage: true });
    artifacts.profileScreenshot = profileShot.toString('base64');
    const profileVerdict = await judgeScreenshot(
      profileShot,
      'A window titled "Settings" with a card "How we alert you" whose "Telegram" row shows either a "Connect" button or a green "Connected" with a switch, and a "How to use" link under the row.',
    );
    notes.push(`profile-dialog judge: ${profileVerdict.pass ? 'PASS' : 'FAIL'} — ${profileVerdict.notes}`);
    if (!profileVerdict.pass) throw new Error('Settings window with the Telegram row did not render as expected');

    // Handle both states: click Connect Telegram only if not already linked.
    // Read the link state from the DB (deterministic) rather than asking the
    // vision judge -- the old judge call returned confusing answers.
    const profileBefore = await getProfile(token, userId);
    const alreadyLinked = profileBefore?.telegram_chat_id != null;
    notes.push(`already linked (DB telegram_chat_id): ${alreadyLinked ? 'YES' : 'NO'}`);

    if (!alreadyLinked) {
      await page.getByRole('button', { name: 'Connect Telegram' }).click();
      await page.waitForTimeout(3000);

      const qrShot = await page.screenshot({ fullPage: true });
      artifacts.qrScreenshot = qrShot.toString('base64');
      // The deep link text sits below the QR and is small/truncated, which the
      // vision judge reads unreliably -- so the judge only checks the QR and
      // its instruction; the link code itself is asserted via the DB below.
      const qrVerdict = await judgeScreenshot(
        qrShot,
        'The "Settings" window showing, under the "Telegram" row (marked "Waiting"), the instruction ' +
        '"Tap Open Telegram, or scan the QR code from another device", an "Open Telegram" button and a black-and-white square QR code image.',
      );
      notes.push(`qr judge: ${qrVerdict.pass ? 'PASS' : 'FAIL'} — ${qrVerdict.notes}`);
      if (!qrVerdict.pass) throw new Error('QR code did not render after clicking Connect Telegram');

      const profileAfter = await getProfile(token, userId);
      const code = profileAfter?.telegram_link_code;
      notes.push(`link code minted in DB: ${code ? 'YES' : 'NO'}`);
      if (!code) throw new Error('Connect Telegram did not generate a link code');
    }

    // How to use: its own window, over Settings.
    await page.getByRole('button', { name: 'How to use: Telegram' }).click();
    await page.waitForTimeout(800);

    const helpShot = await page.screenshot({ fullPage: true });
    artifacts.helpScreenshot = helpShot.toString('base64');
    const helpVerdict = await judgeScreenshot(
      helpShot,
      'A window titled "How Telegram replies work" with several bullet points, some bold text within the bullets and a close (X) button.',
    );
    notes.push(`help-panel judge: ${helpVerdict.pass ? 'PASS' : 'FAIL'} — ${helpVerdict.notes}`);
    if (!helpVerdict.pass) throw new Error('How-to-use help panel did not render as expected');

    await closeWindow(page);

    const closedShot = await page.screenshot({ fullPage: true });
    artifacts.closedScreenshot = closedShot.toString('base64');
    const closedVerdict = await judgeScreenshot(
      closedShot,
      'The "Settings" window with the "How we alert you" card. There is NO window titled "How Telegram replies work" and no list of bullet points.',
    );
    notes.push(`help-panel-closed judge: ${closedVerdict.pass ? 'PASS' : 'FAIL'} — ${closedVerdict.notes}`);

    status = closedVerdict.pass ? 'pass' : 'fail';
    details = notes.join(' | ');
  } catch (err) {
    status = 'fail';
    details = `Exception: ${(err as Error).message}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    // Best-effort cleanup: don't leave a stale link code on the test host
    // row (harmless either way -- 10min TTL -- but tidy).
    try { await clearLinkCode(token, userId); } catch {}
    await browser.close();
  }

  return finishWith();

  function finishWith(): ScenarioResult {
    const duration_ms = Date.now() - start;
    console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
    return { id, name, layer: 2, status, duration_ms, details, artifacts };
  }
}
