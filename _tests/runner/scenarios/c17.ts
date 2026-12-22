import { chromium, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, qaHost, recorder, semantics, screenText, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// C17 — chat-resolve-colours-01
// Layer 2 (Playwright UI + real backend + real model). Mark Resolved turns every bubble of an
// escalation green, whatever the host did with the Autopilot / Intervene switch in between:
//   1. escalate, host replies, back to Autopilot WITHOUT resolving, Alfred chats, Mark Resolved
//   2. a second escalation, handed back, taken over again, resolved: the first one is not repainted
//   3. the same colours after a reload, and on the /chat-live page (R5: one chat view for both)
// Flutter draws to a canvas, so each bubble's colour is read from a screenshot: a line across the
// middle of its row crosses its border and fill. Stored rows are the ground truth for each step.
// Creates a throwaway guest (QA-C17-…) on the QA property and archives the chat afterwards.

const PROP = env.testPropertyId; // QA host's trained property (staging)
// Every bubble built and on screen at once. Under 1024 px wide: from there the dashboard opens the
// chat beside the Chats list, whose rows repeat the last message.
const TALL = { width: 1000, height: 2600 } as const;
const HOSTILE = 'You are useless and this place is a disgrace. I want all my money back right now or I will destroy your reviews, you idiots!';
const HOSTILE2 = 'This is outrageous. I demand a full refund immediately or I report you to the police!';
const SAY = {
  reply1: 'qa-c17 host here, looking into it',
  follow: 'qa-c17 you had better fix this',
  later: 'qa-c17 what time is check-out?',
  reply2: 'qa-c17 host again about the refund',
  again: 'qa-c17 host took over a second time',
  waiting: 'qa-c17 still waiting on you',
};

type Row = { sender_type: string; content: string; is_escalated_interaction: boolean; resolution_status: string | null };
type Look = 'amber' | 'green' | 'red' | 'plain';

export async function runC17(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'chat-resolve-colours-01';
  const name = 'C17: Mark Resolved turns every escalated bubble green, also after handing back to Autopilot';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const host = await qaHost();
  const api = env.stagingBackend.replace(/\/$/, '');
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
  const guestName = `QA-C17-${Date.now().toString(36)}`;
  const browser = await chromium.launch({ headless: true });
  let booking = '';
  let conversation = '';
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;

  const rows = async () =>
    (await (await host.rest(
      `messages?conversation_id=eq.${conversation}&select=sender_type,content,is_escalated_interaction,resolution_status&order=created_at.asc`)).json()) as Row[];
  const conv = async () =>
    ((await (await host.rest(`conversations?id=eq.${conversation}&select=mode,requires_attention,escalation_reason`)).json()) as
      { mode: string; requires_attention: boolean; escalation_reason: string | null }[])[0];
  const until = async (check: () => Promise<boolean>) => {
    for (let i = 0; i < 40; i++) {
      if (await check()) return true;
      await sleep(2_000);
    }
    return false;
  };
  const guestSays = async (message: string) => {
    const res = await fetch(`${api}/api/messages/web-incoming`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ booking_id: booking, message }),
    });
    need('guest message accepted', res.ok, String(res.status));
    need(`stored: ${message.slice(0, 24)}`, await until(async () => (await rows()).some((m) => m.content === message)));
  };
  const hostSays = async (message: string) => {
    const res = await host.api('/api/messages/host-send', { conversation_id: conversation, message });
    need('host reply sent', res.ok, String(res.status));
  };
  // Returns Alfred's escalated reply once the chat is with the host.
  const escalate = async (message: string) => {
    const before = (await rows()).filter((m) => m.is_escalated_interaction).length;
    await guestSays(message);
    const ok = await until(async () =>
      (await rows()).filter((m) => m.is_escalated_interaction).length > before && (await conv()).mode === 'intervene');
    need('escalated and handed to the host', ok);
    return (await rows()).filter((m) => m.is_escalated_interaction).pop()!.content;
  };

  const lab = await browser.newPage(); // decodes screenshots
  // The bubble's colour: amber / green / red pixels on a line across the middle of its row. The
  // theme's purples and neutrals count as plain.
  const lookOf = async (png: Buffer, words: string): Promise<Look> => {
    // The whole message: two of Alfred's apologies often open with the same words.
    const want = words.replace(/\*/g, '').replace(/\s+/g, ' ').trim();
    const box = await page!.evaluate((w) => {
      let best: { x: number; y: number; width: number; height: number } | null = null;
      for (const e of Array.from(document.querySelectorAll('flt-semantics, flt-semantics *'))) {
        const text = `${e.getAttribute('aria-label') ?? ''} ${e.textContent ?? ''}`.replace(/\s+/g, ' ');
        if (!text.includes(w)) continue;
        const r = e.getBoundingClientRect();
        if (r.width && r.height && (!best || r.width * r.height < best.width * best.height))
          best = { x: r.x, y: r.y, width: r.width, height: r.height };
      }
      return best;
    }, want);
    if (!box || box.height >= 400) need(`on screen: ${want.slice(0, 40)}`, false, JSON.stringify(box));
    const lookAt = (dy: number) => lab.evaluate(async ({ data, x, y, width }) => {
      const img = await createImageBitmap(await (await fetch(`data:image/png;base64,${data}`)).blob());
      const g = new OffscreenCanvas(img.width, img.height).getContext('2d')!;
      g.drawImage(img, 0, 0);
      const px = g.getImageData(x, y, width, 1).data;
      const seen = { amber: 0, green: 0, red: 0 };
      for (let i = 0; i < px.length; i += 4) {
        const [r, gr, b] = [px[i], px[i + 1], px[i + 2]];
        const max = Math.max(r, gr, b);
        const chroma = max - Math.min(r, gr, b);
        if (chroma < 25) continue;
        const hue = 60 * (max === r ? ((gr - b) / chroma + 6) % 6 : max === gr ? (b - r) / chroma + 2 : (r - gr) / chroma + 4);
        if (hue >= 25 && hue <= 55) seen.amber++;
        else if (hue >= 90 && hue <= 175) seen.green++;
        else if (hue < 15 || hue > 345) seen.red++;
      }
      const [look, count] = (Object.entries(seen) as [Look, number][]).sort((a, b) => b[1] - a[1])[0];
      return count >= 2 ? look : 'plain';
    }, { data: png.toString('base64'), x: Math.round(box!.x), y: Math.round(box!.y + box!.height / 2) + dy, width: Math.round(box!.width) });
    const look = await lookAt(0);
    // A yellow emoji in the words reads as amber (2026-12-20: "…11:00 AM. 😊"). It is ~16 px tall and the
    // bubble's border runs its whole height, so the colour must also be there just above and below it.
    if (look === 'plain' || !/\p{Extended_Pictographic}/u.test(words)) return look;
    return (await lookAt(-13)) === look && (await lookAt(13)) === look ? look : 'plain';
  };
  // Waits for the words to arrive live, then checks every listed bubble's colour.
  const colours = async (label: string, want: [who: string, words: string, look: Look][]) => {
    await semantics(page!);
    let got: string[] = [];
    let wrong: string[] = ['not read'];
    for (let attempt = 0; attempt < 6 && wrong.length; attempt++) {
      await page!.waitForTimeout(2_000);
      const png = await page!.screenshot();
      got = [];
      wrong = [];
      for (const [who, words, look] of want) {
        const seen = await lookOf(png, words);
        got.push(`${who}=${seen}`);
        if (seen !== look) wrong.push(`${who} is ${seen}, wanted ${look}`);
      }
    }
    await shot(page!, label);
    need(label, wrong.length === 0, wrong.length ? wrong.join('; ') : got.join(' '));
  };
  const tap = async (button: string) => {
    await semantics(page!);
    await page!.getByRole('button', { name: button, exact: true }).last().click();
    await page!.waitForTimeout(3_000);
  };
  const openPopup = async () => {
    // Tall BEFORE the chat opens: a list that was ever scrolled leaves its text positions shifted.
    await page!.setViewportSize(TALL);
    await page!.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
    await page!.waitForTimeout(8_000);
    await semantics(page!);
    await page!.getByRole('button', { name: new RegExp(guestName) }).first().click();
    await page!.waitForTimeout(4_000);
  };

  try {
    const made = await host.api('/api/guests', {
      property_id: PROP, guest_name: guestName, check_in_date: day(0), check_out_date: day(2),
      stay_timezone: 'America/Mexico_City',
    });
    booking = ((await made.json()) as { booking_id: string }).booking_id;
    need('guest created', made.ok && !!booking, String(made.status));
    conversation = ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id`)).json()) as { id: string }[])[0]?.id ?? '';
    need('chat exists', !!conversation);

    const alfred1 = await escalate(HOSTILE);
    await hostSays(SAY.reply1);
    await guestSays(SAY.follow);

    const ctx = await browser.newContext({ viewport: VP });
    await ctx.addInitScript(() => {
      localStorage.setItem('flutter.post_training_walkthrough_seen', 'true');
      localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');
    });
    page = await ctx.newPage();
    await hydratePage(page);
    await loginAs(page);
    await openPopup();

    // ── 1. Back to Autopilot without resolving, Alfred chats, then Mark Resolved ──
    await tap('Sebastian answers');
    need('handed back, still open (DB)', await until(async () =>
      (await rows()).some((m) => m.content === '__SYS_RESUME__') && (await conv()).mode === 'autopilot' && (await conv()).requires_attention));
    await guestSays(SAY.later);
    need('Sebastian answered the ordinary question', await until(async () => {
      const all = await rows();
      return all.slice(all.findIndex((m) => m.content === SAY.later) + 1).some((m) => m.sender_type === 'ai');
    }));
    const all = await rows();
    const normal = all.slice(all.findIndex((m) => m.content === SAY.later) + 1).find((m) => m.sender_type === 'ai')!;
    need('...without escalating', !normal.is_escalated_interaction);

    const first: [string, string][] = [['trigger', HOSTILE], ['escalation', alfred1], ['host', SAY.reply1], ['follow-up', SAY.follow]];
    const between: [string, string, Look][] = [['later guest', SAY.later, 'plain'], ['later Sebastian', normal.content, 'plain']];
    await colours('1-open', [...first.map(([w, t]) => [w, t, 'amber'] as [string, string, Look]), ...between]);
    await tap('Resolve');
    need('resolve stored (DB)', await until(async () =>
      (await rows()).some((m) => m.content === '__SYS_RESOLVED__') &&
      (await rows()).filter((m) => m.is_escalated_interaction).every((m) => m.resolution_status === 'resolved')));
    const firstGreen = first.map(([w, t]) => [w, t, 'green'] as [string, string, Look]);
    await colours('1-resolved', [...firstGreen, ...between]);
    need('1: no "needs attention" label left', !(await screenText(page)).includes('needs attention'));

    // ── 2. A second escalation, handed back, taken over again ──
    const alfred2 = await escalate(HOSTILE2);
    await hostSays(SAY.reply2);
    await openPopup();
    await tap('Sebastian answers');
    await tap('I answer');
    await hostSays(SAY.again);
    await guestSays(SAY.waiting);
    const second: [string, string][] = [
      ['trigger 2', HOSTILE2], ['escalation 2', alfred2], ['host 2', SAY.reply2], ['host again', SAY.again], ['guest waiting', SAY.waiting],
    ];
    await colours('2-open', [...firstGreen, ...second.map(([w, t]) => [w, t, 'amber'] as [string, string, Look])]);
    await tap('Resolve');
    const allGreen = [...firstGreen, ...second.map(([w, t]) => [w, t, 'green'] as [string, string, Look]), ...between];
    await colours('2-resolved', allGreen);

    // ── 3. Reload, then the alert-link page ──
    await openPopup();
    await colours('3-reloaded', allGreen);
    await page.goto(stagingUrlWithBypass(`/chat-live?booking=${booking}&property=${PROP}`), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(7_000);
    await colours('3-chat-live', allGreen);

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    if (page) await shot(page, 'failed').catch(() => {});
  } finally {
    await browser.close();
    if (booking) {
      try {
        await host.api('/api/conversations/resolve', { booking_id: booking });
        await host.api('/api/conversations/archive', { conversation_id: conversation });
      } catch { /* best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: STAGING_FRONTEND_URL=http://localhost:3000 npx tsx scenarios/c17.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runC17().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
