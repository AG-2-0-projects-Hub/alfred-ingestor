# Orchestrator Protocol: the-ingestor overlay

**Base protocol:** `~/AG_master_files/_protocols/ORCHESTRATOR_PROTOCOL.md`. Read it in full. This file only
supplies what the base delegates to "the project". Normal mode stays the default; the protocol starts when
the founder says "orchestrate this".

## Where things live
- **Handoffs:** `_Context/HANDOFF_<TOPIC>.md`. **Plan files:** `_Context/<TOPIC>_PLAN_<date>.md`. `_Context/` is
  gitignored, so handoffs and plans stay local.
- **State the next orchestrator reads first:** `CONTEXT.md` `## Pending`, `_Context/session-digest.md`, `QUEUE.md`.
- **Evidence:** `_tests/reports/<topic>/before|after/` (gitignored).

## Fix protocol
`FIX_VERIFY_PROTOCOL.md` for every fix (founder, 2026-12-07). Commits carry `Protocol: FIX_VERIFY` +
`Verified:`. Frontend changes need a new or changed file under `_tests/runner/scenarios/`; `_scripts/wrap_up.sh`
checks this.

## One place for decisions (founder, 2026-12-19)
The founder reads and answers only in the **main session**. With several sessions open, going from one to another is confusing.
- **Step sessions never ask the founder anything** in their own window, not even at the end of a report. Every question, choice, blocker and
  finished plan goes to the main session with SendMessage, with a recommendation. Their own window only says "sent to the main session".
- While waiting, they keep working on whatever does not depend on the answer.
- If the founder does write something in a step session, it reports that to the main session straight away.
- **The main session** answers technical questions itself and brings only real product, look or risk decisions to the founder, numbered, with the step's
  name and a recommendation. With more than one step running, its updates end with an "Open for you" list (or "nothing open").
- It asks for an idle notice (`notify_when_idle`) on each running step session, so a stopped one is noticed here.
- Exception: a permission prompt can only be approved in the window that shows it.
- Every handoff carries these rules.

## Step sessions: checks before reporting Phase 2
- **Flutter:** `flutter analyze` (via `wsl bash -lc`; only the 3 old info notes are allowed) and `flutter test`.
- **Playwright:** `cd _tests/runner && npx tsc --noEmit`. New scenarios go in `scenarios/`, wired into `run.ts`, with a
  `_tests/scenarios.md` row set to `status: pending`.
- **Before a push, test locally:** a local release build served with `/api` proxied to the staging backend
  (`_tests/runner/lib/local-serve.ts`).
- **Backend offline checks:** `_tests/*.py` style, using `backend/venv/bin/python`.
- **Replay, single step:** every scenario whose `touches:` overlaps the changed files. App-wide changes (theme) replay all UI scenarios.
- **Replay, parallel rounds (founder, 2026-12-19: lighter testing):** each test set runs once, at the right stage.
  1. Step session: its own new scenario + the few directly affected ones named in its handoff.
  2. Main session, on the joined build: every scenario whose `touches:` overlaps the round, once.
  3. Deployed staging: the automated Critical Path scenarios + the round's new scenarios.
  A test that fails once and passes on a rerun counts as unexplained, not as passed.
- **Screenshots:** 2 per changed screen/state: phone (~400) LIGHT + desktop (1280) DARK, after only (a "before"
  shot only when it is the reproduction). The full 1280/400 x dark/light set only for theme or colour changes.
  Read each image once; don't re-open shots already described in the report.

## Token budget (founder, 2026-12-10: "the sessions are using waaay too many tokens")
Step sessions grew expensive from screenshot reads, whole-file reads and long-running contexts. So:
- **Handoffs cite line ranges**, not whole files; step sessions read those ranges and grep outward, and never
  read a file over ~400 lines in full unless they must.
- **Small fixes stay in the main session** (one or two files, no new UI decision); no step session, no handoff.
- **Preview artifact only for a real look decision** (new layout, colour, wording the founder must pick). Behaviour
  fixes skip it. When needed: Today/A/B per section in phone light + desktop dark only (not all four views).
- **Phase 1 for small or clear fixes is a short message**, not a plan file; plan files are for multi-file work.
- Command output: pipe long logs through `tail`/`grep`; never paste whole build or test logs into context.

## Main session: deploy and verify
- **Backend (staging):** `wsl bash -l /home/santoskoy/AG_master_files/projects/the-ingestor/_scripts/deploy_staging_backend.sh deploy`,
  then `tag`, smoke-test the tag (health 200, `/api/waitlist/confirm?token=garbage` 400), then `shift`. Run it from
  the **PowerShell tool**: Git Bash rewrites `/home/...` paths. Cloud Tasks call the live URL, so
  burst/worker paths can only be tested after the shift (lesson 2026-11-12).
- **Frontend (staging):** commit and `git push origin staging` (WSL git), only on the founder's "yes"; Vercel
  builds in about 5 min. Wait until `main.dart.js` changes, then run the scenarios against
  `https://alwaysalfred-staging.vercel.app`.
- **Running chosen scenarios:** `run.ts` has no single-scenario mode. Use a temporary runner that imports the
  scenario's `runX`, and delete it afterwards.
- **After passing on deployed staging:** set the `scenarios.md` rows to `passing` with the commit and revision.
- **Merging to main (overrides the base protocol's "founder merges", 2026-12-10):** the main session opens the
  PR and merges it with `gh`, only after the founder's explicit "merge" for that PR (`MERGE_TO_MAIN_PROTOCOL.md`).
- **PROD:** never inside the loop. Prod migrations, keys and deploys happen only on the founder's explicit "go" at
  the staging → main merge (`MERGE_TO_MAIN_PROTOCOL.md`).

## Things only the founder can check (put these under "You must check")
- Telegram and WhatsApp guest or host flows on a real phone. We have no second Telegram account and no test
  WhatsApp number.
- Web push on their Android phone.
- Real email arriving in their inbox.
- Look and feel against the brand (DESIGN.md).

## Model choices
The orchestrator is Opus. Step sessions use Sonnet. Cheap OpenRouter models (Qwen) only for
screenshot critique or code review, after a reliability test, and always verified afterwards.
