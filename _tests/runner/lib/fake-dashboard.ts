// A dashboard built from rows the test invents, so no staging data is written or needed. The three
// tables the dashboard reads (properties, guests, conversations) and the one query behind the
// "Alfred is active" purple (recent guest/Alfred messages) are answered in the browser; every other
// request (stats, auth, realtime) goes through untouched. Used by T1-T3 and the B3b screenshots.
// R1 (Home + bell) adds, each only when the data sets it: the host's name, the month's numbers, each
// chat's newest guest message, the archived bookings and the archive call.
import type { BrowserContext, Route } from 'playwright';

export type FakeProp = {
  id: string; name: string; status: string;
  master?: boolean;                 // has a master_json (a trained property)
  heartbeat?: string | null;        // ingest_heartbeat_at
  conflict?: string | null;         // Conflict_status
  scrape_retry?: { attempts: number; next_retry_at: string | null; retrying?: boolean } | null;
  // R4 (property page), each only when set: the home's own knowledge, photos, cover pick, files, names.
  masterJson?: Record<string, unknown>; // replaces the one-key master_json of `master`
  photos?: { url: string; room?: string; description?: string }[]; // curated_photos
  mainPhoto?: string | null;        // main_photo_url
  files?: string[];                 // names in file_fingerprints
  guestName?: string | null;        // guest_facing_name
  airbnb?: string | null;           // airbnb_url
  ingestFiles?: Record<string, unknown>; // the last training's files and how each went
};
export type FakeGuest = {
  property_id: string; booking_id: string; name: string;
  check_in?: string | null; check_out?: string | null; stay_timezone?: string | null;
};
export type FakeConv = {
  id: string; property_id: string; booking_id: string;
  mode?: 'autopilot' | 'intervene'; requires_attention?: boolean; escalation_reason?: string | null;
  has_guest_message?: boolean; last_message_at?: string | null;
  // The guest's newest message, for the "last message" query.
  last?: { content: string; type?: 'text' | 'image' | 'audio'; minutesAgo: number };
};
// Answered once with this instant, then the same row every time (the poll must not extend purple).
export type FakeMessage = { conversation_id: string; sender_type: 'guest' | 'ai'; secondsAgo: number };

// R2: an archived chat for "Pasados" and a home's chat history (name, stay and the archive time).
export type FakePast = { id: string; property_id: string; booking_id: string; name: string; archived_at: string; check_in?: string | null; check_out?: string | null };

export type FakeData = {
  properties: FakeProp[]; guests?: FakeGuest[]; conversations?: FakeConv[]; messages?: FakeMessage[];
  // Hand the conversations over in a different order on every request, like the stream and the poll do.
  rotate?: boolean;
  host?: { nickname: string | null; display_name: string | null };
  stats?: { alfred_replies: number; hours_saved: number } | 'fail';
  archived?: { booking_id: string; archived_at: string }[];
  // POST /api/conversations/archive: calls lands the conversation ids asked for.
  archive?: { fail?: boolean; delayMs?: number; calls: string[] };
  // Every "last message" request URL, so a test can replay the app's own query on the real database.
  lastMessageUrls?: string[];
  // R2: the archived chats the past list reads; 'fail' answers 500, pastDelayMs holds the answer back.
  // Every past request URL lands in pastUrls (the list must not ask before "Pasados" is chosen).
  past?: FakePast[] | 'fail';
  pastDelayMs?: number;
  pastUrls?: string[];
};

const json = (route: Route, body: unknown, status = 200) =>
  route.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

// The eq./in. filters of a PostgREST URL, applied to columns the rows actually have.
const filtered = (rows: Record<string, unknown>[], url: URL) =>
  rows.filter((row) => [...url.searchParams].every(([col, v]) => {
    if (!(col in row)) return true;
    if (v.startsWith('eq.')) return String(row[col]) === v.slice(3);
    if (v.startsWith('in.(')) return v.slice(4, -1).split(',').map((x) => x.replace(/"/g, '')).includes(String(row[col]));
    return true;
  }));

export async function fakeDashboard(ctx: BrowserContext, data: FakeData) {
  const seeded = new Map<string, string>(); // message -> created_at, fixed at first sight
  let calls = 0;
  await ctx.route('**/rest/v1/host_profiles**', async (r) => {
    const method = r.request().method();
    if (method === 'OPTIONS') return r.fallback();
    if (method !== 'GET') return json(r, [], 201);
    if (!data.host) return r.fallback();
    // The real row with the name swapped.
    const real = await r.fetch();
    const body = await real.json();
    const named = Array.isArray(body) ? body.map((x) => ({ ...x, ...data.host })) : { ...body, ...data.host };
    return r.fulfill({ response: real, json: named });
  });
  if (data.stats) {
    await ctx.route('**/rest/v1/rpc/get_host_stats_since', (r) => {
      if (r.request().method() === 'OPTIONS') return r.fallback();
      return data.stats === 'fail' ? json(r, { message: 'down' }, 500) : json(r, data.stats);
    });
  }
  if (data.archive) {
    const archive = data.archive;
    await ctx.route('**/api/conversations/archive', async (r) => {
      if (r.request().method() === 'OPTIONS') {
        return r.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'POST' } });
      }
      archive.calls.push(r.request().postDataJSON().conversation_id);
      if (archive.delayMs) await new Promise((done) => setTimeout(done, archive.delayMs));
      return archive.fail ? json(r, { detail: 'down' }, 500) : json(r, { success: true });
    });
  }
  await ctx.route(/\/rest\/v1\/(properties|guests|conversations|messages)\?/, async (r) => {
    const req = r.request();
    if (req.method() !== 'GET') return r.fallback();
    const url = new URL(req.url());
    const table = url.pathname.split('/').pop();
    let rows: unknown[];
    if (table === 'properties') {
      rows = data.properties.map((p) => ({
        id: p.id, name: p.name, status: p.status, airbnb_url: p.airbnb ?? null, created_at: '2026-01-01T00:00:00Z',
        master_json: p.masterJson ?? (p.master ? { property_name: p.name } : null),
        file_fingerprints: Object.fromEntries((p.files ?? []).map((f) => [f, 'x'])),
        Conflict_status: p.conflict ?? null, ingest_heartbeat_at: p.heartbeat ?? null, scrape_retry: p.scrape_retry ?? null, deleted_at: null,
        curated_photos: p.photos ?? [], main_photo_url: p.mainPhoto ?? null, guest_facing_name: p.guestName ?? null,
        welcome_also_english: false, ingest_files: p.ingestFiles ?? {},
      }));
    } else if (table === 'guests') {
      rows = (data.guests ?? []).map((g) => ({ check_in: null, check_out: null, stay_timezone: null, ...g }));
    } else if (table === 'conversations' && url.searchParams.get('select')?.includes('guests(')) {
      data.pastUrls?.push(req.url());
      if (data.pastDelayMs) await new Promise((done) => setTimeout(done, data.pastDelayMs));
      if (data.past === 'fail') return json(r, { message: 'down' }, 500);
      const archivedOnly = url.searchParams.get('archived_at') === 'not.is.null';
      rows = !archivedOnly ? [] : filtered((data.past ?? []).map((p) => ({ ...p })) as unknown as Record<string, unknown>[], url)
        .map((row) => {
          const p = row as unknown as FakePast;
          return { id: p.id, property_id: p.property_id, booking_id: p.booking_id, archived_at: p.archived_at, last_message_at: p.archived_at, guests: { name: p.name, check_in: p.check_in ?? null, check_out: p.check_out ?? null } };
        })
        .sort((a, b) => b.archived_at.localeCompare(a.archived_at));
    } else if (table === 'conversations' && url.searchParams.get('select')?.includes('messages(')) {
      data.lastMessageUrls?.push(req.url());
      rows = filtered((data.conversations ?? []) as unknown as Record<string, unknown>[], url).map((row) => {
        const c = row as unknown as FakeConv;
        return {
          id: c.id,
          messages: c.last ? [{ content: c.last.content, message_type: c.last.type ?? 'text', created_at: new Date(Date.now() - c.last.minutesAgo * 60_000).toISOString() }] : [],
        };
      });
    } else if (table === 'conversations' && url.searchParams.get('select')?.replace(/ /g, '') === 'booking_id,archived_at') {
      rows = filtered(data.archived ?? [], url);
    } else if (table === 'conversations') {
      const all = (data.conversations ?? []).map(({ last: _, ...c }) => ({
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
    // A chat window reads its guest and conversation by booking; the app asks for a plain list and
    // expects one row.
    if ((table === 'guests' || table === 'conversations') && url.searchParams.get('booking_id')?.startsWith('eq.')) {
      rows = filtered(rows as Record<string, unknown>[], url);
    }
    // A single row asked for (a chat window) gets the one its filters name.
    if (req.headers()['accept']?.includes('pgrst.object')) return json(r, filtered(rows as Record<string, unknown>[], url)[0] ?? null);
    return json(r, rows);
  });
}

// ISO instant for "n days from now at this hour (UTC)", for stays that are running or not.
export const at = (days: number, hourUtc = 12) => {
  const d = new Date(Date.now() + days * 86_400_000);
  d.setUTCHours(hourUtc, 0, 0, 0);
  return d.toISOString();
};
