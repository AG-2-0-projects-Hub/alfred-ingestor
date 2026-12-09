// A dashboard built from rows the test invents, so no staging data is written or needed. The three
// tables the dashboard reads (properties, guests, conversations) and the one query behind the
// "Alfred is active" purple (recent guest/Alfred messages) are answered in the browser; every other
// request (stats, auth, realtime) goes through untouched. Used by T1-T3 and the B3b screenshots.
import type { BrowserContext, Route } from 'playwright';

export type FakeProp = {
  id: string; name: string; status: string;
  master?: boolean;                 // has a master_json (a trained property)
  heartbeat?: string | null;        // ingest_heartbeat_at
  conflict?: string | null;         // Conflict_status
};
export type FakeGuest = {
  property_id: string; booking_id: string; name: string;
  check_in?: string | null; check_out?: string | null; stay_timezone?: string | null;
};
export type FakeConv = {
  id: string; property_id: string; booking_id: string;
  mode?: 'autopilot' | 'intervene'; requires_attention?: boolean; escalation_reason?: string | null;
  has_guest_message?: boolean; last_message_at?: string | null;
};
// Answered once with this instant, then the same row every time (the poll must not extend purple).
export type FakeMessage = { conversation_id: string; sender_type: 'guest' | 'ai'; secondsAgo: number };

export type FakeData = {
  properties: FakeProp[]; guests?: FakeGuest[]; conversations?: FakeConv[]; messages?: FakeMessage[];
  // Hand the conversations over in a different order on every request, like the stream and the poll do.
  rotate?: boolean;
};

const json = (route: Route, body: unknown, status = 200) =>
  route.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

export async function fakeDashboard(ctx: BrowserContext, data: FakeData) {
  const seeded = new Map<string, string>(); // message -> created_at, fixed at first sight
  let calls = 0;
  await ctx.route('**/rest/v1/host_profiles**', (r) =>
    ['GET', 'OPTIONS'].includes(r.request().method()) ? r.fallback() : json(r, [], 201));
  await ctx.route(/\/rest\/v1\/(properties|guests|conversations|messages)\?/, (r) => {
    const req = r.request();
    if (req.method() !== 'GET') return r.fallback();
    const url = new URL(req.url());
    const table = url.pathname.split('/').pop();
    let rows: unknown[];
    if (table === 'properties') {
      rows = data.properties.map((p) => ({
        id: p.id, name: p.name, status: p.status, airbnb_url: null, created_at: '2026-01-01T00:00:00Z',
        master_json: p.master ? { property_name: p.name } : null, file_fingerprints: {},
        Conflict_status: p.conflict ?? null, ingest_heartbeat_at: p.heartbeat ?? null, scrape_retry: null, deleted_at: null,
      }));
    } else if (table === 'guests') {
      rows = (data.guests ?? []).map((g) => ({ check_in: null, check_out: null, stay_timezone: null, ...g }));
    } else if (table === 'conversations') {
      const all = (data.conversations ?? []).map((c) => ({
        mode: 'autopilot', requires_attention: false, escalation_reason: null, has_guest_message: false, last_message_at: null, archived_at: null, ...c,
      }));
      const turn = data.rotate && all.length ? calls++ % all.length : 0;
      rows = [...all.slice(turn), ...all.slice(0, turn)];
    } else {
      // Only the purple's catch-up query; anything else about messages is the real one.
      const q = url.search;
      if (!(q.includes('conversation_id=in.') && q.includes('sender_type=in.') && q.includes('created_at=gte.'))) return r.fallback();
      rows = (data.messages ?? []).map((m, i) => {
        const key = `${m.conversation_id}/${i}`;
        if (!seeded.has(key)) seeded.set(key, new Date(Date.now() - m.secondsAgo * 1000).toISOString());
        return { conversation_id: m.conversation_id, sender_type: m.sender_type, created_at: seeded.get(key) };
      });
    }
    return json(r, req.headers()['accept']?.includes('pgrst.object') ? rows[0] ?? null : rows);
  });
}

// ISO instant for "n days from now at this hour (UTC)", for stays that are running or not.
export const at = (days: number, hourUtc = 12) => {
  const d = new Date(Date.now() + days * 86_400_000);
  d.setUTCHours(hourUtc, 0, 0, 0);
  return d.toISOString();
};
