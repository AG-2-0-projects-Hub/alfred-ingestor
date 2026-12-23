import { chromium, type Page } from 'playwright';
import { stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, recorder, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// A9 — auth-idle-12h-01
// Layer 2 (Playwright, fake clock). A host is signed out after 12 idle hours, not before, on the
// same page load as the sign-in. And the removed /host-panel address just opens the app.

export async function runA9(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'auth-idle-12h-01';
  const name = 'A9: Sign-out after 12 idle hours (not before); /host-panel is gone';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;

  try {
    const ctx = await browser.newContext({ viewport: VP });
    page = await ctx.newPage();
    await page.clock.install();
    const signedIn = () => page!.evaluate(() => Object.keys(localStorage).some((k) => k.includes('auth-token')));
    const idle = async (time: string) => {
      await page!.clock.fastForward(time);
      await page!.waitForTimeout(5_000);
    };

    await hydratePage(page);
    await loginAs(page);
    need('signed in', await signedIn());
    await idle('11:59:00');
    need('11 h 59 min idle: still signed in', await signedIn());
    await idle('00:01:30');
    // The stored session can take a few seconds to be dropped: the jump also expires the token.
    for (let i = 0; i < 20 && (await signedIn()); i++) await page.waitForTimeout(1_000);
    need('12 h idle: signed out', !(await signedIn()));
    await semantics(page);
    need('...on the sign-in screen', await sees(page, 'Sign In'));
    await shot(page, 'signed-out');

    await loginAs(page);
    need('signed in again', await signedIn());
    await page.goto(stagingUrlWithBypass('/host-panel?property=anything'), { waitUntil: 'load', timeout: 60_000 });
    await page.waitForTimeout(8_000);
    await semantics(page);
    need('/host-panel opens the dashboard', await sees(page, 'Properties'));
    await shot(page, 'host-panel');

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/a9.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runA9().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
