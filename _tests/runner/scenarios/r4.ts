import { chromium, type Browser, type BrowserContext, type Page } from 'playwright';
import { deflateSync } from 'node:zlib';
import { fakeDashboard, type FakeData, type FakeProp } from '../lib/fake-dashboard.ts';
import { contentLeft, hydratePage, loginAs, openPropertyPage, openTab, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { pixels, type Box } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// R4 — property-page-01 (scenarios.md S7)
// A home's page (was the details drawer): header and photos, the three tabs (Resolve only while the
// home has conflicts), the basics with their secrets, the main-photo pick (ok, gone, failing, slow,
// twice), Back and the list's scroll, delete (cancel, failing, working, deleted elsewhere), the
// first-open tips, Spanish, sizes and contrast. Everything on screen is invented in the browser
// (fakeDashboard; the photos, the cover, the main-photo and soft-delete calls are answered here), so
// no staging data is written.

const IMG = 'https://fake-photos.test';
const POOL = `${IMG}/pool.png`;
const BED = `${IMG}/bed.png`;
const DEAD = `${IMG}/dead.png`;
const SUN = `${IMG}/sun.png`; // all white: the worst case under the white title
const PHOTOS = [
  { url: POOL, room: 'pool', description: 'The pool' },
  { url: BED, room: 'bedroom_1', description: 'The bedroom' },
  { url: DEAD, room: 'kitchen', description: 'The kitchen' },
];

// A solid-colour PNG, so no photo has to be fetched.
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
const COLOURS: Record<string, [number, number, number]> = { 'pool.png': [40, 110, 170], 'bed.png': [200, 130, 60], 'cover.png': [60, 150, 90], 'sun.png': [255, 255, 255] };

const masterJson = {
  property_name: 'Casa Azul',
  location: { address: 'Calle 5 #10, Tulum' },
  check_in_out: { check_in_time: '15:00', check_out_time: '11:00', access_code: '4821' },
  amenities: { wifi: { network_name: 'CasaAzul' }, pool: true },
  capacity: { max_guests: 6 },
  house_rules: { smoking: 'No smoking inside' },
};
// 6 of the 12 basics: address, check-in, check-out, door code, wifi name, max guests.
const casa = (extra: Partial<FakeProp> = {}): FakeProp => ({
  id: 'p01', name: 'Casa Azul', status: 'Trained', master: true, masterJson, photos: PHOTOS,
  files: ['house-manual.pdf', 'wifi-photo.jpg'], guestName: 'Blue House', airbnb: 'https://www.airbnb.com/rooms/1', ...extra,
});
const many = (n: number): FakeProp[] => Array.from({ length: n }, (_, i) => ({
  id: `m${String(i).padStart(2, '0')}`, name: `Casa ${String(i + 1).padStart(2, '0')}`, status: 'Trained', master: true,
}));

export async function runR4(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'property-page-01';
  const name = 'R4: Property page (tabs, basics, photos, main photo, back, delete, tips, sizes, es, contrast)';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const browser: Browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let page: Page | undefined;
  let session: Awaited<ReturnType<BrowserContext['storageState']>> | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };

  // Calls answered here: nothing reaches the backend.
  const picks: { pid: string; url: string }[] = [];
  const deletes: string[] = [];
  let signs = 0;
  let mainMode: 'ok' | '422' | '502' | '500' | 'slow' = 'ok';
  let failDelete = false;

  const open = async (data: FakeData, opts: { vp?: { width: number; height: number }; theme?: 'dark' | 'light'; es?: boolean; tips?: boolean } = {}) => {
    const vp = opts.vp ?? VP;
    if (opts.es) data.host = { ui_locale: 'es' } as unknown as FakeData['host'];
    const ctx = await browser.newContext({ viewport: vp, storageState: session, locale: opts.es ? 'es-MX' : 'en-US', hasTouch: vp.width < 600 });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${opts.theme ?? 'dark'}"'); ${opts.tips ? '' : "localStorage.setItem('flutter.post_training_walkthrough_seen', 'true');"} localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');` });
    await fakeDashboard(ctx, data);
    const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'POST' };
    await ctx.route(`${IMG}/**`, (r) => {
      const file = r.request().url().split('/').pop()!;
      if (file === 'dead.png') return r.fulfill({ status: 404, headers: cors, body: '' });
      return r.fulfill({ status: 200, contentType: 'image/png', headers: cors, body: solidPng(COLOURS[file] ?? [90, 90, 90]) });
    });
    // The stored cover: signed, then fetched.
    await ctx.route('**/storage/v1/object/sign/Property_assets/**', (r) => {
      if (r.request().method() === 'POST') {
        signs++;
        return r.fulfill({ status: 200, contentType: 'application/json', headers: cors, body: JSON.stringify({ signedURL: `/object/sign/Property_assets/x/hero_image/main.jpg?token=t${signs}` }) });
      }
      return r.fulfill({ status: 200, contentType: 'image/png', headers: cors, body: solidPng(COLOURS['cover.png']) });
    });
    await ctx.route('**/api/property/*/main-photo', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      const pid = r.request().url().split('/').at(-2)!;
      const url = (r.request().postDataJSON() as { url: string }).url;
      picks.push({ pid, url });
      if (mainMode === 'slow') await new Promise((done) => setTimeout(done, 2_500));
      const code = mainMode === '422' ? 422 : mainMode === '502' ? 502 : mainMode === '500' ? 500 : 200;
      if (code === 200) { const h = data.properties.find((x) => x.id === pid); if (h) h.mainPhoto = url; }
      return r.fulfill({ status: code, contentType: 'application/json', headers: cors, body: JSON.stringify(code === 200 ? { status: 'ok' } : { detail: 'x' }) });
    });
    await ctx.route('**/api/property/*/soft-delete', async (r) => {
      if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
      const pid = r.request().url().split('/').at(-2)!;
      deletes.push(pid);
      if (!failDelete) data.properties = data.properties.filter((x) => x.id !== pid);
      return r.fulfill({ status: failDelete ? 500 : 200, contentType: 'application/json', headers: cors, body: JSON.stringify(failDelete ? { detail: 'down' } : { status: 'ok' }) });
    });
    const p = await ctx.newPage();
    await hydratePage(p);
    page = p;
    await semantics(p);
    try {
      await openTab(p, 'properties', opts.es ? 'es' : 'en');
    } catch (e) {
      notes.push(`openTab failed (${vp.width}x${vp.height} ${opts.theme ?? 'dark'}): ${String(e).slice(0, 400)}`);
      throw e;
    }
    await p.waitForTimeout(1_500);
    return { ctx, p };
  };

  // By the start of the name: while the pointer rests on a button its tooltip is read as part of the name.
  const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const btn = (p: Page, n: string | RegExp) => p.getByRole('button', { name: typeof n === 'string' ? new RegExp(`^(${esc(n)})(?: \\1)?$`) : n });
  const tab = (p: Page, n: RegExp) => p.getByRole('tab', { name: n });
  const onPage = async (p: Page) => (await tab(p, /^(Overview|Resumen)/).count()) > 0;
  const selected = async (p: Page, n: RegExp) => ((await tab(p, n).first().getAttribute('aria-selected').catch(() => null)) ?? '') === 'true';
  const goTab = async (p: Page, n: RegExp) => { await tab(p, n).first().click(); await p.waitForTimeout(900); };
  // The ‹ arrow: the button named "Properties" at the top of the content (not the bar's or sidebar's).
  const back = async (p: Page) => {
    for (const b of await btn(p, 'Properties').all()) {
      const box = await b.boundingBox();
      if (box && box.y < 160 && box.x >= contentLeft(p)) return b;
    }
    return null;
  };
  const goBack = async (p: Page) => { await (await back(p))!.click(); await p.waitForTimeout(1_200); };
  const menu = async (p: Page, tip: string | RegExp, item: string | RegExp) => {
    await btn(p, tip).first().click();
    await p.waitForTimeout(700);
    const it = p.getByRole('menuitem', { name: item });
    return it;
  };
  const wheel = async (p: Page, dy: number) => {
    const v = p.viewportSize()!;
    await p.mouse.move(contentLeft(p) + (v.width - contentLeft(p)) / 2, Math.min(v.height - 60, 300));
    await p.mouse.wheel(0, dy);
    await p.waitForTimeout(800);
  };

  const ratio = async (p: Page, box: Box) => {
    const lum = (await pixels(p, box)).map(([r, g, b]) => {
      const [R, G, B] = [r, g, b].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; });
      return 0.2126 * R + 0.7152 * G + 0.0722 * B;
    }).sort((a, b) => a - b);
    const bg = lum[Math.floor(lum.length / 2)];
    const ink = Math.abs(lum[lum.length - 1] - bg) > Math.abs(lum[0] - bg) ? lum[lum.length - 1] : lum[0];
    return (Math.max(ink, bg) + 0.05) / (Math.min(ink, bg) + 0.05);
  };
  const contrastOf = async (p: Page, label: string, find: () => ReturnType<Page['locator']>, part: (b: Box) => Box = (b) => ({ x: b.x + 4, y: b.y + 8, width: Math.max(10, b.width - 8), height: Math.max(8, b.height - 16) })) => {
    const b = await find().last().boundingBox().catch(() => null);
    return b ? ratio(p, part(b)) : 0;
  };
  // (find() takes the deepest match: since the tab bodies are tab panels, the panel also "has" the text.)
  const label = (p: Page, re: RegExp) => p.locator('flt-semantics').filter({ hasText: re }).or(p.getByLabel(re));

  try {
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── Opening, tabs, header, the basics and their secrets (phone, dark) ──
    {
      const { ctx, p } = await open({ properties: [casa()] }, { vp: { width: 390, height: 844 } });
      await openPropertyPage(p, 'Casa Azul');
      check('tapping a home opens its page', await onPage(p));
      check('tabs: Overview, Knowledge, Files', (await tab(p, /^Knowledge/).count()) === 1 && (await tab(p, /^Files/).count()) === 1);
      check('no Resolve tab without conflicts', (await tab(p, /^Resolve/).count()) === 0);
      check('Overview is the tab shown', await selected(p, /^Overview/));
      await shot(p, 'r4-390-dark-top');
      const gallery = await p.evaluate(() => (document.body.textContent || '').match(/Properties.{0,200}/)?.[0] ?? '');
      check('the name and the state line are in the page text', /Casa Azul/.test(gallery) && /Ready/.test(gallery), gallery.slice(0, 160));
      for (const b of ['Guest link', 'Reservations', 'History', 'More options: Casa Azul', 'Photo options']) check(`has "${b}"`, (await btn(p, b).count()) >= 1);
      check('the back arrow is named', !!(await back(p)));
      // Basics: 6 of 12; secrets hidden until shown.
      check('meter says 6 of 12', await sees(p, '6 of 12 filled in'));
      const text = await screenText(p);
      check('the door code is not on screen', !text.includes('4821'));
      check('the door code row says Hidden', await sees(p, 'Door code: Hidden'));
      await btn(p, 'Show: Door code').click();
      await p.waitForTimeout(600);
      check('Show reveals the door code', await sees(p, '4821', 3_000));
      // The button's name can carry the tooltip's words as well, so it is matched by its start.
      await btn(p, /^Hide: Door code/).click({ timeout: 5_000 });
      await p.waitForTimeout(600);
      check('Hide covers it again', !(await screenText(p)).includes('4821'));
      check('missing rows say so', await sees(p, 'Parking: Missing. Tell Sebastian'));
      check('the guest-facing name shows', await sees(p, 'Blue House'));
      await shot(p, 'r4-390-dark-overview');
      // A missing row sends the host to Knowledge.
      await btn(p, /^Parking: Missing/).click();
      await p.waitForTimeout(1_200);
      check('a missing row opens Knowledge', await selected(p, /^Knowledge/));
      await shot(p, 'r4-390-dark-knowledge');
      await goTab(p, /^Files/);
      check('Files lists the names', await sees(p, 'house-manual.pdf') && await sees(p, 'wifi-photo.jpg'));
      check('Files has the way to Edit property', (await btn(p, 'Add or change files').count()) === 1);
      await shot(p, 'r4-390-dark-files');
      // Every control has a name.
      const unnamed = await p.evaluate(() => Array.from(document.querySelectorAll('flt-semantics[role="button"],flt-semantics[role="tab"],flt-semantics[role="menuitem"]'))
        .filter((e) => !((e.getAttribute('aria-label') ?? '') + ((e as HTMLElement).innerText ?? '')).trim()).length);
      check('every button and tab has a name', unnamed === 0, String(unnamed));
      await ctx.close();
    }

    // ── Photos: swipe, arrows, the pick, failures, a dead link ──
    {
      const data: FakeData = { properties: [casa()] };
      const { ctx, p } = await open(data, { vp: { width: 1440, height: 900 } });
      await openPropertyPage(p, 'Casa Azul');
      check('caption says the room and place', await sees(p, 'Pool · 1 of 3'));
      check('desktop has the arrows', (await btn(p, 'Next photo').count()) === 1);
      await btn(p, 'Next photo').click();
      await p.waitForTimeout(900);
      check('Next goes to photo 2', await sees(p, 'Bedroom 1 · 2 of 3'));
      await p.keyboard.press('ArrowLeft');
      await p.waitForTimeout(900);
      check('← goes back to photo 1', await sees(p, 'Pool · 1 of 3'));
      await shot(p, 'r4-1440-dark-overview');
      // The pick: ok.
      await btn(p, 'Next photo').click();
      await p.waitForTimeout(800);
      const signsBefore = signs;
      const pick = await menu(p, 'Photo options', 'Use as main photo');
      await pick.click();
      await p.waitForTimeout(1_800);
      check('the pick reached the backend once, with that photo', picks.length === 1 && picks[0].url === BED && picks[0].pid === 'p01', JSON.stringify(picks));
      check('success is said', await sees(p, 'Main photo updated.', 3_000));
      check('the cover was loaded again', signs > signsBefore, `${signsBefore} → ${signs}`);
      const again = await menu(p, 'Photo options', /This is the main photo/);
      check('the picked photo says it is the main one', (await again.count()) === 1);
      await p.keyboard.press('Escape');
      await p.waitForTimeout(500);
      // Slow, and a second tap while it runs.
      mainMode = 'slow';
      await btn(p, 'Previous photo').click();
      await p.waitForTimeout(800);
      const before = picks.length;
      await (await menu(p, 'Photo options', 'Use as main photo')).click();
      await p.waitForTimeout(500);
      check('while it runs there is no second menu to tap', (await btn(p, 'Photo options').count()) === 0);
      await p.waitForTimeout(3_500);
      check('slow: one call only', picks.length === before + 1);
      // Gone (422), failing (500).
      await p.waitForTimeout(2_000);
      await btn(p, 'Next photo').click(); // photo 2, which is no longer the main one
      await p.waitForTimeout(800);
      for (const [mode, text] of [['422', 'That photo is no longer available for this property.'], ['500', "Couldn't change the main photo. Try again."]] as const) {
        mainMode = mode;
        await (await menu(p, 'Photo options', 'Use as main photo')).click();
        await p.waitForTimeout(1_200);
        check(`${mode}: the host is told`, await sees(p, text, 6_000));
        await p.waitForTimeout(4_500);
      }
      mainMode = 'ok';
      // A dead link: the tile, and the arrows still work.
      await btn(p, 'Next photo').click();
      await p.waitForTimeout(1_200);
      check('the third photo is shown', await sees(p, 'Kitchen · 3 of 3', 3_000));
      check('a photo that does not load says so', await sees(p, "This photo can't be shown", 4_000));
      await shot(p, 'r4-1440-dark-dead-photo');
      await btn(p, 'Previous photo').click();
      await p.waitForTimeout(700);
      check('the arrows still work after a dead photo', await sees(p, /of 3/));
      // The pick survives leaving and coming back: it opens on that photo.
      await goBack(p);
      await openPropertyPage(p, 'Casa Azul');
      check('the page opens on the main photo', await sees(p, /(Bedroom 1|Pool) · \d of 3/));
      await ctx.close();
    }

    // ── 0 photos, 1 photo ──
    for (const photos of [[], [PHOTOS[0]]]) {
      const { ctx, p } = await open({ properties: [casa({ photos, mainPhoto: null })] }, { vp: { width: 1440, height: 900 } });
      await openPropertyPage(p, 'Casa Azul');
      check(`${photos.length} photo(s): page opens`, await onPage(p));
      check(`${photos.length} photo(s): no arrows`, (await btn(p, 'Next photo').count()) === 0);
      check(`${photos.length} photo(s): ${photos.length ? 'has' : 'no'} photo menu`, (await btn(p, 'Photo options').count()) === (photos.length ? 1 : 0));
      await shot(p, `r4-1440-dark-${photos.length}-photos`);
      await ctx.close();
    }

    // ── Conflicts: the Resolve tab, only while there are ──
    {
      const conflicted = casa({ status: 'Conflict_Pending', conflict: 'pending', masterJson: { ...masterJson, conflict_report: [{ id: 'q1', question: 'Which check-in time?', options: ['15:00', '16:00'] }] } });
      const { ctx, p } = await open({ properties: [conflicted] }, { vp: { width: 1440, height: 900 } });
      await openPropertyPage(p, 'Casa Azul');
      check('with a conflict there is a Resolve tab', (await tab(p, /^Resolve/).count()) === 1);
      await goTab(p, /^Resolve/);
      await shot(p, 'r4-1440-dark-resolve');
      await ctx.close();

      // Phone: four tabs must not clip their names (the bar scrolls sideways) and Resolve is reachable.
      const ph = await open({ properties: [conflicted] }, { vp: { width: 390, height: 844 } });
      await openPropertyPage(ph.p, 'Casa Azul');
      await shot(ph.p, 'r4-390-dark-resolve-tabs');
      await goTab(ph.p, /^Resolve/);
      check('phone, conflict: the Resolve tab opens its questions', await sees(ph.p, 'Which check-in time?'));
      await shot(ph.p, 'r4-390-dark-resolve');
      await ph.ctx.close();
    }

    // ── Back: the list stays where it was; the browser's back too ──
    {
      const { ctx, p } = await open({ properties: many(14) }, { vp: { width: 390, height: 844 } });
      await wheel(p, 650);
      const rows = p.getByRole('button', { name: /^Open Casa \d\d\. / });
      const row10 = () => p.getByRole('button', { name: /^Open Casa 10\. / });
      const target = row10();
      const at = (await target.boundingBox({ timeout: 8_000 }).catch(() => null)) ?? { x: 0, y: -1, width: 0, height: 0 };
      check('the list scrolled so a far row is on screen', at.y > 100, String(Math.round(at.y)));
      await target.click();
      await p.waitForTimeout(1_500);
      check('a row far down opens its page', await onPage(p));
      await goBack(p);
      check('Back shows the list', !(await onPage(p)) && (await rows.count()) > 0);
      const after = await row10().boundingBox({ timeout: 8_000 }).catch(() => null);
      check('the list is where it was', !!after && Math.abs(after.y - at.y) < 3, `${Math.round(at.y)} → ${Math.round(after?.y ?? -1)}`);
      // Browser back.
      await row10().click();
      await p.waitForTimeout(1_500);
      check('opened again', await onPage(p));
      await p.goBack().catch(() => {});
      await p.waitForTimeout(1_500);
      check("the browser's Back closes the page, not the app", !(await onPage(p)) && (await rows.count()) > 0);
      await ctx.close();
    }

    // ── Delete: cancel, failing, working ──
    {
      const data: FakeData = { properties: [casa(), { ...casa(), id: 'p02', name: 'Casa Roja', photos: [] }] };
      const { ctx, p } = await open(data, { vp: { width: 1440, height: 900 } });
      await openPropertyPage(p, 'Casa Azul');
      await (await menu(p, 'More options: Casa Azul', 'Delete property')).click();
      await p.waitForTimeout(900);
      check('Delete asks first', await sees(p, 'ALL PROPERTY DATA WILL BE LOST'));
      await btn(p, 'Cancel').click();
      await p.waitForTimeout(700);
      check('Cancel leaves it', (await onPage(p)) && deletes.length === 0);
      failDelete = true;
      await (await menu(p, 'More options: Casa Azul', 'Delete property')).click();
      await p.waitForTimeout(700);
      await btn(p, 'Delete Forever').click();
      await p.waitForTimeout(1_800);
      check('a failing delete is said and the page stays', (await onPage(p)) && await sees(p, /Delete failed/, 3_000));
      failDelete = false;
      await p.waitForTimeout(4_000);
      await (await menu(p, 'More options: Casa Azul', 'Delete property')).click();
      await p.waitForTimeout(700);
      await btn(p, 'Delete Forever').click();
      await p.waitForTimeout(2_500);
      check('a working delete returns to the list', !(await onPage(p)) && deletes.at(-1) === 'p01');
      check('and the home is gone from it', (await p.getByRole('button', { name: /^Open Casa Azul\. / }).count()) === 0 && (await p.getByRole('button', { name: /^Open Casa Roja\. / }).count()) === 1);
      // Deleted from another device while open.
      await openPropertyPage(p, 'Casa Roja');
      check('another home opens', await onPage(p));
      data.properties = [];
      check('deleted elsewhere: told and back at the list', await sees(p, 'That property no longer exists.', 20_000) && !(await onPage(p)));
      await ctx.close();
    }

    // ── First-open tips (desktop) ──
    {
      const { ctx, p } = await open({ properties: [casa()] }, { vp: { width: 1440, height: 900 }, tips: true });
      await openPropertyPage(p, 'Casa Azul');
      await p.waitForTimeout(1_500);
      check('tip 1 shows', await sees(p, "I've learned Casa Azul — here's what's next", 4_000));
      await shot(p, 'r4-1440-dark-tip-1');
      await btn(p, 'Next').click();
      await p.waitForTimeout(1_200);
      check('tip 2 is on the Files tab', await sees(p, 'Add or swap files anytime', 3_000) && await selected(p, /^Files/));
      await btn(p, 'Next').click();
      await p.waitForTimeout(1_200);
      check('tip 3 is on the Knowledge tab', await sees(p, 'Tell me something directly', 3_000) && await selected(p, /^Knowledge/));
      await btn(p, 'Next').click();
      await p.waitForTimeout(1_000);
      check('tip 4', await sees(p, 'I flag what I learn on my own', 3_000));
      await btn(p, 'Next').click();
      await p.waitForTimeout(1_000);
      check('tip 5', await sees(p, 'Double-check me anytime', 3_000));
      await shot(p, 'r4-1440-dark-tip-5');
      await btn(p, 'Done').click({ timeout: 8_000 });
      await p.waitForTimeout(800);
      check('the tips are marked seen', (await p.evaluate(() => localStorage.getItem('flutter.post_training_walkthrough_seen'))) === 'true');
      await ctx.close();
    }

    // ── Sizes: 360, 932×340 (scrolls, tabs reachable), 1440, light ──
    for (const [vp, theme, tag] of [
      [{ width: 360, height: 740 }, 'dark', '360-dark'], [{ width: 390, height: 844 }, 'light', '390-light'],
      [{ width: 932, height: 340 }, 'dark', '932x340'], [{ width: 1440, height: 900 }, 'light', '1440-light'],
    ] as const) {
      const { ctx, p } = await open({ properties: [casa()] }, { vp, theme });
      await openPropertyPage(p, 'Casa Azul');
      check(`${tag}: page opens`, await onPage(p));
      await shot(p, `r4-${tag}-overview`);
      if (vp.height < 400) {
        await wheel(p, 900);
        check(`${tag}: scrolls to the end of Overview`, await sees(p, /Welcome message|Más|English welcome/, 3_000));
        await shot(p, `r4-${tag}-overview-end`);
        await wheel(p, -2000);
      }
      await goTab(p, /^Knowledge/);
      await shot(p, `r4-${tag}-knowledge`);
      await goTab(p, /^Files/);
      await shot(p, `r4-${tag}-files`);
      await ctx.close();
    }

    // ── Contrast, both themes ──
    for (const theme of ['dark', 'light'] as const) {
      // Tall enough that every measured block is on screen.
      const { ctx, p } = await open({ properties: [casa()] }, { vp: { width: 1440, height: 1500 }, theme });
      await openPropertyPage(p, 'Casa Azul');
      const rowBox = (b: Box): Box => ({ x: b.x + 4, y: b.y + 6, width: Math.min(150, b.width - 8), height: Math.max(8, b.height - 12) });
      const chip = (b: Box): Box => ({ x: b.x + b.width - 100, y: b.y + 6, width: 96, height: Math.max(8, b.height - 12) });
      const pairs: [string, number][] = [
        ['basics meter', await contrastOf(p, 'meter', () => label(p, /6 of 12 filled in/))],
        ['a filled row', await contrastOf(p, 'row', () => label(p, /^Address: /), rowBox)],
        ['a missing chip', await contrastOf(p, 'chip', () => label(p, /^Parking: Missing/), chip)],
        ['selected tab', await contrastOf(p, 'tab', () => tab(p, /^Overview/))],
        ['unselected tab', await contrastOf(p, 'tab', () => tab(p, /^Knowledge/))],
        ['gold Guest link button', await contrastOf(p, 'gold', () => btn(p, 'Guest link'), (b) => ({ x: b.x + 6, y: b.y + 12, width: b.width - 12, height: b.height - 24 }))],
        ['outline Reservations button', await contrastOf(p, 'outline', () => btn(p, 'Reservations'), (b) => ({ x: b.x + 6, y: b.y + 12, width: b.width - 12, height: b.height - 24 }))],
      ];
      for (const [what, v] of pairs) check(`${theme} contrast: ${what} >= 4.5`, v >= 4.5, v.toFixed(2));
      await goTab(p, /^Files/);
      check(`${theme} contrast: Add or change files >= 4.5`, (await contrastOf(p, 'files', () => btn(p, 'Add or change files'), (b) => ({ x: b.x + 6, y: b.y + 12, width: b.width - 12, height: b.height - 24 }))) >= 4.5);
      await ctx.close();

      // The name and state line are white text straight on the photo: worst case is an
      // all-white photo. Measure the brightest pixel of the scrim in the rows the title
      // occupies (the scrim is the same across the width, so read it beside the title).
      for (const [w, h, tag] of [[1440, 1500, '1440'], [390, 844, '390']] as const) {
        const { ctx: c2, p: p2 } = await open({ properties: [casa({ id: 'p02', name: 'Casa Blanca', photos: [{ url: SUN, room: 'pool', description: 'Sun' }] })] }, { vp: { width: w, height: h }, theme });
        await openPropertyPage(p2, 'Casa Blanca');
        await p2.waitForTimeout(800);
        const g = await btn(p2, 'Guest link').first().boundingBox();
        if (!g) { check(`${theme} ${tag}: name over a white photo >= 4.5`, false, 'no Guest link button'); await c2.close(); continue; }
        const bottom = g.y - 12; // the photo's bottom edge
        const width = w >= 900 ? 100 : 60;
        const px = await pixels(p2, { x: g.x + (w >= 900 ? 500 : 190), y: bottom - 80, width, height: 64 });
        const lumOf = ([r, gg, b]: number[]) => { const [R, G, B] = [r, gg, b].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; }); return 0.2126 * R + 0.7152 * G + 0.0722 * B; };
        const brightest = Math.max(...px.map(lumOf));
        const worst = 1.05 / (brightest + 0.05);
        check(`${theme} ${tag}: name over a white photo >= 4.5`, worst >= 4.5, worst.toFixed(2));
        await shot(p2, `r4-${tag}-${theme}-white-photo-header`);
        await c2.close();
      }
    }

    // ── Spanish ──
    for (const [vp, theme, tag] of [[{ width: 390, height: 844 }, 'light', '390-light'], [{ width: 1440, height: 900 }, 'dark', '1440-dark']] as const) {
      const { ctx, p } = await open({ properties: [casa()] }, { vp, theme, es: true });
      await openPropertyPage(p, 'Casa Azul');
      check(`es ${tag}: tabs`, (await tab(p, /^Resumen/).count()) === 1 && (await tab(p, /^Conocimiento/).count()) === 1 && (await tab(p, /^Archivos/).count()) === 1);
      check(`es ${tag}: Lo básico and the meter`, await sees(p, 'Lo básico') && await sees(p, '6 de 12 completos'));
      check(`es ${tag}: Falta and Díselo a Sebastián`, await sees(p, /Falta/) && await sees(p, /Díselo a Sebastián/));
      check(`es ${tag}: photo caption`, await sees(p, /Alberca · 1 de 3/));
      await shot(p, `r4-es-${tag}-overview`);
      await goTab(p, /^Archivos/);
      check(`es ${tag}: Files`, (await btn(p, 'Agregar o cambiar archivos').count()) === 1);
      await ctx.close();
    }

    need('every check passed', bad.length === 0, bad.join('; '));
    status = 'pass';
  } catch (err) {
    notes.push(`Exception: ${(err as Error).message.split('\n')[0]}`);
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details: notes.join(' | '), artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/r4.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runR4().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
