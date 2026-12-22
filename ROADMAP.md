# Alfred / HostWhisperer — Launch Roadmap

**Version:** 2.1
**Created:** 2026-06-30 · **Updated:** 2026-12-22 (restyle rounds 1-2 on staging; C1 extended to 28 Dec for rounds 3-4; butler = Sebastian.) · 2026-12-07 (A9 phone alerts by web push shipped to staging.) · 2026-12-03 (**v2.1:** launch stages (pre-beta → beta → Gamma → public), beta onboarding by 7 Jan, gap tasks added (tester recruitment, budget alerts, success scorecard, host support, beta terms), lawyer review moved to before Gamma, Mexican IVA flagged for billing.) · (**v2.0: dated launch sprint to 2026-12-31 added as §0** — 10-host Mexico beta on autopilot, ES/EN UI, brand restyle + PWA + UX audit before launch, GDPR-grade legal, landing + email, cost telemetry, agentic OS. Audit behind it: `_Context/Launch_Readiness_Audit_2026-12-03.md`. §1-§11 below are kept as the detailed track backlog; where they disagree with §0, §0 wins.) · Prior: 2026-07-17 (**Batch 6 complete + 2nd merge to prod** — **Cloud Build trigger `deploy-prod-on-main` created and validated**: the 2nd `staging→main` merge (PR #4) auto-deployed prod on the trigger's first real fire (prod backend rev **00018** + scraper **00003**). **Telegram-504 fixed** (cold-start Vertex 429 backoff stacking past 45s → shorter jittered backoff + keep-warm ping) and the scraper's last raw Gemini call got the 429 retry. Staging Vercel renamed → `alwaysalfred-staging.vercel.app`. See `_Context/session-digest.md`.) · Prior: 2026-07-16 (**THE FLIP shipped** — merged `staging→main` (PR #3), tagged **`v1.0.0-beta.1`**, prod on `main`, old Render prod retired; **staging moved to Cloud Run** (platform parity); env-parity probe caught + fixed a live prod RLS gap. See `_Context/session-digest.md`.) · Prior: 2026-07-12 (**infra cutover executed** — DB split into a fresh prod Supabase project + backend/scraper migrated to **Cloud Run**, prod isolated on its own GCP project / Telegram bot / Gemini key; full multimodal (Alfred sees images + hears voice) shipped. Gate 1 (staging) **passed**; Gate 2 (new-prod e2e) pending → then `staging→main`. Two new 🔴 M1 items added: **staging/prod platform parity** + **CI/CD trigger on `main`**. See `_Context/session-digest.md`)
**Owner:** Founder (decision-maker + direction) · Execution: AG agents (Claude Code / Gemini)
**Status:** Active — pre-closed-beta
**Structure:** §0 = dated launch sprint (source of truth until 2026-12-31). §1-§11 = workstream tracks × milestones, the detailed backlog.

---

## 0. Launch sprint: 2026-12-03 → 2027-01-07 (v2.1)

**Target:** prod ready on **2026-12-31**, running on autopilot, so the founder can register as
**Kleinunternehmer from 2027-01-01** and charge officially; the **10 beta hosts onboarded by
2027-01-07** at the latest (ideally before New Year).
**Capacity:** founder 2-5 h/day (reviews, decisions, manual checks); Claude Code does the build.
Lighter days 24-26 Dec and 1 Jan. Visual Gantt: the private "Launch Gantt" artifact, edited
online (the local `_Context/Launch_Gantt.html` is an older copy: never republish from it).

**Order over dates (founder, 2026-12-22):** the order below is the plan; the dates in the tables are a rough guide.
Order agreed 2026-12-22: (1) restyle round 3 + feedback fixes, founder check (C1) · (2) re-training keeps what the
host told Sebastian · (3) dropped safety fact (A2) · (4) guest message + short link · (5) translation sweep +
read-through (C2) · (6) full tests, one prod merge (D1, D3) · (7) legal texts + beta agreement (B4, B5, D2) ·
(8) security (B6) · (9) error + outage
alerts to the founder's e-mail (B7) · (10) cost measurement, then spend cap (A6, A8) · (11) host support + emails (C10, C5) ·
(12) onboard the beta hosts (D5). **Moved to January, after the beta starts (founder, 2026-12-22): C3 and C8.**

**Launch stages (founder decision 2026-12-03):**
1. **Pre-beta:** 2 hosts. The first is already testing; the founder's sister onboards by ~10 Dec.
   Their feedback feeds the UX audit (B1).
2. **Beta:** 10 more hosts in Mexico from the founder's own network (friends, family, friends of
   friends). The founder recruits them personally. Tracked in an internal list
   (`_Context/beta_testers.md`, gitignored: it holds personal data).
3. **Gamma:** 50-100 users from the waitlist subscribers, still capped so we stay in control.
   Starts only when the beta meets the success scorecard below.
4. **Public launch:** only after Gamma runs cleanly.

**Beta success scorecard (gate to Gamma; proposed 2026-12-03, founder to confirm the numbers in
B9).** Measured over 4 consecutive weeks after onboarding:
- **Activation:** ≥8 of 10 hosts have a trained property and have sent the guest link to a real
  guest within 14 days of onboarding.
- **Usage:** ≥6 of 10 hosts have real guest conversations every week.
- **Answer quality:** ≥80% of guest questions answered with no escalation to the host, and **zero**
  wrong high-stakes answers (door code, address, WiFi, check-in/out times). One wrong
  high-stakes answer is a P0 that stops the clock.
- **Reliability:** no outage longer than 1 h; every alert triaged within 24 h.
- **Value:** ≥6 of 10 hosts would be "very disappointed" without it (asked in week 4).
- **Willingness to pay:** ≥5 of 10 accept the founder price for after the beta.
- **Cost:** AI + infra cost per active property is known and ≤20% of the planned price.

**Decisions locked 2026-12-03:** testers all in Mexico · UI in **Spanish + English**, user picks,
built for more languages later (DE/IT/NL/PT) · brand restyle + PWA + full UX audit **before**
launch · agent may deploy fixes to prod **only after the founder's explicit approval**, with no
manual deploy work for the founder · GDPR applies (EU business) plus Mexico's LFPDPPP.
**Name decided 2026-12-07:** **Larium** (platform) + **James** (in-product butler, replaces Alfred); see `_Context/NAME_SCREENING_LARIUM_2026-12-07.md`. **Butler renamed 2026-12-20: Sebastian / Sebastián** (James is misread in Spanish; Albert, Bruno and others clash with AI assistants); read "James" below that way. **Still open:** domain · trademark attorney check · pricing
(D3) · billing path (D8). The always-on agentic OS is split out as its own January project.

**Key rule for the build phase:** every screen is touched **once**: string extraction (i18n),
brand restyle, PWA/responsive layout and its UX-audit fixes land together, one screen per slice,
each with before/after screenshots and a founder check on staging. The i18n plumbing and the
brand token layer go first so the slices are mechanical.

### Phase A: stabilise prod + unblock decisions (3-9 Dec)
| # | Task | Owner | Dates | Vital |
|---|---|---|---|---|
| A1 | "Alfred knows the dates" (parallel session) → staging | Claude | 3-5 Dec | ● |
| A2 | Scraper safety-fact drop + small backend bugs + `/start`/WA throttle (FIX_VERIFY) | Claude | 5-8 Dec | ● |
| A3 | Prod merge #1: B + C + waitlist backend, prod migrations first, promote QA rows | You approve, Claude preps | 8-9 Dec | ● |
| A4 | Name: ✅ **decided 7 Dec: Larium + James** (screening in `_Context/NAME_SCREENING_LARIUM_2026-12-07.md`; larium.com taken/parked, .ai/.app/.mx look free). Still owed: buy the domain (you) + trademark attorney check (IMPI/EUIPO/USPTO) | You decide, Claude researches | 3-10 Dec | ◐ |
| A5 | Design the minimal cloud autopilot for the beta (alerts → agent prepares fix on staging → you approve with one tap → existing Cloud Build deploys prod); runs fully in the cloud, PC off | Claude, you approve | 4-6 Dec | ● |
| A6 | Cost telemetry v1: log Vertex token usage per call → property/conversation (data accrues from now) | Claude | 7-10 Dec | ● |
| A7 | Pre-beta: 2nd tester (founder's sister) onboarded; both testers' feedback logged into B1 | You + Claude | 3-10 Dec | ● |
| A8 | GCP/Vertex budget alerts + spend cap (a billing block has happened before) | Claude, you set the amount | 5-8 Dec | ● |
| A9 | Phone alerts by web push (Android Chrome, app closed): ✅ **staging 7 Dec** (`0d3d769`, founder's Android test 7/7). Prod at the next merge: migration + prod VAPID key (CONTEXT.md Pending). iPhone needs Add to Home Screen (untested) | Claude, you test | 7 Dec | ● |

### Phase B: foundations (8-15 Dec)
| # | Task | Owner | Dates | Vital |
|---|---|---|---|---|
| B1 | UX audit: Playwright baseline of every screen (desktop + mobile), `impeccable` audit, your click-through → P0-P3 list. Target look: `landing/_preview/webapp-mockup.html` (style only; today's app structure wins where they differ) | Claude + you | 8-11 Dec | ● |
| B2 | i18n plumbing: `flutter_localizations` + ARB files, locale picker (ES/EN, saved per user), backend language passthrough | Claude | 10-13 Dec | ● |
| B3 | Brand token layer: `app_theme.dart` + `GlassPanel` root fix. Source: `brand-assets/DESIGN.md` (incl. its LOCKED glass + ambient section), `tokens.json`, `palette.md` | Claude | 12-14 Dec | ● |
| B4 | Legal drafts: ToS, privacy policy (GDPR + LFPDPPP), Aviso blanks, Impressum, AI disclaimer, sub-processor list, versioned consent at signup | Claude drafts, you fill facts | 8-14 Dec | ● |
| B5 | Legal without a lawyer (no budget yet, decided 2026-12-03): German texts (Impressum, Datenschutzerklärung) from a legal-text service, e.g. IT-Recht Kanzlei from €5.90/month (shop-oriented: check SaaS coverage before buying) or eRecht24's free Impressum generator; Claude drafts the rest + a one-page **beta tester agreement** (free until a set date, no warranty, data use, founder price after). Lawyer review moves to before Gamma / paid launch | Claude + you | 10-14 Dec | ● |
| B6 | Security: 4 key rotations, 2FA on every vendor, backup restore test, prod Supabase advisors, `security-review` | Claude + you | 10-15 Dec | ● |
| B7 | Autopilot v1: error + outage alerts to **your e-mail** (founder, 2026-12-22; was phone/Telegram), prod health check. Keep the channel a setting, so it can later go to Telegram, the phone or the always-on orchestrator (January project). After security (B6), before the beta hosts | Claude | 11-13 Dec | ● |
| B8 | Accept DPAs in vendor dashboards (Google, Supabase, Vercel, SendGrid, Meta) | You | 12-15 Dec | ● |
| B9 | Beta success scorecard: you confirm the numbers above; Claude logs the events that measure them (property trained, guest link sent, first guest chat, escalations, weekly active hosts) | Claude, you confirm | 11-15 Dec | ● |

### Phase C: build (14-23 Dec)
| # | Task | Owner | Dates | Vital |
|---|---|---|---|---|
| C1 | Screen slices: i18n strings + restyle + PWA layout + audit fixes, one screen at a time, against `webapp-mockup.html` + `DESIGN.md` (Alfred mascot states: `landing/_preview/alfred-states.html`). **Status 2026-12-21:** rounds 1-2 on staging (`6d863bd` Properties/Profile/new link, `44b9654` Chats/property page/add-a-home); left: test accounts per step session, round 3 (R5 chat window, R9 sign-in/first run/guest chat), round 4 (R10 translation sweep) after the weekly credits renew | Claude, you check each | 14-28 Dec | ● |
| C2 | Spanish (MX) translations of every string + rename the butler Alfred → Sebastian/Sebastián (final 2026-12-20; was James) (UI strings, backend prompts, guest welcome) and the brand → Larium + your read-through | Claude + you | 17-21 Dec | ● |
| C3 | Troubleshooting agent + approve-then-deploy flow (per A5 decision) | Claude | January, after the beta starts (moved 2026-12-22; was 15-19 Dec) | |
| C4 | Landing final: new name, domain, legal pages, self-hosted fonts, QA gate (Track 5 GATE) | Claude, you approve | 16-22 Dec | ● |
| C5 | Email: domain SPF/DKIM/DMARC, sender switch; waitlist welcome + beta-invite + onboarding sequence (ES) | Claude drafts, you approve | 18-23 Dec | ● |
| C6 | Cost view (admin) + unit-economics sheet + pricing proposal | Claude, you decide | 17-21 Dec | ● |
| C7 | Kleinunternehmer: Gewerbeanmeldung + Fragebogen zur steuerlichen Erfassung (start date 1 Jan), with the founder's helper. Two questions for them: Kleinunternehmer rules when selling services to Mexican businesses, and the invoice wording | You + helper | 15-23 Dec | ● |
| C8 | Billing set up (provider per D8, §19 UStG invoice note), switched on once pricing is set. **Mexican IVA:** foreign providers of digital services to recipients in Mexico must register with SAT and charge 16% IVA (Art. 18-D LIVA), so a merchant of record (Paddle / Lemon Squeezy) is the favoured path; confirm it covers Mexico | Claude + you | January, after the beta starts (moved 2026-12-22; was 21-23 Dec) | |
| C9 | Beta recruitment: the founder confirms 10 hosts from their own network; Claude keeps the internal list (`_Context/beta_testers.md`) | You | 8-22 Dec | ● |
| C10 | Host support: Spanish FAQ, a support WhatsApp line, Spanish setup guide, 30-min onboarding call script. Sets the expectation that the founder is 7 h ahead of Mexico | Claude drafts, you approve | 18-23 Dec | ● |

### Phase D: harden, prod ready, onboard (22 Dec - 7 Jan)
| # | Task | Owner | Dates | Vital |
|---|---|---|---|---|
| D1 | Re-audit + full Playwright suite + fix loop | Claude | 22-28 Dec | ● |
| D2 | Legal texts final (service texts + Claude drafts + beta agreement), your read-through | Claude + you | 22-28 Dec | ● |
| D3 | Prod merge #2 (restyle, i18n, legal, agents) + prod verification | You approve | 28-29 Dec | ● |
| D4 | Landing public (remove noindex), waitlist on prod, one real signup. Slips if the name is late: the beta hosts come from your network, not the landing | You approve | 29-30 Dec | |
| D5 | Onboard the 10 beta hosts: onboarding call each, property trained, first guest link sent. Ideally before New Year, at the latest 7 Jan | You + Claude | 28 Dec - 7 Jan | ● |

### Phase E: first week of January (1-7 Jan)
| # | Task | Owner | Dates | Vital |
|---|---|---|---|---|
| E1 | Spanish demo video, 60-90 s (`PROMOTIONAL_CONTENT_PROTOCOL.md`, HyperFrames); doubles as onboarding material | Claude, you approve | 2-7 Jan | |
| E2 | Weekly beta check-ins start (15 min per host) + scorecard tracking | You + Claude | from 5 Jan | |

### After 7 Jan: toward Gamma
**Before Gamma (50-100 users):** lawyer review of all legal texts (once there is budget), host
help-bot built from the real beta questions (proposed, founder to decide), waitlist growth and
daily promo content via `PROMOTIONAL_CONTENT_PROTOCOL.md`, billing live with Mexican IVA handled.
**Agentic OS = its own project (founder decision 2026-12-03):** an always-on macro-orchestrator
with memory plus scheduled agents for maintenance and continuous improvement, serving all AG
projects, not only this one. Compare Hermes Agent on a small cloud server against alternatives
(trustworthy GitHub projects included); its first job is to take over the December autopilot
(A5/B7/C3). Not built in December so it cannot compete with the launch date.
PM agent (weekly roadmap review), FinOps agent (daily spend), QA agent (nightly suite), more
languages, marketing campaigns beyond the waitlist (content/SEO/social), Telegram host-side port,
the Track 1-10 🟡/🟢 backlog.

### Cut line (what slips to January first if a phase runs late)
1. C8 billing switch-on (beta can start free). 2. C6 cost view UI (keep A6 logging). 3. C5
onboarding sequence (keep waitlist + invite mails). 4. C3 auto-fix (keep B7 alerts + manual fix).
5. C4/D4 landing public, if the name is late (the beta does not depend on it).
Never cut: A2 safety bug, A3, A8, B1-B6, B9, C1-C2, C9-C10, D1-D3, D5.

### Skills per task
UX audit: `webapp-testing`, `impeccable`, `web-design-guidelines`, `redesign-skill`, `ui-ux-pro-max` ·
restyle/PWA: `stitch-skill`, `frontend-design`, `taste-skill`, `emil-design-eng`, `apple-design`,
`improve-animations` · i18n: context7 docs, `blog-translator`/`blog-localize` for MX Spanish review ·
name: `brainstorming`, `brandkit`, firecrawl · legal/security: `security-review`, `supabase`,
`anthropic-skills:deep-research` · landing: `taste-skill`, `impeccable`, `geo-technical`,
`geo-schema` · email: `blog-brand`, `blog-persona`, `blog-calendar`, `blog-repurpose`, `last30days` ·
costs: `gemini-api-dev`, `dataviz`, `anthropic-skills:xlsx` · agents: `schedule`, `loop`, Sentry MCP,
`systematic-debugging`, `troubleshooting-diagnostics` · always: `ponytail`,
`verification-before-completion`.

---

## 1. How to use this document

This is the single source of truth for getting Alfred from "working product" to "launched SaaS." It is organized as **10 parallel tracks** mapped across **4 milestones** (+ a Horizon).

- **Milestones (M0→M3)** answer *"when / in what order."* Sequenced by **readiness**, not dates — each milestone's exit criteria unlock the next.
- **Tracks** answer *"what kind of work."* They run in parallel; a milestone is "done" when every track has cleared its cell.
- The **Strategic Risk Register** (§9) holds existential/strategic exposures and their (lean) mitigations.
- The **Open Decisions register** (§10) holds blockers that gate downstream work — resolve early.
- The **Operating Model** (§8) defines the autopilot: PM agent + supporting agents, founder intervening only for decisions.

### Priority tiers
Every added item is tagged so you know what's load-bearing vs optional:

- 🔴 **Necessary** — must clear before its milestone ships; legal, financial, data-safety, or guest-trust critical.
- 🟡 **Helpful** — materially de-risks or accelerates; do when bandwidth allows.
- 🟢 **Nice-to-have** — later; scale- or revenue-gated.

### Anti-over-engineering principle
**Bias to buy-not-build and the simplest solution that clears the bar.** Most "necessary" items below are a *decision* or a *toggle*, not a system to build — use managed providers (Stripe Tax, a merchant-of-record, hosted status page, provider safety filters) and add complexity only where the risk genuinely justifies it. An "agent" here is a prompt + a trigger, not a service.

---

## 2. Naming & brand architecture

> **Superseded:** HostWhisperer was replaced by **Mayordommo** on 2026-10-02 (design system in
> `brand-assets/`, which stays). As of 2026-12-03 the public name is open again (D1): the founder
> wants a name with "Alfred" in it. The table below is kept as history.

Resolved decision (2026-06-30):

| Name | Role |
|---|---|
| **Alfred** | The **engine / assistant persona** — the AI guests and hosts talk to. Internal + in-product. |
| **HostWhisperer** | The **public product & company brand** — landing page, marketing, billing, domain. |

*(History, superseded: product UI and landing now build against `brand-assets/DESIGN.md`, not this guide.)* The HostWhisperer brand identity already exists (see `_Context/Design inspo/Brand_ID_guidelines.md`): ethereal glassmorphism, deep obsidian canvas, AI-aurora mesh gradients, "the Invisible Proxy" persona.

> **Tagline anchor:** "Give yourself the gift of time."

---

## 3. Where we are now (snapshot)

**The product largely exists and runs.** The full V1 loop is live: ingest (host files + Airbnb scrape) → merge/conflict resolution → vectorized "Brain" → guest chat → escalation / Live Tunnel → self-learning loop → host dashboard (Flutter) + guest web app (Next.js/Vercel). RLS is enforced with booking-scoped guest JWTs.

We are effectively at **Phase 6 of 7** of the V1 build. Remaining work is **hardening + go-to-market + the business/trust layer**, not net-new core product. See `_Context/session-digest.md` for live engineering state.

---

## 4. Milestone spine

- **M0 — Harden & Ship** — close out work in flight; get the current system onto solid ground. *No new product.*
  **Exit:** staging verified e2e under JWT; prod env vars set; `staging→main` merged; DB reset plan ready; QA intake promoted; backups + 2FA verified; uptime monitors green.
- **M1 — Beta-Ready** — everything a real human needs before touching Alfred: brand applied, landing/waitlist, legal + privacy, final UX, mobile, infra migrated, AI guardrails, agents stood up.
  **Exit:** brand applied; landing + waitlist live; ToS + Privacy published; security review passed; mobile-optimized; Cloud Run migrated; self-serve onboarding works; restore tested; PM + QA agents live.
- **M2 — Closed Beta** — 2 pre-beta hosts, then 10 beta hosts in Mexico from the founder's network, onboarded by 7 Jan 2027; then **Gamma** (50-100 waitlist users, capped) before any public launch (was 20–30; changed 2026-12-03, see §0). Observe, support, learn, iterate. **WhatsApp + Telegram go live here** (the channels beta testers actually use).
  **Exit:** cohort onboarded; WA/TG live; feedback loop running; stability acceptable; conversion/retention signal captured.
- **M3 — Public Launch + begin V2** — open to paying customers; add the V2 scale stack public volume requires.
  **Exit:** billing + tax live; marketing campaign shipped; V2 scale stack deployed; load-tested.
- **Horizon — V3** — OTA channel-manager + advanced automation. See §11.

---

## 5. The matrix (tracks × milestones)

| Track | M0 Harden | M1 Beta-Ready | M2 Closed Beta | M3 Public + V2 |
|---|---|---|---|---|
| **1. Engineering & Infra** | Redeploy staging, verify guest chat e2e under JWT, test soft-delete, set prod env vars, ✅ `staging→main` merged, ~~DB reset~~ → ✅ **DB split** | ✅ Cloud Run migration + DB split · ✅ staging/prod **platform parity** · ✅ **CI/CD trigger on `main`** · ✅ AI guardrails + per-tenant rate limit · self-serve onboarding, harden error states | **WhatsApp + Telegram live**, beta stability fixes | V2: Redis/BullMQ queues, Sentry/Axiom, Resend, PostHog, scale-out |
| **2. Brand & Identity** | Lock name (done), secure domain | Finalize logo/wordmark, apply glassmorphism design system | — | Brand refresh for public |
| **3. Marketing & Growth** | — | Landing page (Evolutionary + Neuromarketing brief §7), value prop, waitlist | Beta testimonials, referral seeds | Launch campaign, pricing page, SEO/content, paid acquisition |
| **4. UX/UI & Mobile** | — | 🔨 Mobile optimization (host dashboard stopgaps done), brand visual redesign (Stitch), final UI pass, onboarding UX | Usability fixes from beta | Polish |
| **5. Privacy, Security & Trust** | 🔴 Finalize ToS | 🔴 Privacy Policy, cookie taxonomy + consent banner, document RLS, security review, bucket/retention audit | DPA / consent ops (if EU), incident response basics | SLA, compliance hardening |
| **6. QA, Maintenance & Reliability** | Promote intake → scenarios, run Layer 1, uptime monitors | Layer 2 Playwright, dedicated QA agent (§8), 🟡 AI answer eval set, QA-matrix evolution | Beta monitoring + triage | Regression suite, load test (200 concurrent) |
| **7. Agent Operations** | Define operating model (hybrid) | Stand up PM agent + near-term agents (§8) | Autopilot during beta, escalate decisions | Tune autonomy |
| **8. Business & Money** | — | 🔴 Legal entity + tax/billing approach, 🔴 unit-economics sketch, 🟡 pricing decision | (free beta — billing optional) | 🔴 Billing + tax live, 🟡 insurance, 🟢 AUP/SLA |
| **9. Reliability & Continuity** | 🔴 Verify backups + 2FA/secrets audit | 🔴 Test a restore + email deliverability (SPF/DKIM/DMARC), 🟡 status page | 🟡 Incident runbook + on-call alerting | 🟢 DR drill, SLA |
| **10. Support & Help** | — | 🔴 Support channel (help@ + FAQ), 🟡 in-app feedback/bug capture | Beta support triage | 🟢 Help center / KB, onboarding video |

---

## 6. Track detail

### Track 1 — Engineering & Infra
*Objective:* a stable, scalable backend that runs without firefighting.
- ✅ **M0:** Redeploy staging + verify guest chat e2e under booking JWT (confirmed working, staging + prod).
- ✅ **M0:** Test soft-delete/anonymization end-to-end (shipped `bd13deb`/`fdf965c`, live-verified).
- ✅ **M0:** Set prod env vars (`SUPABASE_JWT_SECRET`, `PYTHON_VERSION=3.12.10`).
- ✅ **M0:** Merge `staging→main` — **DONE.** The **flip** (PR #3, tagged `v1.0.0-beta.1`, 2026-07-16) and the **2nd merge** (PR #4, 2026-07-17) both shipped to prod. It is now a routine auto-deploy path via the CI trigger.
- ✅ **M0:** Prepare clean DB reset plan — runbook at `_Context/plans/db-reset-runbook.md` (2026-07-08). Execution stays destructive-gated (shared DB wipes prod: explicit CONFIRM + fresh verified backup; see tackle plan Wave 4).
- ✅ **M1 — Cloud Run migration + DB split (2026-07-12).** Prod now runs on its **own** stack, fully isolated from staging: fresh Supabase project **`alfred-prod`** (`ylaooctefesedrecshic`, eu-central-1 — schema reproduced from staging with **zero-delta parity** via `_Context/plans/prod-schema.sql`), backend + scraper on **Cloud Run** (`europe-west3`, GCP project `alfred-prod-502215`), secrets in **Secret Manager**, prod bot `@AlwaysAlfred_bot`, and its own Gemini key (billed to that project's $300 credit). Backend runs **`min-instances=1`** — non-negotiable: the Telegram `BackgroundTasks` reply is CPU-frozen otherwise. The old shared project (`gcxxilzfhwlsjcvtpsvj`) is now **staging** and must never be wiped. ⚠️ **Post-split rule: every migration must be applied to BOTH projects.**
- ✅ **M1 — Cutover / THE FLIP complete (2026-07-16).** Gate 2 was **15/15**; the flip shipped in order: merged `staging→main` (PR #3) → tagged **`v1.0.0-beta.1`** → Vercel `alwaysalfred`→`main`, `alfred-ingestor`→`staging`+staging DB → smoke test → **retired old Render prod** (`render.yaml` deleted). Prod now lives on `main`. (The env-parity probe also caught + fixed a live prod RLS gap during this.)
- ✅ **M1 — Staging/prod platform parity (DONE 2026-07-16, added 2026-07-12):** staging now runs on **Cloud Run** (`alfred-backend-staging` + `alfred-scraper-staging` in `alfred-prod-502215`/europe-west3, **Vertex**, `min=0`, own `telegram-updates-staging` queue, staging DB + `@AlfredHostW_bot` webhook); **Render staging suspended**. `env_parity.py` PASS (zero-delta). *Original rationale kept below.* That mismatch hid a real bug class — the `min-instances=1` CPU-freeze is a **Cloud-Run-only** failure that staging could never reproduce, so a green staging test would not predict prod. Move staging onto Cloud Run (own services, staging DB + `@AlfredHostW_bot` + own key) and **retire Render entirely**. Principle: **same code + same platform; different data + credentials.**
- ✅ **M1 — CI/CD for prod (DONE 2026-07-17):** trigger **`deploy-prod-on-main`** (europe-west3) builds + deploys backend + scraper to prod Cloud Run on every push to `main`, from **`cloudbuild.yaml`** (`72e2edc`) — **code-only** (no `--set-env-vars`, so prod env/secrets are preserved). Founder made the GitHub↔Cloud Build host connection `github-alfred-ingestor`; Claude linked the repo via gcloud, granted the compute SA `roles/run.admin` + `roles/iam.serviceAccountUser`, and created the trigger (branch `^main$`). ⚠️ **A regional trigger MUST pass `--service-account`** — this new secure-by-default project has no legacy Cloud Build SA (first `triggers create` failed `INVALID_ARGUMENT` without it); `cloudbuild.yaml` sets `logging: CLOUD_LOGGING_ONLY`, which a user SA requires. **Validated on its first real fire** — PR #4's `staging→main` merge (`d9b7998`) auto-built + deployed prod (backend 00017→00018, scraper →00003, both `/health` 200). Merging `staging→main` now updates prod automatically; no more manual `gcloud run deploy`.
- ✅ **M1 — Gemini on Vertex AI in prod (2026-07-12).** Google bills Gemini two different ways and **GCP free credits do NOT cover the AI-Studio Developer API** (it has its own prepay plan — a fresh prod key 429'd with *"prepayment credits are depleted"* even with billing upgraded). **Vertex AI is a Cloud service, so the credits DO apply.** Prod now calls Gemini through Vertex with **service-account (ADC) auth and no API key at all** — which also satisfies the org's "use ADC" security default. Transport is env-flagged in `backend/services/genai_factory.py` (mirrored in `scraper/main.py`): `GOOGLE_GENAI_USE_VERTEXAI=true` → Vertex; unset → the API-key path staging still uses. Since Gemini is the dominant cost driver, this is what actually puts the credit to work. *Follow-up: staging joins Vertex in the platform-parity move.*
- 🔴 **M1 — Vertex-transport watch (added 2026-07-12).** Moving prod's Gemini to Vertex is a *runtime* change, not just a billing one — two incompatibilities already surfaced and were fixed: (a) **no File API** on Vertex (`client.files.upload` is Developer-API-only) → ingest now sends bytes **inline**, which imposes a **~15 MB per-file limit** (surfaced in the drop-zone UI); (b) **dynamic shared quota** → transient 429s on a multi-file ingest → **retry+backoff** in `gemini_client._generate`. **429 retry now covers every Gemini call** — all 7 backend sites via `genai_factory.generate_with_retry` (since `5681735`) **and** the scraper's last raw call (`01033c1`, 2026-07-17); the backoff was shortened + jittered (~0.5/1/2s, `a0c1fdc`) after cold-start 429s stacking past 45s caused the **Telegram-504** (now fixed — see scenario **C12**). **Still to watch:** Vertex's **safety-filter defaults differ from AI Studio's**, so a guest reply that passed before could now be blocked/empty; 429s under heavy real load may still outrun the retry (may need an ingest concurrency cap). Track as a QA sweep (see `_tests/scenarios.md` **C12** + section **N**).
- 🟡 **M2/M3 — Cost/token telemetry on the dashboard (requested 2026-07-16):** surface **approximate running cost per user / property / chat** in real time, so unit economics are visible before the monthly bill. Instrument the 7 `generate_with_retry` call sites (+ the raw `scraper/main.py:117`) to capture Vertex **token-usage metadata**, attribute to property / conversation / booking (the pseudonymized `learning_events` ledger is the precedent), and aggregate on the host dashboard. Complements the **FinOps/cost agent** (Track 7) and mitigates **R3 (runaway cost)**. Saved to agent memory (`project-cost-telemetry-dashboard`).
- 🟡 **M1 — Authorize the `supabase-prod` MCP read-only (ops enablement):** an interactive `/mcp` session to add prod Supabase as a **read-only** MCP (keep the destructive gate). Lets `env_parity.py` + schema/advisor checks run against **prod live** instead of the founder hand-pasting SQL — would have caught the 2026-07-16 prod RLS gap in the moment rather than a session later.
- 🟢 **M2 — Grounded-search "let me check…" interim ack (Option 3, from the Telegram-504 work):** stream a short holding message while the web-search 2nd pass runs, so a slow grounded reply never reads as dead air. The latency itself is already mitigated (shorter jittered backoff + keep-warm ping); this is pure UX polish on top. See scenario **C12**.
- **M1:** Self-serve signup + guided onboarding; harden error states.
- ✅ 🔴 **M1 — AI guardrails (keep simple):** shipped 2026-07-08 (`80d8ac6`) in `backend/services/guardrails.py` + `messages.py` + prompt hardening — per-conversation **rate limit** (20/hr · 100/day, env-tunable counters, not a quota engine), **high-stakes-field fallback** (server-side backstop: address/access codes/wifi/check-times answered only from confirmed Master-JSON data, else "let me confirm with your host" + escalation — **user-verified live on Bungalito**), prompt-injection defense + 2000-char input cap. Backed by index `idx_messages_conversation_created`. *No ML moderation pipeline.* **On prod since the flip (PR #3).**
- ✅ **M1 — Self-learning quality gate (2026-07-08, `33b955a`):** two-layer triage on the resolve loop so only genuinely reusable Q&A reaches the host's Accept/Discard queue (Layer 1 drops emergencies/hostility/financial/out-of-scope by `escalation_reason`; Layer 2 = summarizer reusability judgment). Every outcome recorded in the new **permanent pseudonymized `learning_events` ledger** (no guest name; property as UUID) — the durable dataset for the Track-6 eval set + product-gap insight. Also narrowed escalation scope so off-topic/nonsensical guest messages redirect instead of escalating. **On prod since the flip (PR #3).**
- ✅ **M2:** Telegram guest channel live (native port, `@AlfredHostW_bot`, live-tested end-to-end on staging 2026-07-05).
- ✅ **M1/M2 — Multimodal guest chat (2026-07-10 `90faaa9`, refined 2026-07-12).** Alfred now **sees photos and hears voice notes** on both web and Telegram: media is stored to `chat_media` (so the host sees/hears it too) and passed to Gemini as real image/audio parts, then answered in-thread. A **photo burst** (≥2 photos within a short window — env-tunable) escalates to the host, since several photos usually means "come look at this"; a lone photo or a voice note is ordinary conversation and does **not** escalate. Telegram albums are debounced by `media_group_id` so one album yields **one** reply and **one** transition notice, not one per photo.
- ✅ **M1/M2 — Channel isolation (Tier 1 shipped 2026-07-09, `368128a`, user-verified; on prod since the flip):** one unified conversation per booking; `conversations.active_channel` follows the guest so host replies + transition notices route only to the channel the guest is actually using. The unified web view is intentionally the **"main renter / Airbnb account-owner oversight" view** — the reputation-holder sees the whole thread across channels and can forward/relay to sub-guests. **Deferred to the WA/Airbnb multi-channel work:** optional per-channel filtering of a *sub-guest's* own view (tag each message with its channel) — a product decision, not a gap, since the account-owner oversight view is desirable.
- 🔨 **M1→M2 — WhatsApp live (BUILT + ON STAGING 2026-07-20; awaiting e2e + a prod number):** WA-first for the MX/LATAM beta — pulled forward ahead of beta because WA is the dominant channel in Mexico and it keeps the host's **personal number private** (guests talk to Alfred's number; no second SIM). **Shipped as designed:** one shared Alfred number, booking linking via a `wa.me` deep link, **Meta Cloud API direct**, built as a **port of the native Telegram integration** into `active_channel='whatsapp'` — same `webhook → Cloud Tasks → process → reply` shape, and `process_guest_message`/`burst_buffer`/guardrails/multimodal **reused unchanged**. New: `routers/whatsapp.py`, `services/whatsapp_client.py`, an additive migration, and `_tests/whatsapp_channel.py` (**49 offline tests**). **Deployed to staging rev 00006** on Meta's **test WABA**; webhook verified live (challenge echo, signature rejection, no Telegram regression).
  - **⚠️ Cost assumption has CHANGED — re-baseline before 2026-10-01.** Guest-initiated ("service") messages are free **only until 2026-10-01**, when Meta extends per-message billing to them (MX 2026: utility/auth ~$0.0085, marketing ~$0.0305). The 24h *rule* is unaffected; the **$0 guest chat** premise this was costed on is. Ties to **R3** and the cost-telemetry backlog item.
  - **⚠️ The 24h window is new failure surface, not just billing.** Outside it Meta refuses free-form sends (`131047`) — so a host answering an escalation next morning would otherwise get a silent non-delivery. Handled: `conversations.last_guest_inbound_at` + a `delivery` note surfaced as a dashboard warning. **Approved templates for out-of-window sends remain unbuilt** — the main known gap.
  - 🟡 **Verify the 24h-window warning also surfaces correctly on the Telegram host-escalation relay (queued 2026-09-23), once real guests exist.** `routers/telegram.py`'s `_handle_host_reply` now relays this same `delivery` warning when a host replies to a WhatsApp guest from Telegram (staging `9284bba`) — shipped on code-symmetry with the already-proven dashboard path, not live-reproduced, because staging has no real guest check-in/out data to naturally produce a closed 24h window. Confirm for real once onboarding brings in guests with genuine stay dates (or deliberately fake `conversations.last_guest_inbound_at` on a test conversation before then, if verification is wanted sooner).
  - **Remaining:** founder's Meta webhook config → **e2e on the test number** (only reaches 5 allowlisted recipients) → promote the 10 `wa-channel` QA rows → **prod schema SQL** → `staging→main`. **Prod needs the real +52 number**, blocked on Telnyx MX (manual "Request Numbers" form, not self-serve), plus a **second Meta App for prod** (one App = one webhook).
  - Unified conversation preserved; per-channel *sub-guest* view filtering still deferred (see channel-isolation note above).
- **M3:** V2 scale stack — Redis cache + BullMQ queues, Sentry + Axiom, Resend, PostHog.
- 🟡 **M3 — Evaluate alternative LLM providers for guest chat (queued 2026-09-10, founder request):** triggered by the 2026-09-10 incident — `gemini_client.py`'s per-file ingest calls silently stalled 100% of the time because the model had been deprecated and never migrated (missed in the 2026-09-08 migration pass); a second deprecated-model reference was found live in guest chat itself (`gemini_messenger.py`) during the same sweep. Ties to **R4** (vendor single point of failure) — its "accept for now" mitigation assumed Gemini deprecations would be rare/well-flagged; two incidents in under a week says otherwise. Explore a reliable open-source model (self-hosted or via a stable inference provider) or the best cheap-but-high-quality hosted alternative for the guest-chat path specifically — not a full multi-provider abstraction, just validate whether a second option is viable so a future Gemini deprecation can't silently break guest-facing chat with zero warning. Deliberately deferred to post-beta — not worth the distraction while M1/M2 hardening is still the priority.
- 🟡 **M2/M3 — Per-task model routing + eval harness (queued 2026-10-02, founder idea):** every Gemini call is hardcoded to `gemini-3.6-flash`; a task-specific model (chat, merge, ingest extraction, summarizer) may beat one-size-fits-all on quality, latency or cost. Phase 1 = an offline eval harness (`_tests/model_eval/`, 20–50 redacted real inputs per task, Gemini Flash-Lite/Flash/Pro first, spend-capped); Phase 2 = route per task via one config, with a client adapter only if a non-Gemini Model Garden model wins (needs per-model Enable, region check vs. GDPR decision D4, and loses Search grounding for chat); fine-tuning deferred until prompt/schema fixes are exhausted and labeled data exists. Widens the "alternative LLM providers for guest chat" item above (R4). Full plan: `_Context/Model_Routing_and_Eval_Plan_2026-10-02.md`. Not started — awaiting PROCEED + the 3 open decisions in the plan.
- 🟢 **M3 — Gemini context caching for guest chat, if volume ever justifies it (queued 2026-09-10, founder discussion):** `gemini_messenger.py`'s system prompt (~19.8K chars) + a property's `master_json` (~9-16K chars) are resent in full on every guest message — cheap today (~$0.06-0.08 per 10-turn conversation) but a real lever if daily conversation volume grows. **Explicit caching's per-hour storage fee makes it a poor fit for this app's traffic pattern** (bursty — a few guest messages/day per property, not continuous) — the storage cost would likely exceed what it saves. Worth re-evaluating only alongside real usage data at scale, and only if Gemini's caching model (or an alternative like implicit/automatic caching) fits a bursty pattern by then.
- 🔴 **M1 — Transactional email for beta (buy-not-build):** confirm what sends auth mail today (Supabase Auth?); wire the minimum set — welcome, password reset, guest-link delivery. Full Resend template suite stays V2/M3.
- 🟡 **M2 — Authenticate a real sending domain (updated 2026-10-01):** the host escalation-email fallback (a beta-tester report that a guest got no response for days because the host had no Telegram linked) now sends via **SendGrid with Single Sender Verification** (`alfred.bnb.host@gmail.com`, env `SENDGRID_API_KEY` + `EMAIL_FROM`; real delivery to a non-owner inbox confirmed 2026-10-01; set on staging and prod Cloud Run). It delivers to any host, so beta is unblocked — but a Gmail "from" address cannot be domain-authenticated, so mail may land in spam until the recipient marks it "not spam". **When the webapp gets its own domain:** authenticate it in SendGrid (SPF/DKIM), switch `EMAIL_FROM` to an address on it — no code change. (The earlier Resend sandbox attempt only delivered to its own account owner; Gmail SMTP from Cloud Run failed 5/5.)
- 🟡 **M2 — Host-recorded property walkthrough video (queued 2026-09-07, founder request):** let a host record a video per property narrating whatever they want — "in this cabinet you have the plates," "here's the coffee machine," "how to work the pool tools," etc. Distinct from Track 3's marketing/demo video — this is host-generated training/reference content, not a landing-page asset. Open questions for scoping: does it feed Alfred's knowledge base (transcribed/summarized into the Brain) or surface as a raw clip guests can watch, storage/size limits, recording UI (record-in-browser vs upload). Not scoped yet — deferred to its own session.
  - 🟡 **Added 2026-09-08:** prompt for this specifically *after* a property's initial ingest finishes ("want to go further? record a walkthrough video") — a natural upsell moment once the host has seen Alfred trained on the basics, not just a standalone feature.
- 🟡 **M1/M2 — Property training-completeness gauge (queued 2026-09-08, founder request):** a visible meter showing how "trained" a property is — e.g. WiFi info alone might read ~20%, adding check-in steps bumps it up, etc. Needs a defined rubric for what 100% means (which content categories/coverage count, and how they're weighted), plus a "Superpowered Alfred" tier for going beyond 100% (extra depth — automated-learning entries accepted? multiple file types? the walkthrough video above?). Open questions: is the score computed from simple presence/absence of the `kAlfredTrainingTips` categories (cheap, deterministic) or a semantic completeness judgment (an LLM call over `master_json`, costs more but more accurate); does it update live as files are added or only after each Ingest/Merge; where does it surface (property card, Knowledge tab, both). Not scoped yet — deferred to its own session.
- 🟡 **M1/M2 — Gemini Vision photo triage in scrape+ingest (queued 2026-09-07, founder request):** Airbnb listings can have 100+ photos; not all are the property itself (some are nearby attractions/neighborhood shots). Use Gemini's vision capability during scrape/ingest to first classify which photos are actually of the listed property, then extract master_json detail only from that relevant subset — instead of running extraction over every photo indiscriminately. Improves both training-data accuracy and ingest cost (fewer irrelevant images sent to Gemini). Touches `scraper/main.py`'s existing scrape pipeline. Not scoped yet — deferred to its own session.
- 🔴 **M1/M2 — Add Property bugs found during real beta testing (queued 2026-09-07, founder repro on staging):** two distinct bugs hit on one real multi-file add-property run, both undiagnosed — deferred to their own session, not fixed here.
  1. **Property name shows "Not specified in listing"** even though the pasted Airbnb URL opens a real, valid listing — `_parseOfficialName` in `add_property_screen.dart` regexes `**Property Name:**` out of `scraped_markdown`, so either the scraper never populated that field for this listing or the regex missed a formatting variant. Founder says this recurred ("same issue we had before") but no prior instance is written down anywhere searched (`CONTEXT.md`, `lessons.md`, `_tests/scenarios.md`) — **open question: ask the founder for specifics on the earlier occurrence** (which listing, when) before re-diagnosing from scratch, since there may be a pattern (e.g. listings missing a title field, or a non-English listing) worth reproducing deliberately.
  2. **Partial ingest timeout on a larger batch, property stuck at `Status: Ingesting` with no recovery path.** Repro: 11 screenshots ingested fine ("Done"), the last 3 screenshots + 1 PDF all show "Timeout — try again" in the per-file list, and the property itself is left sitting at `Status: Ingesting` in the UI with no retry action, no error state, nothing actionable — founder called this "very confusing, poor UX." Likely related to the known **`_startIngest`'s 90s SSE stream timeout** (`add_property_screen.dart`) and/or the documented Vertex 429/cold-start backoff behavior (see the Vertex-transport watch item above) — more files in one batch means more chances to outrun either. **Open questions:** should per-file ingest have its own retry independent of the other files in the batch; should a property that ends a run with any file still `queued`/`processing`/`timeout` ever be allowed to sit at `Ingesting` with no host-facing next step (retry button, partial-failure banner, etc.); is the 90s frontend timeout even the right layer to fix this at vs. backend-side batching/concurrency.
- ✅ 🟡 **M1 — Split Add Property into a Dev view and a User (beta) view — SHIPPED 2026-09-09, staging.** (queued 2026-09-07, founder request): the current Add Property screen exposes the full internal pipeline (separate `INGEST NOW`/`MERGE NOW` steps, the raw "Extracted Knowledge" markdown dump, the Master JSON viewer) — useful for debugging but "too many steps" and overwhelming for a real beta host, per the founder testing it live. Wants two modes: a **Developer view** keeping today's full pipeline visibility (for debugging exactly this kind of ingest failure), and a **User/Beta view** simplified to one **"Train Now"** action (Ingest+Merge collapsed behind a single button) plus conflict review only — no Extracted Knowledge, no Master JSON. Founder's own framing: "do you think that's too hard? I don't want to overcomplicate things." **Open questions:** how is dev vs. user mode gated (env flag, per-account flag, hidden toggle?); does "Train Now" become one new backend call or just one button triggering the existing two calls sequentially under the hood; does the simplified view still surface per-file ingest errors (e.g. the timeout bug above) in some form, or hide those too; how does this interact with the partial-failure/stuck-`Ingesting` bug above — a simplified view makes a stuck state even more opaque unless that's fixed first. Likely sequenced *after* the two bugs above, not before. Not scoped yet — deferred to its own session.
- ✅ 🟡 **M1 — Post-training walkthrough panel for the Overview/Files/Knowledge tabs — SHIPPED 2026-09-09, staging (Parts A/B/C).** (queued 2026-09-08, founder request): a docked, synced walkthrough (same panel pattern as the new Add Property one — highlight + auto-scroll to the real UI) that fires once a property's first training run completes, showing the host how to modify/retrain: add or delete files, correct a detail via Add New Knowledge, review Automated Learning suggestions, chat with the Knowledge Base to sanity-check answers. `guide.html`'s new "Property Enhancement" section is the quick-overview placeholder for this; founder explicitly wants the deeper, interactive version as a follow-up, not folded into this session's scope. **Open questions (resolved by the 2026-09-09 build):** trigger condition (first successful Merge only, or every property's first visit to its detail drawer); does it live inside `property_detail_drawer.dart` docked next to the drawer's tabs, matching the Add Property panel's docking approach; does it need its own dismiss-once-per-property state or can it reuse the "zero properties" style heuristic.
- 🟢 **M2 — Alfred mascot / persona (queued 2026-09-09, founder request, own mini-project):** a
  visual character for Alfred — floated during the post-training walkthrough design review as a way
  to make it clear *who* is narrating first-person walkthrough copy ("I've learned...", "I flag..."),
  rather than relying on plain text alone. Reference point raised: Microsoft Word's old Clippy
  assistant, as a shape to riff on, not to imitate directly. Deliberately scoped as its own
  standalone project, not part of the walkthrough work it was raised during — the walkthrough ships
  with a placeholder generic robot icon in the meantime. **Open questions:** static illustration vs.
  simple animated states (idle/talking/thinking); where it appears beyond the walkthrough (chat
  screens? loading states?); build vs. commission. Not scoped yet — deferred to its own session.
- ✅ 🟡 **M1 — Restructure `guide.html` — SHIPPED 2026-09-09, staging, as 4 tabs (Add Property /
  Property Enhancement / Guest Experience / FAQ)**, not the 3 sections originally planned below —
  the FAQ tab replaced a parked "AI assistant for host support" idea (founder decision: no-go).
  (queued 2026-09-09, founder request): the existing static Host Setup Guide predates this session's
  post-training walkthrough work and isn't organized to match it. Original plan, reorganize into three sections:
  (1) Getting Alfred live on a first property — the original Add Property walkthrough content;
  (2) Generating a Guest link — mirrors the new interactive Guest+ walkthrough (9 steps, including
  the live Autopilot/Intervene/escalation demo); (3) Settings/training review — mirrors the new
  post-training drawer walkthrough (5 steps: Files, Add Knowledge, Automated Learning, Ask the
  Knowledge Base). The wrap-up step of the Guest+ walkthrough now promises "the full tutorial's
  always in the Host Setup Guide" — this needs to exist for that promise to be true. Deliberately
  deferred, not built alongside the walkthrough panels themselves — same real screenshots/step-number
  style as the existing guide.
- 🟡 **M1/M2 — Revisit the "Update a Property" feature (queued 2026-09-09, founder request):** once
  a property is trained, what's the real workflow when its underlying Airbnb listing changes — new
  photos, a new house entry code, updated house rules? Today a host can always add fresh info via
  "Add New Knowledge" (Knowledge tab), but there's no clear path to *retract or correct* something
  already trained in — confirmed while building the Dev/User split: deleting a file in Edit Property
  removes it from storage and `file_fingerprints`, but does **not** strip its already-extracted
  content from `ingested_markdown`/`master_json` (`backend/routers/ingest.py`'s fingerprint check
  only skips *unchanged* files on re-ingest — it never removes content for files no longer present;
  the existing "knowledge database still contains data from removed files" warning in
  `edit_property_screen.dart` already flags this, it's just never been resolved). **Open questions:**
  should file deletion trigger the backend to actually strip that file's contribution before the next
  merge, instead of just updating fingerprints; should "Add New Knowledge" support corrections/
  deletions, not just additions; does a changed Airbnb listing (e.g. new photos) need a manual
  "re-scrape" action, or should a property periodically re-check itself against the live listing.
  Founder wants real beta-tester input first — what actually changes on a property over time in
  practice — before scoping this. Not scoped yet — deferred to its own session.
- 🟢 **M1/M3 — AI assistant for host support (queued 2026-09-08, founder tangent, not committed):** while reviewing the guide's closing line ("Questions along the way? Just ask") the founder mused that an actual in-app AI assistant answering host questions/walking them through issues live "would actually be cool and valuable" — explicitly floated as an idea, not a decision to build. Distinct from Alfred (which talks to guests) — this would be a host-facing support agent. This session's fix instead pointed the closing line at the existing feedback icon rather than building anything. **Open questions:** scope (FAQ bot vs. something that can actually see the host's own property state); would it reuse Alfred's existing Gemini/RAG plumbing or need its own; is this better served by a much simpler non-AI help-center/FAQ page first. Needs an explicit founder decision to move from idea to scoped work.

### Track 2 — Brand & Identity
*Objective:* one coherent HostWhisperer identity.
- ✅ **M0:** Name locked — Alfred = engine/assistant persona, HostWhisperer = public brand (resolved 2026-06-30).
- **M0:** Secure domain + handles for HostWhisperer (open — D1).
- **M1:** Finalize wordmark (**host** bold / *whisperer* light) + key/waves symbol; codify design tokens; apply to dashboard, guest app, landing.
- **M3:** Refresh for public surface.

### Track 3 — Marketing & Growth
*Objective:* strangers → waitlist → beta → paying hosts.
- **M1:** Landing page against the brief (§7); sharpen value prop; waitlist.
- **M2:** Beta testimonials / case studies; referral seeds.
- **M3:** Launch campaign, pricing page, SEO/content, paid acquisition tests.
- 🟡 **Foundation (do in M1, lightweight):** define **ICP** (property count, region, persona) and **North-Star metric + funnel** — one page each, not a research project.
- 🟡 **M1 — Demo / sandbox property:** a live "try Alfred without signup" example for the landing + prospects; doubles as a marketing asset.
- 🟡 **M2 — Lightweight beta analytics:** basic activation/funnel signal before PostHog (M3) lands.
- 🟢 **M1 — Social/meta polish:** OG tags, favicon, link-preview image for the landing.
- 🟢 **M2/M3 — Onboarding/demo video:** marketing + support in one.

### Track 4 — UX/UI & Mobile
*Objective:* effortless on the devices people actually use.
- 🔨 **M1 — Mobile optimization (host dashboard):** in progress — stopgap fixes shipped to `staging` 2026-07-07 (property cards unclipped + tappable Settings, app-bar account/profile menu, host chat dialog usable on mobile, Chat History routed to the fixed dialog, conversation pills no longer overlap the action row). Full mobile+web redesign against the brand still pending (Stitch session).
- ✅ **M1 — Host dashboard features (2026-07-07 evening, `96ce00a`; live on prod via the flip):** shipped a host **profile menu** (name/nickname/bio/avatar/email/# properties) + a **dashboard impact-stats strip** (Alfred replies, hours saved, autopilot rate, guests helped), an **escalation-gated resolve button**, and a **conversation archive lifecycle** (auto-archive once `guests.check_out` passes via `pg_cron`, manual archive, auto-reactivate on a new guest message). `check_in/check_out` added to `guests` as placeholders for the future **Channex.io** reservation feed. Founder uses these daily in prod.
- **M1:** Final UI pass (dashboard + guest app); guest-app mobile pass; onboarding UX.
- **M1 — Visual redesign to brand:** apply the canonical HostWhisperer look (deep-obsidian + AI-aurora ethereal glassmorphism) per `_Context/Alfred_core_description.md` + `_Context/Design inspo/Brand_ID_guidelines.md` — the shipped app still uses the older olive/sage palette. Kick off via Google Stitch.
  - **Sequencing decision (2026-07-13):** hold this and the Track 3 landing page until M0 hardening closes (Gate 2 e2e + `staging→main`) — no aesthetics work before the core platform is solid.
  - **Recommended workflow when picked back up:** lock one design system against the Brand_ID_guidelines first (three quick Stitch drafts reviewed 2026-07-13 spanned three different visual languages — dark glass, dark purple, light flat — none are locked yet; the dark directions track closer to the guide than the light one). Then reskin screen-by-screen behind existing functionality, validating each screen against `_tests/scenarios.md` so the redesign can't silently break behavior. Use Stitch for per-screen layout ideation; final implementation goes directly into the Flutter codebase to match existing components, not a raw Stitch export.
  - **Landing page (Track 3) shares this workflow but ships separately:** standalone build, decoupled from dashboard routing. Stitch only for quick direction/mood exploration; final production code (scroll-triggered video, motion, copy) built directly against the brief in §7 to clear a high polish bar — narrative before pixels (hero → host-burnout problem → Alfred as the fix → proof via hours-saved stats → CTA).
- ✅ **M1 — Web voice recorder (2026-07-15, `a1ab9bb`; founder-verified PASS desktop + phone).** The ~30% truncation took **three** attempts. `record_web` records through an AudioWorklet + a lossy JS resampler; attempts 1–2 (`d28cb44`, `72ba4c2`) fought the resampler's rate math — attempt 1 read the *output* device's rate, attempt 2 read the mic's (fixed desktop) but the **mobile AudioWorklet still dropped ~40%**. Attempt 3 **abandoned `record_web`** for the browser's native **`MediaRecorder`** (lossless everywhere), decoding the blob with the browser's own `decodeAudioData` and re-encoding mono 16-bit **WAV** (`_encodeWavMono16`) — no rate math, no device path. **UX shipped:** mic → glowing red **Stop** (in the mic's position) → **review** bar (discard / send), a live `m:ss` counter, a **60s cap** that stops into review, and a brief "Preparing…" decode state. Scenarios **M1/M2** passing. ⚠️ WAV is mandatory (Gemini rejects `webm`/mp4). `record_web` stays only for the host ingest widget.
- 🔨 **M1 — Branded transactional emails (founder request 2026-07-14):** the Supabase default "Confirm your email address" is generic and off-brand. Customize the Supabase auth email templates to the Alfred brand.
- 🔨 **M2 — Host voice notes (founder request 2026-07-13):** let the host reply to a guest with a voice message from the dashboard, mirroring the guest's existing voice capability.
- 🟡 **M1 — Host setup guide as a native in-app screen (queued 2026-09-07):** the host onboarding + Property Enhancement guide currently ships as a static `frontend/web/guide.html` page (linked from the dashboard's "?" app-bar icon) — deliberately shipped that way first for speed. Founder's stated "real" version is a native Flutter screen/route inside the app itself, matching in-app chrome/navigation. Convert once the content stabilizes.
- **M2:** Usability fixes from beta.
- **M3:** Polish.
- 🟢 **Open:** native iOS/Android apps (Flutter can) add an app-store track — **default web-only until demand proves it** (D9).
- 🟡 **M1 — Launch-language decision (D10):** if the ICP is Spanish/LATAM hosts, ship the UI in Spanish at launch — full multi-language stays V3.
- 🟢 **M1 — Accessibility pass:** basic a11y on the guest web app (contrast, labels, keyboard nav).

### Track 5 — Privacy, Security & Trust
*Objective:* legally and technically trustworthy before real data flows.
- **M0:** 🔴 Finalize ToS (`tos-draft.md` exists) — **include an AI-accuracy disclaimer** (R/R2).
- **M1:** 🔴 Privacy Policy; cookie taxonomy (functional/analytics/marketing) + consent banner wired to the real stack (only non-essential cookies post-consent); retention policy.
- 🔴 **GATE — before the real Mayordommo site is published or collects from the public (queued 2026-10-12, founder):** everything in `landing/site` (page, copy, waitlist, Aviso) is a **first main draft** and gets a deliberate second look first. Do not remove `noindex`, link a production domain, or flip the form to prod until every line is done:
  - [ ] **Aviso de privacidad** (`landing/site/aviso-de-privacidad.html`, version in `backend/routers/waitlist.py` `NOTICE_VERSION`): every `[POR DEFINIR]` filled (responsable name/razón social, domicilio, contact email for ARCO, retention period, confirm Supabase prod region `eu-central-1`); L1's note "aviso placeholders still open" must read **0**; remove the "Versión de trabajo" banner; bump `NOTICE_VERSION` with the final text.
  - [ ] **Attorney review** of the Aviso, the form's consent wording ("Solo usamos tu correo para avisarte de tu lugar"), the processor/transfer table (SendGrid US, Supabase/Google Cloud Frankfurt, Vercel) and the cookies statement; together with the Mayordommo trademark check. Decide the sender identity/domain (SPF/DKIM) at the same time.
  - [ ] **Revisit the whole draft with fresh eyes:** page copy read aloud by the founder (native Spanish, no em-dashes; "Piloto automático"/"En automático" and "Entrenar ahora" vocabulary becomes the glossary for the app's Spanish later), confirmation email + confirm/unsubscribe pages, every product claim re-checked against the code (the learning claim was already corrected to "propone guardar, tú decides").
  - [ ] **QA gates of the landing protocol:** contrast on glass, `impeccable` audit, Core Web Vitals, fonts self-hosted (the Google Fonts link is a preview shortcut; the Aviso says no tracking, so this must be true), real-device scrub, Safari/iOS, reduced motion + mobile, image weights; real-browser pass on the deployed URL (accents, video Range, form, notice link, log-in pill).
  - [ ] **Launch mechanics (explicit go only):** prod migrations 1 then 2, prod backend (SendGrid/`EMAIL_FROM`/`BACKEND_URL` env checked first per `MERGE_TO_MAIN_PROTOCOL.md`), flip `API`/`APP_URL` in the page to prod, verify with one real signup on prod.
- ✅ **M1 — Security review + storage hardening (2026-07-12, `14ed3c0`).** Ran the security review over the full staging diff and fixed what it found: removed the anon INSERT/SELECT policies on **`Property_assets`** (verified every touchpoint is host/`authenticated`), scoped the **`chat_media`** anon INSERT to the guest's *own* conversation folder (removing it would have broken guest uploads — tightened, not deleted), locked `host_avatars` writes to the host's own `{uid}/` folder, and added **host-token auth + ownership checks** on every host endpoint (the backend uses the service-role key, which bypasses RLS, so those endpoints must police themselves). Avatar upload is now brokered via `POST /api/host/avatar`. The hardened policy set is what `prod-schema.sql` reproduces on the new prod project.
- ✅ **M1:** Document data protection — as-built RLS / booking-JWT / soft-delete write-up at `_Context/RLS_and_data_protection.md` (2026-07-08, from live `pg_policies`); feeds the security review + Privacy Policy.
- **M2:** DPA / consent ops *if EU guests* (conditional — D4); basic incident-response runbook.
- **M3:** SLA, compliance hardening.
- 🔴 **M1 — Consent capture at signup:** a versioned ToS/Privacy "I agree" recorded per account (not just cookie consent).
- 🔴 **M1 — Sub-processor list:** enumerate PII processors (Gemini/Vertex, Supabase, Apify/Firecrawl, hosting) for the Privacy Policy.
- 🔴 **M1 — Cover the `learning_events` ledger (added 2026-07-08):** the self-learning triage now writes a **permanent** row per resolved escalation. It's pseudonymized (no guest name; property as UUID) but is the first durable guest-derived store — the Privacy Policy must disclose it, and D4 must set its lawful basis + retention. See `_Context/RLS_and_data_protection.md`.
- 🔨 **M1/M2 — Data-subject rights:** self-serve **account deletion is now built** (see below). **Data export is still open**, and a **GDPR erasure path for `learning_events`** does not exist — those rows survive account deletion with `property_id` intact (pseudonymized, but not erasable). Both are D4.
- ✅ **M1 — "Delete account" (2026-07-14, `59fd4d5`, rev 00016 — DEPLOYED, awaiting founder test on a throwaway).** Profile menu → typed **`DELETE`** confirmation → `POST /api/host/delete-account` (service-role; `_require_host_id`, no ownership check since the host *is* the token subject). Reuses `soft_delete_property` per property — which already pseudonymizes `guests.name` to **`Guest xxxxx`** — then archives every conversation, nulls `telegram_chat_id`, purges **all** `host_avatars/{uid}/` objects (public bucket, timestamped files), deletes `host_profiles`, and calls `auth.admin.delete_user` **last** (first admin-API use in the repo; a failure earlier leaves the host able to retry). **Conversations are KEPT, archived, anonymized** — property rows survive as tombstones because `guests`/`conversations` FK them with no ON DELETE, which is also what lets the transcripts be retained. Scenario **A7**. **Open decision (D4):** what "pseudonymized" means for the `learning_events` ledger — those rows are *not* scrubbed by this flow.
- ✅ **M1 — Guest cannot write to a deleted listing (2026-07-14, `02e728f` + `migrations/2026-07-14_*.sql`).** Closed a live gap: `guest-token` guarded the *web* link, but Telegram (no token) had none, and a guest's directly-inserted rows (web writes `messages` under the booking JWT, bypassing the backend) could append to a retained transcript. Now guarded both in `process_guest_message` (410 + localized notice, before the first write) and at the RLS layer via a `SECURITY DEFINER` liveness check. **Prod must run the migration by hand** (no MCP). Scenario **C9**.

### Track 6 — QA, Maintenance & Reliability
*Objective:* quality holds automatically as the system changes.
- ✅ **M0:** Run Layer 1 QA suite.
- ✅ **M0:** Uptime monitors live (UptimeRobot, prod + staging backend/scraper).
- ✅ **M0:** Promote pending-intake entries → `_tests/scenarios.md`. Queue cleared twice (47 rows 2026-07-14; 6 rows 2026-07-16→17, adding new section **N. Infrastructure, deploy & parity**). Currently empty; re-promote before each `staging→main` merge (standing workflow, not a one-off).
- 🟡 **M1 — Close the C9 Telegram leg:** verify a *Telegram* guest reads the localized "listing closed" notice when the host deletes the listing/account. The RLS write-block + the web leg are proven; only the Telegram closed-notice render is unverified. Does **not** gate a merge. See scenario **C9**.
- **M1:** Layer 2 Playwright; **dedicated QA agent** (§8); evolve `scenarios.md` into the spec-first QA matrix; error monitoring.
  - 🟡 **AI answer eval set (keep small):** ~20–30 fixed guest questions with expected-good answers; re-run on model changes to catch drift. Manual-to-start; this is distinct from UI QA. **Seed it from the `learning_events` ledger (added 2026-07-08)** — real escalations Alfred couldn't answer are the best eval cases; also mine it for systematic master_json gaps.
- **M2:** Beta monitoring + triage loop.
- **M3:** Regression suite; load test (200 concurrent, p95 < 5s).

### Track 7 — Agent Operations
*Objective:* Alfred-on-autopilot — agents run day-to-day, founder decides.
- ✅ **M0:** Operating model defined (hybrid — see §8).
- **M1:** Stand up **PM agent** + near-term supporting agents (§8).
- **M2:** Autopilot through beta; escalate genuine decisions.
- **M3:** Tune autonomy by what proved trustworthy.

### Track 8 — Business & Money *(new)*
*Objective:* get paid, stay legal and solvent — with the least machinery.
- 🔴 **M1 — Legal entity + tax/billing approach (decision, not a build).** Pick a structure for liability protection; choose the billing path. *Keep it simple: a **merchant-of-record** (Paddle / Lemon Squeezy) or **Stripe + Stripe Tax** handles VAT/sales-tax registration and remittance for you — do **not** build tax logic.*
- 🔴 **M1 — Unit-economics sketch.** One spreadsheet: per-property COGS (Gemini/Claude/Pinecone/Apify/Firecrawl/infra) vs price, so pricing covers margin. Back-of-envelope, not a model.
- 🟡 **M1 — Pricing decision** — tiers, free-trial vs freemium (D3).
- 🔴 **M3 — Billing live** via the chosen provider (dunning, refunds, invoices, proration are the *provider's* job — don't build).
- 🟡 **M3 — Insurance** (E&O + cyber) once there's revenue/users to justify it — not before.
- 🟢 **M3+ — Acceptable Use Policy + SLA** (template-based).
- *Note:* the closed beta (M2) can run **free** → billing isn't required until M3.

### Track 9 — Reliability & Continuity *(new)*
*Objective:* data is safe, outages are visible, and you're not a single point of failure.
- 🔴 **M0 — Verify backups + 2FA/secrets audit.** Confirm Supabase automated backups are on; enable **2FA on every vendor account** (Supabase/Render/Vercel/Pinecone/Apify/domain registrar); store creds + recovery codes in a password manager. *Nothing to build — just turn things on.*
- 🔴 **M1 — Test a restore once** (and document the steps); set up **email deliverability** (SPF/DKIM/DMARC on the domain) so transactional/marketing mail lands.
- 🟡 **M1 — Status page** — use a hosted/free one; don't build.
- 🟡 **M2 — Incident runbook + on-call alerting** — wire existing uptime monitors to push to your phone; one-page runbook, not a system.
- 🟢 **M3 — DR drill + SLA commitments.**

### Track 10 — Support & Help *(new)*
*Objective:* a stuck tester can reach you and help themselves — without you living in your inbox.
- 🔴 **M1 — Support channel:** a `help@` inbox (or shared) + a one-page FAQ. The bar for beta, not a helpdesk.
- ✅ 🟡 **M1 — In-app feedback / bug capture:** shipped 2026-07-05 (`feedback_dialog.dart` → `feedback` table, RLS insert-only for hosts). Dashboard-side "Feedback" review card is a scoped-but-unbuilt follow-up.
- 🟡 **M2 — Beta support triage:** the Support-triage agent (§8) works this queue; you handle real decisions.
- 🟢 **M3 — Help center / knowledge base + onboarding content.**

---

## 7. Marketing principles brief (Evolutionary Marketing + Neuromarketing)

> A starting brief the landing-page work (Track 3, M1) builds against. **Basics now; deepen with research before execution.**

**Evolutionary Marketing — core idea:** speak to deep, evolved drivers, not features. For premium STR owners: **status** (run a high-end operation effortlessly), **time/resource conservation** (reclaim hours), **risk/loss aversion** (never miss a message or a review), **tribe/belonging** (join smart operators). Frame the product as restoring *freedom and time*.

**Neuromarketing — principles to apply on the landing page:**
- **Cognitive ease / low friction** — negative space, one clear action per view.
- **Loss aversion framing** — dramatize the status-quo cost (missed messages, 2am pings, bad reviews) before relief.
- **Social proof** — beta testimonials, property counts, trust signals (M2 feeds this).
- **Anchoring** — pricing against the value of time saved / a property manager's fee.
- **Visual processing & gaze cueing** — serene, decluttered hero imagery; directional cues to the CTA.
- **Authority & calm** — the "Invisible Proxy" voice: serene assurance.

**To research before building:**
1. Evidence-based Neuromarketing landing patterns (CTA placement, contrast, hierarchy, scroll depth).
2. Evolutionary-driver messaging tested in B2B SaaS / proptech.
3. Competitor teardown (Hospitable, Besty, HostAI, etc.) — positioning gaps.
4. STR host willingness-to-pay / pricing anchors.

---

## 8. Operating model (autopilot)

**Goal:** the platform runs mostly on automatic; the founder steers and decides.

### Permanent PM agent — hybrid (scheduled + event-driven)
- **Scheduled:** daily check + weekly roadmap review — updates cell status, reports progress, surfaces blockers, proposes next actions.
- **Event-driven:** reacts to errors, founder feedback, PR merges, failed deploys, QA failures — acts or escalates.
- **Escalates for:** architectural decisions, spend, brand/positioning, anything in the registers (§9–§10).

### Supporting agents

| Agent | Trigger model | Tier · sequence | Responsibility |
|---|---|---|---|
| **QA agent** | Hybrid, event-primary | 🔴 M1 | Pre-merge gate: run Layer 1 on every `staging→main` PR, **block on failure**. Nightly/weekly full Layer 2 Playwright regression + report (catches Supabase realtime/free-tier + cold-start drift). On-demand too. |
| **Release / deploy agent** | Event-driven | 🟡 M1 | Verified deploys (Render/Vercel/Cloud Run), confirm health, handle the Vercel manual-redeploy quirk, report status. |
| **Support-triage agent** | Event-driven | 🟡 M1–M2 | Watch escalations + beta feedback; classify, draft responses, route real issues to founder/PM agent. |
| **FinOps / cost agent** | Scheduled daily + anomaly | 🔴 near-term | Watch API + infra spend, attribute cost per tenant, alert on runaway *before the bill does*. Protects margin (R/R3). |
| **AI-quality / eval agent** | Scheduled + on model change | 🟡 near-term | Run the eval set, score answer quality, catch drift when Gemini/Claude update (R/R2). |
| **Incident / on-call agent** | Event-driven | 🟡 near-term | First responder to outages: run diagnostics, draft status-page update, page founder only if it can't self-resolve. |
| **Security / dependency agent** | Scheduled + on PR | 🟡 around beta | Dependency vulns, secret-leak scans, RLS-regression checks, periodic security-review. |
| **Customer-success / onboarding agent** | Event + scheduled | 🟡 around beta | Detect stuck onboarding (property never trained), nudge hosts, health-check tenants. |
| **Analytics / insights agent** | Scheduled weekly | 🟢 post-beta | Metrics digest, funnel + churn-signal surfacing. |
| **Growth / content agent** | Scheduled | 🟢 post-beta | Draft SEO/content/build-in-public, competitor monitoring, waitlist nurture. |
| **Compliance-watch agent** | Scheduled | 🟢 later | Monitor Airbnb ToS changes, GDPR/EU AI Act, platform-policy shifts (R/R1). |

**Build order (don't build all at once):** near-term = **PM, QA, FinOps, AI-quality, Incident** (protect money, trust, uptime). Around beta = Release, Support-triage, Security, Customer-success. Later = Analytics, Growth, Compliance-watch.
> **Over-engineering guard:** add an agent only when the *manual* version of its job becomes a recurring drag. Each agent is a prompt + a trigger, not a microservice.

---

## 9. Strategic risk register

| # | Risk | Severity | Lean mitigation | Tier |
|---|---|---|---|---|
| R1 | **Airbnb platform dependency / ToS** — scraping listings + moving guests off-platform ("Trojan Horse") could violate policy; Airbnb could detect & block. | **High / existential** | Keep a low profile; treat **Channex/OTA (V3) as the legitimate path**; hold a written "if Airbnb blocks us" thesis; don't over-invest in fragile scraping. Compliance-watch agent monitors policy. | 🔴 acknowledge now |
| R2 | **AI gives wrong/harmful answer** (wrong code, checkout, address). | High | ToS accuracy disclaimer + high-stakes-field fallback (Track 1) + eval set (Track 6). | 🔴 |
| R3 | **Runaway AI cost / abuse** — a spammer runs up your bill. | Med–High | Per-tenant rate limit (Track 1) + FinOps agent alerts. | 🔴 |
| R4 | **Vendor single points of failure** — Gemini/Pinecone/Render/Apify/Firecrawl. | Med | Document dependencies; **accept for now** — don't build a multi-vendor abstraction prematurely; revisit if one proves unreliable. | 🟡 |
| R5 | **Founder unavailability (bus factor)** — 24/7 service, one person. | Med | Runbooks + autopilot agents + recovery codes stored safely. | 🟡 |
| R6 | **Competition** (Hospitable, Besty, HostAI). | Med | Clear ICP + differentiation (self-learning loop, Spanish/LATAM focus). | 🟡 |

---

## 10. Open decisions / blockers register

| # | Decision / blocker | Gates | Status |
|---|---|---|---|
| D1 | Product name + domain + handles | Brand, landing, email | **Decided 2026-12-07: Larium (platform) + James (butler).** Colours, logo mark (lit doorway, no letters) and type stay; only the wordmark text and copy change. Domain + attorney check still open. |
| D2 | WhatsApp channel path | Beta channel (pulled to WA-first) | ✅ **DECIDED + BUILT 2026-07-20** — **shared Alfred number + Meta Cloud API direct** (no BSP; Telnyx is the **number vendor only**). Channel built as a port of the native Telegram channel and **deployed to staging (rev 00006)**, running on Meta's **test WABA**; 49 offline tests pass. Full Business Verification **deferred** (unverified WABA fine for beta). **Remaining:** founder's Meta webhook config → e2e → the real **+52** number for prod (blocked on Telnyx MX, which needs their manual "Request Numbers" form). Second Meta App for prod when that number lands. |
| D3 | Pricing model + free-trial vs freemium | M3 monetization; beta→paid | Open |
| D4 | EU guests / GDPR scope (drives DPA, consent ops, cookie law) | Privacy M1/M2 | ✅ **Decided 2026-12-03** — GDPR applies (the operator is a German Kleinunternehmer, an EU business), plus Mexico's LFPDPPP for the Mexican beta. `learning_events` lawful basis + retention still to set in the privacy policy (§0 B4). |
| D5 | Tracking/analytics stack confirmation (PostHog + landing analytics) | Cookie taxonomy, consent banner | Open |
| D6 | Cost & burn tracking (AI + infra scale with usage) | Sustainability; FinOps agent | Watch |
| D7 | DB reset execution window before beta | M0 exit → M2 | ✅ **Resolved 2026-07-12 — split, not wipe.** Prod got a brand-new empty Supabase project instead of wiping the shared one, so no destructive reset is needed and no window is required. `_Context/plans/db-reset-runbook.md` is **retired for prod**. |
| D8 | **Legal entity + billing path** (MoR vs Stripe+Stripe Tax) | Track 8; M3 billing | Open |
| D9 | Native mobile apps vs web-only | M1/M3 UX scope | Open — **default web-only** |
| D10 | Launch language (Spanish/LATAM-first vs English-first) | M1 UX scope, marketing copy, ICP | ✅ **Decided 2026-12-03** — Spanish + English at launch, user-selectable; i18n built so DE/IT/NL/PT can be added later without rework. |

---

## 11. Horizon — V3

Parked; detail when M3 is in sight.
- **OTA / channel-manager integration (Channex.io)** — sync to Airbnb / Booking / VRBO through one layer instead of per-platform APIs. *Also the legitimate de-risk for R1.*
- **Dynamic pricing with a heat-map view** — recommended nightly pricing across dates/properties as a visual heat map.
- **Financial overview (per property)** — a simple, non-official rollup for the host: income minus taxes, cleaning fee, Airbnb fee, etc. Not accounting-grade, just a general picture. Start simple (basic subtraction from numbers already available or host-entered); more robust reporting later if it proves valuable. Founder-flagged 2026-09-22.
- Cleaning-schedule automation, multi-language expansion (candidates).
- **Cross-model-family ensemble check for hallucination reduction** — during the 2026-09-29
  ingestion/merge grounding work, considered adding a second model to cross-check high-risk
  extractions (photos, ambiguous facts). Rejected for now: OpenRouter/a second vendor breaks the
  single-provider preference; same-family Gemini Flash+Pro ensembling gives a weaker signal (shared
  blind spots). **Claude 3.5 Sonnet is available natively on Vertex AI Model Garden** — this would
  give genuine cross-model-family diversity while staying entirely on Google/Vertex infra,
  satisfying both constraints at once. Not started or scoped — noted here for whenever hallucination
  rate needs a second line of defense beyond the prompt-grounding + self-critique-pass approach
  shipped this session.

---

*Founder-facing source of truth. The PM agent keeps cell status current. Update exit criteria as scope firms up.*
