import { chromium, type BrowserContext, type Page } from 'playwright';
import { hydratePage, loginAs, recorder, screenText, semantics, sees, VP } from '../lib/playwright-helpers.ts';
import { fakeDashboard, type FakeData } from '../lib/fake-dashboard.ts';
import { GOLD, near, samplePoints } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// T3 — gold-ladder-01
// Layer 2 (Playwright). One gold button per dashboard (B3b), and the "New guest link" button:
//   - nobody needs the host and nothing waits to be set up: "New guest link" is the gold one;
//   - a guest needs the host: no gold button at all;
//   - a setup step waits (conflicts, stalled, error): that card's action is the one gold button;
//   - only processing properties: the Add Property tile's button is gold, and there is no
//     "New guest link" (nothing ready to link);
//   - one ready property: the button opens the form directly; several: a menu, ready ones
//     first, the others greyed with their reason; on a phone the button spans the screen.
// Gold = the button's fill, read from the pixels. The tables are invented in the browser.

const P = (n: number) => `00000000-0000-4000-8000-0000000000e${n}`;
const fresh = () => new Date().toISOString();
const old = () => new Date(Date.now() - 10 * 60_000).toISOString();
const ready = (n: number, label = `Casa ${n}`) => ({ id: P(n), name: `QA T3 ${label}`, status: 'Trained', master: true });
const ask = { id: 'c1', property_id: P(1), booking_id: 'b1', requires_attention: true, escalation_reason: 'unknown_question', has_guest_message: true };
const guest = { property_id: P(1), booking_id: 'b1', name: 'Ambar Guest' };

export async function runT3(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'gold-ladder-01';
  const name = 'T3: One gold button per dashboard, and the New guest link button and menu';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };

  // The names of every button whose fill is gold, from one screenshot.
  const goldButtons = async (p: Page) => {
    await semantics(p);
    const buttons = await p.evaluate(() =>
      Array.from(document.querySelectorAll('flt-semantics[role=button]')).map((e) => {
        const r = e.getBoundingClientRect();
        return { name: (e.getAttribute('aria-label') ?? (e as HTMLElement).innerText ?? '').replace(/\s+/g, ' ').trim(), x: r.x, y: r.y, w: r.width, h: r.height };
      }));
    const height = p.viewportSize()!.height;
    const shown = buttons.filter((b) => b.w >= 40 && b.h >= 24 && b.y >= 0 && b.y + b.h <= height);
    const colours = await samplePoints(p, shown.map((b) => [b.x + 5, b.y + b.h / 2] as [number, number]));
    return shown.filter((_, i) => near(colours[i], GOLD, 16)).map((b) => b.name);
  };

  const open = async (ctx: BrowserContext, data: FakeData, label: string, vp = VP as { width: number; height: number }) => {
    await page?.close();
    await fakeDashboard(ctx, data);
    page = await ctx.newPage();
    await page.setViewportSize(vp);
    await hydratePage(page);
    await semantics(page);
    await shot(page, label);
    return page;
  };

  try {
    const login = await browser.newContext({ viewport: VP });
    page = await login.newPage();
    await hydratePage(page);
    await loginAs(page);
    const session = await login.storageState();
    await login.close();
    const fresh_ctx = async () => {
      const ctx = await browser.newContext({ viewport: VP, storageState: session });
      await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"dark"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true')` });
      return ctx;
    };
    const guestLink = (p: Page) => p.getByRole('button', { name: /^New guest link/ });

    // ── A. Calm: nobody needs the host, nothing to set up ──
    let ctx = await fresh_ctx();
    let p = await open(ctx, { properties: [ready(1), ready(2), { id: P(3), name: 'QA T3 Entrenando', status: 'Training', heartbeat: fresh() }] }, 'a-calm');
    let gold = await goldButtons(p);
    check('A calm: exactly one gold button, "New guest link"', gold.length === 1 && /^New guest link/.test(gold[0]), gold.join(' | '));

    // The menu: ready ones first, the processing one greyed with its reason.
    await guestLink(p).click();
    await p.waitForTimeout(1_500);
    await shot(p, 'a-menu');
    const menu = await screenText(p);
    check('A menu: lists the ready properties', menu.includes('QA T3 Casa 1') && menu.includes('QA T3 Casa 2'));
    check('A menu: the processing one says why it is greyed', menu.includes('QA T3 Entrenando') && menu.includes('Still training'));
    check('A menu: ready ones come before the greyed one', menu.indexOf('QA T3 Casa 2') < menu.indexOf('QA T3 Entrenando'));
    await p.keyboard.press('Escape');
    await ctx.close();

    // ── B. A guest needs the host: no gold anywhere ──
    ctx = await fresh_ctx();
    p = await open(ctx, { properties: [ready(1), ready(2)], guests: [guest], conversations: [ask] }, 'b-needs-you');
    gold = await goldButtons(p);
    check('B a guest needs you: no gold button', gold.length === 0, gold.join(' | '));
    check('B ... and "New guest link" is still there', (await guestLink(p).count()) > 0);
    await ctx.close();

    // ── C. A setup step waits: that card's action is the gold one ──
    for (const [label, other, want] of [
      ['conflicts', { id: P(3), name: 'QA T3 Conflicto', status: 'Conflict_Pending', master: true }, /Resolve conflicts/],
      ['stalled', { id: P(3), name: 'QA T3 Atascada', status: 'Training', heartbeat: old() }, /Resume/i],
      ['error', { id: P(3), name: 'QA T3 Fallida', status: 'Ingest_Error' }, /Re-?ingest|Retry|Try again/i],
    ] as const) {
      ctx = await fresh_ctx();
      p = await open(ctx, { properties: [ready(1), other] }, `c-${label}`);
      gold = await goldButtons(p);
      check(`C ${label}: exactly one gold button`, gold.length === 1, gold.join(' | '));
      check(`C ${label}: it is the card's own action`, gold.length === 1 && want.test(gold[0]), gold.join(' | '));
      await ctx.close();
    }

    // ── D. Only processing properties: the Add Property tile is the gold one ──
    ctx = await fresh_ctx();
    p = await open(ctx, { properties: [{ id: P(3), name: 'QA T3 Entrenando', status: 'Training', heartbeat: fresh() }] }, 'd-processing');
    gold = await goldButtons(p);
    check('D only processing: exactly one gold button, "Add Property"', gold.length === 1 && /Add Property/.test(gold[0]), gold.join(' | '));
    check('D ... and no "New guest link" (nothing is ready)', (await guestLink(p).count()) === 0);
    await ctx.close();

    // ── E. One ready property: no menu, the form opens directly ──
    ctx = await fresh_ctx();
    p = await open(ctx, { properties: [ready(1)] }, 'e-single');
    gold = await goldButtons(p);
    check('E one property: "New guest link" is gold', gold.length === 1 && /^New guest link/.test(gold[0]), gold.join(' | '));
    await guestLink(p).click();
    check('E ... it opens the guest link form', await sees(p, 'Generate Link', 8_000));
    await shot(p, 'e-form');
    await ctx.close();

    // ── F. Phone width: the button spans the row ──
    ctx = await fresh_ctx();
    p = await open(ctx, { properties: [ready(1), ready(2)] }, 'f-phone', { width: 400, height: 860 });
    const box = await guestLink(p).first().boundingBox();
    check('F phone: the button is on screen, full width', !!box && box.x >= 0 && box.x + box.width <= 400 && box.width >= 300, box ? `${Math.round(box.x)}+${Math.round(box.width)}` : 'missing');
    await ctx.close();

    need('every check passed', bad.length === 0, bad.join('; '));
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

// Allow running this scenario on its own: npx tsx scenarios/t3.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runT3().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
