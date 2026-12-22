# Session Queue

The founder's active, near-term list — what to actually tackle over the next several
sessions, in roughly the order below. Separate from `ROADMAP.md` on purpose: that
document holds everything, "eventually"; this one exists so specific asks don't get
lost among it. Add to this file (not just `ROADMAP.md`) whenever the founder says
"add this to the queue."

**Format:** one line per item, done items struck through with the date, not deleted
(so there's a record of what came off the queue and when). Full rationale/detail for
an item usually lives in `ROADMAP.md` or `CONTEXT.md` — this file stays short by design.

---

## Open

- [ ] 🟡 **Add a home: files can land in the wrong home's folder after a refused link** (found 2026-12-22, by reading
      the code). `/api/ingest` moves the uploaded files into the same-name home before the insert that can fail
      (link already used by another of the host's homes). If the host then also changes the nickname, those files
      stay in the first home's folder and its next training would read them. Rare: needs an existing home's name
      and a third home's link together. Likely fix: save the row first, move the files after; check what happens
      when the move then fails.
      touches: `backend/routers/ingest.py`

- [ ] 🔴 **Re-training wipes what the host told Sebastian by hand** (found by restyle R4, 2026-12-21; first fix after
      the restyle, founder). `/ingest/add-knowledge` (`routers/ingest.py:236-278`) writes only into `master_json`, and a
      re-train rebuilds `master_json` from listing + files + photos only (`run_merge_and_save`), so hand-added facts
      are likely lost (read in code, not yet run: prove it first with a real re-train on a staging test home).
      Same path from "Fix link" / "Change link" on a trained home (`run_retry_scrape` re-merges), and since `d699caa`
      also on older homes, which used to be refused: must be in before the merge to prod.
      Founder's fix: keep the hand-added facts in their own store, and when the host re-trains, ask: keep what you
      told Sebastian, or start from scratch. Keep = re-apply them after the merge. Lives on the re-train screen
      (R8's look). FIX_VERIFY.
      **2026-12-22: proven real (the old Wi-Fi password came back, answers were asked again), backend fix built:**
      everything told or answered from now on is kept in `properties.host_told` and wins in every training. No
      recovery of older facts and no notice for old homes (founder: one active beta tester, keep it simple). PROD
      needs `migrations/2026-12-22_property_host_told.sql` BEFORE the backend. No "start from scratch" button
      (founder, 2026-12-22): deleting the home is the way to start over.
      touches: `backend/routers/ingest.py`, `backend/services/gemini_merge_resolve.py`, `frontend/lib/screens/edit_property_screen.dart`
- [ ] 🟠 **Guest link: new share message, short link, host picks the message** (founder, 2026-12-21, from the phone
      check; one small step right after restyle round 2). (1) Message = option A, "asistente", never "concierge":
      ES "¡Hola {nombre}! Te presento a Sebastián, mi asistente. Está disponible a cualquier hora para lo que
      necesites durante tu estancia: llegada, wifi, recomendaciones… Escríbele aquí: {link}" + quiet line "Solo envía
      el mensaje que aparece al abrirlo."; EN "Hi {name}! Meet Sebastian, my assistant. He's available any time for
      anything you need during your stay: check-in, Wi-Fi, local tips… Message him here: {link}" + "Just send the
      message that appears when it opens." (2) Short link on our own domain that opens wa.me with the prefilled
      "Hola Sebastián, mi reserva es {booking_id}" (a static redirect page needs no lookup: the booking id is in the
      path), with Larium/Sebastián preview tags instead of WhatsApp's generic card; booking ids carry the whole home
      name, so check whether shorter new ids are worth it. (3) First time a host creates a link, the sheet shows the
      message and asks "¿Te gusta este mensaje?" with "Cambiar" (other style or own text), saved per host.
      touches: `frontend/lib/widgets/guest_links.dart`, `frontend/lib/utils/guest_link_sheet.dart`, `backend/routers/messages.py`
- [ ] 🟠 **"Ask Sebastian a question" offers what it can't do, and its answers are too long** (founder, 2026-12-20,
      Knowledge tab on staging; kept out of the restyle on purpose). It said "tell me the maximum number of pets and
      I'll add it to the records"; the host told it, it said "noted", and after reopening the panel it didn't know:
      this box only reads, nothing it is told is saved. Cause: `query_knowledge_base`'s prompt never says it is
      read-only, and its step 4 invites the host to add things. Fix: (1) the prompt says it cannot save or change
      anything and never claims or offers to; missing, new or changed info -> point the host to the "Tell Sebastian
      something new" box at the top of the same tab; a host who states a fact gets the same pointer; (2) short
      answers: 1-3 sentences, plain text, no headings, dividers or closing offers (it showed "----" and "**" raw).
      FIX_VERIFY with real questions in ES + EN, including "the maximum is 2 pets" as a statement.
      touches: `backend/services/gemini_client.py`, `frontend/lib/widgets/property_detail_drawer.dart`
- [ ] 🟢 **Screen reader + Esc in the Profile windows** (found in restyle round 1, 2026-12-20): when a focused button
      disappears after use, focus drops to the page body and Esc no longer closes the window. R7's sheet already moves
      focus to the next button; do the same where a Profile row swaps its button.
      touches: `frontend/lib/widgets/profile/telegram_row.dart`, `frontend/lib/widgets/profile/email_row.dart`
- [ ] 🟢 **Properties row on desktop: the hover lights only the top part** (2026-12-20), not the line with the buttons,
      although the whole row opens the details.
      touches: `frontend/lib/widgets/property_row.dart`
- [ ] 🟢 **Guest chat: quick-question buttons** (founder, 2026-12-18, from the Stitch guest chat): three tappable
      chips under James's welcome ("¿Cuál es el WiFi?", "¿A qué hora es la salida?", "¿Dónde estaciono?") that send
      the question. Kept out of the restyle on purpose; add after it ships. Ideally only for topics this home has.
      touches: `frontend/lib/screens/chat_screen.dart`
- [ ] 🟡 **Escalation alert shows empty quotes for a caption-less photo burst** (found reading code during B2,
      2026-12-17, not reproduced): `messages.py` ~L981 passes the empty guest text to `_notify_host_escalation`, so
      Telegram/email/push show “” as the guest's message. Fix: show "[N images]" (as the media path ~L433 does).
      touches: `backend/routers/messages.py`
- [ ] 🟡 **Pin the Flutter version in the Vercel build** (found during B2, 2026-12-17): `vercel-build.sh` L7 clones
      whatever `stable` is that day (3.50.3 on 2026-12-17; local 3.41.6), so a Flutter release can break a deploy
      or change behaviour unseen. Pin to a tested version (`-b <tag>`) and match local.
      touches: `vercel-build.sh`
- [ ] 🟡 **Manage files: three fixes before/after a retrain** (founder, 2026-12-10, found during B12 on staging):
      (1) once a new file is added, show the Retrain button at the bottom of the list too, not only at the top;
      (2) hide "Alfred is up to date with your latest files." while an added file is still untrained;
      (3) a file added but not yet trained (Queued) can be removed before training or retraining, not only after
      it is trained. FIX_VERIFY + a Playwright scenario (extend B12).
      touches: `frontend/lib/screens/edit_property_screen.dart`, `frontend/lib/widgets/drop_zone.dart`
- [x] ~~🟠 **Password managers don't offer to save the login**~~ — **shipped 2026-12-10** (`70796da`, merged to
      prod in PR #13 `a7628ca`; A10 passing on staging). Founder still to confirm the real save prompt on Android
      and a PC. (founder, 2026-12-10, Android + PC): confirmed cause:
      no `AutofillGroup`/`autofillHints` anywhere in `frontend/lib`, so Flutter web never exposes the sign-in
      fields to the browser as a login form. Fix: wrap email + password in `AutofillGroup`, hints `email` /
      `password` (`newPassword` on sign-up), call `TextInput.finishAutofillContext()` after a successful sign-in.
      Small fix (main session, FIX_VERIFY): Playwright checks the page exposes `autocomplete` username/password
      inputs; the real save prompt only the founder can confirm (Android Chrome + PC). After the merge.
      touches: `frontend/lib/screens/auth_screen.dart`
- [ ] 🟠 **Automatic retry of the photo sort after a time-limit skip** (founder, 2026-12-10): since `2a544e1`
      a stalled Gemini photo step (45 s cap) makes that training skip photo sorting: the property trains but has
      no curated photos (no per-room photo descriptions for Alfred, main photo falls back), and nothing retries
      unless the host retrains. Build: when the scraper reports the photo step was skipped, the backend
      schedules a photo-only retry a few minutes later (Cloud Task; no new scrape, reuses the scraped markdown),
      writes the result only if the property's `ingest_run_id` is unchanged (never overwrite a newer retrain),
      at most 1-2 attempts, Sentry on final failure; nothing for the host to do. Needs a scraper flag in the
      /scrape response + a photo-only scraper endpoint (or reuse /scrape's triage functions). FIX_VERIFY, offline
      stalled-call test + a staging run. After the next merge.
      touches: `scraper/main.py`, `backend/routers/ingest_worker.py`, `backend/services/task_queue.py`, `backend/services/supabase_client.py`
- [ ] 🟡 **Phone chat view shrinks to a sliver while replying** (founder, 2026-12-10, post-merge): not urgent;
      for the pre-launch UI overhaul.
      touches: `frontend/lib/screens/chat_live_screen.dart`, `frontend/lib/widgets/chat_live_dialog.dart`
- [ ] 🟡 **Edit Property can't save text fields on their own** (found 2026-12-10, guest-name work): "Property
      Name" only goes out with Train Now; the new guest-facing name saves with its own direct update.
      Also: the long Airbnb URL runs off the screen there (old).
      touches: `frontend/lib/screens/edit_property_screen.dart`
- [ ] 🟡 **Merge step never gets the nickname** (found 2026-12-10): `get_property_for_merge` doesn't select
      `name`, so the ingest worker's merge runs without it (grounding/nickname guards get "").
      touches: `backend/services/supabase_client.py`, `backend/routers/ingest_worker.py`
- [ ] 🟡 **T2 "writing dots show while Alfred is active" (dark) fails** (2026-12-10): also fails on deployed
      staging without the guest-link changes; guess: the 30 s purple window ends before the check reads it.
      touches: `_tests/runner/scenarios/t2.ts`
- [ ] 🟡 **C15 test regex too wide** (2026-12-10): a reply "You can also contact the guardhouse at …" counted
      as a claim; flaked once, passed on rerun.
      touches: `_tests/runner/scenarios/c15.ts`
- [ ] 🟡 **Emptied guest-facing name: "Saved. Guests see this name from now on." under an empty box**
      (approved copy; could say guests now see the Airbnb title). Plus the help guide still shows the old
      "Nickname" label (`frontend/web/guide.html:519` + screenshot): fold into the help-guide item below.
      touches: `frontend/lib/screens/edit_property_screen.dart`, `frontend/lib/widgets/training_result_dialogs.dart`, `frontend/web/guide.html`

- [x] ~~🟠 **Scraper photo check has no time limit**~~ — DONE 2026-12-10 (`2a544e1`): 45 s caps per photo phase
      in a thread + SDK request timeout; B1 PASS on staging scraper rev 00014.
- [x] ~~🟠 **"Name guests see" field**~~ — DONE 2026-12-10 on staging (`properties.guest_facing_name`, G10); prod
      migration before the next merge.
- [x] ~~🔴 **Alfred claimed it alerted "emergency contacts"; silent on danger while with the host**~~ — DONE
      2026-12-08 on staging (bbd8fdf, backend rev 00062): fixed 911 line + local numbers from the home's data,
      only the host claimed, host phone hidden from the model. Open: founder's real-phone Telegram/WhatsApp
      gas test. Plan: _Context/FIX_FOLLOWUPS_PLAN_2026-12-08.md.
- [x] ~~🟠 **Host's failed reply is lost**~~ — DONE 2026-12-08 (bbd8fdf): bubble stays with "Not sent · Tap to retry".
- [x] ~~🟡 **Chat messages invisible to screen readers**~~ — DONE 2026-12-08 (bbd8fdf), guest + both host chats.
- [ ] 🟡 **Emergency wording leftovers** (after bf37d68, probe 2026-12-08): rarely skips the gas-valve step;
      one "Recommend closing the valve" grammar slip; a host note saying "immediately" is passed on verbatim;
      German gas not caught by the phrase check; the web-search second prompt's SAFETY lacks the "incendio =
      big fire" and "never water" lines (not seen failing, not tested alone).
      touches: backend/services/gemini_messenger.py, backend/services/emergency.py
- [x] ~~🟡 **Dashboard live updates rely on the 10 s poll**~~ — DONE on staging 2026-12-08 (founder CONFIRM):
      `migrations/2026-12-08_realtime_dashboard_tables.sql`, C16 passing; PROD at the merge. (found 2026-12-08, verified on staging): the
      `supabase_realtime` publication holds only `messages`, so `conversations`/`properties` changes (a chat
      turning red, a new chat) reach the dashboard only on its poll. Decide whether to add the two tables
      (RLS check first; staging then prod at a merge).
      touches: migrations/, frontend/lib/state/dashboard_data.dart, frontend/lib/screens/app_shell.dart
- [x] ~~🔴 **Gas alert is too intense; first step should be "check the stove"**~~ — DONE 2026-12-08 on staging
      (bf37d68, backend rev 00064-mmz), plus fire/trapped/intruder advice after Protección Civil. (founder, 2026-12-08, after
      testing on staging). Most gas smells are a burner left on without a flame, which the guest can fix
      themselves. Founder approved 2026-12-08; handoff `_Context/HANDOFF_FIX_GAS_TONE.md`:
      (1) for gas, Alfred's reply leads with the practical check: is a burner on without a flame → turn it
      off; open windows; no switches or flames; if the smell is strong or stays, leave and call 911 from
      outside (+ local numbers);
      (2) the fixed safety line only when Alfred will NOT answer (chat with host, model down, rate-limited,
      not trained), not stacked on Alfred's own reply;
      (3) calmer, danger-specific wording for the fixed line (gas version carries the stove check).
      FIX_VERIFY, real-model probe re-run, C15 updated. Fresh step session.
      touches: backend/services/emergency.py, backend/routers/messages.py, backend/services/gemini_messenger.py
- [ ] 🟡 **Alert UI + "Alfred is active" pill indicator**: moved into B3 (`_Context/HANDOFF_B3_BRAND_THEME.md`).
      touches: frontend/lib/widgets/property_card.dart, frontend/lib/widgets/property_detail_drawer.dart
- [ ] 🟡 **Should Alfred pass on medicine instructions from the host's notes?** (found 2026-12-08: scorpion
      sting → "take a tablet from the kit"). Now: 911/clinic first, then quotes the note as the host's, never
      its own advice (founder approved). Revisit with real hosts if the notes themselves are risky.
      touches: backend/services/gemini_messenger.py

- [ ] 🟡 **Brevo email leftovers** (prod works: key set at the 2026-12-09 merge, founder alert email PASS
      2026-12-16; SendGrid's 60-day trial had ended). Left: (1) delete `brevo_key.txt` from the Desktop if still there;
      (2) privacy notice still names SendGrid (`landing/site/aviso-de-privacidad.html` + `NOTICE_VERSION`), fix
      before the landing goes live; (3) a Gmail sender shows as @*.brevosend.com until a domain is authenticated;
      (4) the key expires after 90 days unused (and on its expiry date, if one was set), and Brevo may switch on
      IP blocking by itself; (5) a failed alert email is still only a log line.
      touches: `backend/services/email_client.py`
- [x] ~~🔴 **Host escalation alerts don't say which guest** (founder, 2026-12-04)~~ — DONE 2026-12-07
      (staging backend): name + property lead the Telegram alert, email and subject, plus stay dates;
      guarded by `_tests/host_alert.py`. Real email delivery not verified (see the SendGrid item).
- [x] ~~🔴 **Host Live Chat is unusable on mobile** (founder screenshot 2026-12-04)~~ — DONE 2026-12-04
      (`9792133`, staging): phone layout for `/chat-live`, reply box under the conversation, Stay in the
      header, range calendar; guarded by P14.
- [ ] 🟡 **Unconfirmed: an open live chat may not follow a mode change made elsewhere** (seen 2026-12-04
      while building P14): flipping `conversations.mode` over REST did not update an already-open
      `/chat-live` page within 2.5 s (the page's own toggle works). Check whether a Telegram "take over" /
      resolve reaches an open dashboard chat; if not, look at the realtime subscription on `conversations`.
      touches: `frontend/lib/screens/chat_live_screen.dart`, `frontend/lib/widgets/chat_live_dialog.dart`
- [ ] 🟡 **"Phone alerts" label is wrong on a computer** (founder, 2026-12-07): the switch is per device
      and works on PCs too. Rename the section, its help title ("How phone alerts work") and help lines
      to a device-neutral name: founder suggested "Device alerts"; Claude suggests "Alerts on this device".
      Pick in the C1 profile-screen preview (Spanish wording in C2). Copy only, no behaviour change.
      **+ PC bug (founder, 2026-12-10, prod, Brave on PC):** the switch shows "Couldn't turn on phone alerts" though
      alerts work (one arrived from an escalation test). Prod logs 18:24-18:25 UTC: one enable went through
      (unsubscribe, subscribe 200, test sent); later tries fetched `/api/push/public-key` and never POSTed
      `/subscribe`, so the browser-side step fails (service worker register or `pushManager.subscribe`). Unconfirmed
      guesses: the switch reads "off" while a subscription exists, and/or Brave's push setting ("Use Google services
      for push messaging"). Reproduce in Brave first; show a clear browser-specific message if it's the setting.
      **ROOT CAUSE CONFIRMED 2026-12-18** (founder, staging): Brave blocks `pushManager.subscribe` while its
      "Use Google services for push messaging" setting is off (Brave's default). Turning it on + restarting
      Brave fixed it. Staging logs: 8 `GET /public-key`, no `POST /subscribe`. No server change needed.
      **Fix (for the C1 profile restyle session):** (1) in `_subscribeAndSave`, catch the `subscribe` failure
      on its own and tell the caller whether `navigator.brave` exists; (2) new `_PushState` (e.g. `braveBlocked`)
      showing: open `brave://settings/privacy` → turn on "Use Google services for push messaging" → fully close
      and reopen Brave, then try again (keep the switch usable; a web page can't open `brave://` links,
      so show the address as text with a Copy button); (3) other browsers failing at that same step:
      "This browser couldn't turn on alerts — try Chrome or Edge" instead of "check your connection";
      (4) "Chrome is asking for permission" and the help lines say "Chrome" — make them "your browser".
      New strings go in the ARB files. Verify: new Playwright scenario that stubs `navigator.brave` +
      a rejecting `pushManager.subscribe` and expects the Brave note; rerun p15 for the normal path.
      **BRAVE PART + LABEL RENAME DONE 2026-12-18 (step F1, on staging in `83bcc82`):** `_subscribeAndSave` throws
      `PushSubscribeBlocked(isBrave)` only when `pushManager.subscribe` rejects; new states `braveBlocked` (3 steps + Copy
      address) and `browserBlocked` ("use another browser, such as Chrome or Edge"); the whole device-alerts section is now "Alerts on this device"
      in en + es (ARB keys `push*`). Verified by new P17 + P15 on deployed staging. Founder check in real Brave on a PC: PASS 2026-12-18.
      touches: `frontend/lib/widgets/profile_dialog.dart`, `frontend/lib/services/push_notification_service.dart`, `_tests/runner/scenarios/p15.ts`, `_tests/runner/scenarios/p17.ts`
- [ ] 🟢 **P14: stale picture-check text** (2026-12-18, R0 review): the shared `header` text fixes the home name and
      "12-14 Dec", but the screen shows the live stay dates, so the automatic judge can fail a correct screen. Build the
      text from the DB home name and the dates the test sets, as P11 now does for the name. Test-only, app is fine.
      touches: `_tests/runner/scenarios/p14.ts`
- [ ] 🟡 **Dashboard reads at most 1000 guests per host, all homes and all past guests together** (2026-12-19, found by
      R1; founder: a host with 30 homes would hit it). Supabase's default cap per read, not our choice; the guests stay
      saved, but names and stay dates of the missing ones would not show. 30 homes at ~4 bookings a month reach it in
      about 8 months. Fix: read only guests with an active chat or a recent/upcoming stay, not the whole history.
      touches: `frontend/lib/state/dashboard_data.dart`
- [ ] 🟢 **A guest can exist without a chat** (2026-12-19, found by R1): `POST /api/guests` creates the guest first and
      the chat second, so a failure in between leaves a guest with no chat (11 of 749 on staging, 2026-05 to 2026-09).
      Low priority; the new bell already ignores them. Same cause, found by R7 (2026-12-19): the host sees an error, and
      trying again makes a SECOND guest. Fix: if the chat step fails, still return the links (the chat is created on first open).
      touches: `backend/routers/messages.py`
- [ ] 🟡 **Rotate the Vercel staging bypass token** (2026-12-04): it was printed once, unmasked, in a
      Claude tool output during P14 development (not in chat or any file). Rotate in Vercel, then update
      the runner's env. **Exposed again 2026-12-09** (Knowledge tab session): a failed `page.goto` error
      carried the full bypass URL into tool output. Root cause: `hydratePage` and the ~30 other
      `stagingUrlWithBypass` call sites let Playwright errors print the URL; fix = redact the token in
      runner errors/reports before printing. Founder: rotate together with the other exposed keys below,
      all in one go (Vercel → staging project → Deployment Protection → Protection Bypass for Automation →
      regenerate; then `VERCEL_BYPASS_TOKEN` in `_tests/fixtures/.env.test`).
      touches: `_tests/runner/lib/env.ts`, `_tests/runner/lib/playwright-helpers.ts`, `_tests/runner/run.ts`
- [ ] 🟡 **Adding knowledge while Alfred is training may be lost** (2026-12-09, unconfirmed):
      `add-knowledge` reads master_json, runs Gemini, writes it back with no status guard, so a merge writing
      in between could overwrite it (or be overwritten). Repro on a throwaway QA- property: start a merge,
      POST add-knowledge during it, compare master_json. If confirmed: 409 on the backend + disabled Add with
      one line on the frontend.
      touches: `backend/routers/ingest.py`, `frontend/lib/widgets/property_detail_drawer.dart`
- [ ] 🟡 **B3c leftovers** (2026-12-09, from the B3c build): (a) phone popup with the keyboard open leaves
      messages 19.6% of the screen (rule: 30%), e.g. fold the Mode caption when short, or full-screen on phones;
      (b) the /chat-live logo uses pushNamed, so the address bar keeps /chat-live and a refresh returns to the
      chat; (c) the popup's guest/property header texts are not in the semantics tree (pre-existing);
      (d) DESIGN.md's LOCKED Glass section numbers disagree with the code (light .60-.44, dark lifted
      grey-violet ~30%); (e) switching theme with a popup open keeps the old scrim until it reopens.
      touches: `frontend/lib/widgets/chat_live_dialog.dart`, `frontend/lib/screens/chat_live_screen.dart`, `brand-assets/DESIGN.md`
- [ ] ⚪ **Help guide still names the old Knowledge headings** (2026-12-09): "Add New Knowledge",
      "Automated Learning", "Ask the Knowledge Base" after the minimal Knowledge tab (`02a376d`).
      Founder: update once the design is final, not before.
      touches: `frontend/web/guide.html`, `walkthrough.md`
- [ ] 🟠 **Host alerts + reply on WhatsApp, same features as Telegram** (founder, 2026-12-04: few Mexican
      hosts use Telegram). Needs: approved Meta utility template for the alert (host is usually outside
      the 24 h window, so free-form text isn't allowed), quick-reply buttons for Mark Resolved / Take over,
      replies from the host routed to the guest, host opt-in + number capture in settings. Per-message
      template cost applies. Decide before beta onboarding (C10) whether it ships for beta or Telegram +
      email stays the beta channel.
      **Deferred (founder, 2026-12-07):** email alerts work (Brevo), so alerts in the installed app (next
      item) come first. Read from code that day: `whatsapp_client.py` has no template or
      button sending, and `routers/whatsapp.py` does not handle button replies. Mirror the host side of
      `routers/telegram.py` (connect, picker, switch, reply, Mark Resolved); plan + approval before code.
      Agreed end result: connect in Profile; alert with name · property, dates, reason, guest message,
      draft, Mark Resolved + Reply buttons; host's typed reply goes to the guest; works alongside
      Telegram + email. Rough estimate: two sessions (one without the guest switcher).
      touches: `backend/routers/messages.py`, `backend/routers/whatsapp*`
- [x] ~~🎯 **Host alerts on the phone from the installed app (web push), ASAP**~~ — shipped to staging
      2026-12-07 (`0d3d769`), founder's Android test 7/7 PASS; prod steps in CONTEXT.md Pending. (founder, 2026-12-07). Today
      the dashboard only shows a browser notification while the tab is open
      (`services/push_notification_service.dart`). Needed: a push service worker, a subscriptions table,
      VAPID keys on Cloud Run, the backend sending a push from `_notify_host_escalation`, an "Enable phone
      alerts" switch in Profile, real PNG icons in `web/manifest.json` (founder: use the landing's doorway
      mark, `landing/site/logo/mayordommo-mark-*.svg`). iPhone: only after "Add to Home Screen" (iOS 16.4+);
      founder tests on Android only for now. Native Android/iOS apps are a later, separate project.
      touches: `backend/routers/messages.py`, `frontend/web/*`, `frontend/lib/services/push_notification_service.dart`, `frontend/lib/widgets/profile_dialog.dart`
- [ ] ⚪ Offline test `_tests/whatsapp_channel.py` seems to reach the real Sentry (one run printed "Sentry is
      attempting to send 2 pending events"; seen 2026-12-07 by the web push step-A session, not investigated).
      Likely fix: blank `SENTRY_DSN` in offline tests.
      touches: `_tests/whatsapp_channel.py`
- [x] ~~🟡 `/host-panel?property=...` return-to-link gap after sign-in (found 2026-10-14)~~ — CLOSED 2026-12-08:
      the `/host-panel` route and screen were removed (nothing linked to it).
- [ ] 🟡 The scraper's structuring call sometimes **drops a safety fact** from the listing (found 2026-10-15
      during the speed work): on the Bungalow listing, "Pool/hot tub without a gate or lock" is in the raw
      scrape but missing from the structured result in ~4 of 10 runs, identical with and without the
      parallel change (so pre-existing, run-to-run variance in the Gemini structuring call, not a bug in
      the code around it). Guests ask about exactly this kind of thing, and it never reaches the merge.
      Idea to test first: a short "never drop safety/hazard items" line in the structuring prompt, or a
      second pass that checks the safety section of the raw text against the output.
      **2026-12-22: fixed in code** with one safety rule in the structuring prompt (lost in 8 of 12 runs before, 0 of
      18 after; check: `_tests/scraper_safety_facts.py`). Needs the scraper deployed on staging, then PROD at the
      merge. Homes trained before keep the gap until their next training.
      touches: `scraper/main.py`
- [x] ~~🔴 The alert's "Open full conversation" link shows a **blank, misleading page** to anyone who isn't
      signed in as the property's owner (found 2026-10-02 while verifying the email-alert gate — the
      founder opened the escalation email's link and saw "No messages yet" + Autopilot + "Alfred is
      handling this conversation" for a conversation that is really in `intervene` with a live
      EMERGENCY). Reproduced: same URL as the owner = full thread, Intervene, "Mark Issue as Resolved";
      logged out (fresh browser) = the blank screen. RLS is owner-scoped, so a non-owner/logged-out
      viewer just reads zero rows and the page renders its empty defaults. Real-world trigger: a host
      taps the link on a phone where they aren't signed in, or have a second account signed in — the
      alert's own destination tells them nothing is wrong. Proposed fix (not applied — needs approval,
      FIX_VERIFY): logged out → send to the sign-in screen and return to the same link afterwards;
      signed in but the conversation is unreadable → say "You don't have access to this conversation —
      are you signed in as this property's host?" instead of the empty Autopilot view.
      touches: `frontend/lib/screens/chat_live_screen.dart`, `frontend/lib/main.dart` (routing)~~
      — **fixed 2026-10-14 (FIX_VERIFY, P11), on staging once pushed**: logged out -> sign-in with a notice, then
      back to the same conversation; a signed-in non-owner gets "You don't have access to this conversation.";
      a failed load gets "Couldn't load" + Try again.
- [ ] 🔴 Walkthrough tip bubbles read as see-through (queued 2026-10-01, founder: **do NOT attempt
      unprompted** — a previous 2-day attempt broke other things and never landed). **2026-11-09: founder
      asked for it in the next session, with them present — FIRST show them the visual proposal
      (before/after screenshots or a mockup of the opaque bubble) and get their approval; build/modify
      NOTHING in the UI before that.** Known root
      cause: `BoxDecoration` paints `gradient` over `color`, so `GlassPanel`
      (`frontend/lib/widgets/glass_panel.dart`) never renders its tint (only the faint highlight
      gradient shows). It is a shared widget used in 13 places (cards, dialogs, chat), so fixing it
      app-wide changes every glass surface; a walkthrough-only opaque layer is the lower-risk shape.
      The 2026-09-14 attempt that added `ClipPath`+`BackdropFilter`+`CustomPaint` re-triggered the
      yellow-underline text bug — screenshot-check against it before shipping anything here.
      touches: `frontend/lib/widgets/glass_panel.dart`, `frontend/lib/widgets/walkthrough_tip_panel.dart`
- [x] 🔴 **Landing `site/` defects from the founder's first real test (2026-10-05): FIXED 2026-10-12, live as a staging draft**
      Doctype/charset/viewport added (L1 asserts them with a charset-less server), success card hides the intro, scroll
      video confirmed to be the local server's missing Range (Vercel serves 206, 5/5 clips scrub), copy pass done
      (founder still reads it aloud as part of the ROADMAP Track 5 GATE). Live: https://mayordommo-landing.vercel.app.
- [ ] 🟡 **Landing: two unconfirmed observations to measure before touching (2026-10-14)**
      (a) The glitch detector (`landing/_tools/exc.js`) flagged 1 REAL dark frame (brightness 69) at u about 9.3 at 1280x720 on one
      run of `landing/site`; 3 reruns (1280x720, 1366x768, original page) gave 0. Looks like a seek-timing flake: rerun it a few
      times on the deployed URL at 1280x720 before deciding anything. (b) At a late scroll position (u 13) the rail label still read
      "Piloto automático" while the "Entra" shot was showing: probably the existing checkpoint threshold (`cpU[4]` is the c5 midpoint,
      `act` uses `u >= x - .4`); verify, then adjust only if it looks wrong to a visitor.
      touches: `landing/site/index.html`, `landing/_tools/exc.js`
- [ ] 🔴 **Aviso de privacidad page for Mayordommo** (queued 2026-10-05, founder; **FIRST DRAFT BUILT 2026-10-12**:
      `landing/site/aviso-de-privacidad.html`, linked from the form + footer, `NOTICE_VERSION` in `waitlist.py`, L1 checks;
      open placeholders, attorney review and the launch gate are tracked in `ROADMAP.md` Track 5 "GATE") — a BLOCKER for the live
      waitlist: the form must not collect real e-mails from the public until the notice exists and is linked
      (the 2025 LFPDPPP builds consent on the notice being available at collection; the confirmation e-mail
      proves the mailbox owner agreed, the notice proves what they agreed to). Close contacts only until then.
      What it must say, in Spanish (Mexico, tú): who is responsible (name/address/contact once the entity and
      domain exist), what we collect (e-mail, optional number of homes, date/time, the text shown, source page),
      the purpose (only "avisarte de tu lugar"; marketing needs separate explicit consent), who processes it
      (SendGrid for email, Supabase for storage), how long we keep it, how to exercise ARCO rights and how to
      unsubscribe (link in every email), and cookies/analytics (none yet). Then: link it from the form's fine print
      and the footer, add the version tag to `waitlist_signups.notice_version` on every new signup (backend sets it
      from one constant), have the attorney review it together with the trademark check, and reuse for the app's
      own privacy page (`tos-draft.md` exists; ROADMAP M1 needs ToS + Privacy).
      touches: `landing/site/index.html`, `backend/routers/waitlist.py`, `tos-draft.md`, `ROADMAP.md`
- [ ] 🟡 **Webapp: Mayordommo brand restyle + full UX/UI audit** — one mini-project, starts after the landing
      ships (queued 2026-10-05, founder). Apply the brand ID (Marcellus + Manrope, Aubergine/Plum/Pearl/
      Amethyst/Celadon, Lit-room light, Alfred pixel states; `brand-assets/DESIGN.md`, `IDENTITY.md`) to the
      Flutter app and audit UX/UI, which is "still not perfect". Suggested order: (1) Playwright baseline
      screenshots of every screen and state at desktop + mobile (the before-image and the regression guard);
      (2) audit FIRST (`impeccable` audit + a founder click-through) -> findings ranked P0-P3, so the restyle
      does not polish flows that are known to be broken; (3) token layer: brand tokens into one Flutter theme
      (`app_theme.dart`) and fix `GlassPanel`'s tint at the root before touching screens, since it is used in 13
      places (see the walkthrough-bubble item above); (4) restyle screen by screen, each its own small commit
      with before/after screenshots, founder checks on staging; (5) re-audit, then refresh guide.html
      screenshots. Plan Mode + FMEA per slice; known traps: GlassPanel gradient-over-color, the yellow-underline
      text bug. touches: `frontend/lib/theme/app_theme.dart`, `frontend/lib/widgets/glass_panel.dart`, `frontend/lib/state/dashboard_data.dart`, `frontend/lib/screens/app_shell.dart`, `brand-assets/DESIGN.md`
      **MERGED INTO THIS PROJECT (founder, 2026-11-11): the former "Part 2 UI batch" — no separate UI fixes before
      the restyle.** Absorbed: the walkthrough tip bubbles see-through item (+ the `GlassPanel` root fix = step 3),
      the guide.html screenshot rework (= step 5), the feedback dialog item, and the `/host-panel?property=`
      return-to-link gap (closed 2026-12-08: the route was removed). The ONLY UI
      built beforehand is item C's stay-date fields (below), on the current theme with shared tokens so they restyle
      with everything else.
- [ ] 🟡 guide.html screenshot rework (carried over from the 2026-09-21 handoff, parked 2026-10-01
      as not merge-connected): highlight boxes off-target/cutting into fields, no glow, one
      lightbox opens the wrong image, Step 2 shot inside the wrong callout, Knowledge tab should be
      ONE screenshot with 3 highlights, blurry step-1 shot, step 7 crop cuts off the Send box. Full
      detail + the process lessons: `_Context/HANDOFF_guide-screenshots-and-conflict-error_2026-09-21.md`.
      Must use FIX_VERIFY. **2026-11-09: founder asked for it in the next session, with them present —
      show them the visual checks (each new screenshot + highlight placement) for approval BEFORE
      modifying the page.** touches: `frontend/web/guide.html`
- [ ] 🟡 Feedback dialog (beta-tester report, 2026-07-12, triaged as FT-WF-001/002, S3): message text
      overlaps the Cancel/Send buttons; category chips unreadable in dark mode; reporter also
      suggests dropping Cancel. Detail: `_Context/feedback_triage/2026-09-28_webapp-feedback.md`.
      touches: `frontend/lib/widgets/feedback_dialog.dart`
- [ ] 🟡 Scraper residue after the dead-upsert removal (2026-10-01): `scraper/requirements.txt`
      still lists `supabase` and the scraper Cloud Run services still carry
      `INGESTOR_SUPABASE_URL`/`INGESTOR_SUPABASE_SERVICE_KEY`, both unused now. Drop them in a
      dedicated change (removing the dep can shift transitive pins, so test the scraper build).
      touches: `scraper/requirements.txt`
- [ ] 🟡 Vertex 429 during the merge step (Sentry ALFRED-BACKEND-2, 2026-10-01, staging, from the B1
      E2E run): the task retried and the run completed, so it is the known dynamic-shared-quota
      transient, not a new bug — watch whether it recurs under real beta load (ROADMAP Track 1's
      "Vertex-transport watch"). touches: `backend/routers/ingest_worker.py`
- [ ] 🟡 Server-side file-type filter for ingest (founder-flagged 2026-10-01). The UI already rejects
      unsupported types (drop zone + file picker use one allow-list, plus a 15 MB cap — B7 covers
      it), but it checks the **extension only**, and the backend has no filter at all:
      `file_processor.process_file` sends any unrecognised extension to Gemini as "plain text"
      (`data.decode("utf-8", errors="replace")`). So a file that skips the UI, or a renamed one
      (`x.exe` → `x.pdf`/`x.txt`), reaches the model as garbage and burns a call. Proposal: an
      allow-list in `process_file` that marks the file `failed` with a clear message instead of
      the plain-text fallback, plus a cheap content check (magic bytes for pdf/images/docx; valid
      UTF-8 for txt/json/csv) and the same 15 MB cap enforced server-side. Keep the allow-list in
      one place so the frontend list can't drift from it. Needs FMEA + a scenario (B7's backend twin).
      touches: `backend/services/file_processor.py`, `backend/routers/ingest.py`, `backend/routers/ingest_worker.py`, `frontend/lib/widgets/drop_zone.dart`
- [x] ~~🟡 Auth gaps on property endpoints~~ — **fixed 2026-10-15 (FIX_VERIFY, two commits `b2a02bc` frontend + `5817553` backend, staging only until the founder's merge).**
      All 7 routes now need the owning host; anonymous `/ingest` dropped; two extra holes closed (files of another host's
      property could be moved in via `/ingest`; `add-knowledge` `storage_path` could read another property's file).
      Reproduced twice before, fails after; G5 automated (`g5.ts`, 59 probes) + P12; full suite 23/23 on deployed staging
      (new frontend + backend rev `00052-s8q`). Original write-up kept below for the record.
      (found 2026-10-01 while verifying G5; **pre-existing, also on
      `main`**, not introduced by the merge): `POST /api/merge/{id}`, `/api/resolve/{id}`,
      `/api/ingest/add-knowledge`, `/api/ingest/query-knowledge` and the `/api/ingest` dispatcher have
      no auth at all (live-confirmed: an unauthenticated call reaches the handler and gets a 404/422,
      not a 401), and `/ingest/{id}/resume` + `/retry-scrape` check the token but not that the caller
      owns the property. The only protection is that property UUIDs are unguessable — **but a guest
      can read it** (RLS policies "guest reads own booking"/"guest reads own conversation" let a
      guest's booking JWT select their own `guests`/`conversations` row, which carries
      `property_id`; a technically skilled guest could pull it from the REST API). Corrected
      2026-10-02 — it is more than "burn Gemini calls": with a property UUID, **no login** needed:
      `add-knowledge` WRITES text into the property's `master_json` (Alfred then answers guests from
      it — fake door code / rules injection) and returns the whole knowledge base; `merge`/`resolve`
      return `master_json` for an already-processed property; `query-knowledge` reads it. And any
      **logged-in** host who knows another property's UUID can call `retry-scrape` to overwrite its
      Airbnb URL and re-run it. **Reproduced live on staging 2026-10-02 (FIX_VERIFY Step 0, run twice):**
      anonymous `add-knowledge` stored a fake door code in `master_json`; anonymous `/api/ingest` with an
      existing property's UUID overwrote its name and started a run (`insert_property` upserts name/URL
      and the dispatcher has no ownership check); `resume` with another host's property returned 200.
      Likelihood low (needs a tech-savvy guest/host), impact real — do it
      before the beta widens. Proposal: one shared `_require_host` + `host_owns_property` guard like
      `messages.py` already uses; keep anonymous `/ingest` only if the add-property flow truly needs it.
      Needs FMEA (the anonymous-ingest path was deliberate) + extend G5. touches: `backend/routers/ingest.py`, `backend/routers/merge_resolve.py`
- [x] ~~🔴 Escalation-email confirmation gate + Telegram-style UI~~ — **shipped to prod 2026-10-02** (PR #11
      `203fba6`, feature `19e5a5f`; FIX_VERIFY; founder-verified on staging and prod). Double opt-in: request →
      e-mailed one-time link → owner presses Confirm → alerts start; alerts only ever go to a confirmed address;
      a DB trigger stops a host session writing the alert columns directly; token stored hashed; 48 h expiry;
      60 s/host + 10 min/address cooldowns; prod's one enabled host was reset to re-confirm. P9 rewritten, P10
      added. Leftover ceiling: confirmation mails come from a Gmail single sender, so they may land in spam until
      the domain is authenticated (`ROADMAP.md` M2) — the "How to use" panel carries the Not-spam tip.
- [ ] 🟡 Stay dates on a guest (founder 2026-10-02): where the host creates/handles a guest — the
      conversation window (the red-bubble live chat) — add fields to enter/display the guest's
      **check-in and check-out date**. The check-in/out *times* already come from the scraped/ingested
      property data; the *dates* are per stay, entered manually for now (later pulled from Airbnb's
      reservation info). Purpose: Alfred can answer "when do I check out?" with the real date, and the
      chat **disconnects 24 h after check-out** (founder: a grace window for follow-ups, forgotten
      items, feedback). **Existing pieces found 2026-10-02:** `guests.check_in`/`check_out` columns
      already exist; `create_guest` fills them with TESTING defaults (now / now+96h, "until Channex
      feeds real dates"); an hourly pg_cron job `auto-archive-conversations` archives a conversation
      once `check_out < now()` (dashboard archive only — a new guest message revives it, so the guest
      is never actually cut off); and the old Make.com bot had the real behaviour
      (`_Context/Supabase Alfred Airbnb - E - The Bot.blueprint.json`, route filter "Expired booking":
      `check_out_date < addDays(now; -1)` → no AI answer; guest gets "Your stay has ended. I have
      forwarded your message directly to the host." and the host gets a Telegram "[EXPIRED] Guest X:
      <message>" via the property's host) — **the native port never carried it over**. ⚠️ Gotcha: every
      existing guest has a synthetic check_out, so enforcing the cutoff blindly would lock real
      guests out ~5 days after link creation — so existing guests need a backfill first (see Decided).
      **Decided (founder, 2026-11-09):** (1) dates are entered in BOTH places: the "Generate guest link"
      dialog and the live-chat window (editable later). (2) Expired reply = saved in the conversation
      (web chat shows it) AND sent on every channel the guest has linked (Telegram and/or WhatsApp);
      it goes out ONLY when the guest messages after `check_out + 24 h` — nothing is sent proactively.
      WhatsApp's free-form window (code 131047) can refuse a send on a channel the guest hasn't written
      on recently, so verify per channel. (3) Host alert channel = the HOST'S choice: a new per-host
      setting (Telegram, e-mail, or both; e-mail only to a CONFIRMED address) with its own settings UI —
      mockup approved by the founder BEFORE building. (4) Existing guests: backfill `check_out`.
      Founder said "1 week after the guest was created"; prod check 2026-11-09 shows that would expire
      29 of 34 prod guests the moment the migration runs, 4 of them with a message in the last 14 days
      (staging: 109 of 111, 0 recently active). **Founder approved instead (2026-11-09):**
      `greatest(created_at, last_message_at) + 7 days`, so a recently active guest keeps ~8 days.
      With one uniform backfill every guest has an enforced date, so NO "dates confirmed" flag is needed.
      **Still open (decide in Plan Mode):** time zone of check-out (does the property carry one? not
      verified); what a new link without dates gets (default `now + 7 d` vs require dates); dates
      entered after the guest already chatted. Needs a small `guests` migration (staging first, prod
      only on the founder's "go" right before their merge); the hourly `auto-archive-conversations` cron
      stays as is.
      **Fold in (founder yes, 2026-10-15): guest-link hardening.** `booking_id` = property slug + 6 random chars
      (~31 bits) is the only credential for `/api/guest-token` and `/api/messages/web-incoming`; nothing rate-limits
      either (a wrong id gives a distinct 404) and links never expire. The 24 h post-check-out cutoff supplies the
      expiry; also lengthen the suffix for NEW links (mind Telegram's 64-char `start` limit, so cap the slug, and
      WhatsApp's parse of the id out of the prefilled text) and rate-limit `guest-token`/`web-incoming` misses.
      **Plan Mode answers (founder, 2026-11-09):** time zone lives on the GUEST (not the property); dates required
      in the link dialog with an optional "Add later"; a date edit applies from the guest's NEXT message; check-out
      = END of the check-out day in the entered zone, chat closes 24 h later; host alerts REUSE the existing
      Profile Telegram/e-mail switches (the "new settings UI" is dropped); "Add later" = provisional end
      created + 7 d with `stay_timezone` NULL ("dates not set"); no "stay ended" notice while the host is in
      intervene mode.
      **STATUS 2026-11-12: backend (`42db480`) AND UI (`1b7a37d`) are on staging, full suite 26/26 (G7, G8, P13). Only
      "Alfred knows the dates" (below) and the manual real-account check remain; the "STILL OPEN (UI ...)" paragraph
      further down is DONE (kept for the decisions it records).**
      **BACKEND DONE (staging rev `alfred-backend-staging-00054-bcv`, G7 passing; commit `42db480`):**
      migration `2026-11-09_guest_stay_dates` (staging only; PROD NOT APPLIED — only on the founder's "go" right
      before their merge), `services/stay.py`, cutoff in `process_guest_message` (follows the ESCALATION route:
      needs-attention + intervene + `__SYS_INTERVENE__` + host alert with Mark Resolved; notice in the guest's
      recorded en/es language, else the property's language), `POST /api/guests/{booking}/stay`,
      10-char link suffix + capped slug, WhatsApp matcher accepts 6 or 10 chars, lookup throttle (20 misses / 10 min
      / IP, in-process per instance; Telegram `/start` and WhatsApp link misses are NOT throttled).
      **NOT DONE — NEXT (original purpose of C; founder approved 2026-11-11/12, new session):**
      Alfred still doesn't KNOW the dates — `check_in`/`check_out` are not fed into the Brain's context, so
      "when do I check out?" isn't answered from them yet. Spec + FMEA seed + checklist of everything else still open:
      `_Context/CONTINUATION_PROMPT_2026-11-12.md` (gitignored; supersedes the 2026-11-11 file).
      touches: `backend/services/gemini_messenger.py`, `backend/routers/messages.py`, `backend/services/stay.py`
      **DONE 2026-11-12 (was: STILL OPEN, UI, mockups approved first):** date + time-zone fields (default = the host's browser zone) and
      "Add later" in `generate_guest_link_dialog.dart`; the same fields editable in BOTH live-chat UIs
      (`chat_live_dialog.dart` and `chat_live_screen.dart`), showing "dates not set" while `stay_timezone` is NULL;
      the first-time walkthrough must prefill dates (it auto-presses Generate); a new Playwright scenario
      (FIX_VERIFY) + `run.ts` + `scenarios.md` row. Manual real-account check DONE 2026-11-12 for the web link (founder,
      `alonso` account, Bungalow: notice, red/intervene chat, alert all fine). Still unrun (optional): a guest
      writing from Telegram/WhatsApp after the cutoff and the notice reaching the other linked app (Telegram needs a
      SECOND Telegram account: a chat linked to a host acts as the host, not a guest).
      touches: `frontend/lib/widgets/chat_live_dialog.dart`, `frontend/lib/widgets/generate_guest_link_dialog.dart`, `frontend/lib/screens/chat_live_screen.dart`, `backend/routers/messages.py`, `backend/services/gemini_messenger.py`
- [ ] 🎯 PRIORITY (founder-flagged 2026-09-22): PWA redesign/reformatting/migration. Current web UI
      feels crowded, especially on mobile — a UI draft already exists in Google Stitch. Checked: the
      PWA plumbing itself is basically already in place (`frontend/web/manifest.json` has
      `display: standalone`, Flutter web already registers a service worker) — the real work is a
      responsive layout pass across the dashboard/chat screens. Also directly shortens a future
      native Android/iOS build later (same Flutter codebase, same widgets). Founder is working the
      Stitch draft during the week; not urgent, but goes first when picked up.
- [x] ~~Host-uploaded-document ingestion leg + merge step reconciliation reframing~~ — shipped
      2026-09-28, staging `1610f1e` (ingestion: grounding rules on all 4 prompts, zip-corruption
      pandas fix, multi-file separator fix) + `604570f` (merge: grounding rules ported +
      `_guard_coordinates`/`_verify_grounded_strings` structural guards). Full 3-leg redesign plan:
      `C:\Users\San_8\.claude\plans\fluffy-riding-feigenbaum.md`. Measured: ingestion's one real
      baseline bug (weekday/weekend overgeneralization) 30%→0/10; merge recall 77%→89% combined,
      0/100 hallucination, 0 fabricated coordinates across two N=5 rounds each. Both have permanent
      smoke tests (`_INGESTION_GROUNDING_TEST`, extended `_UNIVERSAL_FIELDS_TEST`).
- [x] ~~Phase 2 — ground the freeform merge (MERGER_SYSTEM_PROMPT, the bulk of master_json,
      untouched by the item above)~~ — shipped 2026-09-28, staging (commit pending founder
      approval). Full-document fidelity testing (not narrow field fixtures) across the 5 existing
      fixtures + a real trained property's actual documents (Bungalow), 2 independent rounds,
      judged by Claude subagents after an initial cheap OpenRouter judge proved unreliable on long
      documents. One real fix confirmed (Casa Tulum: eliminated a fabricated conflated
      "years_hosting" number + an invented alternate-name guess); every other case a wash, 0
      hallucinations both conditions, no regressions. Also validated multi-file aggregation and
      voice-note end-to-end fidelity, both PASS. New permanent smoke test: `_FREEFORM_MERGE_TEST`.
      touches: `backend/services/gemini_merge_resolve.py`
- [ ] 🔵 Low priority (found 2026-09-28 during Phase 2 fidelity testing, identical in old and new
      merge prompts so unrelated to the grounding fix above): the merge sometimes drops a host's
      "hosting since [year]" fact entirely (seen across several fixtures, ~1 in 2 runs) — likely a
      merge-prompt/schema coverage gap, not a hallucination-guard issue. One run also dropped an
      entire safety-alarms category (smoke/CO alarm, camera) that was present in source — same in
      both baseline and fixed, so a separate, intermittent omission bug worth a dedicated look.
      touches: `backend/services/gemini_merge_resolve.py`
- [x] ~~Phase 3/4 — real-property ingestion + full old-vs-new pipeline testing, root-cause fixes,
      self-grounding critique pass~~ — shipped 2026-09-29, staging (`853af45`, `7b91b6f`, `381085a`,
      `d69402c`, `1a203f8`, `612fbdf`). Tested against 3 real trained properties' actual uploaded
      documents (not synthetic fixtures) at both the ingestion leg and the full scraper+ingestion+
      merge pipeline. Found and fixed, all validated 2+ independent real-Gemini rounds against real
      data: (1) ingestion collapsing a conditional/relative rule ("code sent 1hr before YOUR
      arrival") onto an unrelated nearby absolute; (2) ingestion over-cautious on a legitimate
      in-document identity inference (host's name only ever appears via repeated guest address,
      never self-declared); (3) merge-level fabrication (Sta Prisca: invented bathroom shower) —
      fixed with a new self-grounding critique pass (`_ground_freeform_output`, one extra
      schema-free Gemini call auditing the freeform merge output against its own source); (4) merge
      conflict-detection bundling a settled multi-tier fact with a genuinely disputed value into
      one conflict blob, traced to the prompt's own misleading worked example; (5) a real JSON-mode
      gap causing an outright crash on a malformed response, no retry; (6) large real PDF (~5MB)
      borderline on the ingestion timeout, now size-aware (>3MB gets a single 70s attempt). Two
      other suspected regressions (Sta Prisca WiFi-photo fact, Dos Rios no-Airbnb-account policy)
      did NOT reproduce on re-test — logged as non-issues, not silently dropped. New permanent
      tests: `_CONFLICT_SCOPING_TEST`, `_GROUNDING_CRITIQUE_TEST`. Also added a Root-Cause-It-First
      step to `FIX_VERIFY_PROTOCOL.md` (Step 0) codifying the methodology used throughout. Full
      writeup: `C:\Users\San_8\.claude\plans\fluffy-riding-feigenbaum.md`.
      touches: `backend/services/gemini_client.py`, `backend/services/gemini_merge_resolve.py`
- [ ] 🔵 Low priority: Prompt C (audio) and Prompt D (spreadsheet) ingestion grounding rules are
      only validated against synthetic fixtures — none of the 3 real properties used for Phase 3/4
      testing had audio or spreadsheet uploads. Real-document validation for those 2 paths remains
      an open gap whenever a real property with that upload type is available to test against.
      touches: `backend/services/gemini_client.py`
- [ ] 🔵 Maybe (founder-flagged 2026-09-28, low priority — still in Beta, no urgency): backfill/
      re-verify already-trained properties' stored `master_json` against the new grounding guards.
      The ingestion+merge grounding fix above only prevents *future* merges from fabricating
      data — it doesn't retroactively clean properties trained before it shipped. Confirmed one
      real (though more nuanced than first thought) example while validating the fix: property
      "Bungalow" (staging `e6d4f0c6-6ca1-4622-9559-e21f0b4a80f6`) has a `security_gate_code: "XXXX"`
      placeholder sitting in its stored `ingested_markdown`, predating this fix — would need
      re-ingesting the host's original photo through the now-fixed Prompt B to resolve, not just a
      re-merge. Needs explicit approval before touching any already-trained production/staging data.
- [ ] 🔴 Train Now UX — partially resolved: a Delete button now exists on the dashboard card to
      wipe a stuck property and clear the card, closing the original "no recovery action at all"
      complaint (root cause + history: `_Context/Train_Now_Reliability_and_QA_Process_Plan_
      2026-09-15.md` item 3). Remaining, not yet scoped: broader UX issues around the wait
      dialog/dashboard card during a long-running Train Now (no progress view, no "resume
      watching") — founder wants a full UX/UI audit eventually, not a piecemeal fix. Low priority
      until that audit happens.
      touches: `frontend/lib/state/dashboard_data.dart`, `frontend/lib/screens/app_shell.dart`, `frontend/lib/widgets/training_wait_dialog.dart`
      ("Recovery path for a genuinely stuck backend") — not yet implemented, this is the same issue
      surfacing again, not a new one.
- [ ] Wire prod support into `_tests/health/run_health_check.py` — needs a separate `.env.prod` file for `PROD_BACKEND_URL`/`PROD_SCRAPER_URL` etc. (not just prefixed vars in `.env.test`); the 4 Gemini smoke checks no longer need a separate prod variant — they moved to Vertex/ADC on 2026-09-10 and that transport is already shared by staging + prod
- [ ] Schedule the doc-staleness sweep (`HEALTH_CHECK_PROTOCOL.md` row 17) as a periodic agent pass — no mechanism exists yet, currently manual-only
- [ ] Rotate the Firecrawl API key that got displayed in a session transcript 2026-09-10 (founder-flagged)
- [ ] Rotate the 2 Vercel account tokens exposed in a session transcript 2026-09-15 (founder-flagged) —
      `ingestor-staging-vercel-token` (scope: alfred-staging) and `ingestor-prod-vercel-token` (scope:
      alwaysalfred), both created Sep 3, used by `_mcp_profiles/global.json`'s `vercel-the-ingestor`/
      `vercel-the-ingestor-prod` MCP entries (Vercel's official remote MCP, `mcp.vercel.com`). Exposed
      via a broken ad-hoc `grep|sed` redaction attempt — see `lessons.md`'s 2026-09-15 entry (flagged
      as a Global Candidate) for the structural fix now in place. Revoke both on Vercel's Account →
      Tokens page, create replacements,
      hand new values to Claude via the usual Desktop `.txt` drop for `_mcp_profiles/global.json` update.
- [ ] Rotate `_tests/fixtures/.env.test` test credentials — exposed TWICE now, deferred both times:
      (1) 2026-09-10, printed in full in a session transcript (`GEMINI_API_TEST_KEY`, `VERCEL_API_TOKEN`,
      `VERCEL_BYPASS_TOKEN`, `TELEGRAM_BOT_TOKEN_TEST`, `WHATSAPP_ACCESS_TOKEN_TEST`, `FIRECRAWL_API_KEY_TEST`
      — a `cat`+`sed` redaction only covered the password field); (2) 2026-09-19, the same file exposed
      again via a plain `Read` tool call (same set, plus `TEST_HOST_PASSWORD` this time) — founder
      re-confirmed deferring rather than rotating, but asked for a real mechanical safeguard against a third
      recurrence rather than relying on memory alone (see the PreToolUse hook added the same session,
      `.claude/hooks/block-secret-reads.*` — blocks Read/cat/grep/etc. on paths matching `.env`/secret/
      credential/fixtures patterns repo-wide, not just a documented convention). If this file gets exposed a
      third time despite the hook, that's the actual signal to stop deferring and rotate for real.
- [ ] Rotate `SUPABASE_SERVICE_ROLE_KEY` for staging (project `gcxxilzfhwlsjcvtpsvj`), printed in full in a
      session transcript 2026-09-16 by a plain `grep` of `backend/.env` (same ad-hoc-redaction failure
      class as the other rows here, structural fix already in place per `lessons.md`'s 2026-09-15 entry —
      it just wasn't applied this time). Rotate on Supabase dashboard → staging project → Project Settings
      → API, then update `backend/.env` and the `alfred-backend-staging` Cloud Run service env var with
      the new value.
- [ ] New file dropped in Edit Property's "Manage" → "Add New Files" for an already-trained property sits stuck at "Queued" forever — no retrain/update ever triggers (found 2026-09-10, live on staging, Bungalu property). Related to but distinct from the Train Now reliability plan (`_Context/Train_Now_Reliability_and_QA_Process_Plan_2026-09-15.md`) — different mechanism (nothing ever triggers, not a timeout/recovery gap during a run) — worth a look in the same pass regardless.
- [x] ~~Apply `migrations/2026-09-08_photo_triage.sql` and `migrations/2026-09-09_host_is_dev_flag.sql` to prod~~ — already on prod (verified 2026-10-01: `curated_photos`, `rejected_photos`, `scrape_retry`, `ingest_run_id`, `host_profiles.is_dev`, `welcome_modal_seen` all present; per-table column hashes match staging).
- [ ] Property training-completeness gauge — rubric already decided (deterministic, not LLM-scored)
- [ ] Host-recorded property walkthrough video
- [ ] Native in-app guide screen (replace the static `guide.html`) — deliberately lowest priority
- [ ] Alfred mascot/persona — own mini-project, Clippy-style riff, 🤖 emoji is the placeholder (queued 2026-09-09)
- [ ] Revisit "Update a Property" — file deletion doesn't retract knowledge, real Airbnb listing changes (photos, house code); wants real beta-tester input first (queued 2026-09-09)
- [ ] Add real sourced stats/fun facts to the Train Now wait popup's rotating card (currently Alfred-capability tips only, no stats — deliberately avoided fabricating numbers) (queued 2026-09-09)
- [ ] guide.html: add a section on exporting Airbnb's listing JSON directly (the "goldmine" method), plus a simple copy-paste-into-a-doc (.txt/.docx/PDF) fallback for non-technical hosts — deferred pending the exact export steps from the founder (queued 2026-09-21)
- [ ] Update the feedback-widget workflow (currently: `feedback_dialog.dart` inserts straight into Supabase's `feedback` table via RLS, nothing reads or surfaces it anywhere) — founder already designed a protocol for this in the reflip project that's working well there and wants to use it as inspiration here (queued 2026-09-21)
- [x] ~~New-account signup never sent a confirmation email~~ — resolved 2026-10-01, not a bug: signing up with an already-registered email makes Supabase return a user with `identities: []` and no session and send nothing (anti-enumeration). Reproduced live on staging; `auth_screen.dart` already detects exactly that and shows the "Email already registered" notice (2026-09-21). Prod has 5 confirmed real users, so genuine confirmation emails work.
- [ ] Property/document match-check (queued 2026-09-19, deliberately parked as its own design
      problem — not part of the 2026-09-19 UI/UX batch): verify that uploaded supporting documents
      (house manual, WiFi photo, etc.) actually belong to the property they're attached to, rather
      than trusting whatever the host drops in — e.g. catch a host accidentally uploading a
      different property's manual. Needs its own FMEA/Plan-Mode pass before scoping: how to
      actually detect a mismatch (address/name matching against `master_json`? a Gemini
      cross-check pass over the doc vs. the scraped listing?), what a false positive costs the host
      (a wrongly-flagged real document), and whether it blocks training or just warns.
- [ ] Anonymized guest-conversation training database (mini-project, queued 2026-09-19) — separate store of past guest conversation logs (beyond per-property knowledge) for eventual model fine-tuning. Needs its own design pass before scoping: a disclaimer shown to the host before upload explaining conversations will be anonymized, a full anonymization pass on names, and explicit detection + removal/flagging of payment and contact info (card numbers, phone, email) before anything lands in the training store. Retention policy and storage location undecided.

- [ ] 🟡 **Guest photo or voice note: no answer if sending fails after the upload** (restyle R9, 2026-12-22). When
      `/api/messages/web-incoming` fails once the file is already up, the guest sees neither an answer nor "Not sent".
      Likely fix: the same "Not sent, tap to retry" line the typed messages have.
      touches: `frontend/lib/screens/chat_screen.dart`

- [ ] 🔵 **Small leftovers from the restyle** (R9 + RF, 2026-12-22): (1) "Email confirmed. Sign in to continue." never
      shows after the confirmation link (`_AuthWatcher`); (2) opening a home that no longer exists is reported as an
      error instead of "not found" (`.single()` with no row); (3) `host_profiles.welcome_modal_seen` is no longer
      used; (4) "+ New link"'s reason chip can cover "Try again" on a broken-link page until you scroll.
      touches: `frontend/lib/main.dart`, `frontend/lib/widgets/property/knowledge_tab.dart`, `frontend/lib/state/property_controller.dart`

- [ ] 🔵 **Host chat: left out of the new chat window** (restyle R5, 2026-12-22): (1) "Call guest" button: the app holds
      no guest phone; (2) voice messages from the host; (3) the WhatsApp "not delivered" warning is English only
      (backend text); (4) `conversations.booking_id` has no unique rule in the database, the window expects one row
      (staging has no duplicates).
      touches: `frontend/lib/widgets/chat/host_chat_view.dart`, `backend/routers/messages.py`

- [ ] 🔵 **Two staging errors that need a clean answer instead of a server error** (Sentry, 2026-12-22): (1) changing a
      home's Airbnb link to one another of the host's homes already uses answers 500, so the host only sees "couldn't
      save": say "You already have a home with this link"; (2) `stay-defaults` with an unknown home id answers 500
      instead of 404.
      touches: `backend/routers/ingest.py`, `backend/services/supabase_client.py`

- [ ] 🟡 **Model test: Claude vs Gemini vs OpenRouter models, one winner per task** (founder, 2026-12-22; after the first
      merge). Every AI call uses one model today (`gemini-3.6-flash`). Test each task on its own: guest chat, photos
      (a vision-focused model), listing + files into facts, merge, voice notes, summaries. Score quality first, then
      tokens, real cost per task and speed. No overkill: the cheapest model that is as good wins, and we keep Gemini
      where nothing clearly beats it. When: once Prod is up and running and there is time. Test data: throwaway homes and made-up guests only, never real guest data, with
      a spend cap agreed first. Before switching: privacy terms of the new provider, and guest chat's Google search
      only works with Gemini. Reuse the harnesses in `_Context/*_harness`. Plan (Claude and OpenRouter now in the
      first round): `_Context/Model_Routing_and_Eval_Plan_2026-10-02.md`. Goes well with cost measurement (A6).
      touches: `backend/services/genai_factory.py`, `backend/services/gemini_client.py`, `backend/services/gemini_messenger.py`, `backend/services/gemini_merge_resolve.py`, `scraper/main.py`

## Done (came off the queue)

- [x] **New homes trained without photos** (2026-12-20): Airbnb's gallery no longer reached Firecrawl's markdown; the scraper now reads the page's own photo tour. `cb6ead4`, PR #14, live on PROD (`alfred-scraper-00015-4mv`): a real listing gives 30 photos read, 20 kept, with a cover. No PROD home needed retraining.
- [x] ~~Country/location extraction reliability -- scraper JSON-native rewrite~~ — shipped
      2026-09-28. Retired `scraper/GEMINI_PROMPT_AIRBNB.md` (a Make.com formatting workaround, not
      a real requirement) entirely; the scraper's own Gemini call is now `response_schema`-
      constrained JSON (`SCRAPER_STRUCTURED_SCHEMA`, `scraper/main.py`) instead of free-text
      markdown, so there's no lossy prose intermediate left for the merge step to re-parse.
      Empirically verified against a real comparison harness (old pipeline vs. new, same fixtures,
      two independent N=5 rounds, 25 runs/path/round): location recall 58-60% → **100%** (100/100
      across both rounds); the documented Otago world-knowledge-leakage hallucination, 1/25 old-path
      runs → **0/50** new-path runs across both rounds. Found and fixed 2 real gaps during a direct
      old-vs-new side-by-side (not just the aggregate score): `meta.language_detected`/
      `data_completeness` were coming back empty (added an explicit self-assess-always rule) and
      `emergency_contact` had no dedicated field (added one, matching the merge step's own
      top-level field) — re-verified clean after both fixes. Added a permanent smoke test
      (`_SCRAPER_STRUCTURED_TEST` in `scraper/main.py`, mirrors `_UNIVERSAL_FIELDS_TEST`'s
      pattern) so this doesn't regress silently later. Also fixed a real downstream break this
      surfaced: `ingest_worker.py`'s `_parse_thumbnail_url` regexed markdown bold syntax that no
      longer exists in the new JSON output — would have silently broken hero-image upload for
      every future scrape; now parses `media.thumbnail_url` from the JSON directly. `scraped_markdown`
      DB column name kept as-is (now holds a JSON string, not markdown — deliberate, to avoid a
      migration + multi-file rename on top of an already-large change). Full investigation log +
      cross-LLM consultation + responses: `_Context/Universal_Fields_Extraction_Reliability_
      Investigation_2026-09-25.md` (gitignored, local only). Two real follow-ups spun off into
      their own Open items above (host-document ingestion leg, merge step's reconciliation-call
      reframing) rather than scope-creeping into this change.
- [x] ~~User-mode Add Property "Ingest" vs "Train Now" button label~~ — closed 2026-09-16, never
      actually broken: `widget.isDev ? 'INGEST NOW' : 'TRAIN NOW'` has been in the code unchanged
      since the original dashboard commit (`721dd3e`); the 2026-09-15 flag was a false read, not a
      real regression
- [x] ~~Confirm the Sep 10 deprecated-model fix works end-to-end~~ — superseded 2026-09-16: far
      beyond confirmed via extensive live retraining this session, and the model has since moved
      again (`gemini-3.8-flash` → `gemini-3.6-flash`, staging `889e83f`) per
      `_Context/Train_Now_Reliability_and_QA_Process_Plan_2026-09-15.md` item 8. Ongoing Train Now
      reliability is now tracked via the 🔴 item at the top of Open, not this one.

- [x] ~~Telegram "Disconnect" feature~~ — shipped 2026-09-25, staging `d90724e`, FIX_VERIFY'd with
      a real Playwright scenario (`p8.ts`, commit `aca57b9`), pushed to staging
- [x] ~~Write the missing `_UNIVERSAL_FIELDS_TEST`~~ — shipped 2026-09-25, staging `0c67f81`,
      pushed. Running it for real surfaced a much bigger reliability problem than expected — see
      the new "Country/location extraction reliability" item above, still open
- [x] ~~Guest hostility/profanity doesn't reliably escalate~~ — fixed 2026-09-25, staging
      `a9f1dc0`, FIX_VERIFY'd (real Gemini calls, founder's exact 2 failing messages + an 8-message
      battery, before/after, zero regressions), pushed. Root cause: Category 4's exclusion clause
      required both "no target" AND "no clear anger" to skip escalation; repeated/emphasized
      profanity with no target was wrongly treated as insufficient on its own
- [x] ~~Wire up Sentry error tracking (backend + frontend + scraper)~~ — shipped 2026-09-25,
      staging `4bcdbb9`. 3 new Sentry projects under org `alonso-vazquez-ng` (`alfred-backend`,
      `alfred-scraper`, `alfred-frontend`), gated on empty `SENTRY_DSN` = off (same convention as
      reflip). Went beyond bootstrap: added explicit `capture_exception()` at every existing
      except block across `ingest_worker.py`/`gemini_merge_resolve.py`/`telegram.py`/
      `whatsapp.py`/`scraper/main.py` that previously only logged and swallowed a real failure —
      the same silent-failure pattern behind the 2026-09-21 resolver `call_timeout` incident that
      motivated this item. Live-verified end-to-end for all 3 projects: real
      `capture_message()`/triggered-error events sent and confirmed server-side via the Sentry
      MCP, including a real Playwright-triggered uncaught error proving `SentryFlutter.init`'s
      automatic zone-based capture actually fires (not just present in the bundle). `SENTRY_DSN`/
      `ENVIRONMENT` set on all 4 Cloud Run services + both Vercel projects; `alfred-backend-staging`/
      `alfred-scraper-staging` redeployed and health-checked live. Prod Cloud Run deploys on the
      `staging→main` merge via the `deploy-prod-on-main` Cloud Build trigger (corrected
      2026-10-01 — this line used to say there was no auto-deploy) — frontend prod deploys via
      Vercel's normal auto-deploy-on-push.
- [x] ~~Overview tab manual walkthrough replay toggle~~ — shipped 2026-09-10, staging `6835304`, Playwright-verified live
- [x] ~~Dev/User (beta) view split for Add Property~~ — shipped 2026-09-09, staging
- [x] ~~Post-training walkthrough panel~~ — shipped 2026-09-09 (Parts A/B/C), staging
- [x] ~~Live E2E test of photo triage through the actual SSE /scrape→/ingest→/merge flow~~ — done 2026-09-09; also surfaced and fixed a real pre-existing bug (curated_photos/rejected_photos weren't persisting)
- [x] ~~Time photo-triage latency on a real 100+-photo listing~~ — attempted 2026-09-09; two real large listings only yielded 7 and 32 candidate photos (Firecrawl's markdown scrape doesn't reach Airbnb's full lazy-loaded gallery) — the "100+" scenario may not be reachable with the current scraping method at all, so treat this as closed unless a different scraping approach comes up
- [x] ~~AI assistant for host support~~ — decided 2026-09-09: no-go, do FAQ instead — see next item
- [x] ~~Restructure `guide.html` into 3 sections + add FAQ~~ — shipped 2026-09-09: tabbed into Add Property / Property Enhancement / Guest Experience / FAQ, Playwright-verified (tab switching, keyboard nav, lightbox)
- [x] ~~Investigate the parallel-session files found 2026-09-10 (`welcome.py`, `property_card.dart`)~~ — resolved 2026-09-10: this session's own work (guest-link 500 crash + Step 0 overlap fixes), committed `a7a103a`, deployed to staging
