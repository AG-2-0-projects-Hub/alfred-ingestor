import { chromium, type Locator, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, qaHost, recorder, screenText, semantics, VP } from '../lib/playwright-helpers.ts';
import { GOLD, family, near, samplePoints, strongest } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// T5 — open-issue-01
// Layer 2 (Playwright + staging data). The "Open issue" box in the live chat (B3b, R5), in the popup
// and on the full page, desktop and phone:
//   - it shows whenever an issue is open, whoever is answering, and nowhere else (no issue: no box, no
//     "Resolve");
//   - in two columns it sits in the side panel under "Who answers"; in one column it is one row above
//     the switch, right under the header;
//   - it says why in plain words, never the stored code: "Sebastian didn't know the answer", and a
//     generic line for a code nobody mapped; an emergency gets the red alert, anything else amber;
//   - "Resolve" is never gold: the one gold button is Send, and the reply box is there in both modes;
//   - the reply box stays fully visible on a short phone screen; "Resolve" resolves;
//   - (B3c) in one column the box is ONE row (84 px or less, red edge kept for an emergency).
// The conversation's flags are set the way the backend sets them (REST, as the host). Throwaway
// guest QA-T5-… on the QA property, archived afterwards.

const PROP = env.testPropertyId; // QA host's trained property (staging)

export async function runT5(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'open-issue-01';
  const name = 'T5: Open issue box in the live chat: where, when, plain words, gold, reply box visible';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const host = await qaHost();
  const browser = await chromium.launch({ headless: true });
  const guestName = `QA-T5-${Date.now().toString(36)}`;
  let booking = '';
  let conversation = '';
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;
  const bad: string[] = [];
  const check = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) bad.push(label);
  };
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);

  const setFlags = async (flags: { mode: string; requires_attention: boolean; escalation_reason: string | null }) => {
    const r = await host.rest(`conversations?booking_id=eq.${booking}`, 'PATCH', flags);
    if (!r.ok) throw new Error(`set flags ${r.status}`);
  };
  const flagsNow = async () =>
    ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=mode,requires_attention,escalation_reason`)).json()) as
      { mode: string; requires_attention: boolean; escalation_reason: string | null }[])[0];

  const box = (p: Page) => p.getByRole('button', { name: 'Resolve', exact: true });
  // A box, or null when it is not on screen (never a 30 s wait).
  const bb = (l: Locator) => l.first().boundingBox({ timeout: 4_000 }).catch(() => null);
  const fillOf = async (p: Page, l: Locator) => {
    const b = (await bb(l))!;
    return (await samplePoints(p, [[b.x + 6, b.y + b.height / 2]]))[0];
  };
  // The reply box and whether Send, just right of it, is gold.
  const reply = async (p: Page) => {
    const tb = await bb(p.getByRole('textbox').last());
    if (!tb) return { tb: null, sendGold: false };
    const pts: [number, number][] = [];
    for (let dx = 6; dx <= 70; dx += 4) pts.push([tb.x + tb.width + dx, tb.y + tb.height / 2]);
    const px = await samplePoints(p, pts);
    return { tb, sendGold: px.some((c) => near(c, GOLD, 16)) };
  };

  // The whole Open issue box (smallest semantics node holding its title and its button), or null.
  const boxRect = (p: Page) =>
    p.evaluate(() => {
      let best: { x: number; y: number; w: number; h: number } | null = null;
      for (const e of Array.from(document.querySelectorAll('flt-semantics'))) {
        const text = `${e.getAttribute('aria-label') ?? ''} ${(e as HTMLElement).innerText ?? ''}`;
        if (!text.includes('Open issue') || !text.includes('Resolve')) continue;
        const r = e.getBoundingClientRect();
        if (r.width && r.height && (!best || r.width * r.height < best.w * best.h)) best = { x: r.x, y: r.y, w: r.width, h: r.height };
      }
      return best;
    });

  // One look at one state of the chat. `where` is for the notes. `row`: under 600 px the box is ONE row
  // (B3c); `tall`: on desktop it is still the tall box in the side panel.
  const look = async (
    p: Page, where: string,
    want: { box: boolean; gold?: boolean; words?: string; red?: boolean; reply?: boolean; phone?: boolean; row?: boolean; tall?: boolean },
  ) => {
    await semantics(p);
    const text = await screenText(p);
    const has = (await box(p).count()) > 0;
    check(`${where}: box ${want.box ? 'shown' : 'not shown'}`, has === want.box);
    check(`${where}: no "Step in and reply"`, !text.includes('Step in'));
    check(`${where}: no raw code on screen`, !/issue_unknown|unknown_question|information_not_in_database|emergency_fire/.test(text));
    if (!want.box) {
      check(`${where}: no "Open issue" either`, !text.includes('Open issue'));
    } else if (has) {
      check(`${where}: says "Open issue"`, text.includes('Open issue'));
      if (want.words) check(`${where}: says "${want.words}"`, text.includes(want.words));
      const b = await bb(box(p));
      check(`${where}: the button is on screen`, !!b);
      if (!b) return;
      if (want.gold !== undefined) {
        const f = await fillOf(p, box(p));
        check(`${where}: "Resolve" ${want.gold ? 'is gold' : 'is not gold'}`, near(f, GOLD, 16) === want.gold, f.join(','));
      }
      if (want.red !== undefined) {
        // The box's outline, just left of the button's left edge.
        const rim = family(await strongest(p, { x: b.x - 16, y: b.y - 70, width: 4, height: 60 }), 40);
        check(`${where}: alert is ${want.red ? 'red' : 'amber'}`, rim === (want.red ? 'red' : 'amber'), rim);
      }
      // Side panel: under the switch. One column: above it, right under the header.
      const mode = await bb(p.getByRole('button', { name: 'Sebastian answers', exact: true }));
      check(`${where}: the switch is on screen`, !!mode);
      if (mode) check(`${where}: ${want.row ? 'above' : 'under'} the switch`, want.row ? b.y < mode.y : b.y > mode.y && b.x >= mode.x - 40, `box y ${Math.round(b.y)} vs switch y ${Math.round(mode.y)}`);
      if (want.phone) {
        const firstWords = (await p.evaluate(() => Array.from(document.querySelectorAll('flt-semantics')).map((e) => ({ t: (e.getAttribute('aria-label') ?? '') + ' ' + ((e as HTMLElement).innerText ?? ''), y: e.getBoundingClientRect().y, h: e.getBoundingClientRect().height })).filter((n) => /Bienvenid|Welcome|Hola/.test(n.t) && n.h < 300).map((n) => n.y)[0]));
        if (firstWords !== undefined) check(`${where}: above the conversation`, b.y < firstWords, `${Math.round(b.y)} < ${Math.round(firstWords)}`);
      }
      if (want.row || want.tall) {
        const whole = await boxRect(p);
        if (!whole) check(`${where}: the whole box was found`, false);
        else if (want.row) check(`${where}: the box is ONE row (84 px or less)`, whole.h <= 84, `${Math.round(whole.h)} px`);
        else check(`${where}: the box is still the tall one (100 px or more)`, whole.h >= 100, `${Math.round(whole.h)} px`);
      }
    }
    if (want.reply !== undefined) {
      const r = await reply(p);
      const vh = p.viewportSize()!.height;
      check(`${where}: reply box ${want.reply ? 'fully visible' : 'absent'}`, want.reply ? !!r.tb && r.tb.y >= 0 && r.tb.y + r.tb.height <= vh : !r.tb);
      if (want.reply) check(`${where}: Send is gold`, r.sendGold);
    }
    await shot(p, where.replace(/[^a-z0-9]+/gi, '-'));
  };

  try {
    const made = await host.api('/api/guests', {
      property_id: PROP, guest_name: guestName, check_in_date: day(0), check_out_date: day(2),
      check_in_time: '15:00', check_out_time: '11:00', stay_timezone: 'America/Mexico_City',
    });
    booking = ((await made.json()) as { booking_id: string }).booking_id;
    need('guest created', made.ok && !!booking, String(made.status));
    conversation = ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id`)).json()) as { id: string }[])[0]?.id ?? '';

    const login = await browser.newContext({ viewport: VP });
    page = await login.newPage();
    await hydratePage(page);
    await loginAs(page);
    const session = await login.storageState();
    await login.close();
    const ctx = await browser.newContext({ viewport: VP, storageState: session });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"dark"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true')` });
    page = await ctx.newPage();
    const url = `/chat-live?booking=${booking}&property=${PROP}`;
    const live = async (vp: { width: number; height: number }) => {
      await page!.setViewportSize(vp);
      await page!.goto(stagingUrlWithBypass(url), { waitUntil: 'networkidle', timeout: 60_000 });
      await page!.waitForTimeout(7_000);
    };

    // ── The full page, desktop ──
    await setFlags({ mode: 'autopilot', requires_attention: true, escalation_reason: 'unknown_question' });
    await live(VP);
    await look(page, 'page desktop: issue + Autopilot', { box: true, gold: false, words: "Sebastian didn't know the answer", red: false, reply: true, tall: true });

    await setFlags({ mode: 'intervene', requires_attention: true, escalation_reason: 'unknown_question' });
    await live(VP);
    await look(page, 'page desktop: issue + Intervene', { box: true, gold: false, words: "Sebastian didn't know the answer", reply: true });

    await setFlags({ mode: 'intervene', requires_attention: false, escalation_reason: null });
    await live(VP);
    await look(page, 'page desktop: no issue + Intervene', { box: false, reply: true });

    await setFlags({ mode: 'autopilot', requires_attention: true, escalation_reason: 'emergency_fire' });
    await live(VP);
    await look(page, 'page desktop: emergency', { box: true, gold: false, words: 'The guest reported a fire', red: true, reply: true });

    await setFlags({ mode: 'autopilot', requires_attention: true, escalation_reason: 'issue_unknown' });
    await live(VP);
    await look(page, 'page desktop: unmapped code', { box: true, words: 'Sebastian needs you to look at this chat' });

    // ── The full page, phone, short screen: the box is above the thread, the reply box still fits ──
    await setFlags({ mode: 'intervene', requires_attention: true, escalation_reason: 'unknown_question' });
    await live({ width: 400, height: 640 });
    await look(page, 'page phone: issue + Intervene', { box: true, gold: false, words: "Sebastian didn't know the answer", reply: true, phone: true, row: true });
    await setFlags({ mode: 'autopilot', requires_attention: true, escalation_reason: 'unknown_question' });
    await live({ width: 400, height: 640 });
    await look(page, 'page phone: issue + Autopilot', { box: true, gold: false, reply: true, phone: true, row: true });
    // The emergency keeps the red alert style in the one-row box, so it cannot be mistaken for a normal one.
    await setFlags({ mode: 'autopilot', requires_attention: true, escalation_reason: 'emergency_fire' });
    await live({ width: 400, height: 640 });
    await look(page, 'page phone: emergency', { box: true, gold: false, words: 'The guest reported a fire', phone: true, row: true });
    {
      const e = await boxRect(page);
      const rim = e ? family(await strongest(page, { x: e.x - 1, y: e.y + 14, width: 4, height: 20 }), 40) : 'none';
      check('page phone: emergency box keeps the red alert edge', rim === 'red', rim);
    }

    // ── The popup on the dashboard ──
    await setFlags({ mode: 'autopilot', requires_attention: true, escalation_reason: 'unknown_question' });
    const popup = async (vp: { width: number; height: number }) => {
      await page!.setViewportSize({ width: vp.width, height: 2000 });
      await page!.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
      await page!.waitForTimeout(8_000);
      await semantics(page!);
      await page!.getByRole('button', { name: new RegExp(guestName) }).first().click();
      await page!.waitForTimeout(4_000);
      await page!.setViewportSize(vp);
      await page!.waitForTimeout(1_500);
    };
    // Under 1024 px wide: from there the dashboard opens the chat beside the Chats list instead.
    const WINDOW = { width: 1000, height: 900 };
    await popup(WINDOW);
    await look(page, 'popup desktop: issue + Autopilot', { box: true, gold: false, words: "Sebastian didn't know the answer", red: false, reply: true });
    await setFlags({ mode: 'intervene', requires_attention: true, escalation_reason: 'unknown_question' });
    await popup(WINDOW);
    await look(page, 'popup desktop: issue + Intervene', { box: true, gold: false, reply: true });
    await popup({ width: 400, height: 760 });
    await look(page, 'popup phone: issue + Intervene', { box: true, gold: false, reply: true, row: true });

    // ── Resolve resolves, and the box goes ──
    await live(VP);
    await semantics(page);
    await box(page).click();
    let cleared = false;
    for (let i = 0; i < 15 && !cleared; i++) {
      await sleep(1_000);
      const f = await flagsNow();
      cleared = !f.requires_attention && !f.escalation_reason;
    }
    check('Resolve clears the issue (DB)', cleared);
    await page.waitForTimeout(2_000);
    await semantics(page);
    check('... and the box is gone', (await box(page).count()) === 0);

    await ctx.close();
    need('every check passed', bad.length === 0, bad.join('; '));
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
    if (booking) {
      try {
        await host.api('/api/conversations/resolve', { booking_id: booking });
        if (conversation) await host.api('/api/conversations/archive', { conversation_id: conversation });
      } catch { /* cleanup is best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/t5.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runT5().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
