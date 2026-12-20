import { chromium } from 'playwright';
import { judgeScreenshot } from '../lib/screenshot-judge.ts';
import { hydratePage, loginAs, VP, tapFirstCardBody, openProperties } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// D7 — dashboard-card-ready-01
// Layer 2: a Ready home's row on Properties (R3): one button with its name and "Ready" status
// line, a ⋮ menu, and a tap opens the details panel (2026-12-20; chats and New Guest Link are on
// the Home card and in the menu).

export async function runD7(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'dashboard-card-ready-01';
  const name = 'D7: A Ready row says Ready, has its menu, and opens the details on tap';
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
    await openProperties(page);
    await page.waitForTimeout(1_000);

    artifacts.cardScreenshot = (await page.screenshot({ fullPage: true })).toString('base64');
    const rows = await page.getByRole('button', { name: /^Open .+\. Ready/ }).count();
    const menus = await page.getByRole('button', { name: /^More options: / }).count();
    notes.push(`ready rows: ${rows}, menus: ${menus}`);
    if (!rows || !menus) throw new Error('no Ready row with its menu');

    await tapFirstCardBody(page);

    const popupShot = await page.screenshot({ fullPage: true });
    artifacts.popupScreenshot = popupShot.toString('base64');
    const popupVerdict = await judgeScreenshot(
      popupShot,
      'A panel on the right side of the screen with the property name at the top and two tabs, "Overview" and "Knowledge", showing the property photo and details -- opened after tapping a Ready property card.',
    );
    artifacts.popupVerdict = popupVerdict.raw;
    notes.push(`popup judge: ${popupVerdict.pass ? 'PASS' : 'FAIL'} — ${popupVerdict.notes}`);

    status = popupVerdict.pass ? 'pass' : 'fail';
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
