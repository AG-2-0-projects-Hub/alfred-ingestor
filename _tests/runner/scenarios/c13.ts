import { chromium, type Browser, type Page, type Route } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { qaHost, recorder, screenText, sees, semantics } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// C13 — guest-chat-honest-01
// Layer 2 (Playwright + API). The guest web chat never pretends:
//   - a broken link says so, with no input box (browser language: en / es);
//   - a chat that could not open offers "Try again";
//   - a message that was not sent says so ON the message and retry sends it exactly once;
//   - the host taking over is not told to the guest; "speaking with your host" once the host writes.
// Creates one throwaway guest (QA-C13) on the QA property and archives its chat afterwards.

const PROP = env.testPropertyId; // QA host's trained property (staging)
const SIZE = { width: 400, height: 860 };

const down = (r: Route) =>
  r.request().method() === 'OPTIONS'
    ? r.fallback()
    : r.fulfill({ status: 503, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: '{"detail":"down"}' });

async function open(browser: Browser, path: string, locale = 'en-US', block?: string) {
  const ctx = await browser.newContext({ viewport: SIZE, locale });
  if (block) await ctx.route(block, down);
  const page = await ctx.newPage();
  await page.goto(stagingUrlWithBypass(path), { waitUntil: 'load', timeout: 60_000 });
  await page.waitForTimeout(8_000);
  await semantics(page);
  return page;
}

export async function runC13(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'guest-chat-honest-01';
  const name = 'C13: Broken link, failed send and hand-over wording tell the guest the truth';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const host = await qaHost();
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
  const browser = await chromium.launch({ headless: true });
  let booking = '';
  let conversation = '';
  const conversationOf = async (b: string) =>
    ((await (await host.rest(`conversations?booking_id=eq.${b}&select=id`)).json()) as { id: string }[])[0]?.id ?? '';
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;

  try {
    // ── Broken links ──
    page = await open(browser, '/chat?booking=qa-c13-no-such-link');
    need('broken link says so', await sees(page, "This link doesn't work. Ask your host for a new one."));
    need('...with no input box', (await page.getByRole('textbox').count()) === 0);
    await shot(page, 'broken-link');
    page = await open(browser, '/chat', 'es-MX');
    need('no booking at all, Spanish browser', await sees(page, 'Este enlace no funciona.'));

    // ── A real guest ──
    const made = await host.api('/api/guests', {
      property_id: PROP, guest_name: 'QA-C13', check_in_date: day(0), check_out_date: day(2),
      stay_timezone: 'America/Mexico_City',
    });
    booking = ((await made.json()) as { booking_id: string }).booking_id;
    need('guest created', made.ok && !!booking, String(made.status));

    // ── The chat cannot open, then can ──
    page = await open(browser, `/chat?booking=${booking}`, 'en-US', '**/api/guest-token');
    need('cannot open: says so', await sees(page, "We couldn't open your chat."));
    need('...with no input box', (await page.getByRole('textbox').count()) === 0);
    await shot(page, 'could-not-open');
    await page.context().unroute('**/api/guest-token');
    await page.getByRole('button', { name: 'Try again' }).click();
    await page.waitForTimeout(6_000);
    need('"Try again" opens the chat', (await page.getByRole('textbox').count()) > 0);

    // ── A message that does not go out ──
    const text = `qa-c13 is there parking ${Date.now()}`;
    await page.context().route('**/api/messages/web-incoming', down);
    // By position: with messages on screen the semantics textbox is not clickable.
    await page.mouse.click(150, SIZE.height - 44);
    await page.waitForTimeout(600);
    await page.keyboard.type(text, { delay: 10 });
    await page.keyboard.press('Enter');
    need('unsent message says so', await sees(page, 'Not sent · Tap to retry'));
    need('...under its own words', await sees(page, text));
    await shot(page, 'not-sent');
    await page.context().unroute('**/api/messages/web-incoming');
    await page.getByRole('button', { name: /Tap to retry/ }).click();

    const rows = async () => {
      conversation = await conversationOf(booking);
      const res = await host.rest(`messages?conversation_id=eq.${conversation}&select=sender_type,content`);
      return (await res.json()) as { sender_type: string; content: string }[];
    };
    const mine = async () => (await rows()).filter((m) => m.sender_type === 'guest' && m.content === text).length;
    for (let i = 0; i < 30 && (await mine()) === 0; i++) await page.waitForTimeout(1_000);
    await page.waitForTimeout(5_000);
    const sent = await mine();
    need('retry sends it exactly once', sent === 1, `${sent} rows`);
    need('...and the warning is gone', !(await screenText(page)).includes('Not sent'));

    // ── Hand-over: nothing first, "speaking with" once the host writes ──
    // The same two writes the host's Manual switch makes. Nobody called the host: the guest is told
    // nothing until the host writes (Sebastian calling the host is in s10).
    await host.rest(`conversations?id=eq.${conversation}`, 'PATCH', { mode: 'intervene' });
    const marker = await host.rest('messages', 'POST', {
      conversation_id: conversation, sender_type: 'system', content: '__SYS_TAKEOVER__',
    });
    need('host took over', marker.ok, String(marker.status));
    await page.waitForTimeout(6_000);
    need('guest is not told the host was called', !/alerted|__SYS/.test(await screenText(page)));
    need('...not "speaking with your host"', !(await screenText(page)).includes('You are now speaking with'));
    await shot(page, 'host-took-over');
    const reply = await host.api('/api/messages/host-send', { conversation_id: conversation, message: 'qa-c13 on my way' });
    need('host replied', reply.ok, String(reply.status));
    // The line is drawn above the host's first reply, so it also proves the reply arrived.
    need('now "speaking with your host"', await sees(page, 'You are now speaking with your host', 20_000));
    await shot(page, 'host-joined');

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
    try { if (page) await shot(page, 'failure'); } catch { /* page may be gone */ }
  } finally {
    await browser.close();
    // Also after a failed run: the throwaway chat must not stay on the QA dashboard.
    const left = booking ? await conversationOf(booking) : '';
    if (left) {
      await host.api('/api/conversations/resolve', { booking_id: booking });
      await host.api('/api/conversations/archive', { conversation_id: left });
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/c13.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runC13().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
