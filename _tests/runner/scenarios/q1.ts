import { chromium } from 'playwright';
import { fakeDashboard } from '../lib/fake-dashboard.ts';
import { hydratePage, loginAs, openTab, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { watchAppErrors } from '../lib/app-errors.ts';
import type { ScenarioResult } from '../run.ts';

// Q1 — first-run-01 (was the welcome popup; R9, 2026-12-22)
// Layer 2: a host with no homes lands on ONE first-run screen: a welcome, the three real steps and
// one gold button, on Home and on Properties, again after a reload, and never a popup.
// The empty account is faked in the browser, so no staging data is touched.

const STEPS = ['Add your home', 'Sebastian learns it', 'Send your guest the link'];

export async function runQ1(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'first-run-01';
  const name = 'Q1: A host with no homes sees the first-run screen, and no popup';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';

  try {
    const ctx = await browser.newContext({ viewport: VP });
    await fakeDashboard(ctx, { properties: [] });
    const appErrors = await watchAppErrors(ctx);
    const page = await ctx.newPage();
    const firstRun = async (where: string) => {
      need(`${where}: the welcome`, await sees(page, /Welcome(, \S+)? /));
      const text = await screenText(page);
      need(`${where}: the three steps`, STEPS.every((s) => text.includes(s)), STEPS.filter((s) => !text.includes(s)).join(', '));
      need(`${where}: one add button`, (await page.getByRole('button', { name: 'Add Your First Property' }).count()) === 1);
      need(`${where}: no popup`, !text.includes('Maybe later'));
    };

    await hydratePage(page);
    await loginAs(page);
    await semantics(page);
    await firstRun('Home');
    await shot(page, 'first-run-home');

    await openTab(page, 'properties');
    await firstRun('Properties');

    await hydratePage(page);
    await semantics(page);
    await firstRun('after a reload');

    await page.getByRole('button', { name: 'Add Your First Property' }).click();
    need('the button opens add-a-home', await sees(page, 'Paste your Airbnb link to start'));
    await shot(page, 'first-run-add');

    need('no uncaught app error', appErrors.length === 0, appErrors.slice(0, 3).join(' || '));

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/q1.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runQ1().then((r) => { console.log(r.details); process.exit(r.status === 'pass' ? 0 : 1); });
}
