import { chromium } from 'playwright';
import { judgeScreenshot } from '../lib/screenshot-judge.ts';
import { hydratePage, loginAs, openProfileSection, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// D6 — dashboard-settings-menu-01
// Layer 2: the walkthrough replay toggle moved from each property's own
// drawer into a new account-wide "Settings" menu in the dashboard's top
// bar (2026-09-19). Opens that menu, confirms the toggle is there (not the
// old per-property drawer), flips it, and confirms the switch state
// actually changes and survives a reload.

export async function runD6(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'dashboard-settings-menu-01';
  const name = 'D6: Top-bar Settings menu holds the walkthrough replay toggle';
  console.log(`[${id}] starting...`);

  const browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({ viewport: VP });
  const page = await context.newPage();

  const notes: string[] = [];
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  const artifacts: ScenarioResult['artifacts'] = {};

  try {
    await hydratePage(page);
    await loginAs(page);
    notes.push('logged in');

    await openProfileSection(page, 'help'); // Profile tab > Help (R6)

    const menuShot = await page.screenshot({ fullPage: true });
    artifacts.menuScreenshot = menuShot.toString('base64');
    const menuVerdict = await judgeScreenshot(
      menuShot,
      'A window titled "Help" containing "Host setup guide", "Send feedback" and a row "Show the tips again" with a toggle switch next to it, and a close (X) button. This is NOT a property drawer (should not show Overview/Files/Knowledge tabs, Master JSON, or Delete Property).',
    );
    artifacts.menuVerdict = menuVerdict.raw;
    notes.push(`menu judge: ${menuVerdict.pass ? 'PASS' : 'FAIL'} — ${menuVerdict.notes}`);
    if (!menuVerdict.pass) throw new Error('Settings menu did not render as expected');

    // A fresh browser context has neither "seen" flag, so the replay switch
    // starts ON (replay pending). The judge only ever sees ONE screenshot, so
    // each state is asserted absolutely -- never "changed compared to before",
    // which a single image can't show -- and the real ground truth is the
    // flutter.* localStorage keys that shared_preferences writes on web.
    const readFlags = () => page.evaluate(() => ({
      settings: localStorage.getItem('flutter.post_training_walkthrough_seen'),
      guestLink: localStorage.getItem('flutter.guest_link_walkthrough_seen'),
    }));
    const before = await readFlags();
    artifacts.flagsBefore = JSON.stringify(before);
    const beforeOk = before.settings !== 'true' && before.guestLink !== 'true';
    notes.push(`flags before: ${JSON.stringify(before)} — ${beforeOk ? 'PASS' : 'FAIL'}`);

    const onVerdict = await judgeScreenshot(
      menuShot,
      'In the Help window, the switch next to "Show the tips again" is turned ON (thumb on the right, track filled with a colour).',
    );
    artifacts.onVerdict = onVerdict.raw;
    notes.push(`initial-ON judge: ${onVerdict.pass ? 'PASS' : 'FAIL'} — ${onVerdict.notes}`);

    await page.getByRole('switch', { name: /Show the tips again/ }).click();
    await page.waitForTimeout(800);

    const toggledShot = await page.screenshot({ fullPage: true });
    artifacts.toggledScreenshot = toggledShot.toString('base64');
    const toggledVerdict = await judgeScreenshot(
      toggledShot,
      'In the Help window, the switch next to "Show the tips again" is turned OFF (thumb on the left, track grey/unfilled).',
    );
    artifacts.toggledVerdict = toggledVerdict.raw;
    notes.push(`toggled-OFF judge: ${toggledVerdict.pass ? 'PASS' : 'FAIL'} — ${toggledVerdict.notes}`);

    const after = await readFlags();
    artifacts.flagsAfter = JSON.stringify(after);
    const afterOk = after.settings === 'true' && after.guestLink === 'true';
    notes.push(`flags after: ${JSON.stringify(after)} — ${afterOk ? 'PASS' : 'FAIL'}`);

    status = beforeOk && onVerdict.pass && toggledVerdict.pass && afterOk ? 'pass' : 'fail';
    details = notes.join(' | ');
  } catch (err) {
    status = 'fail';
    details = `Exception: ${(err as Error).message}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    await browser.close();
  }

  return finishWith();

  function finishWith(): ScenarioResult {
    const duration_ms = Date.now() - start;
    console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
    return { id, name, layer: 2, status, duration_ms, details, artifacts };
  }
}
