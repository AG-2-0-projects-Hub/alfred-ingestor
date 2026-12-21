import { chromium, type Browser, type BrowserContext, type Locator, type Page } from 'playwright';
import { fakeDashboard, at, type FakeData, type FakeProp } from '../lib/fake-dashboard.ts';
import { hydratePage, loginAs, openTab, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import { pixels, type Box } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// R3 — properties-rows-01 (scenarios.md S3)
// The Properties tab as rows. Everything on screen is invented in the browser (fakeDashboard, and
// the soft-delete call is answered here), so no staging data is written: every state's line, button,
// menu and tap; each menu item; Delete cancelled, failing and working; a phase change under an open
// menu and dialog; 0 and 30 homes; Spanish; 360 / 390 / 932×340 / 1440; contrast in both themes.

const HOUR = 3_600_000;
const fresh = () => new Date().toISOString();
const old = () => new Date(Date.now() - 2 * HOUR).toISOString();
const stay = (from: number, to: number) => ({ check_in: at(from), check_out: at(to), stay_timezone: 'America/Mexico_City' });
const LONG = 'Departamento con vista al mar en la Zona Hotelera Norte';

const gaveUp = { attempts: 3, next_retry_at: null };
const everyState = (): FakeData => {
  const ready = (id: string, name: string, extra: Partial<FakeProp> = {}): FakeProp => ({ id, name, status: 'Trained', master: true, ...extra });
  return {
    properties: [
      ready('p01', 'Casa Lista'),
      ready('p02', 'Casa Proxima'),
      ready('p03', 'Casa Sola'),
      ready('p04', 'Casa Urgente'),
      ready('p05', 'Casa Espera'),
      { id: 'p06', name: 'Depa Entrena', status: 'Training', heartbeat: fresh() },
      { id: 'p07', name: 'Depa Atorada', status: 'Training', heartbeat: old() },
      { id: 'p08', name: 'Depa Parada', status: '' },
      { id: 'p09', name: 'Cabaña Falla', status: 'Ingest_Error' },
      ready('p10', 'Villa Conflicto', { status: 'Conflict_Pending', conflict: 'pending' }),
      ready('p11', 'Casa Link', { scrape_retry: gaveUp }),
      ready('p12', 'Casa Releyendo', { scrape_retry: { ...gaveUp, retrying: true } }),
      { id: 'p13', name: 'Casa Nueva', status: 'Scraped' },
      ready('p14', 'Casa Doble', { status: 'Merging', heartbeat: fresh() }),
      { id: 'p15', name: LONG, status: 'Training', heartbeat: old() },
    ],
    guests: [
      { property_id: 'p01', booking_id: 'b01', name: 'Ana QA', ...stay(-1, 2) },
      { property_id: 'p02', booking_id: 'b02', name: 'Bea QA', ...stay(5, 8) },
      { property_id: 'p04', booking_id: 'b04', name: 'Eva QA' },
      { property_id: 'p05', booking_id: 'b05', name: 'Leo QA' },
      { property_id: 'p14', booking_id: 'b14', name: 'Kim QA' },
      { property_id: 'p15', booking_id: 'b15', name: 'Maximiliano QA' },
    ],
    conversations: [
      { id: 'c01', property_id: 'p01', booking_id: 'b01', has_guest_message: true },
      { id: 'c02', property_id: 'p02', booking_id: 'b02' },
      { id: 'c04', property_id: 'p04', booking_id: 'b04', requires_attention: true, escalation_reason: 'emergency_fire', has_guest_message: true },
      { id: 'c05', property_id: 'p05', booking_id: 'b05', requires_attention: true, has_guest_message: true },
      { id: 'c14', property_id: 'p14', booking_id: 'b14', requires_attention: true, has_guest_message: true },
      { id: 'c15', property_id: 'p15', booking_id: 'b15', requires_attention: true, has_guest_message: true },
    ],
    // R2: the chat history window reads the home's archived chats through one query; one is enough to open it.
    past: [{ id: 'cp01', property_id: 'p01', booking_id: 'bp01', name: 'Past Guest QA', archived_at: new Date(Date.now() - 3 * 86_400_000).toISOString() }],
  };
};

// name, status line, whether a tap opens the details, its buttons, whether it has the ⋮ menu.
type Row = [string, RegExp, boolean, string[], boolean];
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const EN: Row[] = [
  ['Casa Lista', /Ready · guests /, true, [], true],
  ['Casa Proxima', /Ready · next stay /, true, [], true],
  ['Casa Sola', /Ready$/, true, [], true],
  ['Casa Urgente', /Eva QA needs you now/, true, ['View the chat with Eva QA: Casa Urgente'], true],
  ['Casa Espera', /Leo QA is waiting for your reply/, true, ['Reply to Leo QA: Casa Espera'], true],
  ['Depa Entrena', /Sebastian is training…/, false, ['Delete Depa Entrena'], false],
  ['Depa Atorada', /Training stopped/, true, ['Delete Depa Atorada', 'Continue training: Depa Atorada'], false],
  ['Depa Parada', /Training stopped/, true, ['Delete Depa Parada', 'Continue training: Depa Parada'], false],
  ['Cabaña Falla', /Training failed/, true, ['Retry: Cabaña Falla'], false],
  ['Villa Conflicto', /Some details don't match/, true, ['Review: Villa Conflicto'], false],
  ['Casa Link', /We couldn't read your listing/, true, ['Review: Casa Link'], true],
  ['Casa Releyendo', /Sebastian is reading your listing again/, true, [], true],
  ['Casa Nueva', /Setup isn't finished/, true, [], false],
  ['Casa Doble', /Kim QA is waiting for your reply/, false, ['Reply to Kim QA: Casa Doble', 'Delete Casa Doble'], false],
  [LONG, /Maximiliano QA is waiting for your reply/, true,
    [`Reply to Maximiliano QA: ${LONG}`, `Delete ${LONG}`, `Continue training: ${LONG}`], false],
];

export async function runR3(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'properties-rows-01';
  const name = 'R3: Properties rows (every state, menu, delete, phase change, sizes, es, contrast)';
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
  // Soft-delete calls, answered here: nothing reaches the backend.
  const deletes: string[] = [];
  let failDelete = false;
  let welcomed = false;

  const open = async (data: FakeData, opts: { vp?: { width: number; height: number }; theme?: 'dark' | 'light'; es?: boolean } = {}) => {
    const vp = opts.vp ?? VP;
    if (opts.es) data.host = { ui_locale: 'es' } as unknown as FakeData['host'];
    const ctx = await browser.newContext({ viewport: vp, storageState: session, locale: opts.es ? 'es-MX' : 'en-US', hasTouch: vp.width < 600 });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${opts.theme ?? 'dark'}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');` });
    await fakeDashboard(ctx, data);
    await ctx.route('**/api/property/*/soft-delete', async (r) => {
      if (r.request().method() === 'OPTIONS') {
        return r.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'POST' } });
      }
      const pid = r.request().url().split('/').at(-2)!;
      deletes.push(pid);
      if (!failDelete) data.properties = data.properties.filter((x) => x.id !== pid);
      return r.fulfill({
        status: failDelete ? 500 : 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' },
        body: JSON.stringify(failDelete ? { detail: 'down' } : { status: 'ok' }),
      });
    });
    const p = await ctx.newPage();
    await hydratePage(p);
    page = p;
    // With no homes the welcome window comes first (its "seen" write is answered by the fake).
    await semantics(p);
    if (!data.properties.length) {
      welcomed = await sees(p, 'Welcome to Larium', 10_000);
      await p.getByRole('button', { name: 'Maybe later' }).click();
      await p.waitForTimeout(1_000);
    }
    await openTab(p, 'properties', opts.es ? 'es' : 'en');
    await p.waitForTimeout(1_500);
    return { ctx, p };
  };

  const btn = (p: Page, n: string) => p.getByRole('button', { name: n, exact: true });
  const count = (p: Page, n: string) => btn(p, n).count();
  const rowButton = (p: Page, home: string, verb = 'Open') => p.getByRole('button', { name: new RegExp(`^${verb} ${esc(home)}\\. `) });
  const nameOf = async (l: Locator) =>
    (((await l.getAttribute('aria-label').catch(() => null)) ?? (await l.innerText().catch(() => ''))) || '').replace(/\s+/g, ' ').trim();
  const drawerOpen = async (p: Page) => {
    await p.waitForTimeout(2_000);
    await semantics(p);
    return (await p.getByRole('tab', { name: /^(Knowledge|Conocimiento)/ }).count()) > 0;
  };

  // Text against its background: the median pixel is the background, the pixel furthest from it the
  // core of a letter (the method of T1 and T2).
  const ratio = async (p: Page, box: Box) => {
    const lum = (await pixels(p, box)).map(([r, g, b]) => {
      const [R, G, B] = [r, g, b].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; });
      return 0.2126 * R + 0.7152 * G + 0.0722 * B;
    }).sort((a, b) => a - b);
    const bg = lum[Math.floor(lum.length / 2)];
    const ink = Math.abs(lum[lum.length - 1] - bg) > Math.abs(lum[0] - bg) ? lum[lum.length - 1] : lum[0];
    return (Math.max(ink, bg) + 0.05) / (Math.min(ink, bg) + 0.05);
  };
  // The status line sits right of the 56 px photo and the mark, in the lower half of the header.
  const lineContrast = async (p: Page, home: string) => {
    const b = await rowButton(p, home).first().boundingBox();
    if (!b) return 0;
    const box = { x: b.x + 88, y: b.y + 30, width: Math.min(150, b.width - 90), height: b.height - 32 };
    const v = await ratio(p, box);
    notes.push(`contrast box ${home}: ${[b.x, b.y, b.width, b.height].map(Math.round).join(',')}`);
    // What was measured, kept when it fails.
    if (v < 4.5) artifacts[`clip-${home.replace(/ /g, '-')}`] = (await p.screenshot({ clip: box })).toString('base64');
    return v;
  };
  const buttonContrast = async (p: Page, label: string) => {
    const b = await btn(p, label).first().boundingBox();
    return b ? ratio(p, { x: b.x + 6, y: b.y + 12, width: b.width - 12, height: b.height - 24 }) : 0;
  };

  try {
    const first = await browser.newContext({ viewport: VP });
    const p0 = await first.newPage();
    await hydratePage(p0);
    await loginAs(p0);
    session = await first.storageState();
    await first.close();

    // ── Every state, both themes, phone tall enough to build every row ──
    for (const theme of ['dark', 'light'] as const) {
      const { ctx, p } = await open(everyState(), { vp: { width: 390, height: 3200 }, theme });
      const text = await screenText(p);
      for (const [home, line, tappable, buttons, menu] of EN) {
        const row = rowButton(p, home);
        if (tappable) {
          const said = (await row.count()) ? await nameOf(row.first()) : '';
          check(`${theme} ${home}: row says ${line.source}`, line.test(said), said.slice(0, 90));
        } else {
          check(`${theme} ${home}: not tappable`, (await row.count()) === 0);
          check(`${theme} ${home}: says ${line.source}`, line.test(text));
        }
        for (const b of buttons) check(`${theme} ${home}: has "${b}"`, (await count(p, b)) === 1);
        check(`${theme} ${home}: ${menu ? 'has' : 'no'} menu`, (await count(p, `More options: ${home}`)) === (menu ? 1 : 0));
      }
      for (const b of ['Reply to Leo QA: Casa Espera', 'View the chat with Eva QA: Casa Urgente', 'Delete Depa Atorada', 'Continue training: Depa Atorada', 'Retry: Cabaña Falla', 'Review: Villa Conflicto', 'More options: Casa Lista', '+ Add property']) {
        const size = await btn(p, b).first().boundingBox();
        check(`${theme} "${b.split(':')[0]}" is at least 44 px high`, !!size && size.height >= 44, String(size?.height));
      }
      const deletesShown = await p.getByRole('button', { name: /^Delete / }).count();
      check(`${theme}: Delete only on unfinished homes`, deletesShown === 5, String(deletesShown));
      // Contrast: each wash (green, urgent, amber, neutral) and each button ink.
      for (const home of ['Casa Lista', 'Casa Urgente', 'Casa Espera', 'Casa Sola', 'Depa Atorada', 'Cabaña Falla']) {
        const v = await lineContrast(p, home);
        check(`${theme} contrast, line of ${home} >= 4.5`, v >= 4.5, v.toFixed(2));
      }
      for (const b of ['View the chat with Eva QA: Casa Urgente', 'Reply to Leo QA: Casa Espera', 'Delete Depa Atorada', 'Continue training: Depa Atorada', 'Retry: Cabaña Falla', 'Review: Villa Conflicto']) {
        const v = await buttonContrast(p, b);
        check(`${theme} contrast, "${b.split(':')[0]}" >= 4.5`, v >= 4.5, v.toFixed(2));
      }
      await shot(page!, `r3-390-${theme}-all`);
      await p.setViewportSize({ width: 390, height: 844 });
      await p.waitForTimeout(1_000);
      await shot(p, `r3-390-${theme}`);
      await ctx.close();
    }

    // ── Desktop: two columns; tablet landscape: scrolls ──
    {
      const { ctx, p } = await open(everyState(), { vp: { width: 1440, height: 900 } });
      const a = (await rowButton(p, 'Casa Lista').first().boundingBox())!;
      const b = (await rowButton(p, 'Casa Proxima').first().boundingBox())!;
      check('1440: two columns', Math.abs(a.y - b.y) < 2 && b.x > a.x + a.width, `${Math.round(a.x)},${Math.round(a.y)} / ${Math.round(b.x)},${Math.round(b.y)}`);
      await shot(p, 'r3-1440-dark');
      await p.setViewportSize({ width: 932, height: 340 });
      await p.waitForTimeout(1_500);
      await shot(p, 'r3-932x340');
      await p.mouse.move(600, 200);
      await p.mouse.wheel(0, 9000);
      await p.waitForTimeout(1_500);
      check('932×340: scrolls to the last home', await sees(p, 'Maximiliano QA is waiting', 5_000));
      await shot(p, 'r3-932x340-end');
      await ctx.close();
    }

    // ── Tap, double tap, blank space; a training row does nothing ──
    {
      const { ctx, p } = await open(everyState(), { vp: { width: 390, height: 2000 } });
      // Its photo and name, above its only button.
      const training = (await btn(p, 'Delete Depa Entrena').boundingBox())!;
      await p.mouse.click(training.x + 40, training.y - 40);
      check('a training row does not open', !(await drawerOpen(p)));
      const b = (await rowButton(p, 'Casa Sola').first().boundingBox())!;
      // The row's button is the header only: Retry is not inside it.
      const head = (await rowButton(p, 'Cabaña Falla').first().boundingBox())!;
      const under = (await btn(p, 'Retry: Cabaña Falla').boundingBox())!;
      check('the buttons are outside the row button', under.y >= head.y + head.height, `${Math.round(head.y + head.height)} / ${Math.round(under.y)}`);
      await p.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
      check('tapping a row opens the details', await drawerOpen(p));
      await ctx.close();
      const again = await open(everyState(), { vp: { width: 390, height: 2000 } });
      // Right of "Retry", on the button line: part of the row, not of any control.
      const retry = (await btn(again.p, 'Retry: Cabaña Falla').boundingBox())!;
      await again.p.mouse.click(retry.x + retry.width + 60, retry.y + retry.height / 2);
      check('tapping the row\'s empty space opens the details', await drawerOpen(again.p));
      await again.ctx.close();
    }

    // ── Each menu item ──
    for (const [item, opened] of [
      ['Guest link', async (p: Page) => (await count(p, 'Create link')) === 1],
      ['Reservations', async (p: Page) => sees(p, 'Reservations calendar coming soon.', 5_000)],
      ['Chat history', async (p: Page) => (await p.getByRole('button', { name: /Guest/ }).count()) > 0],
    ] as const) {
      const { ctx, p } = await open(everyState(), { vp: { width: 390, height: 844 } });
      await btn(p, 'More options: Casa Lista').click();
      await p.waitForTimeout(800);
      if (item === 'Guest link') {
        check('menu has its three items (R4: "Chats and links" is gone, the page has them)', (await p.getByRole('menuitem').count()) === 3);
        await shot(p, 'r3-390-menu');
      }
      await p.getByRole('menuitem', { name: item, exact: true }).click();
      await p.waitForTimeout(2_500);
      await semantics(p);
      const ok = await opened(p);
      await shot(p, `r3-390-menu-${item.toLowerCase().replace(/ /g, '-')}`);
      check(`menu "${item}" opens its window`, ok, ok ? '' : (await screenText(p)).slice(-200));
      await ctx.close();
    }

    // ── Delete: cancelled, failing, working ──
    {
      const { ctx, p } = await open(everyState(), { vp: { width: 390, height: 2000 } });
      const del = btn(p, 'Delete Depa Atorada');
      // A real double tap: two presses at one spot. The dialog's barrier takes the second, so there
      // is one dialog or none, never two.
      const spot = (await del.boundingBox())!;
      await p.mouse.click(spot.x + spot.width / 2, spot.y + spot.height / 2);
      await p.waitForTimeout(150);
      await p.mouse.click(spot.x + spot.width / 2, spot.y + spot.height / 2);
      await p.waitForTimeout(1_000);
      if (!(await count(p, 'Cancel'))) {
        await del.click();
        await p.waitForTimeout(800);
      }
      check('delete asks first', (await count(p, 'Delete Forever')) === 1);
      await shot(p, 'r3-390-delete-dialog');
      await btn(p, 'Cancel').click();
      await p.waitForTimeout(1_000);
      check('cancel: no second dialog behind, row stays, nothing sent', (await count(p, 'Delete Forever')) === 0 && (await del.count()) === 1 && deletes.length === 0);
      failDelete = true;
      await del.click();
      await p.waitForTimeout(800);
      await btn(p, 'Delete Forever').click();
      check('failing delete says so', await sees(p, 'Delete failed', 20_000));
      await shot(p, 'r3-390-delete-failed');
      check('... and the row stays', (await del.count()) === 1);
      failDelete = false;
      await p.waitForTimeout(5_000);
      await del.click();
      await p.waitForTimeout(800);
      await btn(p, 'Delete Forever').click();
      let left = true;
      for (let i = 0; i < 30 && left; i++) {
        await p.waitForTimeout(1_000);
        left = (await del.count()) > 0;
      }
      check('working delete: the row goes', !left && deletes.at(-1) === 'p07', deletes.join(','));
      await ctx.close();
    }

    // ── The state changes under an open menu, then under an open delete dialog ──
    {
      const data = everyState();
      const { ctx, p } = await open(data, { vp: { width: 390, height: 844 } });
      await btn(p, 'More options: Casa Lista').click();
      await p.waitForTimeout(800);
      Object.assign(data.properties[0], { status: 'Training', heartbeat: fresh() });
      await p.waitForTimeout(13_000);
      await p.getByRole('menuitem', { name: 'Guest link', exact: true }).click();
      await p.waitForTimeout(2_500);
      await semantics(p);
      check('menu choice after the row left "ready" does nothing', (await count(p, 'Create link')) === 0);
      check('... and the row is training now', (await count(p, 'Delete Casa Lista')) === 1);
      const before = deletes.length;
      await btn(p, 'Delete Casa Lista').click();
      await p.waitForTimeout(800);
      // The run goes quiet (a finished run would also raise the app's "trained" popup on top).
      Object.assign(data.properties.find((x) => x.id === 'p01')!, { heartbeat: old() });
      await p.waitForTimeout(13_000);
      await btn(p, 'Delete Forever').click();
      await p.waitForTimeout(3_000);
      check('a dialog already open still deletes, as it says', deletes.length === before + 1 && deletes.at(-1) === 'p01');
      await ctx.close();
    }

    // ── 0 and 30 homes ──
    {
      const none = await open({ properties: [] });
      check('no homes: the welcome, as before', welcomed);
      check('... then the tab\'s own empty screen', await sees(none.p, 'Welcome to Larium') && (await none.p.getByRole('button', { name: /first property/i }).count()) === 1);
      await shot(none.p, 'r3-empty');
      await none.ctx.close();
      const many: FakeData = { properties: Array.from({ length: 30 }, (_, i) => ({ id: `m${i}`, name: `Casa ${i + 1}`, status: 'Trained', master: true })) };
      const { ctx, p } = await open(many, { vp: { width: 390, height: 844 } });
      await p.mouse.move(195, 400);
      for (let i = 0; i < 6; i++) await p.mouse.wheel(0, 2000);
      await p.waitForTimeout(1_500);
      await semantics(p);
      check('30 homes: scrolls to the last one', (await rowButton(p, 'Casa 30').count()) === 1);
      await shot(p, 'r3-390-30-end');
      await ctx.close();
    }

    // ── Spanish, and the longest line at 360 ──
    for (const theme of ['light', 'dark'] as const) {
      const { ctx, p } = await open(everyState(), { vp: { width: 360, height: 3400 }, es: true, theme });
      const said = async (home: string) => ((await rowButton(p, home, 'Abrir').count()) ? nameOf(rowButton(p, home, 'Abrir').first()) : '');
      for (const [home, line] of [
        ['Casa Lista', 'Lista · huéspedes '], ['Casa Proxima', 'Lista · próxima estancia '],
        ['Casa Releyendo', 'Sebastián está releyendo tu anuncio'], ['Depa Atorada', 'El entrenamiento se detuvo'],
      ]) {
        const s = await said(home);
        check(`es ${theme} ${home}: "${line}"`, s.includes(line), s.slice(0, 90));
      }
      for (const b of ['Eliminar Depa Atorada', 'Continuar entrenamiento: Depa Atorada', 'Reintentar: Cabaña Falla', 'Revisar: Villa Conflicto', 'Más opciones: Casa Lista', 'Responder a Leo QA: Casa Espera', '+ Agregar propiedad']) {
        check(`es ${theme}: has "${b}"`, (await count(p, b)) === 1);
      }
      await shot(p, `r3-360-es-${theme}-all`);
      await p.setViewportSize({ width: 360, height: 780 });
      await p.mouse.move(180, 400);
      await p.mouse.wheel(0, -9000);
      await p.mouse.wheel(0, 1150);
      await p.waitForTimeout(1_200);
      await shot(p, `r3-360-es-${theme}`);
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

// Allow running this scenario on its own: npx tsx scenarios/r3.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runR3().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
