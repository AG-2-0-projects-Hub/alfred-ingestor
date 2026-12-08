import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { env } from '../lib/env.ts';
import { qaHost, recorder } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// C16 — realtime-live-01
// Layer 2 (API + Supabase Realtime, staging). The dashboard's tables (properties, conversations,
// guests) reach the host live, not on the 10 s poll, and only to the right people:
//   - the QA host gets a conversations UPDATE, a guests INSERT and a properties UPDATE within 5 s;
//   - another guest's JWT and the bare anon key get none of them;
//   - that guest's JWT does get its own chat's change (control: the socket works, RLS filters).
// Creates throwaway guests (QA-C16-…) on the QA property, archives their chats afterwards.
// The properties change writes the property's own name back unchanged.

const PROP = 'aebab5c1-4cf4-4e1d-a3d1-f7c4bc11ff2f'; // QA host's trained property (staging)
const LIVE_MS = 5_000;

type Hit = { table: string; type: string; row: Record<string, unknown> };

function listen(client: SupabaseClient, label: string, hits: Hit[]): Promise<void> {
  return new Promise((resolve, reject) => {
    const ch = client.channel(`qa-c16-${label}`);
    for (const table of ['properties', 'conversations', 'guests']) {
      ch.on('postgres_changes', { event: '*', schema: 'public', table }, (p) =>
        hits.push({ table, type: p.eventType, row: (p.new ?? {}) as Record<string, unknown> }));
    }
    ch.subscribe((s) => (s === 'SUBSCRIBED' ? resolve() : s === 'CHANNEL_ERROR' || s === 'TIMED_OUT' ? reject(new Error(`${label}: ${s}`)) : undefined));
  });
}

function client(token?: string): SupabaseClient {
  const c = createClient(env.supabaseUrl, env.supabaseAnonKey, {
    auth: { persistSession: false },
    global: token ? { headers: { Authorization: `Bearer ${token}` } } : undefined,
  });
  if (token) c.realtime.setAuth(token);
  return c;
}

async function waitFor(hits: Hit[], ok: (h: Hit) => boolean): Promise<number | null> {
  const t0 = Date.now();
  while (Date.now() - t0 < LIVE_MS) {
    if (hits.some(ok)) return Date.now() - t0;
    await new Promise((r) => setTimeout(r, 100));
  }
  return null;
}

export async function runC16(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'realtime-live-01';
  const name = 'C16: Dashboard tables reach the host live (not on the 10 s poll), and nobody else';
  console.log(`[${id}] starting...`);
  const { notes, need } = recorder();
  const api = env.stagingBackend.replace(/\/$/, '');
  const host = await qaHost();
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
  const made: string[] = [];
  const clients: SupabaseClient[] = [];
  let status: 'pass' | 'fail' = 'fail';
  let details = '';

  const conv = async (booking: string) =>
    ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id`)).json()) as { id: string }[])[0];
  const newGuest = async (label: string) => {
    const res = await host.api('/api/guests', {
      property_id: PROP, guest_name: `QA-C16-${label}`, check_in_date: day(0), check_out_date: day(2),
      stay_timezone: 'America/Mexico_City',
    });
    const booking = ((await res.json()) as { booking_id: string }).booking_id;
    need(`${label}: guest created`, res.ok && !!booking, String(res.status));
    made.push(booking);
    return booking;
  };

  try {
    // The host's own token, for the realtime socket (never logged).
    const auth = await fetch(env.supabaseUrl + '/auth/v1/token?grant_type=password', {
      method: 'POST', headers: { apikey: env.supabaseAnonKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
    });
    need('host signed in', auth.ok, String(auth.status));
    const hostToken = ((await auth.json()) as { access_token: string }).access_token;

    const a = await newGuest('a');
    const convA = (await conv(a)).id;
    const other = await newGuest('other');
    const gt = await fetch(`${api}/api/guest-token`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ booking_id: other }),
    });
    need('other guest token', gt.ok, String(gt.status));
    const otherToken = ((await gt.json()) as { access_token?: string; token?: string });
    const guestJwt = otherToken.access_token ?? otherToken.token;
    need('other guest token present', !!guestJwt);

    const hostHits: Hit[] = [], guestHits: Hit[] = [], anonHits: Hit[] = [];
    const hc = client(hostToken), gc = client(guestJwt), ac = client();
    clients.push(hc, gc, ac);
    await Promise.all([listen(hc, 'host', hostHits), listen(gc, 'guest', guestHits), listen(ac, 'anon', anonHits)]);

    // 1. A chat turns red (what an emergency does to the row).
    const flagged = await host.rest(`conversations?id=eq.${convA}`, 'PATCH', {
      mode: 'intervene', requires_attention: true, escalation_reason: 'emergency_reported',
    });
    need('chat flagged', flagged.ok, String(flagged.status));
    const tConv = await waitFor(hostHits, (h) => h.table === 'conversations' && h.row.id === convA && h.row.mode === 'intervene');
    need('host: the red chat arrives live', tConv !== null, tConv === null ? `none within ${LIVE_MS} ms` : `${tConv} ms`);

    // 2. A new guest appears.
    const b = await newGuest('b');
    const tGuest = await waitFor(hostHits, (h) => h.table === 'guests' && h.row.booking_id === b);
    need('host: the new guest arrives live', tGuest !== null, tGuest === null ? `none within ${LIVE_MS} ms` : `${tGuest} ms`);

    // 3. The property row changes (its own name written back unchanged).
    const prop = ((await (await host.rest(`properties?id=eq.${PROP}&select=name`)).json()) as { name: string }[])[0];
    const touched = await host.rest(`properties?id=eq.${PROP}`, 'PATCH', { name: prop.name });
    need('property touched', touched.ok, String(touched.status));
    const tProp = await waitFor(hostHits, (h) => h.table === 'properties' && h.row.id === PROP);
    need('host: the property change arrives live', tProp !== null, tProp === null ? `none within ${LIVE_MS} ms` : `${tProp} ms`);

    // Nobody else hears any of it.
    await new Promise((r) => setTimeout(r, 1_500));
    need('another guest hears nothing of it', guestHits.length === 0, `${guestHits.length} events`);
    need('the bare anon key hears nothing', anonHits.length === 0, `${anonHits.length} events`);

    // Control: the other guest's socket does work, for its own chat (so "nothing" above means RLS, not a dead socket).
    const convOther = (await conv(other)).id;
    const own = await host.rest(`conversations?id=eq.${convOther}`, 'PATCH', { requires_attention: true });
    need('other guest chat touched', own.ok, String(own.status));
    const tOwn = await waitFor(guestHits, (h) => h.table === 'conversations' && h.row.id === convOther);
    need('a guest hears its own chat live', tOwn !== null, tOwn === null ? `none within ${LIVE_MS} ms` : `${tOwn} ms`);
    need('...and only its own', guestHits.every((h) => h.row.id === convOther), `${guestHits.length} events`);

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    for (const c of clients) { try { await c.removeAllChannels(); } catch { /* best effort */ } }
    for (const booking of made) {
      try {
        await host.api('/api/conversations/resolve', { booking_id: booking });
        await host.api('/api/conversations/archive', { conversation_id: (await conv(booking)).id });
      } catch { /* best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details };
}

// Run on its own: npx tsx scenarios/c16.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runC16().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
