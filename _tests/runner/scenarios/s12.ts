import { chromium, devices, type Browser, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { fingerDrag, hydratePage, loginAs, qaHost, recorder } from '../lib/playwright-helpers.ts';
import { pixels } from '../lib/pixels.ts';
import type { ScenarioResult } from '../run.ts';

// S12 — phone-touch-01 (founder's phone check, 2026-12-22)
// Layer 2, as an Android phone (Flutter treats it as one: its keyboard code only runs there):
//   - a finger scrolls the guest chat and the host chat, upright and lying down;
//   - after the keyboard hides, the conversation is back, whichever way the text box was left.
// The keyboard is the window getting shorter and taller, which is what the page sees on Android.
// Everything is read from pixels: a phone build has no accessibility tree until a reader asks.

const GOLD = [245, 180, 75];
const isGold = (c: number[]) => c.every((v, i) => Math.abs(v - GOLD[i]) < 24);

export async function runS12(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'phone-touch-01';
  const name = 'S12: on a phone, a finger scrolls both chats and the conversation is back after the keyboard';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();
  const host = await qaHost();
  const browser: Browser = await chromium.launch({ headless: true, channel: 'chromium' });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let booking = '';
  let page: Page | undefined;
  const conversationOf = async () =>
    ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id`)).json()) as { id: string }[])[0]?.id ?? '';

  try {
    const made = await host.api('/api/guests', { property_id: env.testPropertyId, guest_name: 'QA-S12' });
    booking = ((await made.json()) as { booking_id: string }).booking_id;
    const conversation = await conversationOf();
    need('guest created', made.ok && !!conversation, String(made.status));
    // Host lines: nothing answers them. Rows of many heights, enough for a few screens.
    const rows = Array.from({ length: 30 }, (_, i) => ({
      conversation_id: conversation, sender_type: 'host', content: `Mensaje ${i}. ${'Texto de prueba. '.repeat((i * 5) % 9)}`,
      created_at: new Date(Date.now() - (30 - i) * 1_000).toISOString(),
    }));
    need('messages written', (await host.rest('messages', 'POST', rows as unknown as Record<string, unknown>)).ok);
    await host.rest(`conversations?booking_id=eq.${booking}`, 'PATCH', { mode: 'intervene' });

    const phone = devices['Pixel 7'];
    const login = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const lp = await login.newPage();
    await hydratePage(lp);
    await loginAs(lp);
    const session = await login.storageState();
    await login.close();

    const open = async (path: string, lying = false) => {
      const ctx = await browser.newContext({ ...phone, ...(lying ? { viewport: { width: 839, height: 412 } } : {}), storageState: session, locale: 'en-US' });
      await ctx.addInitScript({ content: `try { localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true'); localStorage.setItem('flutter.alfred_theme_mode', '"dark"') } catch {}` });
      await ctx.route('**/api/messages/web-incoming', (r) => (r.request().method() === 'OPTIONS' ? r.fallback()
        : r.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: '{"status":"ok"}' })));
      const p = await ctx.newPage();
      page = p;
      await p.goto(stagingUrlWithBypass(path), { waitUntil: 'load', timeout: 60_000 });
      await p.waitForTimeout(8_000);
      return p;
    };
    // The band of the page that holds only messages, and how much of it changed.
    const band = (p: Page) => { const { width, height } = p.viewportSize()!; return pixels(p, { x: 20, y: height * 0.55, width: width * 0.5, height: height * 0.2 }); };
    const changed = (a: number[][], b: number[][]) => a.filter((c, i) => c.some((v, k) => Math.abs(v - b[i][k]) > 30)).length / a.length;
    // Is the gold Send button at the bottom of the window (the box where it belongs)?
    const sendAtBottom = async (p: Page) => {
      const { width, height } = p.viewportSize()!;
      return (await pixels(p, { x: width - 70, y: height - 75, width: 60, height: 65 })).some(isGold);
    };

    const guest = `/chat?booking=${booking}`;
    const live = `/chat-live?booking=${booking}&property=${env.testPropertyId}`;
    for (const [who, path] of [['guest chat', guest], ['host chat', live]] as const) {
      for (const lying of [false, true]) {
        const p = await open(path, lying);
        const label = `${who}, ${lying ? 'lying down' : 'upright'}`;
        const { width, height } = p.viewportSize()!;
        const before = await band(p);
        need(`${label}: opened, still`, changed(before, await band(p)) < 0.01);
        await fingerDrag(p, { x: width * 0.3, y: height * 0.55, dy: height * 0.25 });
        const after = await band(p);
        const moved = changed(before, after);
        need(`${label}: a finger scrolls to older messages`, moved > 0.03, moved.toFixed(3));
        await p.waitForTimeout(2_000);
        need(`${label}: and it stays there`, changed(after, await band(p)) < 0.01);
        await shot(p, `s12-${who.split(' ')[0]}-${lying ? 'lying' : 'upright'}`);
        await p.context().close();
      }

      // The keyboard. "Taken back": out of the box (a tap on the conversation) and in again while it is up.
      for (const back of [false, true]) {
        const p = await open(path);
        const { width: W, height: H } = p.viewportSize()!;
        const tall = async (f: number) => { await p.setViewportSize({ width: W, height: Math.round(H * f) }); await p.waitForTimeout(80); };
        const tap = async (x: number, y: number) => { await p.touchscreen.tap(x, y); await p.waitForTimeout(500); };
        await tap(150, H - 40);
        await tall(0.75);
        await tall(0.58);
        await p.keyboard.type('hola', { delay: 25 });
        if (back) {
          await tap(200, H * 0.35);
          await tall(0.6);
          await tap(150, H * 0.6 - 40);
        }
        await tall(0.8);
        await tall(1);
        await p.waitForTimeout(1_500);
        const label = `${who}, keyboard hidden${back ? ' after leaving the box and coming back' : ''}`;
        await shot(p, `s12-${who.split(' ')[0]}-keyboard${back ? '-back' : ''}`);
        need(`${label}: the reply box is at the bottom again`, await sendAtBottom(p));
        need(`${label}: the conversation is on screen`, changed(await band(p), (await band(p)).map(() => [22, 12, 36])) > 0.2);
        await p.context().close();
      }
    }
    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    if (page) await shot(page, 's12-failure').catch(() => {});
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    await browser.close();
    const left = booking ? await conversationOf().catch(() => '') : '';
    if (left) await host.api('/api/conversations/archive', { conversation_id: left });
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  runS12().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
