import { chromium, type Page, type Route } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, qaHost, recorder, screenText, sees, semantics, VP } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// C14 — chat-words-01
// Layer 2 (Playwright + API). Two guarantees about the words in a chat:
//   - a host reply that does not go out stays on screen with "Not sent · Tap to retry", in BOTH
//     host chats (the alert-link page and the dashboard pop-up), and retry saves it exactly once;
//   - message words (guest, host and system lines) reach the browser's accessibility tree, which
//     is what screen readers read, in the guest chat and both host chats.
// Creates one throwaway guest (QA-C14-…) on the QA property and archives its chat afterwards.

const PROP = env.testPropertyId; // QA host's trained property (staging)
const PHONE = { width: 400, height: 860 };
const RETRY = 'Not sent · Tap to retry';

const down = (r: Route) =>
  r.request().method() === 'OPTIONS'
    ? r.fallback()
    : r.fulfill({ status: 503, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: '{"detail":"down"}' });

// The text a screen reader is given, straight from Chrome. A message is either plain text or, when
// it has a button under it, a named group ("You <words> Just now"). InlineTextBox repeats StaticText.
async function spoken(page: Page): Promise<string[]> {
  const cdp = await page.context().newCDPSession(page);
  const { nodes } = await cdp.send('Accessibility.getFullAXTree');
  await cdp.detach();
  return nodes
    .filter((n) => !n.ignored && ['StaticText', 'group'].includes(String(n.role?.value)))
    .map((n) => String(n.name?.value ?? ''));
}

const times = async (page: Page, words: string) => (await spoken(page)).filter((t) => t.includes(words)).length;

async function hears(page: Page, words: string, ms = 10_000): Promise<boolean> {
  for (let waited = 0; waited <= ms; waited += 500) {
    if ((await times(page, words)) > 0) return true;
    await page.waitForTimeout(500);
  }
  return false;
}

// The retry line is scrolled into view, not hidden under the input bar.
async function clearOf(page: Page, inputTop: number): Promise<boolean> {
  await page.waitForTimeout(800);
  const line = await page.getByRole('button', { name: /Tap to retry/ }).boundingBox();
  return !!line && line.height >= 30 && line.y + line.height <= inputTop;
}

export async function runC14(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'chat-words-01';
  const name = 'C14: A failed host reply keeps its words; chat messages can be read by screen readers';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const host = await qaHost();
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
  const guest = `QA-C14-${Date.now().toString(36)}`;
  const asked = 'qa-c14 can we leave at one';
  const fromPage = 'qa-c14 yes, from the link page';
  const fromPopup = 'qa-c14 and this from the pop-up';
  const browser = await chromium.launch({ headless: true });
  let booking = '';
  let conversation = '';
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;

  const saved = async (words: string) => {
    const res = await host.rest(`messages?conversation_id=eq.${conversation}&sender_type=eq.host&select=content`);
    return ((await res.json()) as { content: string }[]).filter((m) => m.content === words).length;
  };

  // Send while the server is down, then retry once it is back.
  const failThenRetry = async (p: Page, where: string, words: string) => {
    await p.context().route('**/api/messages/host-send', down);
    const box = await p.getByRole('textbox').last().boundingBox();
    need(`${where}: reply box is there`, !!box);
    await p.mouse.click(box!.x + 30, box!.y + box!.height / 2);
    await p.waitForTimeout(600);
    await p.keyboard.type(words, { delay: 10 });
    await p.keyboard.press('Enter');
    need(`${where}: unsent reply says so`, await sees(p, RETRY));
    need(`${where}: ...fully above the reply box`, await clearOf(p, box!.y));
    need(`${where}: ...and its words are still there`, await hears(p, words));
    need(`${where}: ...with nothing saved`, (await saved(words)) === 0);
    await shot(p, `${where}-not-sent`);

    await p.context().unroute('**/api/messages/host-send');
    await p.getByRole('button', { name: /Tap to retry/ }).click();
    for (let i = 0; i < 30 && (await saved(words)) === 0; i++) await p.waitForTimeout(1_000);
    await p.waitForTimeout(5_000);
    need(`${where}: retry saves it exactly once`, (await saved(words)) === 1);
    need(`${where}: ...the warning is gone`, !(await screenText(p)).includes('Not sent'));
    const shown = await times(p, words);
    need(`${where}: ...and the reply is on screen once`, shown === 1, `${shown}`);
    await shot(p, `${where}-sent`);
  };

  try {
    // ── A guest who asked something and is waiting for the host ──
    const made = await host.api('/api/guests', {
      property_id: PROP, guest_name: guest, check_in_date: day(0), check_out_date: day(2),
      stay_timezone: 'America/Mexico_City',
    });
    booking = ((await made.json()) as { booking_id: string }).booking_id;
    need('guest created', made.ok && !!booking, String(made.status));
    conversation = ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id`)).json()) as { id: string }[])[0]?.id ?? '';
    need('chat exists', !!conversation);
    for (const [sender, content] of [['guest', asked], ['system', '__SYS_INTERVENE__']]) {
      const res = await host.rest('messages', 'POST', { conversation_id: conversation, sender_type: sender, content });
      need(`seed ${sender} line`, res.ok, String(res.status));
    }
    const flagged = await host.rest(`conversations?id=eq.${conversation}`, 'PATCH', {
      mode: 'intervene', requires_attention: true, escalation_reason: 'host_approval_required_late_checkout',
      has_guest_message: true,
    });
    need('chat waits for the host', flagged.ok, String(flagged.status));

    // ── The alert-link page ──
    const ctx = await browser.newContext({ viewport: VP });
    await ctx.addInitScript(() => {
      localStorage.setItem('flutter.post_training_walkthrough_seen', 'true');
      localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');
    });
    page = await ctx.newPage();
    await hydratePage(page);
    await loginAs(page);
    await page.goto(stagingUrlWithBypass(`/chat-live?booking=${booking}&property=${PROP}`), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(7_000);
    await semantics(page);
    need('page: screen reader gets the guest\'s words', await hears(page, asked));
    need('page: ...and the system line', await hears(page, `You are now speaking with ${guest}.`));
    await failThenRetry(page, 'page', fromPage);

    // ── The dashboard pop-up ──
    // Under 1024 px wide: from there the dashboard opens the chat beside the Chats list, whose rows
    // repeat the last message.
    await page.setViewportSize({ width: 1000, height: 900 });
    await page.goto(stagingUrlWithBypass(''), { waitUntil: 'networkidle', timeout: 60_000 });
    await page.waitForTimeout(8_000);
    await semantics(page);
    await page.getByRole('button', { name: new RegExp(guest) }).first().click();
    await page.waitForTimeout(5_000);
    await semantics(page);
    need('pop-up: screen reader gets the guest\'s words', await hears(page, asked));
    need('pop-up: ...and the earlier reply', await hears(page, fromPage));
    await failThenRetry(page, 'popup', fromPopup);

    // ── The guest's own chat ──
    const guestCtx = await browser.newContext({ viewport: PHONE, locale: 'en-US' });
    page = await guestCtx.newPage();
    await page.goto(stagingUrlWithBypass(`/chat?booking=${booking}`), { waitUntil: 'load', timeout: 60_000 });
    await page.waitForTimeout(8_000);
    await semantics(page);
    need('guest: screen reader gets their own words', await hears(page, asked));
    need('guest: ...and the host\'s replies', (await hears(page, fromPage)) && (await hears(page, fromPopup)));
    need('guest: ...and the system line', await hears(page, 'You are now speaking with your host'));
    await shot(page, 'guest-chat');

    // A chat longer than the screen: the unsent message must be scrolled into view.
    await page.setViewportSize({ width: PHONE.width, height: 560 });
    await page.context().route('**/api/messages/web-incoming', down);
    await page.waitForTimeout(1_000);
    await page.mouse.click(150, 560 - 44);
    await page.waitForTimeout(600);
    await page.keyboard.type('qa-c14 thank you', { delay: 10 });
    await page.keyboard.press('Enter');
    need('guest: unsent message says so', await sees(page, RETRY));
    need('guest: ...scrolled into view', await clearOf(page, 560 - 80));
    await shot(page, 'guest-not-sent');

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
    // Also after a failed run: the throwaway chat must not stay on the QA dashboard.
    if (conversation) {
      await host.api('/api/conversations/resolve', { booking_id: booking });
      await host.api('/api/conversations/archive', { conversation_id: conversation });
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/c14.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runC14().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
