import { chromium, type BrowserContext, type Page } from 'playwright';
import { fakeDashboard, type FakeProp } from '../lib/fake-dashboard.ts';
import { env } from '../lib/env.ts';
import { hydratePage, loginAs, openProfileSection, openPropertyPage, openTab, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { qaLocale } from './i1.ts';
import type { ScenarioResult } from '../run.ts';

// R11 — files-remove-and-errors-01
// Layer 2 (Playwright). A file taken off the list is really gone from storage, so the training cannot
// read it: in "Add a home" and in "Update Sebastian". Uploads and deletes are real (folders of homes that
// do not exist, emptied by the test itself); the homes, the row update and /api are answered in the browser.
// Then Spanish: why a file could not be read, a backend refusal, the feedback window.
// Writes the QA host's ui_locale (reset at the end).

const PHONE = { width: 390, height: 844 };
const HOME: FakeProp = {
  id: crypto.randomUUID(), name: 'QA R11', status: 'Trained', master: true, files: ['manual.pdf'],
  ingestFiles: {
    'manual.pdf': { state: 'done', attempts: 1 },
    'viejo.exe.pdf': { state: 'failed', attempts: 1, error: 'unsupported_file' },
    'plano.pdf': { state: 'failed', attempts: 4, error: "ClientError: 400 {'message': 'raw server words'}" },
  },
};
const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' };

export async function runR11(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'files-remove-and-errors-01';
  const name = 'R11: a removed file is gone from storage, Retrain under the list, errors and feedback in Spanish';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const db = await qaLocale();
  const before = await db.get();
  const browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  let token = '';
  const folders = new Set<string>();

  const storage = (path: string, method: string, body: object) => fetch(`${env.supabaseUrl}/storage/v1/object/${path}`, {
    method, headers: { apikey: env.supabaseAnonKey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
  const stored = async (folder: string) =>
    ((await (await storage('list/Property_assets', 'POST', { prefix: `${folder}/user_uploads`, limit: 100 })).json()) as { name: string }[]).map((f) => f.name);

  let session: Awaited<ReturnType<BrowserContext['storageState']>>;
  const patches: Record<string, unknown>[] = [];
  let ingest: { status: number; body: object } = { status: 409, body: { detail: 'link_taken' } };
  const open = async (theme = 'light') => {
    await page?.context().close();
    const ctx = await browser.newContext({ viewport: PHONE, storageState: session, locale: 'es-MX', hasTouch: true });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true'); localStorage.setItem('flutter.walkthrough_seen', 'true')` });
    await fakeDashboard(ctx, { properties: [HOME] });
    await ctx.route(/\/rest\/v1\/properties\?/, (r) => {
      // Any other home is not there yet, or the page takes the trained one for it.
      const id = /[?&]id=eq\.([^&]+)/.exec(r.request().url())?.[1];
      if (r.request().method() === 'GET' && id && id !== HOME.id) return r.fulfill({ status: 200, contentType: 'application/json', headers: cors, body: '[]' });
      if (r.request().method() !== 'PATCH') return r.fallback();
      patches.push(r.request().postDataJSON());
      return r.fulfill({ status: 204, headers: cors });
    });
    await ctx.route('**/api/ingest', (r) => (r.request().method() === 'OPTIONS' ? r.fulfill({ status: 204, headers: cors })
      : r.fulfill({ status: ingest.status, contentType: 'application/json', headers: cors, body: JSON.stringify(ingest.body) })));
    ctx.on('request', (r) => {
      const folder = /\/object\/Property_assets\/([0-9a-f-]{36})\/user_uploads\//.exec(r.url())?.[1];
      if (folder && r.method() === 'POST') folders.add(folder);
    });
    page = await ctx.newPage();
    await hydratePage(page);
    await semantics(page);
    return page;
  };
  const button = (p: Page, n: string | RegExp) => p.getByRole('button', { name: n, exact: typeof n === 'string' });
  const press = async (p: Page, n: string | RegExp, wait = 1_500) => {
    await button(p, n).last().click();
    await p.waitForTimeout(wait);
    await semantics(p);
  };
  const wheel = async (p: Page, dy: number) => {
    await p.mouse.move(195, 500);
    await p.mouse.wheel(0, dy);
    await p.waitForTimeout(900);
    await semantics(p);
  };
  const upload = async (p: Page, fileName: string) => {
    const chooser = p.waitForEvent('filechooser', { timeout: 10_000 });
    await button(p, /^Subir archivos/).last().click();
    await (await chooser).setFiles({ name: fileName, mimeType: 'text/plain', buffer: Buffer.from('Wifi: qa-r11') });
    need(`${fileName}: on the list, waiting`, await sees(p, fileName, 15_000) && await sees(p, 'En espera', 15_000));
    await semantics(p);
  };
  const folder = () => [...folders].at(-1)!;

  try {
    await db.set('es');
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();
    const auth = await fetch(`${env.supabaseUrl}/auth/v1/token?grant_type=password`, {
      method: 'POST', headers: { apikey: env.supabaseAnonKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
    });
    token = ((await auth.json()) as { access_token: string }).access_token;

    // ── A. Add a home ──
    let p = await open();
    await openTab(p, 'properties', 'es');
    await press(p, /Agregar propiedad/, 2_500);
    await upload(p, 'qa-r11-a.txt');
    need('A the file is in storage', (await stored(folder())).includes('qa-r11-a.txt'));
    // Storage refuses: the file stays on the list, and says so.
    await p.context().route('**/storage/v1/object/**', (r) => (r.request().method() === 'DELETE' || r.request().url().includes('/list/')
      ? r.fulfill({ status: 500, headers: cors, contentType: 'application/json', body: '{"message":"down"}' }) : r.fallback()));
    await press(p, 'Quitar qa-r11-a.txt', 2_500);
    need('A it says the file could not be removed', await sees(p, 'No pudimos quitar', 3_000));
    await shot(p, 'r11-390-add-remove-failed');
    await p.waitForTimeout(5_000); // the message covers the row
    await wheel(p, 600);
    need('A not removed: still listed', (await button(p, 'Quitar qa-r11-a.txt').count()) === 1, (await screenText(p)).slice(-300));
    await p.context().unroute('**/storage/v1/object/**');
    await p.waitForTimeout(4_500);
    await press(p, 'Quitar qa-r11-a.txt', 2_500);
    need('A removed: off the list and out of storage', (await button(p, 'Quitar qa-r11-a.txt').count()) === 0 && (await stored(folder())).length === 0, JSON.stringify(await stored(folder())));

    // ── B. A refusal from the backend, in Spanish ──
    await wheel(p, -2_000);
    const link = p.getByRole('textbox', { name: /Airbnb/ }).first();
    await link.click();
    await p.waitForTimeout(400);
    await p.keyboard.type('https://www.airbnb.com/rooms/404404404', { delay: 10 });
    await p.waitForTimeout(600);
    await press(p, 'Entrenar', 4_000);
    need('B link already used: said in Spanish, not the code', await sees(p, 'ya usa este link', 5_000) && !(await screenText(p)).includes('link_taken'));
    await shot(p, 'r11-390-add-link-taken');

    // ── C. Update Sebastian: failed files say why, ✕ and Retrain where the files are ──
    p = await open();
    await openPropertyPage(p, HOME.name);
    await p.getByRole('tab', { name: /^Archivos/ }).last().click();
    await p.waitForTimeout(1_200);
    await semantics(p);
    await press(p, 'Agregar o cambiar archivos', 2_500);
    await wheel(p, 2_500);
    const text = await screenText(p);
    need('C an unreadable file says what to try', text.includes('Este tipo de archivo no se puede leer'), text.slice(0, 500));
    need('C never the server\'s own words', !/unsupported_file|ClientError|raw server/.test(text));
    need('C a file Sebastian read has no ✕ in this list', (await button(p, 'Quitar manual.pdf').count()) <= 1);
    need('C nothing waiting: no Retrain under the list', (await button(p, RETRAIN).count()) === 0);
    await shot(p, 'r11-390-edit-failed');
    await press(p, 'Quitar viejo.exe.pdf', 2_500);
    need('C the failed file leaves the list and the last run', (await button(p, 'Quitar viejo.exe.pdf').count()) === 0
      && patches.length === 1 && Object.keys((patches[0].ingest_files ?? {}) as object).sort().join() === 'manual.pdf,plano.pdf', JSON.stringify(patches));
    await wheel(p, 2_500);
    await upload(p, 'qa-r11-c.txt');
    need('C its folder is this home\'s', folder() === HOME.id && (await stored(HOME.id)).includes('qa-r11-c.txt'));
    await wheel(p, 2_500);
    need('C not "up to date" while a file waits', !(await screenText(p)).includes('está al día'));
    const row = await button(p, 'Quitar qa-r11-c.txt').last().boundingBox();
    const retrain = await button(p, RETRAIN).last().boundingBox();
    need('C a waiting file: Retrain is under the list', !!row && !!retrain && retrain.y > row.y, JSON.stringify([row, retrain]));
    await shot(p, 'r11-390-edit-queued');
    await press(p, 'Quitar qa-r11-c.txt', 2_500);
    need('C removed: out of storage, Retrain gone', (await stored(HOME.id)).length === 0 && !(await screenText(p)).includes(RETRAIN));

    // ── D. The feedback window ──
    p = await open();
    await openProfileSection(p, 'help', 'es');
    await press(p, /comentarios/i);
    const said = await screenText(p);
    need('D feedback in Spanish', said.includes('¿Encontraste un problema o tienes una idea?') && said.includes('Confuso') && !/Send|Cancel\b|Idea\?/.test(said.replace('Cancelar', '')), said.slice(-400));
    await shot(p, 'r11-390-feedback');
    p = await open('dark');
    await openProfileSection(p, 'help', 'es');
    await press(p, /comentarios/i);
    await shot(p, 'r11-390-dark-feedback');

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    if (page) await shot(page, 'failed').catch(() => {});
  } finally {
    await browser.close();
    for (const f of folders) {
      const left = await stored(f).catch(() => []);
      if (left.length) await storage('Property_assets', 'DELETE', { prefixes: left.map((n) => `${f}/user_uploads/${n}`) }).catch(() => {});
    }
    await db.set(before);
  }
  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

const RETRAIN = 'Entrenar de nuevo';

if (import.meta.url === `file://${process.argv[1]}`) {
  runR11().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
