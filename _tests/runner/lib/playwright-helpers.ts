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

// Auth screen — right-column form layout
export const AUTH = {
  x:          0.75,
  emailY:     0.46,
  passwordY:  0.515,
  submitY:    0.60,
} as const;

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

// Add-property screen — single-column centred form (maxWidth 760px)
export const ADD_PROPERTY = {
  x:          0.5,
  urlY:       0.23,   // Airbnb URL TextField
  dropZoneY:  0.875,  // DropZone widget centre, unscrolled (was 0.39 before the Gold/Also-helps tips cards pushed it down; re-measured 2026-10-01)
  ingestY:    0.59,   // INGEST NOW button
} as const;

// Opens the staging URL (with Vercel bypass if configured) and waits for Flutter
// web hydration. Call this once per test before any interaction.
export async function hydratePage(page: Page, path = ''): Promise<void> {
  const url = stagingUrlWithBypass(path);
  await page.goto(url, { waitUntil: 'networkidle', timeout: 60_000 });
  await page.waitForTimeout(6_000);
}

// Fills in email + password on the auth screen and clicks Sign In.
// Assumes the page is already on the auth screen (call hydratePage first).
export async function loginAs(
  page: Page,
  email: string = env.testHostEmail,
  password: string = env.testHostPassword,
): Promise<void> {
  const vp = page.viewportSize() ?? VP;
  const x = vp.width * AUTH.x;

  await page.mouse.click(x, vp.height * AUTH.emailY);
  await page.waitForTimeout(400);
  await page.keyboard.type(email, { delay: 30 });

  await page.mouse.click(x, vp.height * AUTH.passwordY);
  await page.waitForTimeout(400);
  await page.keyboard.type(password, { delay: 30 });

  await page.mouse.click(x, vp.height * AUTH.submitY);
  await page.waitForTimeout(6_000); // wait for dashboard to hydrate
}

// The full property cards ("+ Guest", "Details") are on the Properties tab; Home has the short
// ones (R1). Either language.
export async function openProperties(page: Page): Promise<void> {
  await semantics(page);
  await page.getByRole('button', { name: /^(Properties|Propiedades)$/ }).last().click();
  await page.waitForTimeout(1_200);
}

// Clicks the dashboard's "Add Property" tile (the tile after the last real property card). By its
// name in the semantics tree, not by position: B3b put a "New guest link" row above the grid, which
// moved every card, so the old count-based coordinates no longer land (2026-12-09). The empty-state
// "Add Your First Property" button only exists on an account with zero properties, which the QA
// account no longer is (it owns the isolated QA property several scenarios depend on).
export async function openAddPropertyFromDashboard(page: Page): Promise<void> {
  await openProperties(page);
  await page.getByRole('button', { name: /Add Property/ }).last().click();
  await page.waitForTimeout(2_000);
}

// The first property card's "+ Guest" button, found by name (B3b moved the cards down, so the
// CARD1 coordinates no longer land). Opens the New Guest Link form.
export async function tapFirstCardGuest(page: Page): Promise<void> {
  await openProperties(page);
  await page.getByRole('button', { name: '+ Guest' }).first().click();
  await page.waitForTimeout(2_500);
}

// Taps the first property card's body (opens its details since 2026-12-20). Found relative to its "+ Guest" button:
// the body is the card above that row.
export async function tapFirstCardBody(page: Page): Promise<void> {
  await openProperties(page);
  const box = await page.getByRole('button', { name: '+ Guest' }).first().boundingBox();
  if (!box) throw new Error('no "+ Guest" button on the dashboard');
  await page.mouse.click(box.x + box.width / 2, box.y - 120);
  await page.waitForTimeout(1_500);
}

// "Open" on the first Home card: its chats and "New Guest Link" popup (2026-12-20). Either language.
export async function openFirstHomeCard(page: Page): Promise<void> {
  await semantics(page);
  await page.getByRole('button', { name: /^(Open|Abrir) (?!the chat|el chat)/ }).first().click();
  await page.waitForTimeout(1_500);
}

// Profile dialog: "Phone alerts" (2026-12-07) sits above Telegram and Email. Scroll past it so the
// click points below are back where they were measured. 146 px = that section's height in headless
// Chromium, where notifications always read as blocked. Goes to the top first, so it can be repeated
// after the dialog has scrolled itself (it does after Connect Telegram and an email-alert request).
export async function scrollPastPhoneAlerts(page: Page): Promise<void> {
  const vp = page.viewportSize() ?? VP;
  await page.mouse.move(vp.width / 2, vp.height / 2);
  await page.mouse.wheel(0, -5000);
  await page.waitForTimeout(500);
  await page.mouse.wheel(0, 146);
  await page.waitForTimeout(800);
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
// (>= 900 px); Logout, Settings, the guide and the Profile editor are rows of the Profile tab.
// Tabs are found by their name in the semantics tree, so they work at any width.
export type ShellLang = 'en' | 'es';
const TAB_NAMES = {
  en: { home: 'Home', chats: 'Chats', properties: 'Properties', profile: 'Profile' },
  es: { home: 'Inicio', chats: 'Chats', properties: 'Propiedades', profile: 'Perfil' },
} as const;
const ROW_NAMES = {
  en: { edit: 'Edit profile', settings: 'Settings', logout: 'Logout' },
  es: { edit: 'Editar perfil', settings: 'Ajustes', logout: 'Cerrar sesión' },
} as const;

// The left edge of the content: 240 px of sidebar at >= 900 px wide, none below.
export const contentLeft = (page: Page): number => ((page.viewportSize() ?? VP).width >= 900 ? 240 : 0);

export async function openTab(page: Page, tab: keyof typeof TAB_NAMES.en, lang: ShellLang = 'en'): Promise<void> {
  await semantics(page);
  await page.getByRole('button', { name: TAB_NAMES[lang][tab], exact: true }).last().click();
  await page.waitForTimeout(1_200);
}

async function profileRow(page: Page, row: keyof typeof ROW_NAMES.en, lang: ShellLang): Promise<void> {
  await openTab(page, 'profile', lang);
  await page.getByRole('button', { name: ROW_NAMES[lang][row], exact: true }).last().click();
  await page.waitForTimeout(1_500);
}

// The Profile editor dialog (was the top bar's Profile icon).
export const openProfileDialog = (page: Page, lang: ShellLang = 'en') => profileRow(page, 'edit', lang);
// The Settings dialog (was the top bar's gear).
export const openSettingsDialog = (page: Page, lang: ShellLang = 'en') => profileRow(page, 'settings', lang);
// Logout (was the top bar's Logout button).
export const signOut = (page: Page, lang: ShellLang = 'en') => profileRow(page, 'logout', lang);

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
