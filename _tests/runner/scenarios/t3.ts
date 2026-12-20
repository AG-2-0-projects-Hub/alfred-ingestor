import { chromium, type BrowserContext, type Page } from 'playwright';
import { hydratePage, loginAs, recorder, screenText, semantics, sees, VP } from '../lib/playwright-helpers.ts';
import { fakeDashboard, type FakeData } from '../lib/fake-dashboard.ts';
import { GOLD, near, samplePoints } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// T3 — gold-ladder-01 (rewritten 2026-12-18 for the R0 frame; the old rule put the gold on a "New guest
// link" row and on the cards' setup actions, which no longer exist)
// Layer 2 (Playwright). One gold button per screen, and it is the app frame's centre button:
//   - phone: nobody needs the host and a home is ready: "+ New link" is the gold one;
//   - phone: a guest needs the host: "Reply" is the gold one and there is no "+ New link";
//   - a setup step waits (conflicts, stalled, error): the card's action is plain, the gold one is still
//     "+ New link" for the ready home;
//   - no home is ready (only processing): nothing is gold, "+ New link" is disabled and says why;
//   - "+ New link" opens the new-link sheet (R7); its home picker lists ready homes first, the others
//     greyed with their reason; with one ready home it is already picked;
//   - desktop: the sidebar's "+ New link" is the gold one.
// Gold = the button's fill, read from the pixels. The tables are invented in the browser.

const P = (n: number) => `00000000-0000-4000-8000-0000000000e${n}`;
const fresh = () => new Date().toISOString();
const old = () => new Date(Date.now() - 10 * 60_000).toISOString();
const ready = (n: number, label = `Casa ${n}`) => ({ id: P(n), name: `QA T3 ${label}`, status: 'Trained', master: true });
const ask = { id: 'c1', property_id: P(1), booking_id: 'b1', requires_attention: true, escalation_reason: 'unknown_question', has_guest_message: true };
const guest = { property_id: P(1), booking_id: 'b1', name: 'Ambar Guest' };
const PHONE = { width: 390, height: 844 };

export async function runT3(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'gold-ladder-01';
  const name = 'T3: One gold button per screen (the frame\'s centre button), + New link and its list';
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

  const open = async (ctx: BrowserContext, data: FakeData, label: string, vp: { width: number; height: number } = PHONE) => {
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
      const ctx = await browser.newContext({ viewport: PHONE, storageState: session, hasTouch: true });
      await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"dark"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true')` });
      return ctx;
    };
    const newLink = (p: Page) => p.getByRole('button', { name: /\+ New link/ });

    // ── A. Calm: nobody needs the host ──
    let ctx = await fresh_ctx();
    let p = await open(ctx, { properties: [ready(1), ready(2), { id: P(3), name: 'QA T3 Entrenando', status: 'Training', heartbeat: fresh() }] }, 'a-calm');
    let gold = await goldButtons(p);
    check('A calm: exactly one gold button, "+ New link"', gold.length === 1 && /\+ New link/.test(gold[0]), gold.join(' | '));

    // The list: ready ones first, the processing one greyed with its reason.
    await newLink(p).first().click();
    await p.waitForTimeout(1_500);
    await semantics(p);
    await p.getByRole('button', { name: /Property/ }).last().click(); // the home picker
    await p.waitForTimeout(1_500);
    await shot(p, 'a-menu');
    const menu = await screenText(p);
    check('A list: lists the ready homes', menu.includes('QA T3 Casa 1') && menu.includes('QA T3 Casa 2'));
    check('A list: the processing one says why it is greyed', menu.includes('QA T3 Entrenando') && menu.includes('Still training'));
    check('A list: ready ones come before the greyed one', menu.indexOf('QA T3 Casa 2') < menu.indexOf('QA T3 Entrenando'));
    await ctx.close();

    // ── B. A guest needs the host: Reply is the gold one, no "+ New link" ──
    ctx = await fresh_ctx();
    p = await open(ctx, { properties: [ready(1), ready(2)], guests: [guest], conversations: [ask] }, 'b-needs-you');
    gold = await goldButtons(p);
    check('B a guest needs you: exactly one gold button, "Reply"', gold.length === 1 && /^Reply/.test(gold[0]), gold.join(' | '));
    check('B ... and there is no "+ New link" next to it', (await newLink(p).count()) === 0);
    await ctx.close();

    // ── C. A setup step waits: the card's action is plain, the gold one is still "+ New link" ──
    for (const [label, other, want] of [
      ['conflicts', { id: P(3), name: 'QA T3 Conflicto', status: 'Conflict_Pending', master: true }, /^Review: |Resolve conflicts/],
      ['stalled', { id: P(3), name: 'QA T3 Atascada', status: 'Training', heartbeat: old() }, /^Continue training: |Resume/i],
      ['error', { id: P(3), name: 'QA T3 Fallida', status: 'Ingest_Error' }, /^Retry: |Re-?ingest|Try again/i],
    ] as const) {
      ctx = await fresh_ctx();
      p = await open(ctx, { properties: [ready(1), other] }, `c-${label}`);
      gold = await goldButtons(p);
      check(`C ${label}: exactly one gold button, "+ New link"`, gold.length === 1 && /\+ New link/.test(gold[0]), gold.join(' | '));
      check(`C ${label}: the card's own action is there, and plain`, (await p.getByRole('button', { name: want }).count()) > 0 && !gold.some((g) => want.test(g)), gold.join(' | '));
      await ctx.close();
    }

    // ── D. No home is ready: nothing is gold, "+ New link" is disabled and says why ──
    ctx = await fresh_ctx();
    p = await open(ctx, { properties: [{ id: P(3), name: 'QA T3 Entrenando', status: 'Training', heartbeat: fresh() }] }, 'd-processing');
    gold = await goldButtons(p);
    check('D only processing: no gold button', gold.length === 0, gold.join(' | '));
    check('D ... "+ New link" is still there, with its reason', (await newLink(p).count()) > 0 && (await sees(p, 'Still training')));
    await ctx.close();

    // ── E. One ready home: no list, the form opens directly ──
    ctx = await fresh_ctx();
    p = await open(ctx, { properties: [ready(1)] }, 'e-single');
    gold = await goldButtons(p);
    check('E one home: "+ New link" is gold', gold.length === 1 && /\+ New link/.test(gold[0]), gold.join(' | '));
    await newLink(p).first().click();
    check('E ... it opens the guest link form', await sees(p, 'Create link', 8_000));
    await shot(p, 'e-form');
    await ctx.close();

    // ── F. Desktop: the sidebar's "+ New link" is the one gold button ──
    ctx = await browser.newContext({ viewport: VP, storageState: session });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"dark"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true')` });
    p = await open(ctx, { properties: [ready(1), ready(2)], guests: [guest], conversations: [ask] }, 'f-desktop', VP);
    gold = await goldButtons(p);
    check('F desktop: exactly one gold button, the sidebar\'s "+ New link"', gold.length === 1 && /\+ New link/.test(gold[0]), gold.join(' | '));
    check('F ... and no "Reply" (that one is the phone bar\'s)', (await p.getByRole('button', { name: 'Reply', exact: true }).count()) === 0);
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
