import { chromium, type BrowserContext, type Page, type Route } from 'playwright';
import { env } from '../lib/env.ts';
import { hydratePage, loginAs, qaHost, recorder, screenText, sees, semantics, tapFirstCardBody } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// B18 — knowledge-tab-minimal-01
// Layer 2 (Playwright). The Knowledge tab of the property drawer used to show everything at once
// (writing box, voice note, the whole learning queue, the Vault, the Ask box, Delete). Founder
// feedback 2026-12-09: "too much info at a glance, it's overwhelming". Now one job is up front
// (tell Alfred something) and the rest folds into two rows that name themselves; Delete moved to
// the drawer header's three-dot menu. Nothing the host could do before is gone, only one tap deeper.
//
// What this checks, on the isolated QA property (never the founder's own data):
//   1. What shows first: the writing box, Voice, Add (grey while empty), and exactly two folded
//      rows. No learning entry, no Vault, no Ask box, no Delete on the tab.
//   2. Nothing lost behind the fold: Learned from chats opens (Accept / Edit / Discard / Open
//      Vault, Undo, the Discard confirm, the Vault dialog); Ask opens and answers; Delete is
//      reachable from the header menu and still asks first (never confirmed here).
//   3. Add works for real: the text goes to the backend and "Added." shows; the property's
//      master_json is snapshotted before and restored in `finally` whatever happens.
//   4. A property Alfred has not learned yet: Ask is switched off and says why.
//   5. The first-time walkthrough still lands on the writing box (step 3), the Learned row (4) and
//      the Ask row (5): the rows open on their step and fold when it is done.
//   6. A developer account still gets the raw Master JSON, folded under its own row.
//   7. Phone width: the same two rows, everything inside the screen.
// The learning entries are invented in the browser; every browser-side database write and every
// backend call except add/query knowledge is answered locally, so only (3) touches staging data.
// (The developer account in 6 is the QA host with is_dev switched on in the browser's copy of its
// profile; nothing is saved.)

const QA_PROPERTY_ID = env.testPropertyId;

const LEARNED = [
  { category: 'amenities', problem_summary: 'Where are the extra towels?', solution_summary: 'In the hall closet, second shelf.', reviewed: false, resolved_at: '2026-12-08T10:00:00Z' },
  { category: 'rules', problem_summary: 'Can we bring a third dog?', solution_summary: 'No. The limit is two dogs per stay.', reviewed: false, resolved_at: '2026-12-08T11:00:00Z' },
  { category: 'checkout', problem_summary: 'Can we check out at 2 pm?', solution_summary: 'Yes, check-out is at 14:00.', reviewed: true, resolved_at: '2026-12-06T09:00:00Z' },
  { category: 'parking', problem_summary: 'Is there room for a second car?', solution_summary: 'One car in the driveway.', reviewed: true, resolved_at: '2026-12-05T09:00:00Z' },
];

const json = (route: Route, body: unknown, status = 200) =>
  route.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

async function lockDown(ctx: BrowserContext, opts: { noKnowledge?: boolean; dev?: boolean } = {}) {
  const readOnly = (r: Route) => ['GET', 'HEAD', 'OPTIONS'].includes(r.request().method());
  // Browser-side database writes: answered, never sent.
  await ctx.route('**/rest/v1/**', (r) =>
    readOnly(r) || r.request().url().includes('/rpc/get_host_stats') ? r.fallback() : json(r, [], 201));
  await ctx.route('**/storage/v1/object/**', (r) => (readOnly(r) ? r.fallback() : json(r, { Key: 'qa' })));
  // Backend: only the two knowledge calls this scenario drives may leave the browser.
  await ctx.route('**/api/**', (r) =>
    readOnly(r) || /\/api\/ingest\/(add|query)-knowledge/.test(r.request().url())
      ? r.fallback()
      : json(r, { detail: 'blocked by B18' }, 403));
  await ctx.route(/select=learned_knowledge/, (r) => (r.request().method() === 'GET'
    ? json(r, r.request().headers()['accept']?.includes('pgrst.object') ? { learned_knowledge: LEARNED } : [{ learned_knowledge: LEARNED }])
    : r.fallback()));
  if (opts.dev) {
    await ctx.route(/\/rest\/v1\/host_profiles/, async (r) => {
      if (r.request().method() !== 'GET') return r.fallback();
      const res = await r.fetch();
      const body = await res.json().catch(() => null);
      if (body === null) return r.fulfill({ response: res });
      const patch = (row: Record<string, unknown>) => ({ ...row, is_dev: true });
      return json(r, Array.isArray(body) ? body.map(patch) : patch(body), res.status());
    });
  }
  if (opts.noKnowledge) {
    // The same real rows, as if Alfred had not learned the place yet.
    await ctx.route(/\/rest\/v1\/properties\?/, async (r) => {
      if (r.request().method() !== 'GET' || r.request().url().includes('select=learned_knowledge')) return r.fallback();
      const res = await r.fetch();
      const body = await res.json().catch(() => null);
      if (body === null) return r.fulfill({ response: res });
      const strip = (row: Record<string, unknown>) => ({ ...row, master_json: null });
      return json(r, Array.isArray(body) ? body.map(strip) : strip(body), res.status());
    });
  }
}

export async function runB18(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'knowledge-tab-minimal-01';
  const name = 'B18: Knowledge tab: one job up front, everything else one tap away, nothing lost';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const { rest } = await qaHost();
  const original = (await (await rest(`properties?id=eq.${QA_PROPERTY_ID}&select=master_json`)).json()) as Array<{ master_json: unknown }>;
  if (!original[0]) throw new Error('QA property not found');
  const originalMasterJson = original[0].master_json;
  notes.push('captured the QA property\'s knowledge (restored at the end)');

  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;

  const newPage = async (width: number, height: number, session: Awaited<ReturnType<BrowserContext['storageState']>>, opts: { noKnowledge?: boolean; dev?: boolean; walkthrough?: boolean } = {}) => {
    const ctx = await browser.newContext({ viewport: { width, height }, storageState: session });
    await ctx.addInitScript((seen: boolean) => {
      localStorage.setItem('flutter.alfred_theme_mode', '"dark"');
      if (seen) {
        localStorage.setItem('flutter.post_training_walkthrough_seen', 'true');
        localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');
      }
    }, !opts.walkthrough);
    await lockDown(ctx, opts);
    const p = await ctx.newPage();
    await hydratePage(p);
    await semantics(p);
    return { ctx, p };
  };
  const openKnowledge = async (p: Page) => {
    await tapFirstCardBody(p);
    await p.waitForTimeout(1_000);
    await p.getByRole('tab', { name: 'Knowledge', exact: true }).last().click({ timeout: 8_000 });
    await p.waitForTimeout(2_000);
  };
  const row = (p: Page, label: RegExp) => p.getByRole('button', { name: label });
  const expanded = (p: Page, label: RegExp) => row(p, label).getAttribute('aria-expanded');
  const panelButtons = (p: Page) => p.evaluate(() => {
    const panel = document.querySelector('flt-semantics[role=tabpanel]');
    return panel ? panel.querySelectorAll('flt-semantics[role=button]').length : -1;
  });
  const composer = (p: Page) => p.getByRole('textbox', { name: /Tell Sebastian something new/ });

  try {
    // One login; every context below reuses the session.
    const first = await browser.newContext({ viewport: { width: 1280, height: 900 } });
    const loginPage = await first.newPage();
    await hydratePage(loginPage);
    await loginAs(loginPage);
    const session = await first.storageState();
    await first.close();

    // ── 1. What shows first (desktop) ──
    {
      const { ctx, p } = await newPage(1280, 900, session);
      page = p;
      await openKnowledge(p);
      const text = await screenText(p);
      need('writing box is the first thing', await composer(p).count() === 1);
      need('Voice note is there', await p.getByRole('button', { name: 'Record Voice Note' }).count() === 1);
      need('Add is grey while the box is empty', await p.getByRole('button', { name: 'Add', exact: true }).getAttribute('aria-disabled') === 'true');
      need('Learned from chats is one folded row, with its count', await expanded(p, /^Learned from chats, 2 to review/) === 'false');
      need('Ask Sebastian a question is one folded row', await expanded(p, /^Ask Sebastian a question/) === 'false');
      const buttons = await panelButtons(p);
      need('four controls on the first screen (Voice, Add, two rows)', buttons === 4, `${buttons}`);
      need('no learning entry, Vault, Ask box or Delete on the tab',
        !text.includes('Where are the extra towels?') && !text.includes('Open Vault') && !text.includes('How many guests can stay?')
        && !text.includes('Delete Property') && !text.includes('Master JSON'));
      await shot(p, 'first-view-desktop');

      // ── 2. Nothing lost behind the fold ──
      await row(p, /^Learned from chats/).click();
      await p.waitForTimeout(800);
      need('Learned row opens', await expanded(p, /^Learned from chats/) === 'true');
      need('both waiting entries show', await sees(p, 'Where are the extra towels?') && await sees(p, 'Can we bring a third dog?'));
      need('Accept, Edit and Discard are on each', await p.getByRole('button', { name: 'Accept', exact: true }).count() === 2
        && await p.getByRole('button', { name: 'Edit', exact: true }).count() === 2
        && await p.getByRole('button', { name: 'Discard', exact: true }).count() === 2);
      await shot(p, 'learned-open-desktop');

      await p.getByRole('button', { name: 'Accept', exact: true }).first().click();
      need('Accept shows "Saved to Vault" with Undo', await sees(p, 'Saved to Vault') && await p.getByRole('button', { name: 'Undo' }).count() === 1);
      await p.getByRole('button', { name: 'Undo' }).click();
      await p.waitForTimeout(700); // the snackbar fades out; the text is gone a moment after the click
      need('Undo brings the entry back', await sees(p, 'Accept') && !(await screenText(p)).includes('Saved to Vault'));

      await p.getByRole('button', { name: 'Edit', exact: true }).first().click();
      await p.waitForTimeout(600);
      need('Edit opens the Problem and Solution fields', await p.getByRole('textbox', { name: 'Problem' }).count() === 1
        && await p.getByRole('textbox', { name: 'Solution' }).count() === 1);
      await p.getByRole('button', { name: 'Cancel', exact: true }).click();
      await p.waitForTimeout(500);

      await p.getByRole('button', { name: 'Discard', exact: true }).first().click();
      need('Discard still asks first', await sees(p, 'Discard this suggestion?'));
      await p.getByRole('button', { name: 'Cancel', exact: true }).click();
      await p.waitForTimeout(600);

      await p.getByRole('button', { name: /^Open Vault \(2\)/ }).click();
      need('Vault opens with the accepted entries', await sees(p, 'Can we check out at 2 pm?') && await sees(p, 'Is there room for a second car?'));
      await shot(p, 'vault-desktop');
      await p.getByRole('button', { name: 'Close', exact: true }).last().click();
      await p.waitForTimeout(600);
      await row(p, /^Learned from chats/).click();
      await p.waitForTimeout(500);
      need('Learned row folds again', await expanded(p, /^Learned from chats/) === 'false');

      // Delete: header menu, still asks, never confirmed.
      await p.getByRole('button', { name: 'More options' }).click();
      await p.getByRole('menuitem', { name: 'Delete property' }).click();
      need('Delete is in the header menu and still asks first', await sees(p, 'ALL PROPERTY DATA WILL BE LOST'));
      await shot(p, 'delete-asks-desktop');
      await p.getByRole('button', { name: 'Cancel', exact: true }).click();
      await p.waitForTimeout(600);
      const alive = (await (await rest(`properties?id=eq.${QA_PROPERTY_ID}&select=deleted_at`)).json()) as Array<{ deleted_at: string | null }>;
      need('the property is still there', alive[0]?.deleted_at === null);

      // Ask: opens, answers (real backend, read-only).
      await row(p, /^Ask Sebastian a question/).click();
      await p.waitForTimeout(800);
      need('Ask row opens', await expanded(p, /^Ask Sebastian a question/) === 'true');
      const ask = p.getByRole('textbox', { name: /How many guests can stay/ });
      need('the Ask box is there', await ask.count() === 1);
      await ask.click();
      await p.waitForTimeout(500); // let the text field take focus, or the first keys are dropped
      await p.keyboard.type('How many guests can stay?', { delay: 20 });
      await p.getByRole('button', { name: 'Ask', exact: true }).click();
      // A fast, long answer scrolls the question out of view; then the emptied box shows it was sent.
      need('the question appears', (await sees(p, 'How many guests can stay?', 8_000)) || (await ask.inputValue()) === '');
      let thinking = true;
      for (let i = 0; i < 90 && thinking; i++) { await p.waitForTimeout(1_000); thinking = (await screenText(p)).includes('Sebastian is thinking'); }
      need('Sebastian answers', !thinking);
      need('...with an answer, not an error', !/Something went wrong|No knowledge base|Ingest and merge files first|blocked by B18/.test(await screenText(p)));
      await shot(p, 'ask-answered-desktop');

      // ── 3. Add works (real; restored in finally) ──
      const note = 'QA-B18: the spare towels are in the blue box under the stairs.';
      await composer(p).click();
      await p.keyboard.type(note, { delay: 10 });
      await p.waitForTimeout(500);
      need('Add turns on once there is text', (await p.getByRole('button', { name: 'Add', exact: true }).getAttribute('aria-disabled')) !== 'true');
      await p.getByRole('button', { name: 'Add', exact: true }).click();
      need('"Added." shows', await sees(p, 'Added. Sebastian will use it from now on.', 90_000));
      const after = (await (await rest(`properties?id=eq.${QA_PROPERTY_ID}&select=master_json`)).json()) as Array<{ master_json: unknown }>;
      need('the knowledge really changed', JSON.stringify(after[0]?.master_json) !== JSON.stringify(originalMasterJson));
      await shot(p, 'added-desktop');
      await ctx.close();
    }

    // ── 4. A property Alfred has not learned yet ──
    {
      const { ctx, p } = await newPage(1280, 900, session, { noKnowledge: true });
      page = p;
      await openKnowledge(p);
      need('Ask is off and says why', await sees(p, "Sebastian hasn't learned this place yet."));
      const label = (await row(p, /^Ask Sebastian a question/).textContent()) ?? '';
      need('...as one row, not a raw error', label.includes("Sebastian hasn't learned this place yet."));
      await row(p, /^Ask Sebastian a question/).click({ force: true }).catch(() => undefined);
      await p.waitForTimeout(800);
      need('tapping it opens nothing', await p.getByRole('textbox', { name: /How many guests can stay/ }).count() === 0);
      await shot(p, 'no-knowledge-desktop');
      await ctx.close();
    }

    // ── 5. The first-time walkthrough still lands on the new rows ──
    {
      const { ctx, p } = await newPage(1280, 900, session, { walkthrough: true });
      page = p;
      await tapFirstCardBody(p);
      need('walkthrough starts when the drawer opens', await sees(p, '1 of 5', 10_000));
      const next = p.getByRole('button', { name: 'Next', exact: true });
      await next.click(); await p.waitForTimeout(1_200);
      await next.click(); await p.waitForTimeout(1_500);
      need('step 3 sits on the writing box', await sees(p, '3 of 5') && await composer(p).count() === 1);
      await shot(p, 'walkthrough-3-desktop');
      await next.click(); await p.waitForTimeout(1_500);
      need('step 4 opens the Learned row', await sees(p, '4 of 5') && await expanded(p, /^Learned from chats/) === 'true' && await sees(p, 'Where are the extra towels?'));
      await shot(p, 'walkthrough-4-desktop');
      await next.click(); await p.waitForTimeout(1_500);
      need('step 5 opens the Ask row', await sees(p, '5 of 5') && await expanded(p, /^Ask Sebastian a question/) === 'true'
        && await p.getByRole('textbox', { name: /How many guests can stay/ }).count() === 1);
      need('...and folds the Learned row again', await expanded(p, /^Learned from chats/) === 'false');
      await shot(p, 'walkthrough-5-desktop');
      await p.getByRole('button', { name: 'Done', exact: true }).click(); await p.waitForTimeout(1_200);
      need('Done ends it and the rows fold', !(await screenText(p)).includes('5 of 5') && await expanded(p, /^Ask Sebastian a question/) === 'false');
      await ctx.close();
    }

    // ── 6. A developer account keeps the raw knowledge ──
    {
      const { ctx, p } = await newPage(1280, 900, session, { dev: true });
      page = p;
      await openKnowledge(p);
      need('developer: Master JSON is one folded row', await expanded(p, /^Master JSON/) === 'false');
      await row(p, /^Master JSON/).click();
      await p.waitForTimeout(1_000);
      // The JSON itself is selectable text the semantics tree does not list; the screenshot shows it.
      need('developer: it opens onto the JSON', await expanded(p, /^Master JSON/) === 'true');
      await shot(p, 'dev-json-desktop');
      await ctx.close();
    }

    // ── 7. Phone width ──
    {
      const { ctx, p } = await newPage(390, 844, session);
      page = p;
      await openKnowledge(p);
      // R4: the header's ⋮ is "More options: <home>" and sits at the top; then scroll to the rows, which are below the fold.
      const moreBox = await row(p, /^More options: /).first().boundingBox();
      need('phone: /^More options: / is inside the screen', !!moreBox && moreBox.x >= 0 && moreBox.x + moreBox.width <= 390 && moreBox.width >= 32 && moreBox.height >= 32, JSON.stringify(moreBox));
      await p.mouse.move(195, 400);
      await p.mouse.wheel(0, 420);
      await p.waitForTimeout(900);
      need('phone: the same two folded rows', await expanded(p, /^Learned from chats/) === 'false' && await expanded(p, /^Ask Sebastian a question/) === 'false');
      for (const label of [/^Learned from chats/, /^Ask Sebastian a question/, /^Add$/]) {
        const box = await row(p, label).first().boundingBox();
        need(`phone: ${label.source} is inside the screen`, !!box && box.x >= 0 && box.x + box.width <= 390 && box.width >= 32 && box.height >= 32, JSON.stringify(box));
      }
      await shot(p, 'first-view-phone');
      await row(p, /^Learned from chats/).click();
      await p.waitForTimeout(800);
      need('phone: entries open and fit', await sees(p, 'Where are the extra towels?'));
      await shot(p, 'learned-open-phone');
      await ctx.close();
    }

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    // Put the QA property's knowledge back exactly as it was.
    try {
      const res = await rest(`properties?id=eq.${QA_PROPERTY_ID}`, 'PATCH', { master_json: originalMasterJson });
      notes.push(res.ok ? 'restored the QA property\'s knowledge' : `RESTORE FAILED (${res.status})`);
      if (!res.ok) details += ` | RESTORE FAILED (${res.status})`;
    } catch (e) {
      details += ` | RESTORE FAILED (${String((e as Error).message).split('\n')[0]})`;
    }
    await browser.close();
  }
  if (status === 'pass') details = notes.join(' | ');
  if (details.includes('RESTORE FAILED')) status = 'fail';

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/b18.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runB18().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
