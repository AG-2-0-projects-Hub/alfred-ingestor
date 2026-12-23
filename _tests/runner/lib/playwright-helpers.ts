import { type Page } from 'playwright';
import { mkdir, writeFile } from "node:fs/promises";
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { env, stagingUrlWithBypass } from './env.ts';

const __dirname = dirname(fileURLToPath(import.meta.url));
export const REPORTS_DIR = resolve(__dirname, '../../reports');

// Fixed viewport all Layer 2 scenarios use. Coordinate fractions below are
// calibrated for this size — change them together if the viewport changes.
export const VP = { width: 1440, height: 900 } as const;

// Dashboard — AppBar trailing area (wide viewport, TextButton.icon "Logout")
export const DASHBOARD = {
  logoutX:       0.93,
  logoutY:       0.035,
  // Empty-state "Add Your First Property" FilledButton (centred in body)
  addPropertyX:  0.5,
  addPropertyY:  0.58,
  // Top-bar "Settings" gear icon (2026-09-19) -- sits between Profile and
  // the "?" host-guide icon. Measured from a real 1440x900 screenshot.
  settingsIconX: 0.830,
  settingsIconY: 0.031,
} as const;

// First property card in the grid (top-left slot), wide viewport. Measured
// from a real 1440x900 screenshot with a single card present.
export const CARD1 = {
  // Anywhere on the photo/body -- not the action buttons below.
  bodyX:     0.110,
  bodyY:     0.267,
  guestX:    0.057,
  detailsX:  0.117,
  actionsY:  0.601,
} as const;

// Standard Material AppBar back-arrow (top-left leading icon) -- same
// position on every screen that uses a plain AppBar(leading: BackButton()).
export const APPBAR = {
  backX: 0.0194,
  backY: 0.0311,
} as const;

// Opens the staging URL (with Vercel bypass if configured) and waits for Flutter
// web hydration. Call this once per test before any interaction.
export async function hydratePage(page: Page, path = ''): Promise<void> {
  const url = stagingUrlWithBypass(path);
  await page.goto(url, { waitUntil: 'networkidle', timeout: 60_000 });
  await page.waitForTimeout(6_000);
}

// Signs in with the keyboard, so no screen position matters: the email field has the focus when
// the page opens, Tab goes to the password, Enter sends. Assumes the auth screen is showing.
export async function typeSignIn(page: Page, email: string, password: string): Promise<void> {
  // Typed keys are lost until Flutter's hidden input has the focus (seen on a busy computer).
  const focused = (type: 'text' | 'password', timeout = 15_000) => page.waitForFunction((t) => {
    const el = document.activeElement as HTMLInputElement | null;
    return el?.tagName === 'INPUT' && (el.type === 'password') === (t === 'password');
  }, type, { timeout });

  // After a language menu or a button the focus is elsewhere: Tab to the field.
  for (let i = 0; i < 8; i++) {
    if (await focused('text', i ? 1_000 : 5_000).then(() => true, () => false)) break;
    await page.keyboard.press('Tab');
  }
  await focused('text');
  await page.waitForTimeout(400);
  await page.keyboard.type(email, { delay: 30 });
  await page.keyboard.press('Tab');
  await focused('password');
  await page.waitForTimeout(400);
  await page.keyboard.type(password, { delay: 30 });
  await page.keyboard.press('Enter');
}

export async function loginAs(
  page: Page,
  email: string = env.testHostEmail,
  password: string = env.testHostPassword,
): Promise<void> {
  await typeSignIn(page, email, password);
  await page.waitForTimeout(6_000); // wait for dashboard to hydrate
}

// Every home's row (state, setup action, the ⋮ menu) is on the Properties tab (R3); Home has its
// cards (R1). Either language.
export async function openProperties(page: Page): Promise<void> {
  await semantics(page);
  await page.getByRole('button', { name: /^(Properties|Propiedades)$/ }).last().click();
  await page.waitForTimeout(1_200);
}

// Clicks "+ Add property" on the Properties tab. By its name in the semantics tree, not by
// position: positions moved more than once (B3b, R0, R3). The empty-state
// "Add Your First Property" button only exists on an account with zero properties, which the QA
// account no longer is (it owns the isolated QA property several scenarios depend on).
export async function openAddPropertyFromDashboard(page: Page): Promise<void> {
  await openProperties(page);
  await page.getByRole('button', { name: /Add property|Agregar propiedad/i }).last().click();
  await page.waitForTimeout(2_000);
}

// The first ready home's ⋮ menu -> "Guest link". Opens the New Guest Link form.
export async function tapFirstCardGuest(page: Page): Promise<void> {
  await openProperties(page);
  await page.getByRole('button', { name: /^(More options|Más opciones): / }).first().click();
  await page.waitForTimeout(800);
  await page.getByRole('menuitem', { name: /^(Guest link|Link para tu huésped)$/ }).click();
  await page.waitForTimeout(2_500);
}

// Taps the first property row (opens its details).
export async function tapFirstCardBody(page: Page): Promise<void> {
  await openProperties(page);
  await page.getByRole('button', { name: /^(Open|Abrir) .+\. / }).first().click();
  await page.waitForTimeout(1_500);
}

// "Open" on the first Home card: its chats and "New Guest Link" popup (2026-12-20). Either language.
export async function openFirstHomeCard(page: Page): Promise<void> {
  await semantics(page);
  await page.getByRole('button', { name: /^(Open|Abrir) (?!the chat|el chat)/ }).first().click();
  await page.waitForTimeout(1_500);
}

// A home's page (R4; was the details drawer): the row on the Properties tab, by home name or the
// first one. Either language.
export async function openPropertyPage(page: Page, home?: string): Promise<void> {
  await openProperties(page);
  const name = home
    ? new RegExp(`^(Open|Abrir) ${home.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\. `)
    : /^(Open|Abrir) .+\. /;
  await page.getByRole('button', { name }).first().click();
  await page.waitForTimeout(1_500);
}

// Saves a full-page screenshot to the reports dir and returns its path.
export async function saveScreenshot(page: Page, label: string): Promise<string> {
  await mkdir(REPORTS_DIR, { recursive: true });
  const path = resolve(REPORTS_DIR, `${label}-${Date.now()}.png`);
  await page.screenshot({ path, fullPage: true });
  return path;
}

// Flutter renders to a canvas; its semantics tree (role/name per widget) is created on demand.
export async function semantics(page: Page): Promise<void> {
  await page.evaluate(() => (document.querySelector("flt-semantics-placeholder") as HTMLElement | null)?.click());
  await page.waitForTimeout(1_000);
}

export const screenText = (page: Page): Promise<string> =>
  page.evaluate(() =>
    Array.from(document.querySelectorAll("flt-semantics"))
      .map((e) => (e.getAttribute("aria-label") ?? "") + " " + ((e as HTMLElement).innerText ?? ""))
      .join(" ")
      .replace(/\s+/g, " "));

// Waits up to [ms] for [text] to be on screen.
export async function sees(page: Page, text: string | RegExp, ms = 10_000): Promise<boolean> {
  for (let waited = 0; waited <= ms; waited += 500) {
    const all = await screenText(page);
    if (typeof text === "string" ? all.includes(text) : text.test(all)) return true;
    await page.waitForTimeout(500);
  }
  return false;
}

// The host app's frame (R0, 2026-12-18): four tabs in a bottom bar (< 900 px) or a left sidebar
// (>= 900 px). The Profile tab (R6) has the host's block on top (it opens "Your profile") and the
// rows Settings, Appearance, Help and Account, each opening its own window.
// Tabs are found by their name in the semantics tree, so they work at any width.
export type ShellLang = 'en' | 'es';
const TAB_NAMES = {
  en: { home: 'Home', chats: 'Chats', properties: 'Properties', profile: 'Profile' },
  es: { home: 'Inicio', chats: 'Chats', properties: 'Propiedades', profile: 'Perfil' },
} as const;
// Each name is the start of the row's accessible name (a row may add a status under it).
const ROW_NAMES = {
  en: { profile: /Edit profile/, settings: /^Settings/, appearance: /^Appearance/, help: /^Help/, account: /^Account/, logout: 'Logout', close: 'Close' },
  es: { profile: /Editar perfil/, settings: /^Ajustes/, appearance: /^Apariencia/, help: /^Ayuda/, account: /^Cuenta/, logout: 'Cerrar sesión', close: 'Cerrar' },
} as const;
export type ProfileSection = 'profile' | 'settings' | 'appearance' | 'help' | 'account';

// The left edge of the content: 240 px of sidebar at >= 900 px wide, none below.
export const contentLeft = (page: Page): number => ((page.viewportSize() ?? VP).width >= 900 ? 240 : 0);

export async function openTab(page: Page, tab: keyof typeof TAB_NAMES.en, lang: ShellLang = 'en'): Promise<void> {
  await semantics(page);
  await page.getByRole('button', { name: TAB_NAMES[lang][tab], exact: true }).last().click();
  await page.waitForTimeout(1_200);
}

// Opens one of the Profile tab's windows.
export async function openProfileSection(page: Page, section: ProfileSection, lang: ShellLang = 'en'): Promise<void> {
  await openTab(page, 'profile', lang);
  await page.getByRole('button', { name: ROW_NAMES[lang][section] }).last().click();
  await page.waitForTimeout(1_500);
}

// The ✕ of the window on top.
export async function closeWindow(page: Page, lang: ShellLang = 'en'): Promise<void> {
  await page.getByRole('button', { name: ROW_NAMES[lang].close, exact: true }).last().click();
  await page.waitForTimeout(900);
}

// Logout: Account on the Profile tab, then "Logout".
export async function signOut(page: Page, lang: ShellLang = 'en'): Promise<void> {
  await openProfileSection(page, 'account', lang);
  await page.getByRole('button', { name: ROW_NAMES[lang].logout, exact: true }).last().click();
  await page.waitForTimeout(1_500);
}

// The QA host over the API, for setting up and checking data. Never log what it returns raw.
export async function qaHost() {
  const auth = await fetch(env.supabaseUrl + "/auth/v1/token?grant_type=password", {
    method: "POST",
    headers: { apikey: env.supabaseAnonKey, "Content-Type": "application/json" },
    body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
  });
  if (!auth.ok) throw new Error("QA host sign-in failed: " + auth.status);
  const token = ((await auth.json()) as { access_token: string }).access_token;
  const H = { apikey: env.supabaseAnonKey, Authorization: "Bearer " + token, "Content-Type": "application/json" };
  const rest = (path: string, method = "GET", body?: object) =>
    fetch(env.supabaseUrl + "/rest/v1/" + path, { method, headers: H, body: body && JSON.stringify(body) });
  const api = (path: string, body: object) =>
    fetch(env.stagingBackend.replace(/\/$/, "") + path, { method: "POST", headers: H, body: JSON.stringify(body) });
  return { rest, api };
}

// The pass/fail bookkeeping a UI scenario needs: need() for checks, shot() for evidence.
// SHOTS_DIR=… also writes the screenshots there.
export function recorder() {
  const notes: string[] = [];
  const artifacts: Record<string, string> = {};
  const need = (label: string, ok: boolean, extra = "") => {
    const line = label + ": " + (ok ? "PASS" : "FAIL") + (extra ? " (" + extra + ")" : "");
    notes.push(line);
    if (!ok) throw new Error(line);
  };
  const shot = async (page: Page, label: string) => {
    const png = await page.screenshot();
    artifacts[label] = png.toString("base64");
    const dir = process.env.SHOTS_DIR;
    if (!dir) return;
    await mkdir(dir, { recursive: true });
    await writeFile(resolve(dir, label + ".png"), png);
  };
  return { notes, artifacts, need, shot };
}

/** One finger, moved slowly from (x, y) by dy, resting before it lifts (no fling). Needs a hasTouch context. */
export async function fingerDrag(page: Page, o: { x: number; y: number; dy: number; steps?: number }): Promise<void> {
  const cdp = await page.context().newCDPSession(page);
  const at = (y: number) => [{ x: o.x, y }];
  const steps = o.steps ?? 30;
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: at(o.y) });
  for (let i = 1; i <= steps; i++) {
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: at(o.y + (o.dy * i) / steps) });
    await page.waitForTimeout(16);
  }
  await page.waitForTimeout(120);
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await cdp.detach();
  await page.waitForTimeout(600);
}

/**
 * Presses a button of a floating tip. Since Flutter 3.50 the accessibility tree keeps a tip's old place
 * for a while after the page scrolled under it (on screen it is right), so wait for the real one.
 */
export async function pressTip(page: Page, name: string, ms = 12_000): Promise<void> {
  const button = page.getByRole('button', { name, exact: true }).last();
  const vp = page.viewportSize() ?? VP;
  for (const end = Date.now() + ms; ; ) {
    const b = await button.boundingBox({ timeout: 2_000 }).catch(() => null);
    if (b && b.y >= 0 && b.y + b.height <= vp.height) return page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
    if (Date.now() > end) throw new Error(`tip button "${name}" is not on screen (${JSON.stringify(b)})`);
    // Any change of layout makes Flutter send the places again.
    await page.setViewportSize({ width: vp.width, height: vp.height - 1 });
    await page.waitForTimeout(300);
    await page.setViewportSize(vp);
    await page.waitForTimeout(500);
  }
}
