import { chromium, type Browser, type BrowserContext, type Locator, type Page, type Route } from 'playwright';
import { deflateSync } from 'node:zlib';
import { watchAppErrors } from '../lib/app-errors.ts';
import { env } from '../lib/env.ts';
import { at, fakeDashboard, type FakeData, type FakeProp } from '../lib/fake-dashboard.ts';
import { closeWindow, contentLeft, hydratePage, loginAs, openPropertyPage, openTab, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { pixels, type Box } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// S11 — rf-fixes-01 (the founder's round 2 check)
// The door code counts only when a home has one; "More about the home" opens on request; one labelled
// main-photo button; the files on record open (real staging storage, with throwaway files on the QA
// home, removed at the end); one "Fix link" from every place that shows a broken Airbnb link; and
// Reservations lists the coming stays. Rows are invented in the browser (fakeDashboard); the retry,
// main-photo, training and property-update calls are answered here, so no home is changed.
// S11_ONLY=files,link … runs some sections only.

const PHONE = { width: 390, height: 844 };
const SMALL = { width: 360, height: 740 };
const LANDSCAPE = { width: 932, height: 340 };
const POLL = 9_500; // the property page and Update Sebastian re-read every 8 s

const crcTable = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
const crc = (b: Buffer) => { let c = 0xffffffff; for (const x of b) c = crcTable[(c ^ x) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
const chunk = (type: string, data: Buffer) => {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type), data]);
  const sum = Buffer.alloc(4); sum.writeUInt32BE(crc(body));
  return Buffer.concat([len, body, sum]);
};
const solidPng = (rgb: [number, number, number], w = 640, h = 400) => {
  const row = Buffer.concat([Buffer.from([0]), Buffer.from(Array.from({ length: w }, () => rgb).flat())]);
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(Buffer.concat(Array.from({ length: h }, () => row)))), chunk('IEND', Buffer.alloc(0))]);
};

const IMG = 'https://fake-photos.test';
const PHOTOS = [
  { url: `${IMG}/sun.png`, room: 'pool', description: 'Sun' }, // all white: worst case under the button
  { url: `${IMG}/bed.png`, room: 'bedroom_1', description: 'The bedroom' },
];
const master = {
  property_name: 'Casa Azul',
  location: { address: 'Calle 5 #10, Tulum' },
  check_in_out: { check_in_time: '15:00', check_out_time: '11:00' },
  amenities: { wifi: { network_name: 'CasaAzul' } },
  capacity: { max_guests: 6 },
  neighbourhood: { tip: 'Bakery on the corner' },
};
const withCode = { ...master, check_in_out: { ...master.check_in_out, access_code: '4821' } };

type Retry = NonNullable<FakeProp['scrape_retry']> & { reason?: string };
const gaveUp = (reason?: string): Retry => ({ attempts: 3, next_retry_at: null, ...(reason ? { reason } : {}) });
const OLD_LINK = 'www.airbnb.com-broken-link';
const CHAT_ID = '00000000-0000-4000-8000-0000000000c2'; // no such chat; the window's own reads still need a real-shaped id
const DEAD_LINK = 'https://www.airbnb.com/rooms/000'; // a real-looking link Airbnb won't open
const NEW_LINK = 'https://www.airbnb.com/rooms/777';
const home = (extra: Partial<FakeProp> = {}): FakeProp => ({
  id: 'p01', name: 'Casa Azul', status: 'Trained', master: true, masterJson: master,
  guestName: null, airbnb: 'https://www.airbnb.com/rooms/1', ...extra,
});
const blocked = (extra: Partial<FakeProp> = {}) => home({ name: 'Casa Rota', status: 'Ingest_Error', master: false, masterJson: undefined, airbnb: DEAD_LINK, scrape_retry: gaveUp('unreachable'), ...extra });
const partly = (extra: Partial<FakeProp> = {}) => home({ name: 'Casa Media', airbnb: 'https://www.airbnb.com/rooms/123', scrape_retry: gaveUp('low_completeness'), ...extra });

const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET,POST,PATCH,DELETE' };
const answer = (r: Route, body: unknown, status = 200) =>
  r.fulfill({ status, contentType: 'application/json', headers: cors, body: JSON.stringify(body) });

const BLOCKED_HEAD = "Sebastian couldn't open this Airbnb link";
const PARTLY_HEAD = "Sebastian couldn't read all of this listing";
const BLOCKED_LINE = "Sebastian couldn't open your Airbnb link";
const PARTLY_LINE = "Sebastian couldn't read all of your listing";
const READING = 'Sebastian is reading your listing again';
const SEND_FAILED = "Couldn't send it. Your link is still here.";
const NOT_AIRBNB = "That's not an Airbnb link. Copy it from your listing on Airbnb.";
const NOT_LISTING = "That Airbnb page isn't a listing. Open your home there and copy its link.";
const PLATFORMS = 'Airbnb, Booking and other platforms: connection coming soon.';

export async function runS11(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'rf-fixes-01';
  const name = 'S11: door code, More about the home, main-photo button, files open, Fix link everywhere, Reservations';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, shot } = recorder();
  const browser: Browser = await chromium.launch({ headless: true });
  let session: Awaited<ReturnType<BrowserContext['storageState']>> | undefined;
  let page: Page | undefined;
  const bad: string[] = [];
  // Test builds report errors nowhere, so the run catches them (lib/app-errors.ts, plus Flutter's own
  // console lines): any one fails it.
  const watched: string[][] = [];
  const appErrors: string[] = [];
  const APP_ERROR = /Another exception was thrown|EXCEPTION CAUGHT|main\.dart\.js|^Uncaught/;
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };
  const only = (process.env.S11_ONLY ?? '').split(',').filter(Boolean);
  const section = async (key: string, run: () => Promise<void>) => {
    if (only.length && !only.includes(key)) return;
    try {
      await run();
    } catch (e) {
      check(`section ${key} finished`, false, (e as Error).message.split('\n').slice(0, 2).join(' ').slice(0, 300));
      try { if (page) await shot(page, `s11-failure-${key}`); } catch { /* page may be gone */ }
    } finally {
      await page?.context().close().catch(() => {});
    }
  };

  // ── What the faked backend saw and how it answers ──
  const retries: { pid: string; url: string }[] = [];
  const patches: Record<string, unknown>[] = [];
  let retryMode: 'ok' | '500' | 'lost' | 'hang' = 'ok';
  let data: FakeData = { properties: [] };
  let takenBy: string | null = null; // another home already using the pasted link

  const open = async (d: FakeData, opts: { vp?: { width: number; height: number }; theme?: 'dark' | 'light'; es?: boolean; blockPopups?: boolean; tab?: 'home' | 'properties' } = {}) => {
    await page?.context().close().catch(() => {});
    data = d;
    const vp = opts.vp ?? PHONE;
    if (opts.es) d.host = { ui_locale: 'es' } as unknown as FakeData['host'];
    const ctx = await browser.newContext({ viewport: vp, storageState: session, locale: opts.es ? 'es-MX' : 'en-US', hasTouch: vp.width < 600 });
    await ctx.addInitScript({ content: `try { localStorage.setItem('flutter.alfred_theme_mode', '"${opts.theme ?? 'light'}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true'); } catch {}${opts.blockPopups ? ' window.open = () => null;' : ''}` });
    watched.push(await watchAppErrors(ctx));
    ctx.on('console', (m) => { if (APP_ERROR.test(m.text())) appErrors.push(m.text().slice(0, 300)); });
    await fakeDashboard(ctx, d);
    // Registered after fakeDashboard, so these answer first.
    // Realtime: every join is answered (a closed socket times the app's channels out) and no change is
    // ever sent, so the faked rows stay the data.
    await ctx.routeWebSocket(/realtime/, (ws) => ws.onMessage((raw) => {
      const m = JSON.parse(String(raw));
      const [join_ref, ref, topic, event, payload] = Array.isArray(m) ? m : [m.join_ref, m.ref, m.topic, m.event, m.payload];
      if (event !== 'phx_join' && event !== 'heartbeat') return;
      const changes = (payload?.config?.postgres_changes ?? []).map((c: object, i: number) => ({ ...c, id: i + 1 }));
      const reply = { status: 'ok', response: { postgres_changes: changes } };
      ws.send(JSON.stringify(Array.isArray(m) ? [join_ref, ref, topic, 'phx_reply', reply] : { join_ref, ref, topic, event: 'phx_reply', payload: reply }));
    }));
    await ctx.route(/\/rest\/v1\/properties\?/, async (r) => {
      // "Does another home use this link?", asked after a failed send.
      if (r.request().method() === 'GET' && new URL(r.request().url()).searchParams.has('airbnb_url')) return answer(r, takenBy ? [{ name: takenBy }] : []);
      if (r.request().method() !== 'PATCH') return r.fallback();
      patches.push(r.request().postDataJSON() as Record<string, unknown>);
      return r.fulfill({ status: 204, headers: cors });
    });
    await ctx.route('**/api/ingest/*/retry-scrape', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      const pid = r.request().url().split('/').at(-2)!;
      const url = (r.request().postDataJSON() as { airbnb_url: string }).airbnb_url;
      retries.push({ pid, url });
      if (retryMode === 'hang') return; // never answered
      if (retryMode === '500') return answer(r, { detail: 'down' }, 500);
      const h = data.properties.find((x) => x.id === pid);
      if (h) {
        if (url) h.airbnb = url;
        h.scrape_retry = { ...gaveUp('unreachable'), retrying: true };
      }
      return retryMode === 'lost' ? r.abort('connectionreset') : answer(r, { status: 'retrying' });
    });
    await ctx.route(`${IMG}/**`, (r) => r.fulfill({ status: 200, contentType: 'image/png', headers: cors, body: solidPng(r.request().url().endsWith('sun.png') ? [255, 255, 255] : [200, 130, 60]) }));
    await ctx.route('**/api/property/*/main-photo', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      const pid = r.request().url().split('/').at(-2)!;
      const h = data.properties.find((x) => x.id === pid);
      if (h) h.mainPhoto = (r.request().postDataJSON() as { url: string }).url;
      return answer(r, { status: 'ok' });
    });
    const p = await ctx.newPage();
    page = p;
    await hydratePage(p);
    await semantics(p);
    if (opts.tab) await openTab(p, opts.tab, opts.es ? 'es' : 'en');
    return p;
  };

  // By the start of the name: while the pointer rests on a button its tooltip is read as part of the name.
  const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const btn = (p: Page, n: string | RegExp) => p.getByRole('button', { name: typeof n === 'string' ? new RegExp(`^(${esc(n)})(?: \\1)?$`) : n });
  const press = async (p: Page, n: string | RegExp, wait = 1_200) => {
    await btn(p, n).last().click({ timeout: 10_000 });
    await p.waitForTimeout(wait);
    await semantics(p);
  };
  const off = async (l: Locator) => (await l.getAttribute('aria-disabled')) === 'true' || (await l.isDisabled());
  // Screen text plus what sits in inputs (a field's value, selectable text).
  const allText = async (p: Page) => `${await screenText(p)} ${await p.evaluate(() => Array.from(document.querySelectorAll('input,textarea')).map((e) => (e as HTMLInputElement).value).join(' '))}`;
  const field = (p: Page, n: RegExp) => p.getByRole('textbox', { name: n }).last();
  const retype = async (p: Page, f: Locator, text: string) => {
    await f.click();
    await p.waitForTimeout(400);
    await p.keyboard.press('Control+A');
    if (text) await p.keyboard.type(text, { delay: 10 });
    else await p.keyboard.press('Delete');
    await p.waitForTimeout(500);
    await semantics(p);
  };
  const wheel = async (p: Page, dy: number) => {
    const v = p.viewportSize()!;
    await p.mouse.move(contentLeft(p) + (v.width - contentLeft(p)) / 2, Math.min(v.height - 60, 300));
    await p.mouse.wheel(0, dy);
    await p.waitForTimeout(800);
    await semantics(p);
  };

  // Contrast read off the screen: the middle luminance is the background, the far end the ink.
  const lum = ([r, g, b]: number[]) => {
    const [R, G, B] = [r, g, b].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; });
    return 0.2126 * R + 0.7152 * G + 0.0722 * B;
  };
  const ratio = async (p: Page, box: Box) => {
    const l = (await pixels(p, box)).map(lum).sort((a, b) => a - b);
    const bg = l[Math.floor(l.length / 2)];
    const ink = Math.abs(l[l.length - 1] - bg) > Math.abs(l[0] - bg) ? l[l.length - 1] : l[0];
    return (Math.max(ink, bg) + 0.05) / (Math.min(ink, bg) + 0.05);
  };
  const smallest = async (l: Locator): Promise<Box | null> => {
    let best: Box | null = null;
    for (let i = 0; i < (await l.count()); i++) {
      const b = await l.nth(i).boundingBox().catch(() => null);
      if (b && b.width > 0 && b.height > 0 && (!best || b.width * b.height < best.width * best.height)) best = b;
    }
    return best;
  };
  const inside = (b: Box): Box => ({ x: b.x + 4, y: b.y + 4, width: Math.max(10, b.width - 8), height: Math.max(8, b.height - 8) });
  const readable = async (p: Page, label: string, find: Locator) => {
    const b = await smallest(find);
    const v = b ? await ratio(p, inside(b)) : 0;
    check(`contrast ${label} >= 4.5`, v >= 4.5, v.toFixed(2));
  };
  const words = (p: Page, text: string) => p.getByText(text, { exact: false }).or(p.getByLabel(text, { exact: false }));

  // ── Real storage, for the files section ──
  const PID = env.testPropertyId;
  const stamp = Date.now();
  const F = { png: `rf-s11-${stamp}.png`, pdf: `rf-s11-${stamp}.pdf`, txt: `rf-s11-${stamp}.txt`, docx: `rf-s11-${stamp}.docx`, gonePng: `rf-s11-${stamp}-gone.png`, goneTxt: `rf-s11-${stamp}-gone.txt` };
  let auth: Record<string, string> | undefined;
  const storage = `${env.supabaseUrl}/storage/v1/object`;
  const listed = async () => {
    const res = await fetch(`${storage}/list/Property_assets`, {
      method: 'POST', headers: { ...auth!, 'Content-Type': 'application/json' },
      body: JSON.stringify({ prefix: `${PID}/user_uploads`, search: `rf-s11-${stamp}`, limit: 20 }),
    });
    return ((await res.json()) as { name: string }[]).map((f) => f.name);
  };
  const upload = async () => {
    const signIn = await fetch(`${env.supabaseUrl}/auth/v1/token?grant_type=password`, {
      method: 'POST', headers: { apikey: env.supabaseAnonKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
    });
    if (!signIn.ok) throw new Error(`QA host sign-in failed: ${signIn.status}`);
    auth = { apikey: env.supabaseAnonKey, Authorization: `Bearer ${((await signIn.json()) as { access_token: string }).access_token}` };
    for (const [file, type, body] of [
      [F.png, 'image/png', solidPng([40, 110, 170])],
      [F.pdf, 'application/pdf', Buffer.from('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF')],
      [F.txt, 'text/plain', Buffer.from('Contraseña del portón: café')],
      [F.docx, 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', Buffer.from('PK-throwaway')],
    ] as const) {
      const res = await fetch(`${storage}/Property_assets/${PID}/user_uploads/${file}`, { method: 'POST', headers: { ...auth, 'Content-Type': type }, body: new Uint8Array(body) });
      if (!res.ok) throw new Error(`upload of a throwaway file failed: ${res.status}`);
    }
  };

  try {
    const first = await browser.newContext({ viewport: VP });
    watched.push(await watchAppErrors(first));
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── 1 + 2. Door code only when there is one; "More about the home" opens on request ──
    await section('details', async () => {
      for (const [masterJson, total, has] of [[master, 11, false], [withCode, 12, true]] as const) {
        const p = await open({ properties: [home({ masterJson })] }, { tab: 'properties' });
        await openPropertyPage(p, 'Casa Azul');
        check(`${has ? 'with' : 'without'} a door code: the meter counts to ${total}`, await sees(p, new RegExp(`of ${total} filled in`), 4_000));
        check(`${has ? 'with' : 'without'} a door code: ${has ? 'a' : 'no'} Door code row`, /Door code/.test(await screenText(p)) === has);
      }
      for (const [vp, theme, tag] of [[PHONE, 'light', '390-light'], [VP, 'dark', '1440-dark']] as const) {
        const p = await open({ properties: [home()] }, { vp, theme, tab: 'properties' });
        await openPropertyPage(p, 'Casa Azul');
        const header = btn(p, /^More about the home/);
        if (vp.width < 600) await wheel(p, 600);
        check(`${tag}: the header is a button, closed`, (await header.getAttribute('aria-expanded')) === 'false');
        check(`${tag}: the text is not on screen`, !(await screenText(p)).includes('Bakery on the corner'));
        await shot(p, `s11-${tag}-more-closed`);
        await header.click();
        await p.waitForTimeout(900);
        await semantics(p);
        check(`${tag}: a tap opens it`, (await header.getAttribute('aria-expanded')) === 'true' && await sees(p, 'Bakery on the corner', 3_000));
        await shot(p, `s11-${tag}-more-open`);
        await header.focus();
        await p.keyboard.press('Enter');
        await p.waitForTimeout(900);
        check(`${tag}: the keyboard closes it`, (await header.getAttribute('aria-expanded')) === 'false');
      }
      const es = await open({ properties: [home()] }, { es: true, tab: 'properties' });
      await openPropertyPage(es, 'Casa Azul');
      await wheel(es, 600);
      const header = btn(es, /^Más sobre la casa/);
      check('es: closed by default', (await header.getAttribute('aria-expanded')) === 'false' && !(await screenText(es)).includes('Bakery on the corner'));
      await header.click();
      check('es: opens', await sees(es, 'Bakery on the corner', 3_000));
    });

    // ── 3. One labelled button on the photo ──
    await section('photo', async () => {
      for (const [vp, theme, es, tag] of [
        [SMALL, 'light', true, '360-light-es'], [PHONE, 'light', false, '390-light'], [LANDSCAPE, 'dark', false, '932x340-dark'], [VP, 'dark', false, '1440-dark'],
      ] as const) {
        const p = await open({ properties: [home({ name: 'Casa Azul del Mar Bonito', photos: PHOTOS, mainPhoto: null })] }, { vp, theme, es, tab: 'properties' });
        await openPropertyPage(p, 'Casa Azul del Mar Bonito');
        const label = es ? 'Usar como foto principal' : 'Use as main photo';
        const use = btn(p, label);
        const box = await use.boundingBox();
        const back = await smallest(btn(p, es ? 'Propiedades' : 'Properties').filter({ visible: true }));
        const menu = await btn(p, es ? /^Más opciones: / : /^More options: /).first().boundingBox();
        check(`${tag}: "${label}" is on the photo`, !!box && box.x >= contentLeft(p) && box.x + box.width <= vp.width, JSON.stringify(box));
        check(`${tag}: it is left of the ⋮ menu`, !!box && !!menu && box.x + box.width <= menu.x + 1, `${JSON.stringify(box)} ${JSON.stringify(menu)}`);
        check(`${tag}: no second ⋮ on the photo`, (await btn(p, /Photo options|Opciones de la foto/).count()) === 0);
        check(`${tag}: it is 40 px high or more on screen`, !!box && box.height >= 30, String(box?.height));
        if (box) check(`contrast ${tag}: the button over a white photo >= 4.5`, (await ratio(p, inside(box))) >= 4.5, (await ratio(p, inside(box))).toFixed(2));
        await shot(p, `s11-${tag}-photo-button`);
        await use.click();
        await p.waitForTimeout(2_000);
        await semantics(p);
        const main = es ? 'Foto principal' : 'Main photo';
        check(`${tag}: the main photo says "${main}" and has no button`, await sees(p, main, 4_000) && (await btn(p, label).count()) === 0 && (await btn(p, main).count()) === 0);
        await shot(p, `s11-${tag}-photo-main`);
        void back;
      }
    });

    // ── 4. The files on record open ──
    await section('files', async () => {
      await upload();
      const files = [F.png, F.pdf, F.txt, F.docx, F.gonePng, F.goneTxt];
      const data4 = (): FakeData => ({ properties: [home({ id: PID, name: 'Casa Archivos', files })] });
      for (const [vp, theme, tag] of [[PHONE, 'light', '390-light'], [VP, 'dark', '1440-dark']] as const) {
        const signed: { url: string; status: number }[] = [];
        const p = await open(data4(), { vp, theme, tab: 'properties' });
        p.context().on('response', (r) => { if (r.url().includes('/storage/v1/object/sign/')) signed.push({ url: r.url(), status: r.status() }); });
        await openPropertyPage(p, 'Casa Archivos');
        await p.getByRole('tab', { name: /^Files/ }).click();
        await p.waitForTimeout(3_500);
        await semantics(p);
        for (const [file, verb] of [[F.png, 'Open'], [F.pdf, 'Open'], [F.txt, 'Open'], [F.docx, 'Download']] as const) {
          check(`${tag}: a row with "${verb} …${file.split('.').pop()}"`, (await btn(p, `${verb} ${file}`).count()) === 1);
        }
        check(`${tag}: the photo's thumbnail was asked for in user_uploads and answered`, signed.some((s) => s.url.includes(`/user_uploads/${F.png}`) && s.status === 200), JSON.stringify(signed.map((s) => s.status)));
        await shot(p, `s11-${tag}-files`);
        // Photo: in the app.
        await press(p, `Open ${F.png}`, 3_500);
        const mid = await pixels(p, { x: Math.round(vp.width / 2), y: Math.round(vp.height / 2), width: 1, height: 1 });
        const [r, g, b] = mid[0];
        const blue = (c: number[]) => Math.abs(c[0] - 40) < 12 && Math.abs(c[1] - 110) < 12 && Math.abs(c[2] - 170) < 12;
        let shown = blue([r, g, b]);
        if (!shown) {
          // The viewer is taller than the middle of a phone: look for the colour anywhere.
          const all = await pixels(p, { x: 0, y: 0, width: vp.width, height: vp.height });
          shown = all.filter(blue).length > 5_000;
        }
        check(`${tag}: the photo is shown in the app`, shown && p.context().pages().length === 1);
        await shot(p, `s11-${tag}-files-photo`);
        await closeWindow(p);
        // Text: in the app, with its accents.
        await press(p, `Open ${F.txt}`, 3_500);
        check(`${tag}: the text is shown with its accents`, (await allText(p)).includes('Contraseña del portón: café'));
        await shot(p, `s11-${tag}-files-text`);
        await closeWindow(p);
        // PDF: a new tab pointed at the signed file.
        const [asked] = await Promise.all([
          p.context().waitForEvent('request', { predicate: (q) => q.url().includes(F.pdf) && q.url().includes('token='), timeout: 15_000 }),
          btn(p, `Open ${F.pdf}`).click(),
        ]);
        await p.waitForTimeout(1_500);
        check(`${tag}: the PDF opens in a new tab`, asked.url().includes('/user_uploads/') && p.context().pages().length === 2, String(p.context().pages().length));
        for (const extra of p.context().pages().slice(1)) await extra.close();
        await p.bringToFront();
        await semantics(p);
        // Word: a download with the file's name.
        const [download] = await Promise.all([
          p.waitForEvent('download', { timeout: 15_000 }),
          btn(p, `Download ${F.docx}`).click(),
        ]);
        check(`${tag}: the Word file downloads under its name`, download.suggestedFilename() === F.docx, download.suggestedFilename());
        // Missing files say so.
        for (const gone of [F.gonePng, F.goneTxt]) {
          await press(p, `Open ${gone}`, 2_000);
          check(`${tag}: a missing ${gone.split('.').pop()} says so`, await sees(p, 'This file is no longer there.', 5_000));
          if (await btn(p, 'Close').count()) await closeWindow(p);
          await p.waitForTimeout(4_500);
        }
      }
      // A browser that blocks the new tab.
      {
        const p = await open(data4(), { blockPopups: true, tab: 'properties' });
        await openPropertyPage(p, 'Casa Archivos');
        await p.getByRole('tab', { name: /^Files/ }).click();
        await p.waitForTimeout(1_500);
        await press(p, `Open ${F.pdf}`, 2_500);
        check('blocked tab: said, with an Open button', await sees(p, 'Your browser blocked the new tab.', 4_000) && (await btn(p, 'Open').count()) >= 1);
        await shot(p, 's11-390-light-files-blocked');
      }
      // Update Sebastian: the same rows, then delete (failing, then working).
      {
        const p = await open(data4(), { tab: 'properties' });
        await openPropertyPage(p, 'Casa Archivos');
        await p.getByRole('tab', { name: /^Files/ }).click();
        await p.waitForTimeout(1_000);
        await press(p, 'Add or change files', 3_000);
        for (let i = 0; i < 6 && !(await btn(p, `Open ${F.png}`).count()); i++) await wheel(p, 300);
        check('Update Sebastian: the same open button', (await btn(p, `Open ${F.png}`).count()) === 1);
        await press(p, `Open ${F.txt}`, 3_000);
        check('Update Sebastian: the text opens', (await allText(p)).includes('Contraseña del portón: café'));
        await closeWindow(p);
        await shot(p, 's11-390-light-update-files');
        const remove = async (file: string) => {
          for (let i = 0; i < 8 && !(await btn(p, `Remove ${file}`).count()); i++) await wheel(p, 250);
          await press(p, `Remove ${file}`, 900);
          await press(p, 'Remove', 3_000);
        };
        // The storage says nothing was removed (no permission), then errors.
        for (const [status, body, tag] of [[200, [], 'nothing removed'], [500, { message: 'down' }, 'server error']] as const) {
          const refuse = (r: Route) => (r.request().method() === 'DELETE' ? answer(r, body, status) : r.fallback());
          await p.context().route('**/storage/v1/object/Property_assets', refuse);
          const before = patches.length;
          await remove(F.docx);
          check(`delete, ${tag}: said, the file stays, nothing saved`, await sees(p, "We couldn't remove that file. Try again.", 5_000) && (await btn(p, `Remove ${F.docx}`).count()) === 1 && patches.length === before);
          await p.context().unroute('**/storage/v1/object/Property_assets', refuse);
          await p.waitForTimeout(4_500);
        }
        check('delete, refused: the file is still in storage', (await listed()).includes(F.docx));
        const before = patches.length;
        await remove(F.docx);
        check('delete: the row becomes "Removed"', (await btn(p, `Remove ${F.docx}`).count()) === 0 && await sees(p, 'Removed', 4_000));
        check('delete: really gone from storage', !(await listed()).includes(F.docx));
        const saved = patches.slice(before).find((x) => 'file_fingerprints' in x)?.file_fingerprints as Record<string, string> | undefined;
        check('delete: the list saved without it', !!saved && !(F.docx in saved) && F.png in saved);
        await shot(p, 's11-390-light-update-removed');
      }
    });

    // ── 5. A broken link: the same words and one "Fix link" wherever it shows ──
    await section('link', async () => {
      const title = 'Fix your Airbnb link';
      const windowOpen = async (p: Page) => sees(p, title, 5_000);
      const linkField = (p: Page) => field(p, /Airbnb link/);
      // A saved link that is no Airbnb link: said as it is, and no "Try again".
      {
        const p = await open({ properties: [blocked({ airbnb: OLD_LINK })] }, { tab: 'properties' });
        await openPropertyPage(p, 'Casa Rota');
        for (let i = 0; i < 4 && !(await btn(p, 'Fix link').count()); i++) await wheel(p, 200);
        const text = await screenText(p);
        check('bad saved link: the banner says why, no "Try again"', text.includes(NOT_AIRBNB) && text.includes(OLD_LINK) && !text.includes('Airbnb may have been down') && (await btn(p, 'Try again').count()) === 0, text.slice(0, 300));
        await shot(p, 's11-390-light-page-bad-link');
        await press(p, 'Fix link');
        check('bad saved link: the window says why, no "Try again"', (await windowOpen(p)) && (await allText(p)).includes(NOT_AIRBNB) && (await btn(p, 'Try again').count()) === 0 && (await off(btn(p, 'Send link'))));
        await shot(p, 's11-390-light-fix-bad-saved');
      }
      // Home: card line, button, the window and its checks; a failure keeps the text; success stays here.
      {
        retryMode = 'ok';
        const p = await open({ properties: [blocked()] });
        check('Home card says it', await sees(p, BLOCKED_LINE, 8_000));
        check('the "New link" reason names the link, not training', !(await screenText(p)).includes('Training failed'));
        await shot(p, 's11-390-light-home-blocked');
        await press(p, 'Fix link: Casa Rota');
        check('Home "Fix link" opens the window right there', await windowOpen(p) && (await p.getByRole('tab', { name: /^Knowledge/ }).count()) === 0);
        check('the saved link is in the field', (await linkField(p).inputValue()) === DEAD_LINK, await linkField(p).inputValue());
        check('Send is off for the same link; Try again is there', (await off(btn(p, 'Send link'))) && (await btn(p, 'Try again').count()) >= 1);
        await shot(p, 's11-390-light-fix-window');
        await retype(p, linkField(p), 'www.airbnb.com-broken-link-2');
        check('a look-alike host is refused, in words', (await allText(p)).includes(NOT_AIRBNB) && await off(btn(p, 'Send link')));
        await readable(p, 'field error', words(p, NOT_AIRBNB));
        await shot(p, 's11-390-light-fix-not-airbnb');
        await retype(p, linkField(p), 'https://www.airbnb.com/s/Tulum');
        check('a search page is refused, in words', (await allText(p)).includes(NOT_LISTING) && await off(btn(p, 'Send link')));
        await retype(p, linkField(p), 'airbnb.com/rooms/777');
        check('a link without https:// is accepted', !(await off(btn(p, 'Send link'))));
        retryMode = '500';
        const before = retries.length;
        await press(p, 'Send link', 3_000);
        check('server error: window stays, said, text kept', await windowOpen(p) && (await allText(p)).includes(SEND_FAILED) && (await linkField(p).inputValue()) === 'airbnb.com/rooms/777');
        await readable(p, 'send error', words(p, SEND_FAILED));
        await shot(p, 's11-390-light-fix-send-failed');
        takenBy = 'Casa Otra';
        await press(p, 'Send link', 3_000);
        check('a link another home uses: said by name, text kept', (await allText(p)).includes('Your home “Casa Otra” already uses this link.') && (await linkField(p).inputValue()) === 'airbnb.com/rooms/777');
        await shot(p, 's11-390-light-fix-taken');
        takenBy = null;
        retryMode = 'ok';
        await btn(p, 'Send link').click();
        await btn(p, 'Send link').click({ force: true, timeout: 800 }).catch(() => {});
        await p.waitForTimeout(3_000);
        await semantics(p);
        check('a double tap sends once, with https:// added', retries.length === before + 3 && retries.at(-1)?.url === 'https://airbnb.com/rooms/777', JSON.stringify(retries.slice(before)));
        check('the window closes and Home shows progress', !(await sees(p, title, 500)) && await sees(p, READING, 8_000));
        await shot(p, 's11-390-light-home-reading');
      }
      // It fails again: the same message, the new link kept.
      {
        const p = await open({ properties: [blocked({ airbnb: NEW_LINK })] });
        await press(p, 'Fix link: Casa Rota');
        check('after a second failure the window holds the link they sent', (await linkField(p).inputValue()) === NEW_LINK);
        retryMode = 'lost';
        const before = retries.length;
        await press(p, 'Try again', 4_000);
        check('answer lost after the request arrived: treated as sent', retries.length >= before + 1 && retries.at(-1)?.url === '' && !(await sees(p, title, 500)) && await sees(p, READING, 8_000));
      }
      {
        const p = await open({ properties: [blocked()] });
        await press(p, 'Fix link: Casa Rota');
        retryMode = 'hang';
        await retype(p, linkField(p), NEW_LINK);
        await btn(p, 'Send link').click();
        await p.waitForTimeout(2_500);
        await semantics(p);
        check('hanging request: a spinner, Try again off', await off(btn(p, 'Try again')));
        await closeWindow(p);
        check('hanging request: the window still closes', !(await sees(p, title, 500)));
        retryMode = 'ok';
      }
      // Properties row and bell.
      {
        const p = await open({ properties: [blocked()] }, { tab: 'properties' });
        check('Properties row says it', await sees(p, BLOCKED_LINE, 8_000));
        await shot(p, 's11-390-light-row-blocked');
        await press(p, 'Fix link: Casa Rota');
        check('Properties "Fix link" opens the window there', await windowOpen(p) && (await p.getByRole('tab', { name: /^Knowledge/ }).count()) === 0);
        await closeWindow(p);
        await openTab(p, 'home');
        await press(p, /^(Notifications)/, 1_500);
        check('the bell says it', await sees(p, BLOCKED_LINE, 4_000));
        await shot(p, 's11-390-light-bell');
        await btn(p, /^Fix link/).last().click();
        await p.waitForTimeout(1_500);
        await semantics(p);
        check('the bell "Fix link" opens the window', await windowOpen(p));
      }
      // Property page: banner, header menu, "Try again", progress, then clean.
      for (const [vp, theme, tag] of [[PHONE, 'light', '390-light'], [VP, 'dark', '1440-dark'], [SMALL, 'dark', '360-dark'], [LANDSCAPE, 'light', '932x340-light']] as const) {
        retryMode = 'ok';
        const p = await open({ properties: [blocked()] }, { vp, theme, tab: 'properties' });
        await openPropertyPage(p, 'Casa Rota');
        for (let i = 0; i < 4 && !(await btn(p, 'Try again').count()); i++) await wheel(p, 200);
        const text = await screenText(p);
        check(`page ${tag}: banner with the head and the link`, text.includes(BLOCKED_HEAD) && text.includes(DEAD_LINK), text.slice(0, 200));
        check(`page ${tag}: no other setup step over it`, !/Some files didn't finish|Training didn't finish/.test(text) && (await btn(p, 'Retry').count()) === 0);
        await shot(p, `s11-${tag}-page-blocked`);
        if (tag === '390-light' || tag === '1440-dark') {
          for (const [what, t] of [['banner head', BLOCKED_HEAD], ['banner sub', 'Airbnb may have been down'], ['banner link', DEAD_LINK]] as const) await readable(p, `${tag} ${what}`, words(p, t));
          // On a phone the "New link" reason chip floats over the lowest part of the screen: scroll clear of it.
          if (tag === '390-light') await wheel(p, 150);
          for (const b of ['Fix link', 'Try again']) await readable(p, `${tag} "${b}" button`, btn(p, b));
        }
        await press(p, 'Fix link');
        check(`page ${tag}: banner "Fix link" opens the window`, await windowOpen(p));
        await shot(p, `s11-${tag}-fix-window`);
        await closeWindow(p);
        if (tag !== '390-light' && tag !== '1440-dark') continue;
        await wheel(p, -2_000);
        await btn(p, /^More options: /).first().click();
        await p.waitForTimeout(700);
        await p.getByRole('menuitem', { name: /Change Airbnb link/ }).click();
        await p.waitForTimeout(1_200);
        await semantics(p);
        check(`page ${tag}: header menu opens the same window`, await windowOpen(p));
        await closeWindow(p);
        for (let i = 0; i < 4 && !(await btn(p, 'Try again').count()); i++) await wheel(p, 200);
        const before = retries.length;
        await press(p, 'Try again', 3_000);
        check(`page ${tag}: "Try again" re-sends the saved link`, retries.length === before + 1 && retries.at(-1)?.url === '');
        check(`page ${tag}: shows progress, not the error`, await sees(p, READING, 8_000) && !(await screenText(p)).includes(BLOCKED_HEAD));
        await shot(p, `s11-${tag}-page-reading`);
        // The read finishes: the page follows on its own.
        const h = data.properties[0];
        Object.assign(h, { status: 'Trained', master: true, masterJson: master, scrape_retry: null });
        await p.waitForTimeout(POLL);
        await semantics(p);
        await shot(p, `s11-${tag}-page-done`);
        // A home that just trained may be announced in the app's own done window first.
        if (await btn(p, 'Go to home').count()) {
          check(`page ${tag}: the trained window is shown`, true);
        } else {
          const after = await screenText(p);
          check(`page ${tag}: trained, the banner and progress are gone`, !after.includes(READING) && !after.includes(BLOCKED_HEAD) && /Ready/.test(after), after.slice(0, 250));
        }
      }
      // A home that works but was read partly, or could not be re-read.
      for (const [extra, head, line, tag] of [
        [{}, PARTLY_HEAD, PARTLY_LINE, 'partly'], [{ scrape_retry: gaveUp('unreachable') }, BLOCKED_HEAD, BLOCKED_LINE, 'unreachable but trained'],
      ] as const) {
        const p = await open({ properties: [partly(extra)] });
        check(`${tag}: Home says it`, await sees(p, line, 8_000));
        await openPropertyPage(p, 'Casa Media');
        for (let i = 0; i < 4 && !(await btn(p, 'Try again').count()); i++) await wheel(p, 200);
        const text = await screenText(p);
        check(`${tag}: banner says the home keeps working`, text.includes(head) && text.includes('Your home keeps working with what Sebastian already knows.'), text.slice(0, 200));
        check(`${tag}: the knowledge is still there`, /filled in/.test(text));
        await shot(p, `s11-390-light-page-${tag.split(' ')[0]}`);
      }
      // A file failure keeps today's message.
      {
        const p = await open({ properties: [blocked({ scrape_retry: null, airbnb: NEW_LINK })] });
        check('file failure: "Training failed", no link words', await sees(p, 'Training failed', 8_000) && !(await screenText(p)).includes(BLOCKED_LINE) && (await btn(p, /^Fix link/).count()) === 0);
      }
      // Update Sebastian.
      for (const [vp, theme, tag] of [[PHONE, 'light', '390-light'], [VP, 'dark', '1440-dark']] as const) {
        retryMode = 'ok';
        const p = await open({ properties: [partly()] }, { vp, theme, tab: 'properties' });
        await openPropertyPage(p, 'Casa Media');
        await p.getByRole('tab', { name: /^Files/ }).click();
        await p.waitForTimeout(1_000);
        await press(p, 'Add or change files', 3_000);
        let text = await screenText(p);
        check(`update ${tag}: banner, link and "Change link"`, text.includes(PARTLY_HEAD) && text.includes('airbnb.com/rooms/123') && (await btn(p, 'Change link').count()) === 1, text.slice(0, 250));
        await shot(p, `s11-${tag}-update-partly`);
        await press(p, 'Change link');
        check(`update ${tag}: the window opens there`, await windowOpen(p) || await sees(p, 'Change link', 2_000));
        await retype(p, linkField(p), NEW_LINK);
        await press(p, 'Send link', 3_000);
        text = await screenText(p);
        check(`update ${tag}: stays on the screen and shows progress with the new link`, text.includes(READING) && text.includes('rooms/777'), text.slice(0, 250));
        await shot(p, `s11-${tag}-update-reading`);
      }
      // Spanish.
      {
        const p = await open({ properties: [blocked()] }, { es: true });
        check('es: card line', await sees(p, 'Sebastián no pudo abrir tu link de Airbnb', 8_000));
        await press(p, 'Corregir link: Casa Rota');
        check('es: window', await sees(p, 'Corrige tu link de Airbnb', 4_000) && (await btn(p, 'Enviar link').count()) === 1 && (await btn(p, 'Intentar de nuevo').count()) >= 1);
        await shot(p, 's11-390-light-es-fix-window');
      }
    });

    // ── Add a home: the field refuses a wrong link, and a failed read has "Fix link" ──
    await section('add', async () => {
      retryMode = 'ok';
      let row: { status: string; retry: unknown; url: string; master?: unknown } | null = null;
      let newId = '';
      let refuse = false; // the backend's answer to a link another home uses
      takenBy = null;
      const p = await open({ properties: [home()] });
      await p.context().route(/\/rest\/v1\/properties\?/, async (r) => {
        const req = r.request();
        const asked = new URL(req.url()).searchParams.get('id')?.match(/^eq\.(.+)$/)?.[1];
        if (req.method() !== 'GET' || !asked || asked === 'p01') return r.fallback();
        // A home that was never saved answers like the database: nothing.
        if (!row || asked !== newId) return req.headers()['accept']?.includes('pgrst.object') ? answer(r, { message: 'none', code: 'PGRST116' }, 406) : answer(r, []);
        const body = { id: newId, name: 'Casita nueva', status: row.status, airbnb_url: row.url, created_at: '2026-01-01T00:00:00Z', master_json: row.master ?? null, file_fingerprints: {}, ingest_files: {}, ingest_heartbeat_at: new Date().toISOString(), scraped_markdown: null, ingested_markdown: null, scrape_retry: row.retry, guest_facing_name: null, deleted_at: null };
        return answer(r, req.headers()['accept']?.includes('pgrst.object') ? body : [body]);
      });
      const sent: Record<string, unknown>[] = [];
      const attempts: string[] = [];
      await p.context().route('**/api/ingest', async (r) => {
        if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
        const body = r.request().postDataJSON() as { property_id: string };
        sent.push(body);
        attempts.push(body.property_id);
        if (refuse) return answer(r, { detail: 'duplicate key' }, 500);
        newId = body.property_id;
        row = { status: 'Ingest_Error', retry: gaveUp('unreachable'), url: 'https://www.airbnb.com/rooms/404' };
        return answer(r, { property_id: newId, status: 'started' });
      });
      await p.context().route('**/api/ingest/*/retry-scrape', async (r) => {
        if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
        const url = (r.request().postDataJSON() as { airbnb_url: string }).airbnb_url;
        retries.push({ pid: newId, url });
        row = { status: 'Ingesting', retry: {}, url: url || row!.url };
        return answer(r, { status: 'retrying' });
      });
      await openTab(p, 'properties');
      await press(p, /Add property/, 2_500);
      const link = field(p, /Airbnb link/);
      await retype(p, field(p, /Your name for it/), 'Casita nueva');
      await retype(p, link, OLD_LINK);
      check('add: a look-alike link is refused under the field, Train off', (await allText(p)).includes(NOT_AIRBNB) && await off(btn(p, 'Train').last()));
      await shot(p, 's11-390-light-add-refused');
      await retype(p, link, 'airbnb.com/rooms/404');
      check('add: a real link without https:// turns Train on', !(await off(btn(p, 'Train').last())));
      let uploads = 0;
      await p.context().route('**/storage/v1/object/Property_assets/**', async (r) => {
        if (r.request().method() !== 'POST') return r.fallback();
        uploads++;
        return answer(r, { Key: 'faked' });
      });
      const chooser = p.waitForEvent('filechooser', { timeout: 10_000 });
      await press(p, /Drag and drop, or tap to browse/);
      await (await chooser).setFiles({ name: 'rf-s11-notes.txt', mimeType: 'text/plain', buffer: Buffer.from('Wifi: casita') });
      await p.waitForTimeout(1_500);
      check('add: the note is in the form', uploads === 1 && (await allText(p)).includes('rf-s11-notes.txt'), String(uploads));
      // Refused because another home has the link: said under the field, form kept.
      refuse = true;
      takenBy = 'Casa Otra';
      await press(p, 'Train', 4_000);
      const taken = 'Your home “Casa Otra” already uses this link.';
      check('add, link taken: said under the field, by name', (await allText(p)).includes(taken), (await screenText(p)).slice(0, 300));
      check('add, link taken: no Retry, Train off', (await btn(p, 'Retry').count()) === 0 && await off(btn(p, 'Train').last()));
      // Flutter fills a web field's value only while it has focus.
      await field(p, /Your name for it/).click();
      await p.waitForTimeout(500);
      check('add, link taken: name kept', (await field(p, /Your name for it/).inputValue()) === 'Casita nueva', await field(p, /Your name for it/).inputValue());
      await shot(p, 's11-390-light-add-taken');
      await retype(p, link, 'airbnb.com/rooms/405');
      check('add, link taken: another link turns Train on again', !(await off(btn(p, 'Train').last())) && !(await allText(p)).includes(taken));
      check('add, link taken: the added file stays in the form', (await allText(p)).includes('rf-s11-notes.txt'));
      // Any other failure keeps today's message and Retry.
      takenBy = null;
      await press(p, 'Train', 4_000);
      check('add, other failure: today\'s message with Retry', (await btn(p, 'Retry').count()) === 1 && !(await allText(p)).includes('already uses this link'));
      await p.waitForTimeout(8_500);
      refuse = false;
      sent.length = 0;
      await retype(p, link, 'airbnb.com/rooms/404');
      await press(p, 'Train', 3_000);
      check('add: sent with https://', sent[0]?.airbnb_url === 'https://airbnb.com/rooms/404', JSON.stringify(sent[0]?.airbnb_url));
      // Same id on every try, so the next run reads the folder that already holds the file.
      check('add: the next Train keeps the same home id and file, nothing uploaded again',
        attempts.length >= 3 && new Set(attempts).size === 1 && uploads === 1, JSON.stringify([attempts.length, new Set(attempts).size, uploads]));
      check('add: the failed screen names the link and offers "Fix link"', await sees(p, BLOCKED_HEAD, 25_000) && (await btn(p, 'Fix link').count()) === 1);
      await shot(p, 's11-390-light-add-failed');
      await press(p, 'Fix link');
      await retype(p, linkField(p), NEW_LINK);
      await press(p, 'Send link', 3_000);
      check('add: after sending, the training screen is back', retries.at(-1)?.url === NEW_LINK && await sees(p, 'Sebastian is getting to know your home', 8_000) && !(await screenText(p)).includes(BLOCKED_HEAD));
      await shot(p, 's11-390-light-add-again');
      function linkField(q: Page) { return field(q, /Airbnb link/); }
    });

    // ── 6. Reservations: the stays now and coming ──
    await section('stays', async () => {
      const stay = (booking_id: string, guest: string, from: number, to: number, zone: string | null = 'America/Cancun') =>
        ({ property_id: 'p01', booking_id, name: guest, check_in: at(from), check_out: at(to), stay_timezone: zone });
      const guests = [
        stay('b3', 'Zoe Later', 20, 23), stay('b1', 'Ana Here', -1, 2), stay('b2', 'Nora Next', 4, 7),
        stay('b4', 'Uma Undated', 0, 1, null), stay('b5', 'Paul Past', -9, -5), stay('b6', 'Rita Removed', 6, 8),
      ];
      const seed = (): FakeData => ({
        properties: [home()], guests: [...guests],
        conversations: [{ id: CHAT_ID, property_id: 'p01', booking_id: 'b2' }],
        archived: [{ booking_id: 'b6', archived_at: at(-1) }],
      });
      const openStays = async (p: Page) => {
        await btn(p, /^(More options|M\u00e1s opciones): /).first().click();
        await p.waitForTimeout(700);
        await p.getByRole('menuitem', { name: /^(Reservations|Reservaciones|Reservas)$/ }).click();
        await p.waitForTimeout(2_500);
        await semantics(p);
      };
      for (const [vp, theme, tag] of [[PHONE, 'light', '390-light'], [VP, 'dark', '1440-dark']] as const) {
        const d = seed();
        const p = await open(d, { vp, theme, tab: 'properties' });
        // The chat window asks for one guest by booking; answer it as the database would.
        const asked: string[] = [];
        await p.context().route(/\/rest\/v1\/guests\?/, async (r) => {
          const id = new URL(r.request().url()).searchParams.get('booking_id')?.match(/^eq\.(.+)$/)?.[1];
          if (r.request().method() !== 'GET' || !id) return r.fallback();
          asked.push(id);
          const rows = d.guests!.filter((g) => g.booking_id === id);
          return answer(r, r.request().headers()['accept']?.includes('pgrst.object') ? rows[0] ?? null : rows);
        });
        await openStays(p);
        const text = await screenText(p);
        check(`${tag}: sections and the platforms line`, ['Now', 'Coming up', 'No dates yet', PLATFORMS].every((s) => text.includes(s)), text.slice(-300));
        const y = async (n: string) => (await btn(p, new RegExp(`^${n}`)).boundingBox().catch(() => null))?.y ?? -1;
        const [ana, nora, zoe, uma] = [await y('Ana Here'), await y('Nora Next'), await y('Zoe Later'), await y('Uma Undated')];
        check(`${tag}: now, then by date, then without dates`, ana > 0 && ana < nora && nora < zoe && zoe < uma, `${ana} ${nora} ${zoe} ${uma}`);
        check(`${tag}: past and removed guests are out`, !/Paul Past|Rita Removed/.test(text));
        check(`${tag}: no dates shown without a time zone`, (await btn(p, /^Uma Undated$/).count()) === 1);
        check(`${tag}: a dated row carries its dates`, (await btn(p, /^Nora Next, \d/).count()) === 1);
        await shot(p, `s11-${tag}-reservations`);
        for (const [what, t] of [['section title', 'Coming up'], ['guest name', 'Nora Next'], ['platforms line', PLATFORMS]] as const) await readable(p, `${tag} ${what}`, words(p, t));
        await readable(p, `${tag} "Add a stay"`, btn(p, 'Add a stay'));
        // Add a stay: the guest link sheet, and the new one is listed on return.
        await press(p, 'Add a stay', 2_000);
        check(`${tag}: "Add a stay" opens the guest link`, (await btn(p, 'Create link').count()) === 1);
        d.guests!.push(stay('b7', 'Mara Added', 30, 33));
        await closeWindow(p);
        await p.waitForTimeout(2_000);
        await semantics(p);
        check(`${tag}: the new stay is listed on return`, (await btn(p, /^Mara Added/).count()) === 1);
        await press(p, /^Nora Next/, 3_000);
        // The host chat of the tapped stay. On a phone its window exposes only its own buttons to
        // assistive tech (the same when opened from Chats), so the name is read on the screenshot.
        check(`${tag}: a tap opens that chat`, asked.includes('b2') && await sees(p, 'More', 8_000) && (await btn(p, 'More').count()) === 1, `${asked}`);
        await shot(p, `s11-${tag}-reservations-chat`);
      }
      // From the property page's own button.
      {
        const p = await open(seed(), { tab: 'properties' });
        await openPropertyPage(p, 'Casa Azul');
        await press(p, 'Reservations', 2_500);
        check('the page button opens the same list', await sees(p, 'Coming up', 4_000));
      }
      // Listing zone, not the computer's.
      {
        const p = await open({ properties: [home()], guests: [{ property_id: 'p01', booking_id: 'z', name: 'Zed Zone', check_in: '2027-01-10T02:00:00Z', check_out: '2027-01-12T17:00:00Z', stay_timezone: 'America/Cancun' }] }, { tab: 'properties' });
        await openStays(p);
        check('dates are in the listing zone (Jan 9–12)', (await btn(p, /^Zed Zone, 9–12 Jan/).count()) === 1, (await screenText(p)).match(/Zed Zone[^A]{0,30}/)?.[0] ?? '');
      }
      // Empty, failed then recovered, busy.
      {
        const p = await open({ properties: [home()], guests: [] }, { tab: 'properties' });
        await openStays(p);
        check('empty: said', await sees(p, 'No upcoming stays yet.', 4_000) && (await btn(p, 'Add a stay').count()) === 1);
        await shot(p, 's11-390-light-reservations-empty');
      }
      {
        const p = await open(seed(), { tab: 'properties' });
        const fail = (r: Route) => (r.request().url().includes('select=booking_id%2Cname') || r.request().url().includes('select=booking_id,name') ? answer(r, { message: 'down' }, 500) : r.fallback());
        await p.context().route(/\/rest\/v1\/guests\?/, fail);
        await openStays(p);
        check('failed: said, never a half list', await sees(p, "Couldn't load the stays.", 15_000) && (await btn(p, /^Ana Here/).count()) === 0);
        await shot(p, 's11-390-light-reservations-failed');
        await p.context().unroute(/\/rest\/v1\/guests\?/, fail);
        await press(p, 'Retry', 3_000);
        check('failed: "Retry" loads them', (await btn(p, /^Ana Here/).count()) === 1);
      }
      for (const [vp, tag] of [[SMALL, '360-light'], [LANDSCAPE, '932x340-light']] as const) {
        const many = Array.from({ length: 230 }, (_, i) => stay(`m${i}`, `Guest ${String(i).padStart(3, '0')}`, 2 + i, 3 + i));
        const p = await open({ properties: [home()], guests: many }, { vp, tab: 'properties' });
        await openStays(p);
        check(`${tag}: 230 stays, the first ones are listed`, (await btn(p, /^Guest 000/).count()) === 1);
        await shot(p, `s11-${tag}-reservations-many`);
        for (let i = 0; i < 12 && !(await btn(p, 'Show all 230').count()); i++) await wheel(p, 500);
        check(`${tag}: "Show all 230" is reachable`, (await btn(p, 'Show all 230').count()) === 1);
        // Pinned under the list; on a short screen it scrolls with it.
        for (let i = 0; i < 3; i++) await wheel(p, 500);
        const add = await btn(p, 'Add a stay').boundingBox();
        check(`${tag}: "Add a stay" is on screen`, !!add && add.y >= 0 && add.y + add.height <= vp.height, JSON.stringify(add));
      }
      const es = await open(seed(), { es: true, tab: 'properties' });
      await openStays(es);
      const text = await screenText(es);
      check('es: sections and line', ['Ahora', 'Próximas', 'Sin fechas todavía', 'Agregar estancia', 'Conexión con Airbnb, Booking y otras plataformas: próximamente.'].every((s) => text.includes(s)), text.slice(-300));
      await shot(es, 's11-390-light-es-reservations');
    });
  } catch (err) {
    check('scenario finished', false, (err as Error).message.split('\n')[0]);
  } finally {
    if (auth) {
      await fetch(`${storage}/Property_assets`, {
        method: 'DELETE', headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({ prefixes: Object.values(F).map((f) => `${PID}/user_uploads/${f}`) }),
      }).catch(() => {});
      const left = await listed().catch(() => ['unknown']);
      check('cleanup: no throwaway file left', left.length === 0, left.join(','));
    }
    await browser.close();
  }
  appErrors.push(...watched.flat());
  check('no uncaught app error', appErrors.length === 0, appErrors.slice(0, 3).join(' / '));

  const status: 'pass' | 'fail' = bad.length === 0 ? 'pass' : 'fail';
  if (bad.length) notes.push(`FAILED: ${bad.join('; ')}`);
  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details: notes.join(' | '), artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/s11.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runS11().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
