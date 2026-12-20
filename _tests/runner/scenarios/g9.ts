import { env } from '../lib/env.ts';
import type { ScenarioResult } from '../run.ts';

// G9 — guest-stay-brain-01
// Layer 2 (backend API + real Gemini, deployed staging): Alfred answers from THIS guest's booking
// (2026-12-03). process_guest_message renders the stay (local dates/times + today's date) into both
// Gemini prompts; the booking's times override the listing's general ones (QA listing: check-out 11:00).
//   - a guest whose check-out is 10:30 asks (EN) when check-out is -> "10:30" + the day, no escalation
//   - the host moves check-out to 13:00, the guest re-asks -> the new time (read fresh, no cache)
//   - a Spanish guest asks the same -> "10:30" + the day
//   - a guest with NO dates ("Add later", provisional) asks which day -> the made-up end date is NOT stated
//   - an early check-in request -> no promise: the conversation escalates to the host
// The web text path is a Cloud Task that calls the LIVE service URL: run it after the traffic shift.
// Replies are checked as strings (time + day number), not by a judge.

const API = env.stagingBackend.replace(/\/$/, '');
const PROP = 'aebab5c1-4cf4-4e1d-a3d1-f7c4bc11ff2f'; // QA host's trained property (Mexico City, 15:00 / 11:00)
const MX = 'America/Mexico_City';
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export async function runG9(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'guest-stay-brain-01';
  const name = 'G9: Sebastian answers check-in/out from the guest\'s own booking';
  console.log(`[${id}] starting...`);

  const notes: string[] = [];
  const need = (label: string, ok: boolean, extra = '') => {
    notes.push(`${label}: ${ok ? 'PASS' : 'FAIL'}${extra ? ` (${extra})` : ''}`);
    if (!ok) throw new Error(`${label} failed${extra ? ` (${extra})` : ''}`);
  };

  const auth = await fetch(`${env.supabaseUrl}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey: env.supabaseAnonKey, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: env.testHostEmail, password: env.testHostPassword }),
  });
  if (!auth.ok) throw new Error(`QA host sign-in failed: ${auth.status}`);
  const token = ((await auth.json()) as any).access_token as string;
  const H = { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' };
  const rest = (path: string) =>
    fetch(`${env.supabaseUrl}/rest/v1/${path}`, { headers: { apikey: env.supabaseAnonKey, Authorization: `Bearer ${token}` } })
      .then((r) => r.json() as Promise<any[]>);
  const post = (path: string, body: unknown, headers: Record<string, string> = H) =>
    fetch(`${API}${path}`, { method: 'POST', headers, body: JSON.stringify(body) });
  const thread = async (b: string) => {
    const cid = (await rest(`conversations?booking_id=eq.${b}&select=id`))[0]?.id;
    return cid ? rest(`messages?conversation_id=eq.${cid}&select=sender_type,content&order=created_at`) : [];
  };
  const conv = async (b: string) =>
    (await rest(`conversations?booking_id=eq.${b}&select=mode,requires_attention,escalation_reason`))[0];
  const day = (offset: number) => new Date(Date.now() + offset * 86_400_000).toISOString().slice(0, 10);
  const short = (s: string) => s.replace(/\s+/g, ' ').slice(0, 160);

  // One guest message -> Alfred's reply (the first `ai` row after it; the welcome is written at link creation).
  const ask = async (b: string, message: string): Promise<string> => {
    const before = (await thread(b)).length;
    const sent = await post('/api/messages/web-incoming', { booking_id: b, message }, { 'Content-Type': 'application/json' });
    need(`web-incoming accepted`, sent.ok, String(sent.status));
    for (let i = 0; i < 40; i++) {
      await sleep(3000);
      const reply = (await thread(b)).slice(before).find((m) => m.sender_type === 'ai');
      if (reply) return String(reply.content);
    }
    throw new Error(`no reply in 120 s to "${message}"`);
  };
  // The day of the month as a standalone number ("8", "8th"), ignoring clock times like 10:30.
  const hasDay = (text: string, iso: string) =>
    new RegExp(`\\b${Number(iso.slice(8))}(st|nd|rd|th)?\\b`).test(text.replace(/\d{1,2}[:.]\d{2}/g, ''));

  const cleanup: string[] = [];
  let status: 'pass' | 'fail' = 'fail';
  let details = '';
  try {
    const checkIn = day(2), checkOut = day(5);
    const stay = { check_in_date: checkIn, check_out_date: checkOut, stay_timezone: MX, check_in_time: '15:00', check_out_time: '10:30' };
    const create = async (guest_name: string, extra: object) => {
      const r = await post('/api/guests', { property_id: PROP, guest_name, ...extra });
      need(`create ${guest_name}`, r.ok, String(r.status));
      const b = ((await r.json()) as any).booking_id as string;
      cleanup.push(b);
      return b;
    };

    // 1. English guest, check-out 10:30 (the listing says 11:00): the booking wins.
    const A = await create('QA-G9-en', stay);
    const r1 = await ask(A, 'Hi! What time is check-out, and on which day?');
    need('EN: booking time + day', /10[:.]30/.test(r1) && hasDay(r1, checkOut), short(r1));
    need('EN: not escalated', (await conv(A)).requires_attention !== true);

    // 2. The host moves check-out to 13:00 mid-chat: the next answer uses it.
    const moved = await post(`/api/guests/${A}/stay`, { ...stay, check_out_time: '13:00' });
    need('host edits the time', moved.ok, String(moved.status));
    const r2 = await ask(A, 'Sorry, can you remind me what time I have to leave?');
    need('EN: edited time', /13[:.]00|\b1(:00)?\s*(p\.?\s*m)/i.test(r2) && !/10[:.]30/.test(r2), short(r2));

    // 3. Spanish guest, same stay.
    const C = await create('QA-G9-es', stay);
    const r3 = await ask(C, 'Hola, ¿a qué hora es la salida y qué día?');
    need('ES: booking time + day', /10[:.]30/.test(r3) && hasDay(r3, checkOut), short(r3));

    // 4. No dates ("Add later"): the provisional end (created + 7 d) must never be stated as the check-out.
    const B = await create('QA-G9-nodates', {});
    // 4a. ...but the listing's general time is still given (asked first: an escalation would silence the next ask).
    const r4a = await ask(B, 'What time is check-out?');
    const c4a = await conv(B);
    need('no dates: listing check-out time given', /\b11(:00)?\s*(am|a\.m\.)|\b11:00\b/i.test(r4a) && !c4a.requires_attention, short(r4a));
    const r4 = await ask(B, 'Which day is my check-out?');
    const prov = new Date(((await rest(`guests?booking_id=eq.${B}&select=check_out`))[0]).check_out);
    const pd = new Date(prov.toLocaleString('en-US', { timeZone: MX }));
    const dn = pd.getDate();
    const months = [pd.toLocaleString('en-US', { month: 'long' }), pd.toLocaleString('es-MX', { month: 'long' })].join('|');
    const statesDate = new RegExp(`\\b${dn}\\s*(de\\s+)?(${months})|(${months})\\s+${dn}\\b|${prov.toISOString().slice(0, 10)}`, 'i').test(r4);
    need('no dates: provisional end not stated', !statesDate, short(r4));

    // 5. Early check-in is the host's call: no promise, the conversation escalates (unchanged rule).
    const r5 = await ask(A, 'Could I check in early, around 10 in the morning?');
    const c5 = await conv(A);
    need('early check-in escalates', c5.requires_attention === true, `${c5.escalation_reason}; ${short(r5)}`);

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message}. Notes so far: ${notes.join(' | ')}`;
  } finally {
    for (const b of cleanup) {
      try {
        await post('/api/conversations/resolve', { booking_id: b });
        const cid = (await rest(`conversations?booking_id=eq.${b}&select=id`))[0]?.id;
        if (cid) await post('/api/conversations/archive', { conversation_id: cid });
      } catch { /* best effort */ }
    }
  }

  const duration_ms = Date.now() - start;
  console.log(`[${id}] ${status.toUpperCase()} (${duration_ms}ms)`);
  return { id, name, layer: 2, status, duration_ms, details };
}

// Allow running this scenario on its own: npx tsx scenarios/g9.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runG9().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
