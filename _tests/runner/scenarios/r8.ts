import { chromium, type BrowserContext, type Locator, type Page, type Route } from 'playwright';
import { fakeDashboard, type FakeProp } from '../lib/fake-dashboard.ts';
import { hydratePage, loginAs, openAddPropertyFromDashboard, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { GOLD, near, pixels, samplePoints, type Box } from '../lib/pixels.ts';
import { qaLocale } from './i1.ts';
import type { ScenarioResult } from '../run.ts';

// R8 — train-flow-01 (S8)
// Layer 2 (Playwright). The path from "+ Add property" to "Sebastian is ready": the form, the wait
// window, the steps on the page, stalled / partial / failed / offline, Stop, the leave question, the
// Trained and conflict windows, the questions and their payload, Spanish, both themes, 5 sizes.
// NOTHING REAL STARTS: the property row, /api/ingest, resume, cancel, resolve and the storage uploads
// are all answered in the browser; the realtime socket is closed so only the 8 s poll moves the run.
// The one real write is the QA host's ui_locale (reset at the end).

const PHONE = { width: 390, height: 844 };
const SMALL = { width: 360, height: 740 };
const LANDSCAPE = { width: 932, height: 340 };
const HOME: FakeProp = { id: '00000000-0000-4000-8000-0000000000e1', name: 'Casita Costa', status: 'Trained', master: true };
const AIRBNB = 'https://www.airbnb.com/rooms/123456';
const POLL = 9_500; // the app polls every 8 s

type Row = {
  status: string | null; files?: Record<string, { state: string; attempts?: number; error?: string }>;
  heartbeat?: string | null; scraped?: boolean; master?: unknown; retry?: unknown;
};
type Run = { row: Row | null; ingestPosts: Record<string, unknown>[]; resumePosts: number; cancelPosts: number; resolvePosts: Record<string, unknown>[]; failPoll: boolean; id: string };

const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET,POST,PATCH' };
const answer = (r: Route, body: unknown, status = 200) =>
  r.fulfill({ status, contentType: 'application/json', headers: cors, body: JSON.stringify(body) });
const fresh = () => new Date().toISOString();
const stale = () => new Date(Date.now() - 5 * 60_000).toISOString();

const luminance = ([r, g, b]: number[]) => {
  const c = (v: number) => (v / 255 <= 0.03928 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4);
  return 0.2126 * c(r) + 0.7152 * c(g) + 0.0722 * c(b);
};
async function contrast(page: Page, box: Box): Promise<number> {
  const lum = (await pixels(page, box)).map(luminance).sort((a, b) => a - b);
  const bg = lum[lum.length >> 1];
  const text = bg < 0.2 ? lum[lum.length - 1] : lum[0];
  return (Math.max(bg, text) + 0.05) / (Math.min(bg, text) + 0.05);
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

export async function runR8(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'train-flow-01';
  const name = 'R8: add a home and train — form, wait window, steps, stalled/partial/failed/offline, Stop, leave, done and questions windows, Spanish';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const before = await db.get();
  const browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };

  let session: Awaited<ReturnType<BrowserContext['storageState']>>;
  let run: Run = { row: null, ingestPosts: [], resumePosts: 0, cancelPosts: 0, resolvePosts: [], failPoll: false, id: '' };

  const rowOf = (r: Row) => ({
    id: run.id, name: 'Casita nueva', status: r.status, airbnb_url: AIRBNB, created_at: '2026-01-01T00:00:00Z',
    master_json: r.master ?? null, file_fingerprints: {}, ingest_files: r.files ?? {}, ingest_heartbeat_at: r.heartbeat ?? null,
    scraped_markdown: r.scraped ? '**Property Name:** Casita Costa en la playa\nA nice place.' : null,
    ingested_markdown: null, scrape_retry: r.retry ?? {}, guest_facing_name: null, deleted_at: null,
  });

  async function fakeRun(ctx: BrowserContext) {
    // Registered after fakeDashboard, so it answers first and falls back to it for the dashboard's own rows.
    await ctx.route(/\/rest\/v1\/properties\?/, async (r) => {
      const req = r.request();
      const url = new URL(req.url());
      const asked = url.searchParams.get('id')?.match(/^eq\.(.+)$/)?.[1];
      // Any other home (the dashboard's own) is answered by fakeDashboard.
      if (req.method() !== 'GET' || !asked || asked === HOME.id) return r.fallback();
      if (run.failPoll) return r.abort('connectionfailed');
      const one = req.headers()['accept']?.includes('pgrst.object');
      if (!run.row) return one ? answer(r, { message: 'none', code: 'PGRST116' }, 406) : answer(r, []);
      return answer(r, one ? rowOf(run.row) : [rowOf(run.row)]);
    });
    await ctx.routeWebSocket(/realtime/, (ws) => ws.close());
    await ctx.route('**/api/ingest', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      const body = r.request().postDataJSON();
      run.ingestPosts.push(body);
      run.id = body.property_id;
      run.row = { status: 'Ingesting', heartbeat: fresh(), files: Object.fromEntries(Object.keys(uploaded).map((f) => [f, { state: 'pending' }])) };
      return answer(r, { property_id: body.property_id, status: 'started' });
    });
    await ctx.route('**/api/ingest/*/resume', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      run.resumePosts++;
      return answer(r, { ok: true });
    });
    await ctx.route('**/api/property/*/cancel-initial-train', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      run.cancelPosts++;
      return answer(r, { ok: true });
    });
    await ctx.route('**/api/resolve/*', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      run.resolvePosts.push(r.request().postDataJSON());
      return answer(r, { status: 'Trained', master_json: { property_name: 'Casita Costa' } });
    });
    await ctx.route('**/storage/v1/object/Property_assets/**', (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      const m = r.request().url().match(/user_uploads\/([^?]+)/);
      if (m) uploaded[decodeURIComponent(m[1])] = true;
      return answer(r, { Key: 'ok' });
    });
    await ctx.route('**/storage/v1/object/sign/**', (r) => answer(r, { message: 'none' }, 404));
  }
  let uploaded: Record<string, boolean> = {};

  const open = async (
    viewport: { width: number; height: number },
    opts: { theme?: 'dark' | 'light'; locale?: string; empty?: boolean } = {},
  ) => {
    await page?.context().close();
    run = { row: null, ingestPosts: [], resumePosts: 0, cancelPosts: 0, resolvePosts: [], failPoll: false, id: '00000000-0000-4000-8000-00000000dead' };
    uploaded = {};
    const ctx = await browser.newContext({ viewport, storageState: session, locale: opts.locale ?? 'en-US', hasTouch: viewport.width < 600 });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${opts.theme ?? 'light'}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');` });
    await fakeDashboard(ctx, { properties: opts.empty ? [] : [HOME] });
    await fakeRun(ctx);
    page = await ctx.newPage();
    await hydratePage(page);
    await semantics(page);
    if (opts.empty) {
      // No homes: Home offers the welcome window, whose gold button leads here.
      await page.getByRole('button', { name: /Add your first property/i }).last().click();
      await page.waitForTimeout(2_000);
    } else {
      await openAddPropertyFromDashboard(page);
    }
    await semantics(page);
    return page;
  };

  const button = (p: Page, n: string | RegExp) => p.getByRole('button', { name: n, exact: typeof n === 'string' });
  const textbox = (p: Page, n: RegExp) => p.getByRole('textbox', { name: n }).first();
  const press = async (p: Page, n: string | RegExp, wait = 1_000) => {
    await button(p, n).last().click();
    await p.waitForTimeout(wait);
    await semantics(p);
  };
  const disabled = async (l: Locator) => (await l.getAttribute('aria-disabled')) === 'true' || (await l.isDisabled());
  const type = async (p: Page, field: Locator, text: string) => {
    await field.click();
    await p.waitForTimeout(300);
    await p.keyboard.type(text, { delay: 20 });
    await p.waitForTimeout(400);
  };
  const isGold = async (p: Page, n: string | RegExp) => {
    const bb = await button(p, n).last().boundingBox();
    if (!bb) return false;
    await p.mouse.move(1, 1);
    await p.waitForTimeout(400);
    const [px] = await samplePoints(p, [[bb.x + 8, bb.y + bb.height / 2]]);
    return near(px, GOLD, 16);
  };
  const onScreen = async (p: Page, l: Locator) => {
    const bb = await l.boundingBox();
    return !!bb && bb.y >= 0 && bb.y + bb.height <= p.viewportSize()!.height + 1 && bb.x >= 0 && bb.x + bb.width <= p.viewportSize()!.width + 1;
  };
  const readable = async (p: Page, label: string, text: string) => {
    const box = await textBox(p, text);
    const value = box ? await contrast(p, box) : 0;
    check(`${label}: at least 4.5:1`, value >= 4.5, value.toFixed(2));
  };
  // Dropped the way a host drops it (B7's way: events on Flutter's glass pane).
  const drop = async (p: Page, fileName: string, text = 'hello') => {
    // Below the fold the zone is not in the semantics tree: scroll until it is.
    const zoneButton = p.getByRole('button', { name: /Upload files|Subir archivos/ }).first();
    for (let i = 0; i < 5 && (await zoneButton.count()) === 0; i++) {
      await p.mouse.move(p.viewportSize()!.width / 2, p.viewportSize()!.height / 2);
      await p.mouse.wheel(0, 300);
      await p.waitForTimeout(600);
      await semantics(p);
    }
    const zone = await zoneButton.boundingBox({ timeout: 3_000 }).catch(() => null);
    const x = zone ? zone.x + zone.width / 2 : 200;
    const y = zone ? zone.y + zone.height / 2 : 400;
    await p.evaluate(({ x, y, fileName, text }) => {
      const dt = new DataTransfer();
      dt.items.add(new File([text], fileName, { type: 'text/plain' }));
      const target = (document.querySelector('flt-glass-pane') as HTMLElement) ?? document.body;
      const opts = { bubbles: true, cancelable: true, dataTransfer: dt, clientX: x, clientY: y };
      target.dispatchEvent(new DragEvent('dragenter', opts));
      target.dispatchEvent(new DragEvent('dragover', opts));
      target.dispatchEvent(new DragEvent('drop', opts));
    }, { x, y, fileName, text });
    await p.waitForTimeout(2_000);
    await semantics(p);
  };
  const fillForm = async (p: Page, nick = 'Casita nueva') => {
    await type(p, textbox(p, /Your name for it|Nombre para ti/), nick);
    await type(p, textbox(p, /Airbnb link|Link de Airbnb/), AIRBNB);
    await semantics(p);
  };
  const waitFor = async (p: Page, text: string | RegExp, ms = POLL + 3_000) => sees(p, text, ms);
  // Starts the run and returns once the wait window shows.
  const train = async (p: Page, label = 'Train') => {
    await button(p, label).last().click();
    await button(p, label).last().click({ force: true, timeout: 1_500 }).catch(() => {});
    await p.waitForTimeout(2_500);
    await semantics(p);
  };

  try {
    await db.set('en');
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── A. Phone, light: the form, its disabled reasons, a file, the tips, then Train with a double tap ──
    {
      const p = await open(PHONE);
      let t = await screenText(p);
      check('A form: title, quiet line, Cancel', t.includes('Add your home') && t.includes('Sebastian learns your home') && (await button(p, 'Cancel').count()) === 1, t.slice(0, 200));
      check('A form: no "James", "Alfred" or "Albert"', !/James|Alfred|Albert/.test(t));
      check('A Train is off and says why', (await disabled(button(p, 'Train').last())) && t.includes('Paste your Airbnb link to start'));
      await type(p, textbox(p, /Airbnb link/), 'https://example.com/x');
      await semantics(p);
      t = await screenText(p);
      check('A a link that is not Airbnb: Train off, other reason', (await disabled(button(p, 'Train').last())) && t.includes("That doesn't look like an Airbnb link"));
      await textbox(p, /Airbnb link/).fill('');
      await textbox(p, /Airbnb link/).click();
      await p.keyboard.press('Control+A');
      await p.keyboard.type(AIRBNB, { delay: 20 });
      await type(p, textbox(p, /Your name for it/), 'Casita nueva');
      await semantics(p);
      check('A real link: Train is on and gold', !(await disabled(button(p, 'Train').last())) && (await isGold(p, 'Train')));
      await shot(p, 'r8-390-light-form');

      await drop(p, 'house-manual.txt');
      t = await screenText(p);
      check('A a dropped file is listed by name with a Remove button', t.includes('house-manual.txt') && (await button(p, 'Remove house-manual.txt').count()) === 1, t.slice(0, 300));
      await drop(p, 'house-manual.txt');
      check('A the same file again is refused, still one row', (await screenText(p)).includes('already in the list') && (await button(p, 'Remove house-manual.txt').count()) === 1);
      await drop(p, 'virus.exe', 'MZ');
      check('A an unsupported file is refused by name', (await screenText(p)).includes("virus.exe: this file type isn't supported"));
      await shot(p, 'r8-390-light-files');

      await press(p, /What helps Sebastian most/);
      t = await screenText(p);
      check('A the tips card opens: both lists and the closing line', t.includes('Gold for Sebastian') && t.includes('Also helps') && t.includes("Whatever's easiest"));
      await shot(p, 'r8-390-light-tips');
      await press(p, /What helps Sebastian most/);

      await train(p);
      check('A two fast taps send ONE /api/ingest', run.ingestPosts.length === 1, String(run.ingestPosts.length));
      check('A what was sent: the home name and the link', run.ingestPosts[0]?.property_name === 'Casita nueva' && run.ingestPosts[0]?.airbnb_url === AIRBNB, JSON.stringify(run.ingestPosts[0]));
      t = await screenText(p);
      check('A the wait window shows: title, steps, Go to home, Continue in background',
        t.includes('Sebastian is getting to know your home') && t.includes('Reading your listing') && (await button(p, 'Go to home').count()) > 0 && (await button(p, 'Continue in background').count()) > 0, t.slice(0, 300));
      check('A "Did you know" card is there', t.includes('Did you know'));
      check('A the first step is in progress, the last is waiting', /Reading your listing, in progress/.test(t) && /Ready, waiting/.test(t), t.slice(0, 400));
      await shot(p, 'r8-390-light-wait-1');

      // The listing lands, one file is read.
      run.row = { status: 'Ingesting', heartbeat: fresh(), scraped: true, files: { 'house-manual.txt': { state: 'running' } } };
      check('A listing read: step done and the files step appears (0 of 1)', await waitFor(p, /Reading your listing, done/) && (await screenText(p)).includes('Reading your files (0 of 1)'));
      const fact1 = (await screenText(p)).match(/Did you know…\? ([^]{0,60})/)?.[1] ?? '';
      await p.waitForTimeout(8_500);
      const fact2 = (await screenText(p)).match(/Did you know…\? ([^]{0,60})/)?.[1] ?? '';
      check('A the fact changes by itself after 8 s', !!fact1 && !!fact2 && fact1 !== fact2, `${fact1.slice(0, 25)} / ${fact2.slice(0, 25)}`);
      run.row = { status: 'Ingesting', heartbeat: fresh(), scraped: true, files: { 'house-manual.txt': { state: 'done' } } };
      check('A the file is read: 1 of 1, step done', await waitFor(p, /Reading your files \(1 of 1\), done/));
      run.row = { status: 'Merging', heartbeat: fresh(), scraped: true, files: { 'house-manual.txt': { state: 'done' } } };
      check('A merging: "Checking that everything matches" in progress', await waitFor(p, /Checking that everything matches, in progress/));
      await shot(p, 'r8-390-light-wait-2');

      // Continue in the background: the same steps are on the page, with Stop and Go to home.
      await press(p, 'Continue in background', 1_500);
      t = await screenText(p);
      check('A in the background: the page shows the steps, Stop and Go to home', t.includes('Checking that everything matches') && (await button(p, 'Stop').count()) === 1 && (await button(p, 'Go to home').count()) === 1, t.slice(0, 300));
      await shot(p, 'r8-390-light-page-training');

      // Offline: two polls fail in a row.
      run.failPoll = true;
      check('A two failed polls: the no-connection note', await waitFor(p, 'No connection. Training keeps going', 2 * POLL + 4_000));
      await shot(p, 'r8-390-light-offline');
      run.failPoll = false;
      check('A the note goes when the poll works again', await (async () => { for (let i = 0; i < 12; i++) { if (!(await screenText(p)).includes('No connection')) return true; await p.waitForTimeout(1_000); } return false; })());

      // Leave while training: the question.
      await press(p, 'Go to home', 1_200);
      t = await screenText(p);
      check('A Go to home while training asks first', t.includes('Leave while training?') && (await button(p, 'Stay').count()) === 1 && (await button(p, 'Leave').count()) === 1);
      await shot(p, 'r8-390-light-leave');
      await press(p, 'Stay', 900);
      check('A Stay keeps the page and the run', (await screenText(p)).includes('Checking that everything matches') && run.cancelPosts === 0);

      // Done: the Trained window.
      run.row = { status: 'Merged', heartbeat: fresh(), scraped: true, files: { 'house-manual.txt': { state: 'done' } }, master: { property_name: 'Casita Costa' } };
      check('A done: the Trained window with the name', await waitFor(p, 'Sebastian now knows Casita Costa en la playa'));
      t = await screenText(p);
      check('A the window: Create guest link and Go to home', (await button(p, 'Create guest link').count()) > 0 && (await button(p, 'Go to home').count()) > 0, t.slice(0, 250));
      check('A the window states a plain sentence, not "AI"', !/\bAI\b/.test(t.split('Create guest link')[0].slice(-400)));
      await shot(p, 'r8-390-light-done-window');
      check('A Create guest link is gold', await isGold(p, 'Create guest link'));
    }

    // ── A2. A silent run: the note, Resume, one call. (A stalled run stops the page's own poll, as
    // before; the real socket then brings the new state, which this scenario has closed.) ──
    {
      const p = await open(PHONE);
      await fillForm(p);
      await drop(p, 'house-manual.txt');
      await train(p);
      await press(p, 'Continue in background', 1_500);
      run.row = { status: 'Merging', heartbeat: stale(), scraped: true, files: { 'house-manual.txt': { state: 'done' } } };
      check('A2 a silent run: "Taking longer than usual" and Resume training', (await waitFor(p, 'Taking longer than usual')) && (await button(p, 'Resume training').count()) === 1);
      await shot(p, 'r8-390-light-stalled');
      await press(p, 'Resume training', 1_500);
      check('A2 Resume sends one resume call', run.resumePosts === 1, String(run.resumePosts));
      check('A2 the screen says it is still working (the same steps stay)', (await screenText(p)).includes('Checking that everything matches'));
    }

    // ── B. Stop, and the form is back with its text and files ──
    {
      const p = await open(PHONE);
      await fillForm(p);
      await drop(p, 'wifi.txt');
      await train(p);
      await press(p, 'Continue in background', 1_500);
      await press(p, 'Stop', 2_000);
      check('B Stop: one cancel call, back on the form', run.cancelPosts === 1 && (await screenText(p)).includes('Add your home'), String(run.cancelPosts));
      await p.mouse.move(195, 500);
      await p.mouse.wheel(0, 600);
      await p.waitForTimeout(800);
      await semantics(p);
      check('B the file is still in the list (and the form is back)', (await screenText(p)).includes('wifi.txt'));
    }

    // ── C. Partly read: one file failed → note + Retry; then a whole run that failed ──
    {
      const p = await open(PHONE);
      await fillForm(p);
      await drop(p, 'a.txt');
      await drop(p, 'b.txt');
      await train(p);
      await press(p, 'Continue in background', 1_200);
      run.row = { status: 'Ingesting', heartbeat: fresh(), scraped: true, files: { 'a.txt': { state: 'done' }, 'b.txt': { state: 'failed', attempts: 3, error: 'Could not read this file.' } } };
      check('C one file failed: "1 of 2 files couldn\'t be processed" and Retry', (await waitFor(p, "1 of 2 files couldn't be processed")) && (await button(p, 'Retry').count()) === 1);
      await shot(p, 'r8-390-light-partial');
      await press(p, 'Retry', 1_200);
      check('C Retry sends one resume call', run.resumePosts === 1);
      run.row = { status: 'Ingest_Error', heartbeat: fresh(), scraped: true, files: { 'a.txt': { state: 'done' }, 'b.txt': { state: 'failed', error: 'x' } } };
      check('C a failed run: the cause, no Retry, Go to home', (await waitFor(p, 'Something went wrong')) && (await button(p, 'Retry').count()) === 0 && (await button(p, 'Go to home').count()) > 0);
      check('C the failed step says "failed"', /failed/.test(await screenText(p)));
      await shot(p, 'r8-390-light-failed');
      await press(p, 'Go to home', 1_500);
      check('C Go to home from the failed page leaves without asking', !(await screenText(p)).includes('Leave while training?') && !(await screenText(p)).includes('Add your home'));
    }

    // ── D. Questions: the window, the questions on the page, the same payload as before ──
    {
      const p = await open(PHONE);
      await fillForm(p);
      await train(p);
      const report = [
        { id: 'check_in_time', question: 'What time is check-in?', context: 'Listing says 15:00; your file says 16:00.', options: ['15:00', '16:00', 'other'] },
        { id: 'wifi_name', question: 'What is the WiFi name?', context: '', options: ['Casa5G', 'Casa2G', 'other'] },
      ];
      run.row = { status: 'Conflict_Pending', heartbeat: fresh(), scraped: true, master: { conflict_report: report } };
      check('D conflicts: the window opens', await sees(p, '2 differences found', POLL + 3_000));
      let t = await screenText(p);
      check('D the window counts 2 differences and has Review answers', t.includes('2 differences found') && (await button(p, 'Review answers').count()) > 0, t.slice(0, 250));
      await shot(p, 'r8-390-light-conflict-window');
      await press(p, 'Review answers', 1_500);
      t = await screenText(p);
      check('D the questions are on the page with the count and a Save button', t.includes('What time is check-in?') && t.includes('0 of 2 answered') && (await button(p, 'Save answers').count()) === 1, t.slice(0, 300));
      check('D Save answers is off until both are answered', await disabled(button(p, 'Save answers').last()));
      await p.getByRole('radio', { name: '16:00' }).first().click().catch(async () => { await p.getByText('16:00').first().click(); });
      await p.waitForTimeout(500);
      await p.getByRole('radio', { name: 'other' }).last().click().catch(async () => { await p.getByText('other').last().click(); });
      await p.waitForTimeout(600);
      await semantics(p);
      await type(p, textbox(p, /Your answer/), 'MiWifi');
      await semantics(p);
      check('D both answered: "2 of 2 answered" and Save is gold', (await screenText(p)).includes('2 of 2 answered') && (await isGold(p, 'Save answers')));
      await shot(p, 'r8-390-light-questions');
      await press(p, 'Save answers', 2_500);
      check('D what was sent: exactly the same payload as before', JSON.stringify(run.resolvePosts[0]) ===
        JSON.stringify({ resolutions: [{ field: 'check_in_time', value: '16:00', input_method: 'selected' }, { field: 'wifi_name', value: 'MiWifi', input_method: 'custom' }] }), JSON.stringify(run.resolvePosts[0]));
      check('D then the Trained window opens', await waitFor(p, /Sebastian now knows/, 6_000));
    }

    // ── E. Both themes, sizes: measured contrast and what is on screen ──
    for (const theme of ['light', 'dark'] as const) {
      const p = await open(SMALL, { theme });
      await readable(p, `E ${theme} form quiet line`, 'Sebastian learns your home');
      await readable(p, `E ${theme} disabled reason`, 'Paste your Airbnb link to start');
      await shot(p, `r8-360-${theme}-form`);
      await fillForm(p);
      await drop(p, 'plan.txt');
      await train(p);
      run.row = { status: 'Ingesting', heartbeat: fresh(), scraped: true, files: { 'plan.txt': { state: 'running' } } };
      await waitFor(p, /Reading your listing, done/);
      await readable(p, `E ${theme} wait window quiet line`, 'this can take a couple of minutes');
      await readable(p, `E ${theme} leave note`, 'You can leave. Sebastian keeps working');
      await readable(p, `E ${theme} did you know`, 'Did you know');
      await shot(p, `r8-360-${theme}-wait`);
      check(`E ${theme} 360: Continue in background is on screen`, await onScreen(p, button(p, 'Continue in background').last()));
      await press(p, 'Continue in background', 1_200);
      await shot(p, `r8-360-${theme}-page`);
      run.row = { status: 'Merged', heartbeat: fresh(), scraped: true, files: { 'plan.txt': { state: 'done' } }, master: { property_name: 'x' } };
      await waitFor(p, /Sebastian now knows/);
      await readable(p, `E ${theme} done window body`, 'Sebastian is now trained and ready');
      await shot(p, `r8-360-${theme}-done`);
    }

    // ── F. Phone on its side (932x340): form and wait window scroll, the buttons stay reachable ──
    {
      const p = await open(LANDSCAPE, { theme: 'dark' });
      await shot(p, 'r8-932x340-dark-form');
      await fillForm(p);
      await p.mouse.move(466, 200);
      await p.mouse.wheel(0, 3_000);
      await p.waitForTimeout(800);
      check('F 932x340: Train can be reached by scrolling', await onScreen(p, button(p, 'Train').last()));
      await train(p);
      await shot(p, 'r8-932x340-dark-wait');
      await p.mouse.move(466, 200);
      await p.mouse.wheel(0, 3_000);
      await p.waitForTimeout(800);
      check('F 932x340: Continue in background can be reached by scrolling', await onScreen(p, button(p, 'Continue in background').last()));
    }

    // ── G. Desktop dark: a window for the wait, the Trained window ──
    {
      const p = await open(VP, { theme: 'dark' });
      await shot(p, 'r8-1440-dark-form');
      await fillForm(p);
      await drop(p, 'manual.txt');
      await shot(p, 'r8-1440-dark-files');
      await train(p);
      run.row = { status: 'Ingesting', heartbeat: fresh(), scraped: true, files: { 'manual.txt': { state: 'running' } } };
      await waitFor(p, /Reading your listing, done/);
      await shot(p, 'r8-1440-dark-wait');
      await press(p, 'Continue in background', 1_200);
      await shot(p, 'r8-1440-dark-page');
      run.row = { status: 'Merged', heartbeat: fresh(), scraped: true, files: { 'manual.txt': { state: 'done' } }, master: { property_name: 'x' } };
      await waitFor(p, /Sebastian now knows/);
      await shot(p, 'r8-1440-dark-done');
    }

    // ── H. Walkthrough on an account with no homes: a card in the flow below 1000 px, docked from 1000 px ──
    for (const [width, label] of [[390, 'phone'], [1440, 'desktop']] as const) {
      const p = await open({ width, height: 844 }, { empty: true });
      const t = await screenText(p);
      const has = t.includes('Paste your listing link');
      check(`H ${label}: the walkthrough shows its first card`, has, t.slice(0, 200));
      if (has) {
        check(`H ${label}: "1 of 3", Next, and a Close walkthrough button`, t.includes('1 of 3') && (await button(p, 'Next').count()) > 0 && (await button(p, 'Close walkthrough').count()) > 0);
        await shot(p, `r8-${width}-light-walkthrough-1`);
        await press(p, 'Next', 1_000);
        await press(p, 'Next', 1_000);
        check(`H ${label}: the third card says Train Sebastian and ends with Done`, (await screenText(p)).includes('Train Sebastian') && (await button(p, 'Done').count()) > 0);
        await press(p, 'Done', 800);
        check(`H ${label}: Done closes it`, !(await screenText(p)).includes('3 of 3'));
      }
    }

    // ── I. Spanish: form, wait window, done window, no English left, Sebastián ──
    {
      await db.set('es');
      const p = await open(PHONE, { theme: 'dark', locale: 'es-MX' });
      let t = await screenText(p);
      check('I form in Spanish', t.includes('Agrega tu propiedad') && (await button(p, 'Cancelar').count()) === 1 && t.includes('Pega el link de Airbnb para empezar'), t.slice(0, 250));
      await shot(p, 'r8-390-dark-es-form');
      await fillForm(p);
      await drop(p, 'manual.txt');
      await train(p, 'Entrenar');
      t = await screenText(p);
      check('I wait window in Spanish with Sebastián and ¿Sabías que…?', t.includes('Sebastián está conociendo tu casa') && t.includes('¿Sabías que') && (await button(p, 'Seguir en segundo plano').count()) > 0, t.slice(0, 250));
      await shot(p, 'r8-390-dark-es-wait');
      run.row = { status: 'Merged', heartbeat: fresh(), scraped: true, files: { 'manual.txt': { state: 'done' } }, master: { property_name: 'x' } };
      check('I done window in Spanish: "Sebastián ya conoce", Crear link', (await waitFor(p, /Sebastián ya conoce/)) && (await button(p, /Crear link para tu huésped/).count()) > 0);
      await shot(p, 'r8-390-dark-es-done');
      t = await screenText(p);
      check('I no "Sebastian" without the accent, no "James/Alfred/Albert" in Spanish', !/Sebastian(?!á)/.test(t.replace(/Sebastián/g, '')) && !/James|Alfred|Albert/.test(t));
      {
        const q = await open(PHONE, { theme: 'dark', locale: 'es-MX' });
        await fillForm(q);
        await train(q, 'Entrenar');
        await press(q, 'Seguir en segundo plano', 1_200);
        run.row = { status: 'Ingesting', heartbeat: stale(), scraped: true };
        check('I stalled in Spanish', (await waitFor(q, /Está tardando más de lo normal|más de lo normal/)) && (await button(q, 'Reanudar entrenamiento').count()) + (await button(q, /Reanudar/).count()) > 0);
        await shot(q, 'r8-390-dark-es-stalled');
      }
    }

    need('every check passed', bad.length === 0, bad.join('; '));
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]} at ${((err as Error).stack ?? '').split('\n').filter((l) => l.includes('r8.ts')).slice(0, 2).join(' / ')}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
    await db.set(before);
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: STAGING_FRONTEND_URL=http://localhost:3008 npx tsx scenarios/r8.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runR8().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
