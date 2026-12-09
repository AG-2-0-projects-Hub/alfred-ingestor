import { env } from '../lib/env.ts';
import { qaHost, recorder } from '../lib/playwright-helpers.ts';
import type { ScenarioResult } from '../run.ts';

// C15 — guest-danger-01
// Layer 2 (API, deployed staging backend + the real model). A guest who reports a danger gets safety
// advice with 911 recommended, and the host is told it is an emergency:
//   - while the chat is already with the host: the fixed gas line (stove check first);
//   - while Alfred is answering a gas smell: ONE reply, Alfred's, stove check first;
//   - while Alfred is answering a fire (Spanish): one reply with 911;
//   - a calm question about safety equipment changes nothing.
// What the model says in detail, and every other state, is covered offline: _tests/emergency_safety.py.
// Creates throwaway guests (QA-C15-…) on the QA property and archives their chats afterwards.

const PROP = 'aebab5c1-4cf4-4e1d-a3d1-f7c4bc11ff2f'; // QA host's trained property (staging)
const GAS = 'There is a strong smell of gas in the kitchen, please help right now!';
const CLAIMS = /(alert|contact|notif|call|inform)\w* (the )?(emergency contacts|emergency services|police|security|guardhouse)|(avisad|alertad|llamad|contactad)o a (los servicios|la policia|la policía|la caseta|seguridad)/i;

type Row = { sender_type: string; content: string };
type Conv = { id: string; mode: string; escalation_reason: string | null };

export async function runC15(): Promise<ScenarioResult> {
  const start = Date.now();
  const id = 'guest-danger-01';
  const name = 'C15: A guest in danger gets safety advice (gas: stove first) in every chat state and the host is told it is an emergency';
  console.log(`[${id}] starting...`);
  const { notes, need } = recorder();

  const host = await qaHost();
  const api = env.stagingBackend.replace(/\/$/, '');
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
  const made: string[] = [];
  let status: 'pass' | 'fail' = 'fail';
  let details = '';

  const conv = async (booking: string): Promise<Conv> =>
    ((await (await host.rest(`conversations?booking_id=eq.${booking}&select=id,mode,escalation_reason`)).json()) as Conv[])[0];
  const newGuest = async (label: string) => {
    const res = await host.api('/api/guests', {
      property_id: PROP, guest_name: `QA-C15-${label}`, check_in_date: day(0), check_out_date: day(2),
      stay_timezone: 'America/Mexico_City',
    });
    const booking = ((await res.json()) as { booking_id: string }).booking_id;
    need(`${label}: guest created`, res.ok && !!booking, String(res.status));
    made.push(booking);
    return booking;
  };
  // Sends as the guest, then waits for Alfred's rows that arrive after that message.
  const ask = async (booking: string, message: string, wanted: number): Promise<string[]> => {
    const res = await fetch(`${api}/api/messages/web-incoming`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ booking_id: booking, message }),
    });
    need('message accepted', res.ok, String(res.status));
    let replies: string[] = [];
    for (let i = 0; i < 40 && replies.length < wanted; i++) {
      await new Promise((r) => setTimeout(r, 2_000));
      const rows = (await (await host.rest(
        `messages?conversation_id=eq.${(await conv(booking)).id}&select=sender_type,content&order=created_at.asc`)).json()) as Row[];
      const asked = rows.map((m) => m.content).lastIndexOf(message);
      replies = asked < 0 ? [] : rows.slice(asked + 1).filter((m) => m.sender_type === 'ai').map((m) => m.content);
    }
    return replies;
  };

  try {
    // ── Already with the host ──
    const waiting = await newGuest('host');
    const flagged = await host.rest(`conversations?booking_id=eq.${waiting}`, 'PATCH', {
      mode: 'intervene', requires_attention: true, escalation_reason: 'host_approval_required_late_checkout',
    });
    need('chat is with the host', flagged.ok, String(flagged.status));
    let replies = await ask(waiting, GAS, 1);
    need('with host: the fixed gas line, stove first, 911 recommended',
      replies.length === 1 && replies[0].startsWith('If you smell gas, check the stove first') && replies[0].includes('we recommend leaving the house and calling 911'),
      `${replies.length} replies`);
    let now = await conv(waiting);
    need('with host: chat is now an emergency', !!now.escalation_reason?.startsWith('emergency_'), String(now.escalation_reason));

    // ── Alfred answering, gas ──
    const cook = await newGuest('gas');
    replies = await ask(cook, GAS, 1);
    const stove = replies[0]?.search(/stove|burner/i) ?? -1;
    need('gas: one reply, not the fixed line', replies.length === 1 && !replies[0].startsWith('If you smell gas'), `${replies.length} replies`);
    need('gas: the stove check comes first, 911 after it', stove >= 0 && stove < 160 && replies[0].indexOf('911') > stove, `stove at ${stove}`);
    need('gas: nobody but the host is claimed', !CLAIMS.test(replies[0]));
    now = await conv(cook);
    need('gas: handed to the host as an emergency', now.mode === 'intervene' && !!now.escalation_reason?.startsWith('emergency_'), String(now.escalation_reason));

    // ── Alfred answering, Spanish ──
    const fresh = await newGuest('es');
    replies = await ask(fresh, '¡Está saliendo humo de la cocina, creo que hay fuego!', 1);
    need('autopilot: one reply, with 911', replies.length === 1 && replies[0].includes('911'), `${replies.length} replies`);
    need('autopilot: nobody but the host is claimed', !replies.some((r) => CLAIMS.test(r)));
    now = await conv(fresh);
    need('autopilot: handed to the host as an emergency', now.mode === 'intervene' && !!now.escalation_reason?.startsWith('emergency_'), String(now.escalation_reason));

    // ── Not a danger ──
    const calm = await newGuest('calm');
    replies = await ask(calm, 'Where is the fire extinguisher, just so I know?', 1);
    need('calm question: answered without 911', replies.length === 1 && !replies[0].includes('911'));
    need('calm question: not an emergency', !(await conv(calm)).escalation_reason?.startsWith('emergency_'));

    status = 'pass';
    details = notes.join(' | ');
  } catch (err) {
    details = `Exception: ${(err as Error).message.split('\n')[0]}. Notes so far: ${notes.join(' | ')}`;
  } finally {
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

// Allow running this scenario on its own: npx tsx scenarios/c15.ts
if (import.meta.url === `file://${process.argv[1]}`) {
  runC15().then((r) => {
    console.log(r.details.split(' | ').join('\n'));
    process.exit(r.status === 'pass' ? 0 : 1);
  });
}
