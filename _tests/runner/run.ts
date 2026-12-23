import { randomUUID } from 'node:crypto';
import { warmup } from './lib/warmup.ts';
import { generateReport } from './lib/report.ts';
// Layer 1
import { runC6 } from './scenarios/c6.ts';
import { runC13 } from './scenarios/c13.ts';
import { runC14 } from './scenarios/c14.ts';
import { runC15 } from './scenarios/c15.ts';
import { runC16 } from './scenarios/c16.ts';
import { runC17 } from './scenarios/c17.ts';
import { runG2 } from './scenarios/g2.ts';
import { runG5 } from './scenarios/g5.ts';
import { runG7 } from './scenarios/g7.ts';
import { runG8 } from './scenarios/g8.ts';
import { runG9 } from './scenarios/g9.ts';
import { runG10 } from './scenarios/g10.ts';
// Layer 2
import { runA2 } from './scenarios/a2.ts';
import { runA3 } from './scenarios/a3.ts';
import { runA4 } from './scenarios/a4.ts';
import { runA9 } from './scenarios/a9.ts';
import { runB1 } from './scenarios/b1.ts';
import { runB6 } from './scenarios/b6.ts';
import { runB7 } from './scenarios/b7.ts';
import { runB15 } from './scenarios/b15.ts';
import { runB16 } from './scenarios/b16.ts';
import { runB18 } from './scenarios/b18.ts';
import { runB19 } from './scenarios/b19.ts';
import { runD6 } from './scenarios/d6.ts';
import { runD7 } from './scenarios/d7.ts';
import { runD8 } from './scenarios/d8.ts';
import { runD9 } from './scenarios/d9.ts';
import { runD10 } from './scenarios/d10.ts';
import { runP1 } from './scenarios/p1.ts';
import { runP8 } from './scenarios/p8.ts';
import { runP9 } from './scenarios/p9.ts';
import { runP10 } from './scenarios/p10.ts';
import { runP11 } from './scenarios/p11.ts';
import { runP12 } from './scenarios/p12.ts';
import { runP13 } from './scenarios/p13.ts';
import { runP14 } from './scenarios/p14.ts';
import { runP15 } from './scenarios/p15.ts';
import { runP17 } from './scenarios/p17.ts';
import { runQ1 } from './scenarios/q1.ts';
import { runL1 } from './scenarios/l1.ts';
import { runT1 } from './scenarios/t1.ts';
import { runT2 } from './scenarios/t2.ts';
import { runT3 } from './scenarios/t3.ts';
import { runT4 } from './scenarios/t4.ts';
import { runT5 } from './scenarios/t5.ts';
import { runT6 } from './scenarios/t6.ts';
import { runA10 } from './scenarios/a10.ts';
import { runI1 } from './scenarios/i1.ts';
import { runI2 } from './scenarios/i2.ts';
import { runR0 } from './scenarios/r0.ts';
import { runR1 } from './scenarios/r1.ts';
import { runR2 } from './scenarios/r2.ts';
import { runR3 } from './scenarios/r3.ts';
import { runR4 } from './scenarios/r4.ts';
import { runR7 } from './scenarios/r7.ts';
import { runR11 } from './scenarios/r11.ts';
import { runR6 } from './scenarios/r6.ts';
import { runR8 } from './scenarios/r8.ts';
import { runS12 } from './scenarios/s12.ts';
import { runS11 } from './scenarios/s11.ts';
import { runS10 } from './scenarios/s10.ts';
import { runS9 } from './scenarios/s9.ts';

export type ScenarioResult = {
  id: string;
  name: string;
  layer: number;
  status: 'pass' | 'fail';
  duration_ms: number;
  details: string;
  artifacts?: Record<string, unknown>;
};

const mode = (process.argv[2] ?? 'smoke').toLowerCase();

async function main() {
  const runId = randomUUID();
  const start = Date.now();

  console.log('═══════════════════════════════════════════════════════');
  console.log(`Alfred QA — mode: ${mode}`);
  console.log(`Run ID: ${runId}`);
  console.log('═══════════════════════════════════════════════════════\n');

  await warmup();

  const scenarios = pickScenarios(mode);
  console.log(`Running ${scenarios.length} scenario(s)...\n`);

  const results: ScenarioResult[] = [];
  for (const scenario of scenarios) {
    try {
      const result = await scenario();
      results.push(result);
    } catch (err) {
      console.error(`Scenario threw: ${(err as Error).message}`);
      results.push({
        id: 'unknown',
        name: 'Scenario crashed',
        layer: 0,
        status: 'fail',
        duration_ms: 0,
        details: (err as Error).stack ?? (err as Error).message,
      });
    }
  }

  const total = Date.now() - start;
  const reportPath = await generateReport(runId, results, total);

  console.log('\n═══════════════════════════════════════════════════════');
  console.log(`Done in ${total}ms`);
  console.log(`Passed: ${results.filter(r => r.status === 'pass').length}/${results.length}`);
  console.log(`Failed: ${results.filter(r => r.status === 'fail').length}/${results.length}`);
  console.log(`Report: ${reportPath}`);
  console.log('═══════════════════════════════════════════════════════');

  const failed = results.some(r => r.status === 'fail');
  process.exit(failed ? 1 : 0);
}

function pickScenarios(mode: string): Array<() => Promise<ScenarioResult>> {
  // smoke: fast Layer 1 checks + the core login scenario. No Playwright UI flows
  // that need Render warmup beyond what warmup() already covers.
  if (mode === 'smoke') {
    return [runC6, runG2, runA2];
  }
  // landing: just the Mayordommo landing waitlist scenario (`npm run ... landing`)
  if (mode === 'landing') {
    return [runL1];
  }
  // full: all implemented scenarios — Layer 1 first, then Layer 2 auth suite,
  // then Layer 2 ingest error scenarios.
  return [
    // Layer 1
    runC6,
    runG2,
    // Layer 2 — auth
    runA2,
    runA3,
    runA4,
    // Layer 2 — sign-in/sign-up fields visible to password managers (autofill inputs in a form)
    runA10,
    // Layer 2 — app language: browser default, Profile switch, sign-in menu (changes the QA host's ui_locale, leaves it null)
    runI1,
    runI2,
    // Layer 2 — 12 h inactivity sign-out; /host-panel removed
    runA9,
    // Layer 2 — host endpoints require host auth + ownership (backend API, deployed staging)
    runG5,
    // Layer 2 — a guest's chat closes 24 h after check-out; the host sets the stay dates (backend API, deployed staging)
    runG7,
    // Layer 2 — stay times + the listing's time zone; the cutoff follows the check-out time (backend API, deployed staging)
    runG8,
    // Layer 2 — Alfred answers check-in/out from the guest's own booking (backend API + Gemini, deployed staging)
    runG9,
    // Layer 2 — the name guests see: Trained popup, link code, welcome, web chat, Alfred, Edit Property
    runG10,
    // Layer 3 — core Train Now end-to-end (backend, real deployed staging)
    runB1,
    // Layer 2 — ingest error paths
    runB6,
    runB7,
    runB15,
    runB16,
    // Layer 2 — Knowledge tab: one job up front, the rest one tap away, nothing lost (real add/ask on the QA property, restored after)
    runB18,
    // Layer 2 — live-chat window (B3c): guest-first header, logo back to the dashboard, one-row issue box on a phone, soft host bubble, frosted popup
    runB19,
    // Layer 2 — dashboard
    runD6,
    runD7,
    runD8,
    runD9,
    // Layer 2 — needs-you button on the card; a failed load never reads as empty (dashboard tables faked)
    runD10,
    // Layer 2 — guest chat: broken link, failed send + retry, hand-over wording
    runC13,
    // Layer 2 — a failed host reply keeps its words (both host chats); chat text reaches screen readers
    runC14,
    // Layer 2 — a guest in danger is told to call 911, also while the chat is with the host (backend API + Gemini, deployed staging)
    runC15,
    // Layer 2 — properties / conversations / guests reach the host live (Realtime), and nobody else
    runC16,
    // Layer 2 — Mark Resolved turns every escalated bubble green, also after handing back to Autopilot
    runC17,
    // Layer 2 — Telegram host escalation
    runP1,
    runP8,
    // Layer 2 + 3 — host escalation email fallback (double opt-in: UI, then backend gate)
    runP9,
    runP10,
    // Layer 2 — the alert email's conversation link (owner / logged out / other host / load failure)
    runP11,
    // Layer 2 — Edit Property merge + Submit Resolutions send the host token and still work; a 401 reads clearly
    runP12,
    // Layer 2 — New Guest Link takes dates + times; the live chat's Stay block (UI + REST ground truth)
    runP13,
    // Layer 2 — live chat layout: reply box visible in every mode at desktop + phone, Stay in the header, range calendar
    runP14,
    // Layer 2 — web push "Phone alerts": switch states, push worker, no double alert, sign-out
    runP15,
    // Layer 2 — device alerts when the browser refuses push: Brave steps + Copy, other browser, retry, Spanish
    runP17,
    // Layer 2 — brand theme: dark first, gold walkthrough, reduced motion, readable muted text
    runT1,
    // Layer 2 — guest states (colours, Alfred-active, Daylight, chat order) on the dashboard
    runT2,
    // Layer 2 — one gold action at a time + "New guest link" menu
    runT3,
    // Layer 2 — Guest Links: copy per channel, blocked-clipboard fallback, no host-link row
    runT4,
    // Layer 2 — Open issue box: plain words, red for emergencies, reply box visible, Mark as Resolved
    runT5,
    // Layer 2 — New Guest Link: phone keyboard, tap-to-open calendar, rounded corners, gold Copy
    runT6,
    // Layer 2 — first-login onboarding
    runQ1,
    // Layer 2 — landing waitlist form (static page + Supabase function, staging)
    runL1,
    // Layer 2 — app frame (R0): tabs, bar/sidebar, Reply vs + New link, back button, Profile rows, Spanish
    runR0,
    // Layer 2 — Home and the bell (R1): attention rows, home cards, ended stays, Archive, en + es
    runR1,
    // Layer 2 — Chats tab (R2): search, filters, order, empty states, past chats, chat beside the list, en + es
    runR2,
    // Layer 2 — Properties rows (R3): every state, menu, delete, sizes, es, contrast
    runR3,
    // Layer 2 — Property page (R4): tabs, basics, photos and the main-photo pick, back, delete, tips, es, contrast
    runR4,
    // Layer 2 — new guest link sheet (R7): home picker, one create, share, failures, resize, Spanish
    runR7,
    // Layer 2 — files (R11): remove a queued or unreadable file for real, Retrain under the list, Spanish errors and feedback
    runR11,
    // Layer 2 — Perfil tab (R6): load and save failures, typed text kept, numbers toggle, alert switches, password and delete windows, logout
    runR6,
    // Layer 2 — add a home and train (R8): form, wait window, steps, stalled/partial/failed/offline, Stop, leave, done and questions windows, Spanish
    runR8,
    // Layer 2 — round 2 check fixes (RF): door code, More about the home, main photo, files open, Fix link everywhere, Reservations
    runS12,
    runS11,
    runS10,
    // Layer 2 — the host's chat window (R5): who answers, open issue, reply box in every mode and size, drafts, retry, es
    runS9,
  ];
}

main().catch(err => {
  console.error('Fatal error:', err);
  process.exit(2);
});
