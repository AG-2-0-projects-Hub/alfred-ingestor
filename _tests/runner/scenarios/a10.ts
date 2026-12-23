import { chromium } from 'playwright';
import { hydratePage, loginAs, saveScreenshot, semantics, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// A10 — auth-autofill-01
// Password managers only offer to save a login they recognise as one. Flutter web draws its own
// fields, so the browser sees nothing unless the fields sit in an AutofillGroup with autofill
// hints: then Flutter puts real <input autocomplete=...> elements in a <form>. This checks those
// inputs exist on the sign-in and sign-up forms, then signs in for real. The save prompt itself
// cannot be seen from Playwright (browser UI): the founder checks it on a phone and a PC.

type Field = { autocomplete: string; type: string; inForm: boolean };

async function domFields(page: import('playwright').Page): Promise<Field[]> {
  return page.evaluate(() =>
    Array.from(document.querySelectorAll('input')).map((i) => ({
      autocomplete: i.getAttribute('autocomplete') ?? '',
      type: i.type,
      inForm: !!i.closest('form'),
    })),
  );
}

export async function runA10(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'auth-autofill-01';
  const name = 'A10: Sign-in and sign-up forms are visible to password managers';
  console.log(`[${id}] starting...`);
  const browser = await chromium.launch({ headless: true });
  const page = await (await browser.newContext({ viewport: VP })).newPage();
  const checks: string[] = [];
  let ok = true;
  const check = (label: string, pass: boolean, extra = '') => {
    checks.push(`${label}: ${pass ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!pass) ok = false;
  };

  try {
    await hydratePage(page);
    // Focusing a field is what makes Flutter web create the DOM inputs; the email field
    // takes the focus by itself.
    await page.waitForFunction(() => document.activeElement?.tagName === 'INPUT', null, { timeout: 15_000 });
    await page.waitForTimeout(600);
    let f = await domFields(page);
    const desc = (fs: Field[]) => fs.map((i) => `${i.autocomplete || '-'}/${i.type}${i.inForm ? '/form' : ''}`).join(', ');
    check('sign in: an email input marked "username"', f.some((i) => i.autocomplete === 'username' && i.inForm), desc(f));
    check('sign in: a password input marked "current-password"', f.some((i) => i.autocomplete === 'current-password' && i.type === 'password' && i.inForm));
    await saveScreenshot(page, 'a10-signin');

    // Sign-up form: the password must read as a NEW password.
    await page.keyboard.press('Escape');
    await semantics(page);
    await page.getByRole('button', { name: 'Sign up' }).click({ timeout: 5_000 });
    await page.waitForTimeout(1_200);
    check('the sign-up form opened', (await page.getByText('Create your account').count()) > 0);
    await page.getByRole('textbox', { name: 'Password', exact: true }).click({ timeout: 5_000 });
    await page.waitForTimeout(600);
    f = await domFields(page);
    check('sign up: password inputs marked "new-password"', f.some((i) => i.autocomplete === 'new-password' && i.inForm), desc(f));
    await page.getByRole('button', { name: 'Sign in' }).click({ timeout: 5_000 });
    await page.waitForTimeout(1_200);

    // A real sign-in still works with the group in place (from a fresh page, field focused).
    await hydratePage(page);
    await loginAs(page);
    const stillOnLogin = await page.getByText('Welcome back').count().catch(() => 0);
    check('signing in still reaches the dashboard', stillOnLogin === 0);
    await saveScreenshot(page, 'a10-after-login');
  } catch (err) {
    ok = false;
    checks.push(`Exception: ${(err as Error).message.split('\n')[0]}`);
  } finally {
    await browser.close();
  }
  const details = checks.join(' | ');
  console.log(`[${id}] ${ok ? 'PASS' : 'FAIL'} (${Date.now() - start}ms)`);
  return { id, name, layer: 2, status: ok ? 'pass' : 'fail', duration_ms: Date.now() - start, details };
}
