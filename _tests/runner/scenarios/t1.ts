import { chromium, type BrowserContext, type Page, type Route } from 'playwright';
import { hydratePage, loginAs, recorder, semantics, VP, openTab } from '../lib/playwright-helpers.ts';
import { stagingUrlWithBypass } from '../lib/env.ts';
import type { ScenarioResult } from '../run.ts';

// T1 — theme-brand-01
// Layer 2 (Playwright). The brand theme, measured from the rendered pixels (Flutter draws to a
// canvas, so there is no CSS to read):
//   - a first visit is dark, even when the device prefers light; a saved light choice is kept;
//   - the walkthrough's target button has a gold ring that pulses, and stands still under
//     reduced motion;
//   - muted text reads at 4.5:1 or better on three screens, in both themes;
//   - ... and on four loads of the dashboard in each theme (its background spots move on every load, B3c).
// The dashboard's tables are faked in the browser, so no staging data is written.

const PID = '00000000-0000-4000-8000-0000000000a1';
const GOLD = [244, 182, 76];

const json = (route: Route, body: unknown, status = 200) =>
  route.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

type Box = { x: number; y: number; width: number; height: number };

// Reads a PNG's pixels with the browser's own decoder. A string on purpose: tsx rewrites named
// functions in a way the browser can't run.
const PIXELS = `async (b64) => {
  const img = new Image();
  img.src = 'data:image/png;base64,' + b64;
  await img.decode();
  const c = document.createElement('canvas');
  c.width = img.width; c.height = img.height;
  const g = c.getContext('2d', { willReadFrequently: true });
  g.drawImage(img, 0, 0);
  return Array.from(g.getImageData(0, 0, c.width, c.height).data);
}`;

async function pixels(page: Page, clip: Box): Promise<number[][]> {
  const png = (await page.screenshot({ clip })).toString('base64');
  const data = (await page.evaluate(`(${PIXELS})(${JSON.stringify(png)})`)) as number[];
  const out: number[][] = [];
  for (let i = 0; i < data.length; i += 4) out.push([data[i], data[i + 1], data[i + 2]]);
  return out;
}

const luminance = ([r, g, b]: number[]) => {
  const [R, G, B] = [r, g, b].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; });
  return 0.2126 * R + 0.7152 * G + 0.0722 * B;
};
const ratio = (a: number, b: number) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
const near = (p: number[], c: number[], tolerance: number) => p.every((v, i) => Math.abs(v - c[i]) <= tolerance);

// Contrast of the text inside a box that holds only that text: the background is the median pixel
// (letters cover well under half of it), the ink is the pixel furthest from it, i.e. the solid core
// of a letter. Anything in between is the smoothed edge of small type, not its colour.
async function textContrast(page: Page, box: Box): Promise<number> {
  const lum = (await pixels(page, box)).map(luminance).sort((a, b) => a - b);
  const background = lum[Math.floor(lum.length / 2)];
  return ratio(background < 0.2 ? lum[lum.length - 1] : lum[0], background);
}

// The smallest on-screen node carrying this text.
async function textBox(page: Page, text: string): Promise<Box | null> {
  const found = page.getByText(text, { exact: false });
  let best: Box | null = null;
  for (let i = 0; i < (await found.count()); i++) {
    const b = await found.nth(i).boundingBox();
    if (b && b.width > 0 && (!best || b.width * b.height < best.width * best.height)) best = b;
  }
  return best;
}

async function fakeDashboard(ctx: BrowserContext) {
  await ctx.route('**/rest/v1/host_profiles**', (r) =>
    ['GET', 'OPTIONS'].includes(r.request().method()) ? r.fallback() : json(r, [], 201));
  await ctx.route(/\/rest\/v1\/(properties|guests|conversations)\?/, (r) => {
    const req = r.request();
    if (req.method() !== 'GET') return r.fallback();
    const rows = new URL(req.url()).pathname.endsWith('/properties')
      ? [{ id: PID, name: 'QA T1 Casa', status: 'Trained', airbnb_url: null, created_at: '2026-01-01T00:00:00Z',
        master_json: {}, file_fingerprints: {}, Conflict_status: null, ingest_heartbeat_at: null, scrape_retry: null, deleted_at: null }]
      : [];
    return json(r, req.headers()['accept']?.includes('pgrst.object') ? rows[0] ?? null : rows);
  });
}

export async function runT1(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'theme-brand-01';
  const name = 'T1: Dark first, gold walkthrough that rests under reduced motion, readable muted text';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const setTheme = (ctx: BrowserContext, theme: string) =>
    ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"')` });

  // A corner of the page with nothing on it but background.
  const pageLuminance = async (p: Page) =>
    luminance((await pixels(p, { x: VP.width - 40, y: 40, width: 1, height: 1 }))[0]);

  const checkText = async (p: Page, label: string, text: string) => {
    const box = await textBox(p, text);
    need(`${label}: found "${text}"`, !!box);
    const value = await textContrast(p, box!);
    need(`${label}: muted text at least 4.5:1`, value >= 4.5, value.toFixed(2));
  };

  try {
    // ── First visit, on a device that prefers light ──
    const fresh = await browser.newContext({ viewport: VP, colorScheme: 'light' });
    page = await fresh.newPage();
    await hydratePage(page);
    await shot(page, 'first-visit');
    const first = await pageLuminance(page);
    need('first visit is dark', first < 0.05, first.toFixed(3));
    await semantics(page);
    const signIn = (await page.getByRole('button', { name: /^Sign In$/i }).first().boundingBox())!;
    const fill = (await pixels(page, { x: signIn.x + 20, y: signIn.y + signIn.height / 2, width: 1, height: 1 }))[0];
    need('the main button is gold', near(fill, GOLD, 8), fill.join(','));
    await checkText(page, 'sign-in dark', 'Sign in to manage your properties');

    // ── A saved light choice survives ──
    await setTheme(fresh, 'light');
    await page.reload({ waitUntil: 'networkidle' });
    await page.waitForTimeout(5_000);
    const light = await pageLuminance(page);
    need('a saved light choice is kept', light > 0.6, light.toFixed(3));
    await semantics(page);
    await checkText(page, 'sign-in light', 'Sign in to manage your properties');
    await fresh.close();

    // ── Signed in once; each variant below reuses the session ──
    const login = await browser.newContext({ viewport: VP });
    page = await login.newPage();
    await hydratePage(page);
    await loginAs(page);
    const session = await login.storageState();
    await login.close();

    for (const v of [
      { label: 'dark', theme: 'dark', reducedMotion: 'no-preference' as const },
      { label: 'light', theme: 'light', reducedMotion: 'no-preference' as const },
      { label: 'reduced motion', theme: 'dark', reducedMotion: 'reduce' as const },
    ]) {
      const ctx = await browser.newContext({ viewport: VP, storageState: session, reducedMotion: v.reducedMotion });
      await setTheme(ctx, v.theme);
      await fakeDashboard(ctx);
      page = await ctx.newPage();
      await hydratePage(page);
      await semantics(page);
      await shot(page, `dashboard-${v.label.replace(' ', '-')}`);
      await checkText(page, `dashboard ${v.label}`, 'All quiet.');
      // The background's spots land somewhere new on every load (B3c, light AND dark): a few more draws.
      if (v.reducedMotion !== 'reduce') {
        for (let load = 2; load <= 4; load++) {
          await page.reload({ waitUntil: 'networkidle' });
          await page.waitForTimeout(5_000);
          await semantics(page);
          await checkText(page, `dashboard ${v.label}, load ${load} (new random background)`, 'All quiet.');
        }
        await shot(page, `dashboard-${v.label}-load-4`);
      }

      await openTab(page, 'properties');
      await page.getByRole('button', { name: /^More options: / }).first().click();
      await page.waitForTimeout(800);
      await page.getByRole('menuitem', { name: 'Guest link', exact: true }).click();
      await page.waitForTimeout(2_500);
      const target = (await page.getByRole('button', { name: 'Create link' }).boundingBox())!;
      const around = { x: target.x - 18, y: target.y - 18, width: target.width + 36, height: target.height + 36 };
      await shot(page, `walkthrough-${v.label.replace(' ', '-')}`);
      const gold = (await pixels(page, around)).filter((p) => near(p, GOLD, 30)).length;
      // A 2 px ring all the way round the button.
      need(`walkthrough ${v.label}: gold ring on the target`, gold > target.width * 2, `${gold} gold pixels`);

      const frames: string[] = [];
      for (let i = 0; i < 4; i++) {
        frames.push((await page.screenshot({ clip: around })).toString('base64'));
        await page.waitForTimeout(370);
      }
      const distinct = new Set(frames).size;
      if (v.reducedMotion === 'reduce') need('reduced motion: the ring stands still', distinct === 1, `${distinct} different frames`);
      else need(`walkthrough ${v.label}: the ring pulses`, distinct > 1, `${distinct} different frames`);

      // The tip beside the dialog: muted text on frosted glass over a dimmed page.
      await checkText(page, `guest link ${v.label}`, 'filled in a test name');
      await ctx.close();
    }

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

// Allow running this scenario on its own: npx tsx scenarios/t1.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runT1().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
