import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import '../widgets/aurora_background.dart';
import '../widgets/property_card.dart';
import '../widgets/property_detail_drawer.dart';
import 'edit_property_screen.dart';
import '../widgets/training_result_dialogs.dart';
import '../widgets/property_expanded_view.dart';
import '../widgets/archived_chats_dialog.dart';
import '../widgets/chat_live_dialog.dart';
import 'add_property_screen.dart';
import '../widgets/generate_guest_link_dialog.dart';
import '../widgets/feedback_dialog.dart';
import '../widgets/profile_dialog.dart';
import '../widgets/host_settings_dialog.dart';
import '../widgets/welcome_walkthrough_dialog.dart';
import '../services/push_notification_service.dart';
import '../services/api_client.dart';
import '../utils/guest_state.dart';
import '../utils/property_phase.dart';
import '../utils/walkthrough_prefs.dart';
import '../widgets/alfred_writing.dart';
import 'auth_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>> _properties = [];
  Map<String, bool> _hasEscalation = {};
  Map<String, bool> _hasEmergency = {};
  Map<String, List<Map<String, dynamic>>> _conversationPreviews = {};
  // booking_id -> guests row (name + stay dates), for the pills and card states.
  Map<String, Map<String, dynamic>> _guestsByBooking = {};
  bool _loading = true;
  // True once one property load has succeeded. Until then an empty list means
  // "we don't know", never "this host has no properties".
  bool _loadedOnce = false;
  static const _loadTimeout = Duration(seconds: 20);

  // Host impact stats (get_host_stats RPC). Null until first load.
  Map<String, dynamic>? _hostStats;
  String? _hostAvatarUrl;
  bool _isDev = false;
  // First-login "Welcome to Alfred" modal (host_profiles.welcome_modal_seen,
  // not SharedPreferences — see migrations/2026-09-24_welcome_modal_seen.sql
  // for why). _hostProfileLoaded/_welcomeModalDecided guard against a race
  // between this and _loadProperties (whichever finishes last decides) and
  // against the check re-firing on the 10s silent poll/realtime.
  bool _welcomeModalSeen = false;
  bool _hostProfileLoaded = false;
  bool _welcomeModalDecided = false;
  // Part A of the User-mode post-training walkthrough (Step 0) — the
  // dashboard nudge shown on any Ready card. Step 0 points at both +Guest
  // and Settings, so it only actually dismisses once BOTH the account-wide
  // Settings walkthrough (Part B, changed 2026-09-19 — was per-property) and
  // the global Guest Link walkthrough (Part C) have been seen — see
  // _showStep0Hint below.
  bool _settingsWalkthroughSeen = false;
  bool _guestLinkWalkthroughSeen = true;

  StreamSubscription? _convStreamSub;
  StreamSubscription? _guestStreamSub;
  StreamSubscription? _propertyStreamSub;
  Timer? _silentRefreshTimer;

  // Push-notification edge detection
  final Map<String, bool> _prevRequiresAttention = {};
  // Scrape-quality failsafe (2026-09-17) edge detection — true while a
  // background re-scrape is pending for that property. No push/email channel
  // exists for hosts; this dashboard's own realtime subscription (below) is
  // the only place a host reliably learns the retry resolved, so the toast
  // fires here rather than on whichever screen happened to be open 5 minutes
  // ago when the retry was scheduled.
  final Map<String, bool> _prevScrapeRetryPending = {};
  // Centralized "training just finished" popup (2026-09-17) — see
  // _checkTrainingCompletion below. This dashboard is the one screen
  // guaranteed to stay alive for as long as the app is open, even while the
  // property drawer or EditPropertyScreen is open on top of it (both are
  // pushed as additional routes, never replacing this one) — so it's the
  // single owner of this popup for every flow that can finish a training/
  // merge cycle, not just first-time property creation (which already
  // handles its own popup locally, since it can't be navigated away from
  // mid-run). Tracks each property's last-known status so a transition can
  // be detected regardless of which action caused it.
  final Map<String, String?> _prevPropertyStatus = {};
  static const _dialogBSuccessStatuses = {'Trained', 'Merged', 'Fully_Trained'};
  // Id of the property currently being created on an open Add Property
  // screen, if any -- that screen already shows its own popups locally for
  // its first training run (see its own field comment), so this background
  // watcher must skip it entirely or the two independently show competing
  // popups for the same event, landing on top of each other on the same
  // root navigator. Set when Add Property screen reports its id, cleared
  // once that screen is closed. Confirmed live 2026-09-21 -- this was the
  // actual cause of "two stacked popups" during first-time property
  // creation, despite this class's own field comment above already
  // describing the intended exclusion.
  String? _activeAddPropertyId;
  // Serializes result popups so two properties finishing close together show
  // one at a time instead of stacking two barrierDismissible:false dialogs.
  final List<Future<void> Function()> _resultDialogQueue = [];
  bool _resultDialogShowing = false;
  String _notifPermission = 'default';
  bool _showNotifChip = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _notifPermission = PushNotificationService.permissionState;
    _loadHostStats();
    _loadHostAvatar();
    _loadWalkthroughSeenIds();
    _loadProperties().then((_) {
      if (!mounted) return;
      // Safety net: Supabase free-tier realtime can lag or silently drop
      // updates to low-traffic tables (conversations, properties). A short
      // silent re-fetch closes any gap the streams miss, without the spinner
      // flash the old 30s reload caused. It also retries a failed first load.
      _silentRefreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
        if (mounted) _loadProperties(silent: true);
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _convStreamSub?.cancel();
    _guestStreamSub?.cancel();
    _propertyStreamSub?.cancel();
    _silentRefreshTimer?.cancel();
    super.dispose();
  }

  // Supabase realtime WebSockets can silently drop while a tab is backgrounded.
  // On resume, tear down and re-subscribe so updates flow again instantly.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _convStreamSub?.cancel();
      _guestStreamSub?.cancel();
      _propertyStreamSub?.cancel();
      _subscribeRealtime();
    }
  }

  // [silent=true] skips toggling _loading so the safety-net timer and the
  // post-resolve optimistic refresh don't blank the UI. Used for background
  // syncs; user-initiated loads pass [silent=false] so the spinner shows.
  Future<void> _loadProperties({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final data = await Supabase.instance.client
          .from('properties')
          .select(
              'id, name, status, airbnb_url, created_at, master_json, file_fingerprints, Conflict_status, ingest_heartbeat_at, scrape_retry')
          .isFilter('deleted_at', null)
          .order('created_at', ascending: false)
          .timeout(_loadTimeout);

      final properties = List<Map<String, dynamic>>.from(data);

      Map<String, bool> hasEscalation = {};
      Map<String, bool> hasEmergency = {};
      Map<String, List<Map<String, dynamic>>> previews = {};
      Map<String, Map<String, dynamic>> guestNames = {};
      if (properties.isNotEmpty) {
        final ids = properties.map((p) => p['id'] as String).toList();
        final guests = await Supabase.instance.client
            .from('guests')
            .select(
                'property_id, booking_id, name, check_in, check_out, stay_timezone')
            .inFilter('property_id', ids)
            .timeout(_loadTimeout);
        for (final g in guests) {
          final bid = g['booking_id'] as String?;
          if (bid != null) guestNames[bid] = Map<String, dynamic>.from(g);
        }
        final convRows = await Supabase.instance.client
            .from('conversations')
            .select(
                'id, property_id, booking_id, mode, requires_attention, escalation_reason, has_guest_message, last_message_at, archived_at')
            .inFilter('property_id', ids)
            .isFilter('archived_at', null)
            .order('created_at', ascending: false)
            .timeout(_loadTimeout);

        _processConversations(convRows, guestNames, hasEscalation, hasEmergency, previews);
        await _catchUpActivity(convRows);
      }

      // 2026-09-18: run the same "did a job just finish" edge-detection here,
      // not just from the realtime stream. Confirmed live (staging, isolated
      // QA property): a plain status/scrape_retry write can arrive at the
      // dashboard's realtime subscription anywhere from instantly to not at
      // all -- Supabase's own free-tier realtime is already documented above
      // as able to silently drop updates, which is exactly why this 10s poll
      // exists for _properties in the first place. It was only ever wired to
      // refresh the card data, leaving the completion popup as the one thing
      // with no fallback -- a dropped realtime event meant it never fired at
      // all, even though the card would go on to correct itself within 10s.
      // Both check functions share their edge-detection state with the
      // realtime path, so calling from both is safe: whichever source sees
      // the transition first fires it, the other just finds nothing changed.
      final announced = _checkScrapeRetryResolved(properties);
      _checkTrainingCompletion(properties, skipIds: announced);

      if (mounted) {
        final first = !_loadedOnce;
        setState(() {
          _properties = properties;
          _hasEscalation = hasEscalation;
          _hasEmergency = hasEmergency;
          _conversationPreviews = previews;
          _guestsByBooking = guestNames;
          _loadedOnce = true;
        });
        // The first success can come from "Try again" or the silent timer,
        // so what depends on it lives here and not in initState.
        if (first) {
          _subscribeRealtime();
          _maybeShowWelcomeModal();
        }
        // Piggybacks on this call's existing cadence (initial load, the 10s
        // silent timer, post-chat-resolve refresh) instead of threading a
        // refresh callback through every possible Guest Link/Host Chat entry
        // point — Part C's "seen" flag can flip several dialogs deep (e.g.
        // GenerateGuestLinkDialog → ChatLiveDialog), so catching it here is
        // simpler than chasing every call site.
        _loadWalkthroughSeenIds();
      }
    } catch (e) {
      debugPrint('Failed to load properties: $e');
      // Before the first success the body itself shows the error. Silent
      // refreshes must not surface SnackBar errors — they fire every 10s in
      // the background and the user can't act on them.
      if (mounted && !silent && _loadedOnce) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  "We couldn't refresh your properties. Check your connection.")),
        );
      }
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  // Poll leg of the 30 s "Alfred is active" window: the last two minutes of
  // guest/Alfred messages in the shown conversations. Covers opening the page
  // mid-conversation and a dropped realtime event. Silent on failure: the
  // pill then just falls back to its stay/messaged colour.
  Future<void> _catchUpActivity(List<dynamic> convRows) async {
    try {
      final ids = [
        for (final c in convRows)
          if (c['archived_at'] == null) c['id'] as String,
      ];
      if (ids.isEmpty) return;
      final since = DateTime.now()
          .toUtc()
          .subtract(AlfredActivity.catchUpAge)
          .toIso8601String();
      final rows = await Supabase.instance.client
          .from('messages')
          .select('conversation_id, sender_type, created_at')
          .inFilter('conversation_id', ids)
          .inFilter('sender_type', ['guest', 'ai'])
          .gte('created_at', since)
          .timeout(_loadTimeout);
      AlfredActivity.instance
          .catchUp(List<Map<String, dynamic>>.from(rows));
    } catch (_) {}
  }

  void _processConversations(
    List<dynamic> convRows,
    Map<String, Map<String, dynamic>> guests,
    Map<String, bool> esc,
    Map<String, bool> emer,
    Map<String, List<Map<String, dynamic>>> previews,
  ) {
    for (final c in convRows) {
      // Archived conversations drop off the dashboard active list. The load
      // path already filters these out in SQL; this also handles the realtime
      // stream path, where a cron/API archive pushes the row with archived_at set.
      if (c['archived_at'] != null) continue;
      final pid = c['property_id'] as String;
      final bid = c['booking_id'] as String? ?? '';
      if (c['requires_attention'] == true) {
        esc[pid] = true;
        final reason = c['escalation_reason'] as String?;
        if (reason != null && reason.startsWith('emergency_')) {
          emer[pid] = true;
        }
      }
      final merged = <String, dynamic>{
        ...withStay(Map<String, dynamic>.from(c), guests[bid]),
        'guestName': guests[bid]?['name'] as String? ?? 'Guest',
      };
      previews[pid] = [...(previews[pid] ?? []), merged];
    }
    // Emergency, needs you, host live, in their stay, has written, quiet; the
    // newest message first inside each. Purple does not reorder, so the list
    // never jumps while Alfred writes, and the order is the same every load.
    final now = DateTime.now();
    for (final pid in previews.keys) {
      previews[pid]!.sort((a, b) => compareConversations(a, b, now));
    }
    _checkForNewEscalations(convRows);
  }

  String _resolvePropertyName(String propertyId) {
    final p = _properties.firstWhere(
      (x) => x['id'] == propertyId,
      orElse: () => <String, dynamic>{},
    );
    return p['name'] as String? ?? 'Property';
  }

  Future<void> _checkForNewEscalations(List<dynamic> rows) async {
    for (final row in rows) {
      final id = row['id'] as String?;
      if (id == null) continue;
      final current = row['requires_attention'] == true;
      final hadPrev = _prevRequiresAttention.containsKey(id);
      final previous = _prevRequiresAttention[id] ?? false;
      _prevRequiresAttention[id] = current;

      // Only fire on a confirmed false→true edge — skip the seeding pass
      // (no previous entry means we're learning the row for the first time).
      if (!hadPrev || !current || previous) continue;

      if (PushNotificationService.permissionState == 'default') {
        await PushNotificationService.requestPermission();
        if (mounted) {
          setState(() => _notifPermission = PushNotificationService.permissionState);
        }
      }
      if (PushNotificationService.permissionState != 'granted') continue;
      // Phone alerts on: this device already gets one from the push worker.
      if (await PushNotificationService.isPushOn()) continue;

      final propertyId = row['property_id'] as String? ?? '';
      final bookingId = row['booking_id'] as String? ?? '';
      final reason = row['escalation_reason'] as String?;
      final isEmergency = reason?.startsWith('emergency_') == true;
      final propertyName = _resolvePropertyName(propertyId);

      PushNotificationService.showEscalationAlert(
        propertyName: propertyName,
        bookingId: bookingId,
        reason: reason,
        isEmergency: isEmergency,
        onTap: () {
          if (!mounted) return;
          ChatLiveDialog.show(
            context,
            bookingId: bookingId,
            propertyId: propertyId,
            propertyName: propertyName,
            onResolved: _onChatResolved,
          );
        },
      );
    }
  }

  // Scrape-quality failsafe (2026-09-17) — fires the "fully trained" toast
  // the moment a background re-scrape resolves cleanly (pending -> cleared)
  // for a property that's still in a healthy trained state. Skips the
  // give-up case (attempts>=2, next_retry_at null) on purpose: that's a
  // "please check your link" situation, not a success notification, and is
  // already surfaced persistently on the property's own Overview tab rather
  // than as a one-off toast that could be missed.
  // Returns the property ids this pass just announced, so _checkTrainingCompletion
  // (called right after, on the same batch) doesn't also fire a second, duplicate
  // popup for a property whose status genuinely changed as part of the same retry
  // (e.g. the resume_run path, which flips through "Ingesting" on its way back to
  // Merged/Trained).
  Set<String> _checkScrapeRetryResolved(List<Map<String, dynamic>> rows) {
    const healthyStatuses = {'Merged', 'Trained', 'Fully_Trained'};
    final announced = <String>{};
    for (final row in rows) {
      final id = row['id'] as String?;
      if (id == null || id == _activeAddPropertyId) continue;
      final retry = row['scrape_retry'] as Map<String, dynamic>?;
      // retrying==true added 2026-09-17 -- without it, a host-submitted link
      // fix (which sets retrying on top of a prior give-up shape, so
      // next_retry_at stays null) was never seen as "pending" here, so its
      // clean-success case could never fire this popup either — only the
      // fully-automatic background retry (which always sets a real future
      // next_retry_at) could.
      final current = retry != null &&
          (retry['retrying'] == true ||
              (retry['attempts'] != null && retry['next_retry_at'] != null));
      final hadPrev = _prevScrapeRetryPending.containsKey(id);
      final previous = _prevScrapeRetryPending[id] ?? false;
      _prevScrapeRetryPending[id] = current;

      if (!hadPrev || current || !previous) continue; // only a confirmed true->false edge
      if (!healthyStatuses.contains(row['status'])) continue;

      // 2026-09-18: this used to show a small SnackBar instead of the big
      // "trained" popup -- a link-retry that needs no re-merge leaves the
      // status label unchanged (e.g. "Merged" the whole time), so
      // _checkTrainingCompletion's status-transition check never saw a
      // change and never fired anything. This edge (scrape_retry pending ->
      // resolved) is the one signal that's actually correct for this case,
      // so it now drives the same popup every other completion uses.
      final name = row['name'] as String? ?? 'Your property';
      announced.add(id);
      _enqueueResultDialog(() => showTrainedResultDialog(
            context,
            name,
            propertyId: id,
            onDismiss: () => Navigator.of(context, rootNavigator: true)
                .popUntil((r) => r.isFirst),
            onCreateGuestLink: () => _createGuestLinkFrom(row),
          ));
    }
    return announced;
  }

  // Centralized "training just finished" popup (2026-09-17) — see the field
  // comment on _prevPropertyStatus for why this lives here and not on the
  // screen that triggered the run. Fires the same "fully trained" or
  // "conflicts to resolve" popup add_property_screen.dart already shows for
  // first-time training, for every OTHER flow that can also finish one:
  // retraining with new files, resolving conflicts, fixing a broken Airbnb
  // link, or resuming a stalled property.
  void _checkTrainingCompletion(List<Map<String, dynamic>> rows, {Set<String> skipIds = const {}}) {
    for (final row in rows) {
      final id = row['id'] as String?;
      if (id == null || skipIds.contains(id) || id == _activeAddPropertyId) {
        continue;
      }
      final status = row['status'] as String?;
      final hadPrev = _prevPropertyStatus.containsKey(id);
      final previous = _prevPropertyStatus[id];
      _prevPropertyStatus[id] = status;

      // Seeding pass -- this property's first row since the dashboard
      // subscribed (e.g. app just opened, or navigated back after this
      // property was created elsewhere). Don't treat "already Trained
      // before we ever looked" as "just finished".
      if (!hadPrev) continue;
      if (previous == status) continue; // no transition

      final name = row['name'] as String? ?? '';
      if (status == 'Conflict_Pending') {
        _enqueueResultDialog(() => showConflictResultDialog(
              context,
              _conflictCountFor(row),
              name,
              // Clear back to the bare dashboard first (whatever screen this
              // fired on top of -- Edit Property, an already-open drawer,
              // anything) before going straight to Edit Property, where the
              // conflicts are actually shown -- not the drawer, which just
              // has its own Resolve button that routed here anyway (the
              // redundant loop this was fixed to remove, 2026-09-21).
              onResolve: () {
                Navigator.of(context, rootNavigator: true)
                    .popUntil((r) => r.isFirst);
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => EditPropertyScreen(
                    property: row,
                    isDev: _isDev,
                    onResolved: () => _loadProperties(silent: true),
                  ),
                )).then((_) => _loadProperties());
              },
            ));
      } else if (_dialogBSuccessStatuses.contains(status) &&
          !_dialogBSuccessStatuses.contains(previous)) {
        // Treats Trained/Merged/Fully_Trained as one "already done" group --
        // otherwise a background auto-remerge of an already-Trained property
        // (safe per _SAFE_TO_AUTO_REMERGE on the backend) would flip it to
        // "Merged" and re-fire this popup for a background action the host
        // never asked for.
        _enqueueResultDialog(() => showTrainedResultDialog(
              context,
              name,
              propertyId: id,
              caveat: _scrapeRetryCaveatFor(row['scrape_retry']),
              onDismiss: () => Navigator.of(context, rootNavigator: true)
                  .popUntil((r) => r.isFirst),
              onCreateGuestLink: () => _createGuestLinkFrom(row),
            ));
      }
    }
  }

  int _conflictCountFor(Map<String, dynamic> row) {
    final report = (row['master_json']
        as Map<String, dynamic>?)?['conflict_report'] as List<dynamic>?;
    return report?.length ?? 0;
  }

  // Mirrors add_property_screen.dart's _scrapeRetryCaveat exactly, so the
  // caveat text is identical no matter which screen shows this popup.
  String? _scrapeRetryCaveatFor(dynamic retryField) {
    final retry = retryField as Map<String, dynamic>?;
    if (retry == null || retry['attempts'] == null) return null;
    final gaveUp = retry['next_retry_at'] == null;
    return gaveUp
        ? "Alfred couldn't fully read your Airbnb listing after a couple of tries — the link may be outdated or private. Check it from the property's Overview tab."
        : "Alfred couldn't fully read your Airbnb listing this time. We'll try again automatically shortly.";
  }

  void _enqueueResultDialog(Future<void> Function() show) {
    _resultDialogQueue.add(show);
    _drainResultDialogQueue();
  }

  Future<void> _drainResultDialogQueue() async {
    if (_resultDialogShowing) return;
    _resultDialogShowing = true;
    while (_resultDialogQueue.isNotEmpty) {
      if (!mounted) break;
      final show = _resultDialogQueue.removeAt(0);
      await show();
    }
    _resultDialogShowing = false;
  }

  void _subscribeRealtime() {
    final ids = _properties.map((p) => p['id'] as String).toList();
    if (ids.isEmpty) return;

    _propertyStreamSub = Supabase.instance.client
        .from('properties')
        .stream(primaryKey: ['id'])
        .inFilter('id', ids)
        .listen((rows) {
          if (!mounted) return;
          final announced = _checkScrapeRetryResolved(rows);
          _checkTrainingCompletion(rows, skipIds: announced);
          final byId = {for (final p in rows) p['id'] as String: p};
          final updated = _properties
              .map((p) {
                final fresh = byId[p['id'] as String];
                return fresh != null ? {...p, ...fresh} : p;
              })
              // B5: if a property is soft-deleted in another session, the stream
              // pushes the row with deleted_at set — drop it so it disappears
              // immediately instead of lingering with status "deleted".
              .where((p) => p['deleted_at'] == null)
              .toList();
          setState(() => _properties = updated);
        });

    _convStreamSub = Supabase.instance.client
        .from('conversations')
        .stream(primaryKey: ['id'])
        .inFilter('property_id', ids)
        .listen((rows) {
          if (!mounted) return;
          final Map<String, bool> esc = {};
          final Map<String, bool> emer = {};
          final Map<String, List<Map<String, dynamic>>> previews = {};
          _processConversations(rows, _guestsByBooking, esc, emer, previews);
          setState(() {
            _hasEscalation = esc;
            _hasEmergency = emer;
            _conversationPreviews = previews;
          });
        });

    _guestStreamSub = Supabase.instance.client
        .from('guests')
        .stream(primaryKey: ['id'])
        .inFilter('property_id', ids)
        .listen((rows) {
          if (!mounted) return;
          final byBooking = <String, Map<String, dynamic>>{};
          for (final g in rows) {
            final bid = g['booking_id'] as String?;
            if (bid != null) byBooking[bid] = Map<String, dynamic>.from(g);
          }
          setState(() {
            _guestsByBooking = byBooking;
          });
        });
  }

  // Impact stats for the dashboard strip (single RPC call, scoped to the host
  // by auth.uid() inside the SECURITY DEFINER function). Best-effort — the
  // strip simply hides if this fails.
  Future<void> _loadHostStats() async {
    try {
      final res = await Supabase.instance.client.rpc('get_host_stats');
      if (mounted && res is Map) {
        setState(() => _hostStats = Map<String, dynamic>.from(res));
      }
    } catch (_) {
      // Ignore — no stats strip rather than an error.
    }
  }

  Future<void> _loadHostAvatar() async {
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) return;
      final row = await Supabase.instance.client
          .from('host_profiles')
          .select('avatar_url, is_dev, welcome_modal_seen')
          .eq('id', uid)
          .maybeSingle();
      if (mounted) {
        setState(() {
          _hostAvatarUrl = row?['avatar_url'] as String?;
          _isDev = row?['is_dev'] as bool? ?? false;
          _welcomeModalSeen = row?['welcome_modal_seen'] as bool? ?? false;
          _hostProfileLoaded = true;
        });
        _maybeShowWelcomeModal();
      }
    } catch (_) {
      // Ignore — fall back to the default person glyph.
    }
  }

  // Shows the first-login onboarding modal at most once per app load, once
  // BOTH _loadProperties and _loadHostAvatar have succeeded at least once —
  // whichever finishes last is the one that actually triggers it, so there's
  // no race between "do we know _properties.isEmpty" and "do we know
  // welcome_modal_seen."
  void _maybeShowWelcomeModal() {
    if (_welcomeModalDecided || !_hostProfileLoaded || !_loadedOnce) return;
    _welcomeModalDecided = true;
    if (_properties.isEmpty && !_welcomeModalSeen) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final result = await WelcomeWalkthroughDialog.show(context);
        await _markWelcomeModalSeen();
        if (result == 'add_property' && mounted) _openAddProperty();
      });
    }
  }

  Future<void> _markWelcomeModalSeen() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await Supabase.instance.client
          .from('host_profiles')
          .upsert({'id': uid, 'welcome_modal_seen': true});
    } catch (_) {
      // Best-effort — worst case the modal shows once more on a later login.
    }
  }

  Future<void> _loadWalkthroughSeenIds() async {
    final settingsSeen = await WalkthroughPrefs.isPostTrainingSeen();
    final guestLinkSeen = await WalkthroughPrefs.isGuestLinkWalkthroughSeen();
    if (mounted) {
      setState(() {
        _settingsWalkthroughSeen = settingsSeen;
        _guestLinkWalkthroughSeen = guestLinkSeen;
      });
    }
  }

  bool _showStep0Hint(Map<String, dynamic> property) {
    if (_isDev) return false;
    if (!isPropertyReady(property)) return false;
    if (_settingsWalkthroughSeen && _guestLinkWalkthroughSeen) return false;
    // Only the first Ready property on the dashboard shows the hint — not
    // every Ready card. Toggling "Show walkthrough again" replays it there
    // only, same reasoning.
    final firstReady = _properties.firstWhere(
      isPropertyReady,
      orElse: () => const <String, dynamic>{},
    );
    return firstReady['id'] == property['id'];
  }

  Widget _profileGlyph(double size, Color color) {
    final url = _hostAvatarUrl;
    if (url != null && url.isNotEmpty) {
      return CircleAvatar(
        radius: size / 2,
        backgroundColor: Colors.transparent,
        backgroundImage: NetworkImage(url),
      );
    }
    return Icon(Icons.person_outline_rounded, size: size, color: color);
  }

  Future<void> _openProfile() async {
    await ProfileDialog.show(context, propertyCount: _properties.length);
    // The host may have changed their avatar — refresh the app-bar glyph.
    _loadHostAvatar();
  }

  Future<void> _logout() async {
    await PushNotificationService.disablePushForSignOut();
    await Supabase.instance.client.auth.signOut();
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthScreen()),
        (_) => false,
      );
    }
  }

  void _openAddProperty() async {
    // The Add Property screen pops with the new property's id when the host
    // taps "Create guest link" on its training-finished popup.
    final createLinkFor = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => AddPropertyScreen(
          showWalkthrough: _properties.isEmpty,
          isDev: _isDev,
          onPropertyIdKnown: (id) => _activeAddPropertyId = id,
        ),
      ),
    );
    // Add Property screen is gone now (its own local popups already handled
    // this property's first training run start to finish) -- stop skipping
    // it in the background watcher below and pick up its final state here.
    _activeAddPropertyId = null;
    await _loadProperties();
    if (createLinkFor != null && mounted) {
      final p = _properties.where((x) => x['id'] == createLinkFor).firstOrNull;
      if (p != null) _openGuestLink(p);
    }
  }

  void _openDrawer(Map<String, dynamic> property) {
    showGeneralDialog(
      context: context,
      // Was dismissible by tapping outside -- the drawer holds editable
      // state (the Knowledge text field, in-progress conflict-questionnaire
      // answers) that a stray outside tap would silently discard, the same
      // data-loss class fixed for ProfileDialog. The drawer's own explicit
      // close (X) button is still the way out.
      barrierDismissible: false,
      barrierLabel: 'Close',
      barrierColor: Colors.black38,
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, __, ___) => Align(
        alignment: Alignment.centerRight,
        child: PropertyDetailDrawer(
          property: property,
          onRefresh: _loadProperties,
          isDev: _isDev,
        ),
      ),
      transitionBuilder: (_, anim, __, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero)
            .animate(CurvedAnimation(parent: anim, curve: AppTheme.standardEasing)),
        child: child,
      ),
      // The drawer's own Part B walkthrough (User mode) may mark the shared
      // post-training flag seen while open — refresh so Step 0's dashboard
      // hint (Part A) stops showing for this property without a full reload.
    ).then((_) => _loadWalkthroughSeenIds());
  }

  void _openExpandedView(Map<String, dynamic> property) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, __, ___) => PropertyExpandedView(
        property: property,
        activeConversations: _conversationPreviews[property['id']] ?? [],
        onChatResolved: _onChatResolved,
        isDev: _isDev,
      ),
      transitionBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween(begin: 0.92, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  void _openChatLive(String bookingId, String propertyId) {
    ChatLiveDialog.show(
      context,
      bookingId: bookingId,
      propertyId: propertyId,
      propertyName: _resolvePropertyName(propertyId),
      onResolved: _onChatResolved,
    );
  }

  // Optimistic dashboard refresh after the host resolves an escalation from
  // any chat dialog. Silent — no spinner. Closes the gap between the resolve
  // API returning and Supabase realtime propagating the conversation update.
  void _onChatResolved() {
    if (mounted) {
      _loadProperties(silent: true);
      _loadHostStats();
    }
  }

  // "Create guest link" on a training-finished popup: back to the dashboard,
  // then the guest link form for that property.
  void _createGuestLinkFrom(Map<String, dynamic> property) {
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    _openGuestLink(property);
  }

  void _openGuestLink(Map<String, dynamic> property) {
    showDialog(
      context: context,
      builder: (_) => GenerateGuestLinkDialog(property: property, isDev: _isDev),
    ).then((_) => _loadWalkthroughSeenIds());
  }

  // The card's × during Processing (2026-09-19) -- kills the in-flight run
  // and wipes the property, whether it's genuinely stuck or the host just
  // wants to abandon it. Reuses the same soft-delete endpoint the drawer's
  // "Delete Forever" already calls; the backend clears ingest_run_id as
  // part of that update, which is what fences out the in-flight background
  // task (see supabase_client.soft_delete_property's comment) rather than
  // needing an actual Cloud Tasks cancellation call. The card itself drops
  // off this dashboard the same way any other soft-deleted property already
  // does (D5), via the existing realtime stream -- no extra wiring needed.
  Future<void> _deleteProcessingProperty(Map<String, dynamic> property) async {
    final name = property['name'] as String? ?? 'this property';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.palette.surface,
        title: const Text('Stop and delete this property?'),
        content: Text(
          'This cancels training on "$name" right now and permanently deletes '
          "it — including anything already uploaded. You'll need to add it "
          'again from scratch. This can\'t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: context.palette.danger, foregroundColor: context.palette.onFill),
            child: const Text('Delete Forever'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final token = Supabase.instance.client.auth.currentSession?.accessToken;
      await ApiClient.postJson(
        '/api/property/${property['id']}/soft-delete',
        const {},
        bearer: token,
      );
    } catch (e) {
      if (mounted) {
        final msg = e is ApiException ? e.userMessage : '$e';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Delete failed: $msg', style: context.onFillStyle),
              backgroundColor: context.palette.danger),
        );
      }
    }
  }

  void _openArchivedChats(Map<String, dynamic> property) {
    showDialog(
      context: context,
      builder: (_) => ArchivedChatsDialog(
        propertyId: property['id'] as String,
        propertyName: property['name'] as String? ?? 'Property',
      ),
    );
  }

  void _openCalendar(Map<String, dynamic> property) {
    final palette = context.palette;
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(children: [
          Icon(Icons.calendar_month_rounded, color: palette.primary),
          const SizedBox(width: 10),
          const Text('Reservations'),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: palette.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.calendar_month_rounded,
                  size: 36, color: palette.primary),
            ),
            const SizedBox(height: 16),
            Text(
              property['name'] as String? ?? 'Property',
              style: GoogleFonts.manrope(
                  fontWeight: FontWeight.w500, fontSize: 15),
            ),
            const SizedBox(height: 8),
            Text(
              'Reservations calendar coming soon.',
              style: GoogleFonts.manrope(
                  color: palette.textSecondary, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeController,
      builder: (context, _) => _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final palette = context.palette;
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    final screenW = MediaQuery.of(context).size.width;
    final isNarrow = screenW < 480;
    final isMedium = screenW < 700;

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: AppBar(
              backgroundColor: palette.glassTint,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              title: Row(
                children: [
                  Icon(Icons.home_work_outlined,
                      color: palette.textPrimary, size: 22),
                  const SizedBox(width: 10),
                  Text(
                    'Alfred',
                    style: GoogleFonts.marcellus(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w400,
                      fontSize: 22,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
              actions: [
                if (_notifPermission == 'denied' && _showNotifChip)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Center(
                      child: isMedium
                          ? IconButton(
                              tooltip: 'Notifications blocked — enable in browser settings',
                              icon: Icon(
                                Icons.notifications_off_rounded,
                                size: 18,
                                color: palette.warning,
                              ),
                              onPressed: () => setState(() => _showNotifChip = false),
                            )
                          : Chip(
                              avatar: Icon(
                                Icons.notifications_off_rounded,
                                size: 14,
                                color: palette.warning,
                              ),
                              label: Text(
                                'Enable notifications in browser settings',
                                style: GoogleFonts.manrope(
                                  fontSize: 11,
                                  color: palette.textPrimary,
                                ),
                              ),
                              backgroundColor: palette.warningContainer,
                              side: BorderSide(color: palette.warning.withValues(alpha: 0.35)),
                              onDeleted: () => setState(() => _showNotifChip = false),
                              deleteIconColor: palette.textSecondary,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                    ),
                  ),
                if (!isNarrow)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: isMedium ? 140 : 240),
                        child: Text(
                          email,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.manrope(
                              fontSize: 13, color: palette.textSecondary),
                        ),
                      ),
                    ),
                  ),
                if (!isNarrow)
                  IconButton(
                    tooltip: 'Profile',
                    icon: _profileGlyph(22, palette.textSecondary),
                    onPressed: _openProfile,
                  ),
                IconButton(
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings_outlined, size: 18),
                  onPressed: () => HostSettingsDialog.show(context)
                      .then((_) => _loadWalkthroughSeenIds()),
                ),
                IconButton(
                  tooltip: 'Host setup guide',
                  icon: const Icon(Icons.help_outline_rounded, size: 18),
                  onPressed: () => launchUrl(
                    Uri.base.resolve('guide.html'),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
                IconButton(
                  tooltip: 'Send feedback',
                  icon: const Icon(Icons.feedback_outlined, size: 18),
                  onPressed: () =>
                      FeedbackDialog.show(context, route: 'dashboard'),
                ),
                IconButton(
                  tooltip: themeController.isDark
                      ? 'Switch to Daylight'
                      : 'Switch to Midnight',
                  icon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    transitionBuilder: (child, anim) => RotationTransition(
                      turns: anim,
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                    child: Icon(
                      themeController.isDark
                          ? Icons.light_mode_rounded
                          : Icons.dark_mode_rounded,
                      key: ValueKey(themeController.isDark),
                      size: 18,
                    ),
                  ),
                  onPressed: () async {
                    await themeController.toggle();
                  },
                ),
                if (isNarrow)
                  // Narrow screens hide the inline email (no room in the bar),
                  // so surface identity + logout together behind an account menu.
                  PopupMenuButton<String>(
                    tooltip: 'Account',
                    icon: _profileGlyph(24, palette.textSecondary),
                    color: palette.surface,
                    onSelected: (v) {
                      if (v == 'logout') _logout();
                      if (v == 'profile') _openProfile();
                    },
                    itemBuilder: (ctx) => [
                      PopupMenuItem<String>(
                        enabled: false,
                        child: Text(
                          email.isEmpty ? 'Signed in' : email,
                          style: GoogleFonts.manrope(
                              fontSize: 12, color: palette.textSecondary),
                        ),
                      ),
                      const PopupMenuDivider(),
                      PopupMenuItem<String>(
                        value: 'profile',
                        child: Row(
                          children: [
                            Icon(Icons.person_outline_rounded,
                                size: 16, color: palette.textSecondary),
                            const SizedBox(width: 8),
                            const Text('Profile'),
                          ],
                        ),
                      ),
                      PopupMenuItem<String>(
                        value: 'logout',
                        child: Row(
                          children: [
                            Icon(Icons.logout_rounded,
                                size: 16, color: palette.textSecondary),
                            const SizedBox(width: 8),
                            const Text('Logout'),
                          ],
                        ),
                      ),
                    ],
                  )
                else
                  TextButton.icon(
                    onPressed: _logout,
                    icon: const Icon(Icons.logout_rounded, size: 17),
                    label: const Text('Logout'),
                    style: TextButton.styleFrom(
                      foregroundColor: palette.textSecondary,
                      textStyle: GoogleFonts.manrope(
                          fontWeight: FontWeight.w500, fontSize: 13),
                    ),
                  ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
      body: AuroraBackground(
        intensity: 1.0,
        child: _loading
            ? Center(child: CircularProgressIndicator(color: palette.primary))
            : !_loadedOnce
                ? _buildLoadError(palette)
                : RefreshIndicator(
                    color: palette.primary,
                    onRefresh: _loadProperties,
                    child: _buildBody(palette),
                  ),
      ),
    );
  }

  Widget _buildLoadError(AppPalette palette) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded,
                size: 48, color: palette.textSecondary),
            const SizedBox(height: 16),
            Text(
              "We couldn't load your properties. Check your connection.",
              textAlign: TextAlign.center,
              style: GoogleFonts.manrope(
                  fontSize: 15, color: palette.textPrimary, height: 1.5),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _loadProperties,
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(AppPalette palette) {
    if (_properties.isEmpty) {
      return LayoutBuilder(builder: (ctx, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(40, kToolbarHeight + 40, 40, 40),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: palette.brand,
                      ),
                      child: Icon(Icons.home_work_rounded,
                          size: 48, color: palette.onFill),
                    ),
                    const SizedBox(height: 24),
                    Text('Welcome to Alfred',
                      style: GoogleFonts.marcellus(
                          fontSize: 22,
                          fontWeight: FontWeight.w400,
                          color: palette.textPrimary),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Add your first Airbnb property to get started. Alfred will read your files and become your AI co-host.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.manrope(
                          fontSize: 14,
                          color: palette.textSecondary,
                          height: 1.5),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _openAddProperty,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add Your First Property'),
                      style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 14)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      });
    }
    // When the impact-stats strip is shown it sits below the app bar and clears
    // it, so the grid drops its own big top inset. When stats haven't loaded
    // (or failed), the grid keeps clearing the app bar itself.
    final hasButton = _properties.any(isPropertyReady);
    if (_hostStats == null && !hasButton) return _buildGrid();
    return Column(
      children: [
        if (_hostStats != null) _buildStatsStrip(palette),
        // Its own row: under the stats strip, or (no stats yet) clearing the
        // app bar itself.
        if (hasButton) _buildNewGuestLinkRow(palette),
        Expanded(
          child: _buildGrid(topInsetDesktop: 12, topInsetMobile: 12),
        ),
      ],
    );
  }

  // "New guest link": the one place to start a guest link without picking a
  // card first. Gold only on a calm dashboard (pickGold). One property: opens
  // the form directly; several: a menu of the ready ones first, the rest greyed
  // with the reason.
  Widget _buildNewGuestLinkRow(AppPalette palette) {
    final gold =
        pickGold(_properties, _hasEscalation).kind == GoldKind.newGuestLink;
    final ready = _properties.where(isPropertyReady).toList();
    final rest = _properties.where((p) => !isPropertyReady(p)).toList();
    final single = _properties.length == 1;
    final top = _hostStats == null ? kToolbarHeight + 12.0 : 8.0;

    Widget button(VoidCallback onPressed, {required bool menu}) {
      // The arrow says "a menu follows" without being part of the name.
      final label = menu
          ? const Row(mainAxisSize: MainAxisSize.min, children: [
              Text('New guest link'),
              Icon(Icons.arrow_drop_down_rounded, size: 20),
            ])
          : const Text('New guest link');
      const icon = Icon(Icons.add_link_rounded, size: 18);
      return gold
          ? FilledButton.icon(onPressed: onPressed, icon: icon, label: label)
          : OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label);
    }

    final Widget control = single
        ? button(() => _openGuestLink(ready.first), menu: false)
        : MenuAnchor(
            style: MenuStyle(
              backgroundColor: WidgetStatePropertyAll(palette.surface),
              surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            ),
            builder: (context, controller, _) => button(
              () => controller.isOpen ? controller.close() : controller.open(),
              menu: true,
            ),
            menuChildren: [
              for (final p in ready)
                MenuItemButton(
                  onPressed: () => _openGuestLink(p),
                  child: Text(p['name'] as String? ?? 'Unnamed'),
                ),
              for (final p in rest)
                MenuItemButton(
                  // Greyed and disabled: it cannot be picked yet.
                  onPressed: null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(p['name'] as String? ?? 'Unnamed'),
                      Text(
                        notReadyReason(propertyPhase(p)),
                        style: GoogleFonts.manrope(fontSize: 11),
                      ),
                    ],
                  ),
                ),
            ],
          );

    return LayoutBuilder(builder: (context, c) {
      final phone = c.maxWidth < 500;
      return Padding(
        padding: EdgeInsets.fromLTRB(16, top, 16, 0),
        child: Align(
          alignment: phone ? Alignment.center : Alignment.centerRight,
          child: phone
              ? SizedBox(width: double.infinity, child: control)
              : control,
        ),
      );
    });
  }

  Widget _cardFor(Map<String, dynamic> item, GoldPick gold) {
    if (item.isEmpty) {
      return PropertyCard.add(
        onAddProperty: _openAddProperty,
        gold: gold.kind == GoldKind.addProperty,
      );
    }
    final id = item['id'] as String;
    return PropertyCard(
      property: item,
      activeChatCount: (_conversationPreviews[id] ?? const []).length,
      hasEscalation: _hasEscalation[id] ?? false,
      hasEmergency: _hasEmergency[id] ?? false,
      conversationPreviews: _conversationPreviews[id] ?? [],
      onOpenChat: (bookingId) => _openChatLive(bookingId, id),
      onOpenExpanded: () => _openExpandedView(item),
      onOpenSettings: () => _openDrawer(item),
      onGuestLink: () => _openGuestLink(item),
      onAddProperty: _openAddProperty,
      onArchivedChats: () => _openArchivedChats(item),
      onCalendar: () => _openCalendar(item),
      onDeleteProcessing: () => _deleteProcessingProperty(item),
      showStep0Hint: _showStep0Hint(item),
      gold: gold.kind == GoldKind.cardAction && gold.propertyId == id,
    );
  }

  Widget _buildStatsStrip(AppPalette palette) {
    final s = _hostStats;
    if (s == null) return const SizedBox.shrink();
    final replies = '${s['alfred_replies'] ?? 0}';
    final hours = _fmtHours(s['hours_saved']);
    final autop = s['autopilot_rate'] == null
        ? '—'
        : '${(s['autopilot_rate'] as num).round()}%';
    final guests = '${s['guests_helped'] ?? 0}';
    final tiles = <Widget>[
      _statTile(palette, Icons.smart_toy_outlined, replies, 'Alfred replies'),
      _statTile(palette, Icons.schedule_rounded, hours, 'Hours saved (est.)'),
      _statTile(palette, Icons.auto_mode_rounded, autop, 'Autopilot rate'),
      _statTile(palette, Icons.groups_outlined, guests, 'Guests helped'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, kToolbarHeight + 12, 16, 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (int i = 0; i < tiles.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              tiles[i],
            ],
          ],
        ),
      ),
    );
  }

  Widget _statTile(
      AppPalette palette, IconData icon, String value, String label) {
    return Container(
      constraints: const BoxConstraints(minWidth: 116),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: palette.glassTint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: palette.primary),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: GoogleFonts.marcellus(
                  fontSize: 18,
                  fontWeight: FontWeight.w400,
                  color: palette.textPrimary,
                ),
              ),
              Text(
                label,
                style: GoogleFonts.manrope(
                    fontSize: 11, color: palette.textSecondary),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Format hours_saved (a numeric like 1.9 or 2.0) → "1.9h" / "2h".
  String _fmtHours(dynamic v) {
    final n = (v is num) ? v : 0;
    final s = n.toStringAsFixed(1);
    return '${s.endsWith('.0') ? s.substring(0, s.length - 2) : s}h';
  }

  Widget _buildGrid({
    double topInsetDesktop = kToolbarHeight + 28.0,
    double topInsetMobile = kToolbarHeight + 16.0,
  }) {
    final items = [..._properties, <String, dynamic>{}];
    final n = items.length;
    final gold = pickGold(_properties, _hasEscalation);

    return LayoutBuilder(builder: (context, constraints) {
      final viewportW = constraints.maxWidth;
      final viewportH = constraints.maxHeight;

      // Mobile: single column, banner-style cards, scrollable.
      // Height must clear the 160px hero + name + optional alert pill + the
      // action row (+ Guest / Settings / calendar / history), PLUS leave room
      // for at least one conversation pill and the "+N more active" line above
      // the actions (340 ≈ 160 hero + ~90 pill area + name/actions). 220 clipped
      // the actions; 300 left the pill area too short so the count line was cut.
      // Vertical scroll is expected — don't try to fit everything in viewport.
      if (viewportW < 500) {
        const mobilePadH = 16.0;
        final mobilePadTop = topInsetMobile;
        const mobilePadBottom = 24.0;
        const mobileGap = 14.0;
        final mobileCardW = viewportW - mobilePadH * 2;
        const mobileCardH = 340.0;
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
              mobilePadH, mobilePadTop, mobilePadH, mobilePadBottom),
          physics: const AlwaysScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 1,
            crossAxisSpacing: mobileGap,
            mainAxisSpacing: mobileGap,
            childAspectRatio: mobileCardW / mobileCardH,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return _StaggeredEntry(
              delayMs: (index * 40).clamp(0, 240),
              child: _cardFor(item, gold),
            );
          },
        );
      }

      const minCardW = 240.0;
      // Room for the hero, name, the "needs you" button and the action row.
      const minCardH = 320.0;
      const gap = 18.0;
      const padH = 28.0;
      final padTop = topInsetDesktop;
      const padBottom = 32.0;

      // Pick the largest column count whose card width is >= minCardW.
      int bestCols = 1;
      for (int cols = 1; cols <= 6; cols++) {
        final cardW = (viewportW - padH * 2 - gap * (cols - 1)) / cols;
        if (cardW >= minCardW) bestCols = cols;
      }

      final rows = (n / bestCols).ceil();
      final cardW =
          (viewportW - padH * 2 - gap * (bestCols - 1)) / bestCols;
      final availH = viewportH - padTop - padBottom - gap * (rows - 1);
      final fillH = availH / rows;

      // If all rows fit at minCardH or taller, fill the viewport.
      // Otherwise, fall back to a scrollable grid with a sensible aspect.
      final fits = fillH >= minCardH;
      // Cap the fill height so a lone card on a tall viewport doesn't get
      // stretched into a ridiculous portrait.
      final maxCardH = cardW * 1.6;
      final cardH = fits
          ? (fillH > maxCardH ? maxCardH : fillH)
          : (cardW * 340 / 280).clamp(minCardH, double.infinity);
      final aspect = cardW / cardH;

      return GridView.builder(
        padding: EdgeInsets.fromLTRB(padH, padTop, padH, padBottom),
        physics: fits
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: bestCols,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
          childAspectRatio: aspect,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return _StaggeredEntry(
            delayMs: (index * 50).clamp(0, 400),
            child: _cardFor(item, gold),
          );
        },
      );
    });
  }
}

/// Subtle fade + 12px upward slide for each grid item, staggered by index.
class _StaggeredEntry extends StatefulWidget {
  final Widget child;
  final int delayMs;
  const _StaggeredEntry({required this.child, required this.delayMs});

  @override
  State<_StaggeredEntry> createState() => _StaggeredEntryState();
}

class _StaggeredEntryState extends State<_StaggeredEntry> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(Duration(milliseconds: widget.delayMs), () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSlide(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      offset: _shown ? Offset.zero : const Offset(0, 0.06),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 280),
        opacity: _shown ? 1 : 0,
        child: widget.child,
      ),
    );
  }
}
