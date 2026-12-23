import { chromium, type Page } from 'playwright';
import { recorder, sees, semantics, hydratePage } from '../lib/playwright-helpers.ts';
import { field, freshBrowser, openProfile, qaLocale, signIn, tap } from './i1.ts';
import type { ScenarioResult } from '../run.ts';

// I2 — i18n-signin-01
// The language button on the sign-in screen: a menu of every shipped language, usable by keyboard;
// the pick survives a reload, carries over into the signed-in app, and beats a saved choice.

export async function runI2(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'i18n-signin-01';
  const name = 'I2: language picked on the sign-in screen carries over after login and replaces the saved one';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let page: Page | undefined;
  const menuItem = (p: Page, language: string) => p.getByRole('radio', { name: language });

  try {
    await db.set(null);
    page = await freshBrowser(browser, 'en-US');
    need('starts in English', await sees(page, 'Welcome back'));
    await tap(page, /English/);
    need('the menu lists each language by its own name',
      (await menuItem(page, 'Español').count()) === 1 && (await menuItem(page, 'English').count()) === 1);
    need('the current language is marked', (await menuItem(page, 'English').getAttribute('aria-checked')) === 'true');
    await shot(page, 'i2-menu-open');
    await menuItem(page, 'Español').click();
    need('the screen switches at once', (await sees(page, 'Qué gusto verte')) && (await field(page, 'Correo electrónico')));
    need('nothing is written before sign-in', (await db.get()) === null);

    await hydratePage(page);
    await semantics(page);
    need('the pick survives a reload', await sees(page, 'Qué gusto verte'));
    await signIn(page);
    need('after login the pick is saved', (await db.becomes('es')) === 'es');
    await openProfile(page);
    need('and applied in the app', await sees(page, 'Idioma de la app'));
    await page.context().close();

    // ── A click on the sign-in screen beats the saved choice ──
    page = await freshBrowser(browser, 'es-MX');
    // Keyboard only: Tab to the button, Enter opens, arrows move to English, Enter picks.
    const focused = () => page!.evaluate(() => {
      const el = document.activeElement as HTMLElement | null;
      // The page itself can hold focus: only a button or menu choice counts.
      const node = el?.getAttribute('role') ? el : null;
      return (node?.getAttribute('aria-label') ?? node?.innerText ?? '').trim();
    });
    const tabTo = async (name: RegExp, key: string) => {
      for (let i = 0; i < 12; i++) {
        if (name.test(await focused())) return true;
        await page!.keyboard.press(key);
        await page!.waitForTimeout(300);
      }
      return false;
    };
    need('the language button is reachable with Tab', await tabTo(/^Español$/, 'Tab'), await focused());
    await page.keyboard.press('Enter');
    await page.waitForTimeout(1_000);
    need('arrows reach English in the menu', await tabTo(/^English$/, 'ArrowDown'), await focused());
    await page.keyboard.press('Enter');
    need('English picked with the keyboard', await sees(page, 'Welcome back'));
    await signIn(page);
    need('it replaces the saved choice', (await db.becomes('en')) === 'en');
    await openProfile(page);
    need('and the app stays English', await sees(page, 'App language'));
    status = 'pass';
  } catch (err) {
    notes.push(`ERROR: ${(err as Error).message.split('\n')[0]}`);
    if (page && !page.isClosed()) await shot(page, 'i2-failure').catch(() => {});
  } finally {
    await db.set(null);
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details: notes.join(' | '), artifacts };
}
