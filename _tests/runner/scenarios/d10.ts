import { chromium, type Page, type Route } from 'playwright';
import { hydratePage, loginAs, recorder, screenText, sees, semantics, VP, openProperties } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// D10 — dash-needs-you-01
// Layer 2 (Playwright). Two dashboard guarantees:
//   - the guest who needs the host is always a visible, tappable button on the property row
//     (phone and desktop widths, one or several such chats, a property that is not Ready,
//     arriving and resolving while the page is open);
//   - a failed load says so with "Try again" and never reads as "you have no properties".
// The three tables behind the dashboard are faked in the browser, so no staging data is written.

const PID = '00000000-0000-4000-8000-00000000d010';
const ERROR = "We couldn't load your properties. Check your connection.";

type Conv = { id: string; booking_id: string; guest: string; reason: string | null };
const conv = (key: string, guest: string, reason: string | null): Conv => ({
  id: `00000000-0000-4000-8000-0000000000${key}`, booking_id: `qa-d10-${key}`, guest, reason,
});
const ana = conv('a1', 'Ana QA', 'emergency_gas');
const ben = conv('b2', 'Ben QA', 'check_in_question');
const cam = conv('c3', 'Cam QA', null);

const json = (route: Route, body: unknown, status = 200) =>
  route.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

export async function runD10(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'dash-needs-you-01';
  const name = 'D10: The guest who needs the host is tappable on the row; a failed load never reads as empty';
  console.log(`[${id}] starting...`);
  const { notes, artifacts, need, shot } = recorder();

  const fake = { fail: false, empty: false, status: 'Trained', convs: [ana, ben, cam] };
  const browser = await chromium.launch({ headless: true });
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  let page: Page | undefined;

  try {
    const ctx = await browser.newContext({ viewport: VP });
    await ctx.addInitScript(() => {
      localStorage.setItem('flutter.post_training_walkthrough_seen', 'true');
      localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');
    });
    page = await ctx.newPage();
    await hydratePage(page);
    await loginAs(page);

    // Never write the QA host's welcome flag.
    await ctx.route('**/rest/v1/host_profiles**', (r) =>
      ['GET', 'OPTIONS'].includes(r.request().method()) ? r.fallback() : json(r, [], 201));
    await ctx.route(/\/rest\/v1\/(properties|guests|conversations)\?/, (r) => {
      const req = r.request();
      if (req.method() !== 'GET') return r.fallback();
      const url = new URL(req.url());
      const table = url.pathname.split('/').pop();
      let rows: object[];
      if (table === 'properties') {
        if (fake.fail) return json(r, { message: 'boom' }, 500);
        rows = fake.empty ? [] : [{
          id: PID, name: 'QA D10 Casa', status: fake.status, airbnb_url: null, created_at: '2026-01-01T00:00:00Z',
          master_json: {}, file_fingerprints: {}, Conflict_status: null, ingest_heartbeat_at: null,
          scrape_retry: null, deleted_at: null,
        }];
      } else {
        const booking = url.searchParams.get('booking_id')?.replace('eq.', '');
        rows = fake.convs.filter((c) => !booking || c.booking_id === booking).map((c) =>
          table === 'guests'
            ? { id: c.id, property_id: PID, booking_id: c.booking_id, name: c.guest }
            : {
              id: c.id, property_id: PID, booking_id: c.booking_id, mode: c.reason ? 'intervene' : 'autopilot',
              requires_attention: c.reason !== null, escalation_reason: c.reason, has_guest_message: true, archived_at: null,
            });
      }
      return json(r, req.headers()['accept']?.includes('pgrst.object') ? rows[0] ?? null : rows);
    });

    const load = async () => {
      await page!.reload({ waitUntil: 'load' });
      await page!.waitForTimeout(8_000);
      await semantics(page!);
    };
    const button = (label: string | RegExp) => page!.getByRole('button', { name: label });
    const gone = async (text: string) => {
      for (let i = 0; i < 40 && (await screenText(page!)).includes(text); i++) await page!.waitForTimeout(500);
      return !(await screenText(page!)).includes(text);
    };

    // ── A failed first load ──
    await page.setViewportSize({ width: 1280, height: 800 });
    fake.fail = true;
    await load();
    need('failed load says so', await sees(page, ERROR));
    const failed = await screenText(page);
    need('...and never shows the welcome / empty screen', !failed.includes('Welcome to Larium') && !failed.includes('Maybe later'));
    await shot(page, 'load-error');
    fake.fail = false;
    await button('Try again').click();
    need('"Try again" loads the properties', await sees(page, 'QA D10 Casa'));
    // The rows are on the Properties tab (Home has its own cards since R1).
    await openProperties(page);
    const emergency = /^View the chat with Ana QA: QA D10 Casa/;
    const reply = /^Reply to Ben QA: QA D10 Casa/;

    // ── Needs you: desktop and phone ──
    need('desktop: the emergency guest has a button on the row', (await button(emergency).count()) === 1);
    need('desktop: the row says who and why', await sees(page, /Ana QA needs you now/));
    await shot(page, 'needs-you-desktop');
    await page.setViewportSize({ width: 400, height: 860 });
    await page.waitForTimeout(2_000);
    const box = await button(emergency).boundingBox();
    need('phone: the button is at least 44 px tall and wide', !!box && box.height >= 44 && box.width >= 44, JSON.stringify(box));
    await shot(page, 'needs-you-phone');
    await button(emergency).click();
    await page.waitForTimeout(4_000);
    // The row behind the dialog names the guest; the chat header has the mode switch.
    need('tapping it opens that guest\'s chat', await sees(page, /Autopilot|Intervene/));
    await shot(page, 'needs-you-opened');

    // ── A home that is not Ready still shows it ──
    fake.status = 'Merge_Error';
    fake.convs = [ben];
    await load();
    await openProperties(page);
    need('error home: Reply is still there', (await button(reply).count()) === 1);
    need('...next to its own Retry', (await button('Retry: QA D10 Casa').count()) === 1);
    await shot(page, 'needs-you-error-property');

    // ── Arrives and is resolved while the page is open (10 s refresh) ──
    fake.status = 'Trained';
    fake.convs = [cam];
    await load();
    await openProperties(page);
    need('calm: no button', (await button(reply).count()) === 0);
    fake.convs = [ben, cam];
    need('appears without a reload', await sees(page, 'Ben QA is waiting for your reply', 20_000));
    need('...with its button', (await button(reply).count()) === 1);
    fake.convs = [cam];
    need('goes once resolved', await gone('Ben QA is waiting'));

    // ── A later failure keeps the cards ──
    fake.fail = true;
    await page.waitForTimeout(13_000);
    const later = await screenText(page);
    need('later failure keeps the cards', later.includes('QA D10 Casa') && !later.includes(ERROR));

    // ── Recovers by itself ──
    await load();
    need('error again after reload', await sees(page, ERROR));
    await shot(page, 'load-error-phone');
    fake.fail = false;
    need('comes back without a tap', await sees(page, 'QA D10 Casa', 20_000));

    // ── A host with really no properties still gets the welcome ──
    fake.empty = true;
    await load();
    need('empty account still welcomed', await sees(page, 'Welcome to Larium'));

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

// Allow running this scenario on its own: npx tsx scenarios/d10.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runD10().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
