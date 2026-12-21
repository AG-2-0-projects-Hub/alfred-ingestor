import { chromium, type Page } from 'playwright';
import { env, stagingUrlWithBypass } from '../lib/env.ts';
import { hydratePage, loginAs, qaHost, recorder, sees, semantics, VP, tapFirstCardBody } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// G10 — guest-facing-name-01
// Layer 2 (UI + backend API + real Gemini, deployed staging backend): the name guests see for a home
// (properties.guest_facing_name, 2026-12-10).
//   - training finishes -> the Trained popup says "Guests will see your home as: <name>"; Change saves a
//     new one, and "Create guest link" waits while the editor is open
//   - the new guest link's code is that name without accents; the welcome, the web chat header and
//     Alfred's replies use it
//   - Edit Property shows it; emptying it stores '' and guests get the listing title again
// Training itself is not run: the popup is triggered by moving the QA property Merging -> Trained, with
// the suggestion seeded. Status and name are restored afterwards.
// THEME=light for Daylight; SHOTS_DIR=… also writes the screenshots to disk.

const API = env.stagingBackend.replace(/\/$/, '');
const PROP = 'aebab5c1-4cf4-4e1d-a3d1-f7c4bc11ff2f'; // QA host's trained property
const SUGGESTED = 'Casa Prueba Azul';
const CHANGED = 'Casa Cabaña QA';
const CODE = 'casa-cabana-qa';
const PHONE = { width: 400, height: 860 };
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export async function runG10(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'guest-facing-name-01';
  const name = 'G10: the name guests see, from the Trained popup to the guest chat';
  console.log(`[${id}] starting...`);

  const { notes, artifacts, need, shot } = recorder();
  const theme = process.env.THEME ?? 'dark';
  const { rest, api } = await qaHost();
  const rows = async (path: string) => (await (await rest(path)).json()) as any[];
  const property = async () => (await rows(`properties?id=eq.${PROP}&select=status,guest_facing_name,master_json,name`))[0];
  const patch = async (fields: object) => {
    const r = await rest(`properties?id=eq.${PROP}`, 'PATCH', fields);
    if (!r.ok) throw new Error(`property update failed: ${r.status}`);
  };
  const savedName = async (expected: string) => {
    for (let i = 0; i < 20; i++) {
      if ((await property()).guest_facing_name === expected) return true;
      await sleep(500);
    }
    return false;
  };
  const guestSees = async (booking_id: string) => {
    const r = await fetch(`${API}/api/guest-token`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ booking_id }),
    });
    return ((await r.json()) as any).property_name as string;
  };
  const thread = async (booking_id: string) => {
    const cid = (await rows(`conversations?booking_id=eq.${booking_id}&select=id`))[0]?.id;
    return cid ? rows(`messages?conversation_id=eq.${cid}&select=sender_type,content&order=created_at`) : [];
  };
  const bothWidths = async (page: Page, label: string) => {
    await shot(page, `${label}-1440-${theme}`);
    await page.setViewportSize(PHONE);
    await page.waitForTimeout(1_500);
    await shot(page, `${label}-400-${theme}`);
    await page.setViewportSize(VP);
    await page.waitForTimeout(1_500);
  };
  const typeName = async (page: Page, value: string) => {
    await page.getByRole('textbox', { name: /Name guests see/ }).first().click();
    await page.keyboard.press('Control+A');
    await page.keyboard.press('Backspace');
    if (value) await page.keyboard.type(value, { delay: 40 });
    await page.waitForTimeout(800);
  };

  const browser = await chromium.launch({ headless: true });
  const newPage = async () => {
    const context = await browser.newContext({ viewport: VP });
    await context.addInitScript({
      content: `localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true')`,
    });
    return context.newPage();
  };

  let original: any;
  let current: Page | undefined; // the page being driven, for a screenshot on failure
  let booking = '';
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  try {
    original = await property();
    need('column readable', !!original && 'guest_facing_name' in original);
    const identity = original.master_json?.property_identity ?? {};
    const fallback = String(identity.listing_name || identity.property_name || original.name);

    await patch({ status: 'Merging', guest_facing_name: SUGGESTED });
    const host = (current = await newPage());
    await hydratePage(host);
    await loginAs(host);
    await host.waitForTimeout(8_000); // the dashboard sees "Merging" first
    await patch({ status: 'Trained' });
    await semantics(host);

    // ── Trained popup ──
    need('popup names the home', await sees(host, 'Guests will see your home as:', 40_000)
      && await sees(host, SUGGESTED));
    await bothWidths(host, 'popup');
    await host.getByRole('button', { name: 'Change' }).click();
    await host.waitForTimeout(1_000);
    need('Create guest link waits while editing',
      await host.getByRole('button', { name: 'Create guest link' }).last().isDisabled());
    await typeName(host, CHANGED);
    await bothWidths(host, 'popup-editing');
    await host.getByRole('button', { name: 'Save', exact: true }).click();
    need('popup Save stores the name', await savedName(CHANGED));
    await host.waitForTimeout(1_000);
    need('popup shows the new name and the buttons are back', await sees(host, CHANGED)
      && !(await host.getByRole('button', { name: 'Create guest link' }).last().isDisabled()));
    await host.getByRole('button', { name: 'Back to Dashboard' }).last().click();
    await host.waitForTimeout(1_500);

    // ── Guest link, welcome, web chat, Alfred ──
    const made = await api('/api/guests', { property_id: PROP, guest_name: 'QA-G10' });
    need('guest link created', made.ok, String(made.status));
    booking = ((await made.json()) as any).booking_id;
    const slug = booking.slice(0, booking.lastIndexOf('-'));
    need('the code is the guest name without accents', slug === CODE, slug);
    need('the welcome uses it', String((await thread(booking))[0]?.content).includes(CHANGED));
    need('the chat header gets it', (await guestSees(booking)) === CHANGED);

    const guest = await newPage();
    await guest.goto(stagingUrlWithBypass(`/chat?booking=${booking}`), { waitUntil: 'load', timeout: 60_000 });
    await guest.waitForTimeout(6_000);
    await semantics(guest);
    need('the web chat shows it', await sees(guest, CHANGED, 20_000));
    await bothWidths(guest, 'guest-chat');

    const before = (await thread(booking)).length;
    const sent = await fetch(`${API}/api/messages/web-incoming`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ booking_id: booking, message: 'Hi! What is the name of this home?' }),
    });
    need('question accepted', sent.ok, String(sent.status));
    let reply = '';
    for (let i = 0; i < 40 && !reply; i++) {
      await sleep(3_000);
      reply = String((await thread(booking)).slice(before).find((m) => m.sender_type === 'ai')?.content ?? '');
    }
    need('Sebastian calls the home by it', reply.includes(CHANGED), reply.replace(/\s+/g, ' ').slice(0, 160));

    // ── Edit Property ──
    await semantics(host);
    await tapFirstCardBody(host);
    await host.waitForTimeout(500);
    // R4: the property page's Files tab -> Edit Property
    await host.getByRole('tab', { name: /^Files/ }).last().click();
    await host.waitForTimeout(800);
    await host.getByRole('button', { name: 'Add or change files' }).first().click();
    await host.waitForTimeout(3_000);
    need('Edit Property shows the field and its help',
      await sees(host, 'Leave it empty to use', 15_000));
    await bothWidths(host, 'edit-property');
    await typeName(host, '');
    await host.getByRole('button', { name: 'Save', exact: true }).click();
    need('an emptied name is stored as empty', await savedName(''));
    need('and says it saved', await sees(host, 'Saved. Guests see this name from now on.'));
    await shot(host, `edit-property-saved-1440-${theme}`);
    need('guests get the listing title again', (await guestSees(booking)) === fallback);

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    if (current) await shot(current, 'failure').catch(() => {});
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    if (original) await patch({ status: original.status, guest_facing_name: original.guest_facing_name });
    if (booking) {
      try {
        await api('/api/conversations/resolve', { booking_id: booking });
        const cid = (await rows(`conversations?booking_id=eq.${booking}&select=id`))[0]?.id;
        if (cid) await api('/api/conversations/archive', { conversation_id: cid });
      } catch { /* best effort */ }
    }
    await browser.close();
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details, artifacts };
}

// Allow running this scenario on its own: npx tsx scenarios/g10.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runG10().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
