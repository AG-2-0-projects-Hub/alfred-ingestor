import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../screens/add_property_screen.dart';
import '../screens/auth_screen.dart';
import '../screens/edit_property_screen.dart';
import '../services/api_client.dart';
import '../services/push_notification_service.dart';
import '../theme/app_theme.dart';
import '../utils/guest_state.dart';
import '../utils/home_summary.dart';
import '../utils/property_phase.dart';
import '../utils/walkthrough_prefs.dart';
import '../widgets/alfred_writing.dart';
import '../widgets/archived_chats_dialog.dart';
import '../widgets/chat_live_dialog.dart';
import '../widgets/generate_guest_link_dialog.dart';
import '../widgets/profile_dialog.dart';
import '../widgets/property_detail_drawer.dart';
import '../widgets/property_expanded_view.dart';
import '../widgets/training_result_dialogs.dart';
import '../widgets/welcome_walkthrough_dialog.dart';

/// Everything the host dashboard loads and watches in the background, owned
/// once by [AppShell] so that no matter which tab is open there is exactly one
/// set of realtime streams, one 10 s poll, one escalation watcher and one
/// training-popup queue. Moved line for line out of the old
/// `_DashboardScreenState` (R0, 2026-12-18); only the State plumbing differs:
/// [setState] notifies listeners, [mounted] means "not disposed", [context] is
/// the shell's own context (always mounted while signed in).
class DashboardData extends ChangeNotifier with WidgetsBindingObserver {
  DashboardData(this._ctx);
  final BuildContext Function() _ctx;
  bool _disposed = false;
  bool get mounted => !_disposed;
  BuildContext get context => _ctx();
  void setState(VoidCallback fn) {
    fn();
    if (!_disposed) notifyListeners();
  }

  // Read-only views for the tabs.
  List<Map<String, dynamic>> get properties => _properties;
  Map<String, bool> get hasEscalation => _hasEscalation;
  Map<String, bool> get hasEmergency => _hasEmergency;
  Map<String, List<Map<String, dynamic>>> get conversationPreviews =>
      _conversationPreviews;
  bool get loading => _loading;
  bool get loadedOnce => _loadedOnce;
  /// This month's figures for Home's value line; null while loading, after a
  /// failure, or once the month they were counted for has passed.
  Map<String, dynamic>? get monthStats =>
      _statsMonth == _thisMonth() ? _monthStats : null;
  String? get hostFirstName => _hostFirstName;
  /// The newest guest message of a chat (content, message_type, created_at),
  /// for the chats that need the host or whose card line quotes a time.
  Map<String, dynamic>? lastGuestMessage(String conversationId) =>
      _lastGuestMessages[conversationId];
  Iterable<Map<String, dynamic>> get guestRows => _guestsByBooking.values;
  /// Homes that already have a guest link.
  Set<String> get homesWithLink => {
        for (final g in _guestsByBooking.values) '${g['property_id']}',
      };
  Set<String> get archivedBookings => _archivedBookings;
  bool isArchiving(String conversationId) =>
      _archiving.contains(conversationId);
  bool archiveFailed(String conversationId) =>
      _archiveFailed.contains(conversationId);
  String? get hostAvatarUrl => _hostAvatarUrl;
  bool get isDev => _isDev;
  String get notifPermission => _notifPermission;
  bool get showNotifChip => _showNotifChip;
  void dismissNotifChip() => setState(() => _showNotifChip = false);

  /// Active chats of every home that need the host, in the one conversation
  /// order ([compareConversations]): emergency first. Each row carries
  /// `property_id` and `guestName` already (see [_processConversations]).
  List<Map<String, dynamic>> get needsHostChats => chatsOf(needsHostOnly: true);

  /// Every active chat of every home, same order.
  List<Map<String, dynamic>> get allChats => chatsOf();

  List<Map<String, dynamic>> chatsOf({bool needsHostOnly = false}) =>
      activeChats(_conversationPreviews.values.expand((l) => l), DateTime.now(),
          needsHostOnly: needsHostOnly);

  String propertyNameOf(String propertyId) => _resolvePropertyName(propertyId);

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

  // get_host_stats_since(1st of this month). Null until it loads.
  Map<String, dynamic>? _monthStats;
  DateTime? _statsMonth;
  String? _hostFirstName;
  Map<String, Map<String, dynamic>> _lastGuestMessages = {};
  // Bookings whose ended stay is known to have an archived conversation, so
  // the 10 s poll asks only once.
  final Set<String> _archivedBookings = {};
  final Set<String> _archiving = {};
  final Set<String> _archiveFailed = {};
  // Archived from the bell: id -> last_message_at, so a poll that was already
  // in flight cannot bring the row back. A new message shows the chat again.
  final Map<String, Object?> _justArchived = {};
  String? _hostAvatarUrl;
  bool _isDev = false;
  // First-login "Welcome to Alfred" modal (host_profiles.welcome_modal_seen,
  // not SharedPreferences — see migrations/2026-09-24_welcome_modal_seen.sql
  // for why). _hostProfileLoaded/_welcomeModalDecided guard against a race
  // between this and loadProperties (whichever finishes last decides) and
  // against the check re-firing on the 10s silent poll/realtime.
  bool _welcomeModalSeen = false;
  bool _hostProfileLoaded = false;
  bool _welcomeModalDecided = false;
  // Part A of the User-mode post-training walkthrough (Step 0) — the
  // dashboard nudge shown on any Ready card. Step 0 points at both +Guest
  // and Settings, so it only actually dismisses once BOTH the account-wide
  // Settings walkthrough (Part B, changed 2026-09-19 — was per-property) and
  // the global Guest Link walkthrough (Part C) have been seen — see
  // showStep0Hint below.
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

  /// Called once by the shell's initState.
  void init() {
    WidgetsBinding.instance.addObserver(this);
    _notifPermission = PushNotificationService.permissionState;
    loadHostStats();
    loadHostAvatar();
    loadWalkthroughSeenIds();
    loadProperties().then((_) {
      if (!mounted) return;
      // Safety net: Supabase free-tier realtime can lag or silently drop
      // updates to low-traffic tables (conversations, properties). A short
      // silent re-fetch closes any gap the streams miss, without the spinner
      // flash the old 30s reload caused. It also retries a failed first load.
      _silentRefreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
        if (mounted) loadProperties(silent: true);
      });
    });
  }

  @override
  void dispose() {
    _disposed = true;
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
      loadHostStats();
    }
  }


  // [silent=true] skips toggling _loading so the safety-net timer and the
  // post-resolve optimistic refresh don't blank the UI. Used for background
  // syncs; user-initiated loads pass [silent=false] so the spinner shows.
  Future<void> loadProperties({bool silent = false}) async {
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

        _justArchived.removeWhere(
            (id, _) => !convRows.any((c) => c['id'] == id));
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
        loadWalkthroughSeenIds();
        _loadLastGuestMessages();
        _loadArchivedBookings();
        if (_statsMonth != _thisMonth()) loadHostStats();
      }
    } catch (e) {
      debugPrint('Failed to load properties: $e');
      // Before the first success the body itself shows the error. Silent
      // refreshes must not surface SnackBar errors — they fire every 10s in
      // the background and the user can't act on them.
      if (mounted && !silent && _loadedOnce) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(AppLocalizations.of(context).dashRefreshFailed)),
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
      if (_justArchived.containsKey(c['id']) &&
          DateTime.tryParse('${_justArchived[c['id']]}') ==
              DateTime.tryParse('${c['last_message_at']}')) {
        continue;
      }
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
    return p['name'] as String? ??
        AppLocalizations.of(context).dashProperty;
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
            onResolved: onChatResolved,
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
            onCreateGuestLink: () => createGuestLinkFrom(row),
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
                    onResolved: () => loadProperties(silent: true),
                  ),
                )).then((_) => loadProperties());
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
              onCreateGuestLink: () => createGuestLinkFrom(row),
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
    final l10n = AppLocalizations.of(context);
    return gaveUp ? l10n.scrapeCaveatGaveUp : l10n.scrapeCaveatRetry;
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
          if (needsHostChats
              .any((c) => !_lastGuestMessages.containsKey(c['id']))) {
            _loadLastGuestMessages();
          }
          _loadArchivedBookings();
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

  static DateTime _thisMonth() {
    final now = DateTime.now();
    return DateTime(now.year, now.month);
  }

  // This month's impact, scoped to the host by auth.uid() inside the SECURITY
  // DEFINER function. Best-effort: Home's value line simply hides if it fails.
  Future<void> loadHostStats() async {
    final since = _statsMonth = _thisMonth();
    try {
      final res = await Supabase.instance.client.rpc('get_host_stats_since',
          params: {
            'p_since': since.toUtc().toIso8601String()
          }).timeout(_loadTimeout);
      if (mounted && res is Map) {
        setState(() => _monthStats = Map<String, dynamic>.from(res));
      }
    } catch (_) {
      if (mounted) setState(() => _monthStats = null);
    }
  }

  // One query for every chat whose newest guest message is shown: the ones
  // that need the host, and a home card's "wrote 2 h ago". A failure keeps what
  // was there; the next load tries again.
  Future<void> _loadLastGuestMessages() async {
    final now = DateTime.now();
    final ids = <String>{for (final c in needsHostChats) c['id'] as String};
    for (final convs in _conversationPreviews.values) {
      final guest = cardGuest(convs,
          alfredActive: (id) => AlfredActivity.instance.isActive(id, now),
          now: now);
      if (guest.line == CardLine.wrote) ids.add(guest.conv!['id'] as String);
    }
    if (ids.isEmpty) return;
    try {
      final rows = await Supabase.instance.client
          .from('conversations')
          .select('id, messages(content, message_type, created_at)')
          .inFilter('id', ids.toList())
          .eq('messages.sender_type', 'guest')
          .order('created_at', referencedTable: 'messages', ascending: false)
          .limit(1, referencedTable: 'messages')
          .timeout(_loadTimeout);
      if (!mounted) return;
      setState(() => _lastGuestMessages = {
            for (final r in rows)
              if ((r['messages'] as List?)?.isNotEmpty ?? false)
                r['id'] as String: Map<String, dynamic>.from(
                    (r['messages'] as List).first as Map),
          });
    } catch (_) {}
  }

  // A stay that ended today with no active chat: was its conversation archived,
  // or did the guest never have one? Normally nobody, so no query.
  Future<void> _loadArchivedBookings() async {
    final ids = [
      for (final b in endedWithoutChat(
          _guestsByBooking.values, allChats, DateTime.now()))
        if (!_archivedBookings.contains(b)) b,
    ];
    if (ids.isEmpty) return;
    try {
      final rows = await Supabase.instance.client
          .from('conversations')
          .select('booking_id, archived_at')
          .inFilter('booking_id', ids)
          .timeout(_loadTimeout);
      final found = [
        for (final r in rows)
          if (r['archived_at'] != null) r['booking_id'] as String,
      ];
      if (mounted && found.isNotEmpty) {
        setState(() => _archivedBookings.addAll(found));
      }
    } catch (_) {}
  }

  /// The bell's "Archive" on an ended stay. One request at a time per chat; a
  /// failure leaves the row with a short error.
  Future<void> archiveEnded(Map<String, dynamic> conv) async {
    final id = conv['id'] as String;
    if (!_archiving.add(id)) return;
    setState(() => _archiveFailed.remove(id));
    try {
      await ApiClient.archiveConversation(id,
          bearer: Supabase.instance.client.auth.currentSession?.accessToken);
      if (!mounted) return;
      _justArchived[id] = conv['last_message_at'];
      final pid = conv['property_id'] as String;
      setState(() => _conversationPreviews = {
            ..._conversationPreviews,
            pid: [
              for (final c in _conversationPreviews[pid] ?? const [])
                if (c['id'] != id) c,
            ],
          });
      loadProperties(silent: true);
    } catch (_) {
      if (mounted) setState(() => _archiveFailed.add(id));
    } finally {
      if (mounted) setState(() => _archiving.remove(id));
    }
  }

  Future<void> loadHostAvatar() async {
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) return;
      final row = await Supabase.instance.client
          .from('host_profiles')
          .select(
              'avatar_url, is_dev, welcome_modal_seen, nickname, display_name')
          .eq('id', uid)
          .maybeSingle();
      if (mounted) {
        setState(() {
          _hostAvatarUrl = row?['avatar_url'] as String?;
          _hostFirstName = firstName(row?['nickname'] as String?,
              row?['display_name'] as String?);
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
  // BOTH loadProperties and loadHostAvatar have succeeded at least once —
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
        if (result == 'add_property' && mounted) openAddProperty();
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

  Future<void> loadWalkthroughSeenIds() async {
    final settingsSeen = await WalkthroughPrefs.isPostTrainingSeen();
    final guestLinkSeen = await WalkthroughPrefs.isGuestLinkWalkthroughSeen();
    if (mounted) {
      setState(() {
        _settingsWalkthroughSeen = settingsSeen;
        _guestLinkWalkthroughSeen = guestLinkSeen;
      });
    }
  }

  bool showStep0Hint(Map<String, dynamic> property) {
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

  Future<void> openProfile() async {
    await ProfileDialog.show(context, propertyCount: _properties.length);
    // The host may have changed their avatar — refresh the app-bar glyph.
    loadHostAvatar();
  }

  Future<void> logout() async {
    await PushNotificationService.disablePushForSignOut();
    await Supabase.instance.client.auth.signOut();
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthScreen()),
        (_) => false,
      );
    }
  }

  void openAddProperty() async {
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
    await loadProperties();
    if (createLinkFor != null && mounted) {
      final p = _properties.where((x) => x['id'] == createLinkFor).firstOrNull;
      if (p != null) openGuestLink(p);
    }
  }

  void openDrawer(Map<String, dynamic> property) {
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
          onRefresh: loadProperties,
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
    ).then((_) => loadWalkthroughSeenIds());
  }

  void openExpandedView(Map<String, dynamic> property) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, __, ___) => PropertyExpandedView(
        property: property,
        activeConversations: _conversationPreviews[property['id']] ?? [],
        onChatResolved: onChatResolved,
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

  void openChatLive(String bookingId, String propertyId) {
    ChatLiveDialog.show(
      context,
      bookingId: bookingId,
      propertyId: propertyId,
      propertyName: _resolvePropertyName(propertyId),
      onResolved: onChatResolved,
    );
  }

  // Optimistic dashboard refresh after the host resolves an escalation from
  // any chat dialog. Silent — no spinner. Closes the gap between the resolve
  // API returning and Supabase realtime propagating the conversation update.
  void onChatResolved() {
    if (mounted) {
      loadProperties(silent: true);
      loadHostStats();
    }
  }

  // "Create guest link" on a training-finished popup: back to the dashboard,
  // then the guest link form for that property.
  void createGuestLinkFrom(Map<String, dynamic> property) {
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    openGuestLink(property);
  }

  void openGuestLink(Map<String, dynamic> property) {
    showDialog(
      context: context,
      builder: (_) => GenerateGuestLinkDialog(property: property, isDev: _isDev),
    ).then((_) => loadWalkthroughSeenIds());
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
  Future<void> deleteProcessingProperty(Map<String, dynamic> property) async {
    final l10n = AppLocalizations.of(context);
    final name = property['name'] as String? ?? l10n.dashThisProperty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.palette.surface,
        title: Text(l10n.dashDeleteTitle),
        content: Text(l10n.dashDeleteBody(name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.dashCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: context.palette.danger, foregroundColor: context.palette.onFill),
            child: Text(l10n.dashDeleteForever),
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
              content: Text(l10n.dashDeleteFailed(msg),
                  style: context.onFillStyle),
              backgroundColor: context.palette.danger),
        );
      }
    }
  }

  void openArchivedChats(Map<String, dynamic> property) {
    showDialog(
      context: context,
      builder: (_) => ArchivedChatsDialog(
        propertyId: property['id'] as String,
        propertyName: property['name'] as String? ??
            AppLocalizations.of(context).dashProperty,
      ),
    );
  }

  void openCalendar(Map<String, dynamic> property) {
    final palette = context.palette;
    final l10n = AppLocalizations.of(context);
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(children: [
          Icon(Icons.calendar_month_rounded, color: palette.primary),
          const SizedBox(width: 10),
          Text(l10n.dashReservations),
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
              property['name'] as String? ?? l10n.dashProperty,
              style: GoogleFonts.manrope(
                  fontWeight: FontWeight.w500, fontSize: 15),
            ),
            const SizedBox(height: 8),
            Text(
              l10n.dashReservationsSoon,
              style: GoogleFonts.manrope(
                  color: palette.textSecondary, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.dashClose)),
        ],
      ),
    );
  }
}
