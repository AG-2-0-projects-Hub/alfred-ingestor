import { chromium, type Browser, type Page } from 'playwright';
import { env } from '../lib/env.ts';
import { hydratePage, loginAs, openProfileDialog, openTab, recorder, screenText, sees, semantics, signOut, tapFirstCardGuest, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// I1 — i18n-profile-01
// The app's language: the browser decides until the host has a saved one (es-* -> Spanish, anything
// else -> English); the Profile section switches the whole app at once; the choice survives a reload
// and follows the host to another browser. Ground truth: host_profiles.ui_locale over REST and the
// names in the accessibility tree. Uses the QA host and leaves its ui_locale null.

// The QA host's own ui_locale, read and written over REST (RLS: owner only).
export async function qaLocale() {
  const res = await fetch(env.supabaseUrl + '/auth/v1/token?grant_type=password', {
    method: 'POST',
    headers: { apikey: env.supabaseAnonKey, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
  });
  if (!res.ok) throw new Error('QA host sign-in failed: ' + res.status);
  const { access_token, user } = (await res.json()) as { access_token: string; user: { id: string } };
  const url = `${env.supabaseUrl}/rest/v1/host_profiles?id=eq.${user.id}`;
  const headers = { apikey: env.supabaseAnonKey, Authorization: 'Bearer ' + access_token, 'Content-Type': 'application/json' };
  const get = async () => {
    const r = await fetch(url + '&select=ui_locale', { headers });
    return ((await r.json()) as { ui_locale: string | null }[])[0]?.ui_locale ?? null;
  };
  const set = async (value: string | null) => {
    const r = await fetch(url, { method: 'PATCH', headers, body: JSON.stringify({ ui_locale: value }) });
    if (!r.ok) throw new Error('could not set ui_locale: ' + r.status);
  };
  // The app writes in the background: wait for the row, then report what it holds.
  const becomes = async (value: string) => {
    for (let i = 0; i < 20 && (await get()) !== value; i++) await new Promise((ok) => setTimeout(ok, 500));
    return get();
  };
  return { get, set, becomes };
}

// A new browser profile (empty storage) with the given browser language, on the app.
export async function freshBrowser(browser: Browser, locale: string): Promise<Page> {
  const page = await (await browser.newContext({ viewport: VP, locale })).newPage();
  await hydratePage(page);
  await semantics(page);
  return page;
}

export const field = async (page: Page, name: string) => (await page.getByRole('textbox', { name }).count()) > 0;

export const tap = async (page: Page, name: string | RegExp) => {
  await page.getByRole('button', { name, exact: typeof name === 'string' }).last().click();
  await page.waitForTimeout(1_200);
};

export const signIn = async (page: Page) => {
  await loginAs(page);
  await semantics(page);
};

// The language segments in the Profile dialog, which scrolls: bring them into view first.
export async function pickInProfile(page: Page, language: 'Español' | 'English') {
  const segment = page.locator('flt-semantics').filter({ hasText: new RegExp(`^${language}$`) }).last();
  await segment.click();
  await page.waitForTimeout(1_500);
}

export const openProfile = async (page: Page) => {
  await semantics(page);
  // R0 shell: Profile tab > "Edit profile"; the tab and row are named in the app's language.
  const es = (await page.getByRole('button', { name: 'Perfil', exact: true }).count()) > 0;
  await openProfileDialog(page, es ? 'es' : 'en');
  await page.mouse.move(VP.width / 2, VP.height / 2);
  await page.mouse.wheel(0, 5_000);
  await page.waitForTimeout(800);
};

export async function runI1(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'i18n-profile-01';
  const name = 'I1: app language from the browser, switched in Profile, kept across reload, sign-out and browsers';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let page: Page | undefined;

  try {
    await db.set(null);

    // ── Spanish browser, nothing saved ──
    page = await freshBrowser(browser, 'es-MX');
    for (const text of ['Qué gusto verte', 'Inicia sesión para administrar tus propiedades', '¿Olvidaste tu contraseña?', 'Iniciar sesión']) {
      need(`es-MX sign-in shows "${text}"`, await sees(page, text));
    }
    need('the fields are labelled in Spanish', (await field(page, 'Correo electrónico')) && (await field(page, 'Contraseña')));
    await shot(page, 'i1-signin-es');
    // The other sign-in states, without creating anything.
    await tap(page, 'Regístrate');
    need('sign-up form in Spanish', (await sees(page, 'Crea tu cuenta')) && (await field(page, 'Confirma tu contraseña')));
    await tap(page, 'Crear cuenta');
    need('empty sign-up shows the Spanish error', await sees(page, 'Escribe tu correo y tu contraseña.'));
    await tap(page, 'Inicia sesión');
    await tap(page, '¿Olvidaste tu contraseña?');
    need('reset form in Spanish', (await sees(page, 'Restablece tu contraseña')) && (await sees(page, 'Mandar enlace')));
    await tap(page, 'Volver a iniciar sesión');
    await signIn(page);
    need('first sign-in saves the browser language', (await db.becomes('es')) === 'es');

    // ── Profile switch: at once, and Material's own texts with it ──
    await openProfile(page);
    need('Profile section in Spanish', (await sees(page, 'Idioma de la app')) && (await sees(page, 'Tus alertas también llegan en este idioma.')));
    await shot(page, 'i1-profile-es');
    await pickInProfile(page, 'English');
    need('the section changes without Save', await sees(page, 'App language'));
    need('the pick is saved', (await db.becomes('en')) === 'en');
    await pickInProfile(page, 'Español');
    need('and back to Spanish', (await db.becomes('es')) === 'es' && (await sees(page, 'Idioma de la app')));
    await tap(page, 'Cancel');
    await page.waitForTimeout(1_000);
    await openTab(page, 'home', 'es');
    await tapFirstCardGuest(page);
    // The date fields are pick-only; a tap on one opens Material's range calendar.
    const checkIn = await page.getByRole('textbox', { name: /^Check-in/ }).first().boundingBox();
    if (!checkIn) throw new Error('no check-in field on the New Guest Link form');
    await page.mouse.click(checkIn.x + checkIn.width / 2, checkIn.y + checkIn.height / 2);
    await page.waitForTimeout(1_500);
    need('the date picker (Material) is in Spanish', await sees(page, /Guardar|Fecha de inicio|Seleccionar/), (await screenText(page)).slice(0, 200));
    await shot(page, 'i1-datepicker-es');

    // ── Reload, then sign out: still Spanish ──
    await hydratePage(page);
    await openProfile(page);
    need('survives a reload', await sees(page, 'Idioma de la app'));
    await tap(page, 'Cancel');
    await page.waitForTimeout(1_000);
    await signOut(page, 'es');
    await page.waitForTimeout(2_000);
    need('signed out, the sign-in screen stays Spanish', await sees(page, 'Qué gusto verte'));
    await page.context().close();

    // ── Another browser, English: the saved choice wins after sign-in ──
    page = await freshBrowser(browser, 'en-US');
    need('en-US sign-in screen is English', await sees(page, 'Welcome back'));
    await signIn(page);
    await openProfile(page);
    need('the saved Spanish is applied on a new browser', await sees(page, 'Idioma de la app'));
    need('and the row was not rewritten', (await db.get()) === 'es');
    await page.context().close();

    // ── A language we don't ship ──
    await db.set(null);
    page = await freshBrowser(browser, 'fr-FR');
    need('fr-FR sign-in screen is English', (await sees(page, 'Welcome back')) && (await sees(page, 'Sign In')));
    await shot(page, 'i1-signin-fr');
    status = 'pass';
  } catch (err) {
    notes.push(`ERROR: ${(err as Error).message.split('\n')[0]}`);
    if (page && !page.isClosed()) await shot(page, 'i1-failure').catch(() => {});
  } finally {
    await db.set(null);
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details: notes.join(' | '), artifacts };
}
