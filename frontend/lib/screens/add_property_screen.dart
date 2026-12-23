import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../widgets/file_thumbnail.dart';
import '../theme/app_theme.dart';
import '../utils/airbnb_link.dart';
import '../widgets/aurora_background.dart';
import '../widgets/drop_zone.dart';
import '../widgets/glass_panel.dart';
import '../widgets/property/link_fix.dart';
import '../widgets/voice_recorder.dart';
import '../widgets/conflict_questionnaire.dart';
import '../widgets/add_property_walkthrough_panel.dart';
import '../widgets/walkthrough_highlight.dart';
import '../widgets/training_wait_dialog.dart';
import '../widgets/training_result_dialogs.dart';
import '../widgets/training/file_row.dart';
import '../widgets/training/flow_page.dart';
import '../widgets/training/tips_card.dart';
import '../widgets/training/training_steps.dart';
import '../widgets/training/training_view.dart';

class AddPropertyScreen extends StatefulWidget {
  final bool showWalkthrough;
  final bool isDev;
  // Fired once, in initState, with the client-generated id this screen will
  // use for the whole flow -- lets the caller (dashboard_data.dart) know
  // which property is currently being created here, so its own background
  // "training just finished" watcher can skip it instead of firing its own
  // competing popup for the same event (see dashboard_data.dart's
  // _activeAddPropertyId).
  final ValueChanged<String>? onPropertyIdKnown;
  const AddPropertyScreen({
    super.key,
    this.showWalkthrough = false,
    this.isDev = false,
    this.onPropertyIdKnown,
  });

  @override
  State<AddPropertyScreen> createState() => _AddPropertyScreenState();
}

class _AddPropertyScreenState extends State<AddPropertyScreen> {
  final _nicknameController = TextEditingController();
  final _urlController = TextEditingController();
  // The link a refused Train found on another home, and that home's name.
  String? _takenUrl, _takenBy;
  final _scrollController = ScrollController();
  final _urlSectionKey = GlobalKey();
  final _uploadSectionKey = GlobalKey();
  final _trainSectionKey = GlobalKey();
  final _conflictSectionKey = GlobalKey();
  WalkthroughScreen? _walkthroughScreen;
  late final String _propertyId;
  String? _resolvedPropertyId;
  bool _isIngesting = false;
  bool _isMerging = false;
  StreamSubscription<List<Map<String, dynamic>>>? _propertySub;
  // Polling backstop alongside _propertySub — see _subscribeToProperty.
  Timer? _pollTimer;
  // Same guard for the dev-mode "Files Ingested" dialog.
  bool _ingestedDialogShown = false;
  // True once ingest_heartbeat_at has gone stale while status is still one
  // of the "live" set (Ingesting/Ingested/Merging) — the background worker
  // (Phase 2, 2026-09-16) has genuinely gone quiet, not just slow. Drives the
  // Resume Training affordance instead of an indefinite spinner.
  bool _isStalled = false;
  bool _resuming = false;
  // Signals when the whole non-dev ingest+merge chain has concluded, one way
  // or another — merge now fires from _subscribeToProperty's listener rather
  // than being awaited inline in _startIngest, so this is what lets
  // _startIngest still wait for the real end of the chain before it hides
  // the training-wait dialog (TrainingWaitDialog's own contract: shown for
  // the whole ingest+merge span, not just one request). Completed by
  // _runMerge's finally, or immediately if ingest itself lands on
  // Ingest_Error with nothing to merge.
  Completer<void>? _flowCompleter;
  // True once the host taps TrainingWaitDialog's "Continue in background" —
  // guards _startIngest's two Navigator...pop() calls so they don't try to
  // pop a dialog that's already gone (which would pop whatever route is now
  // on top instead, e.g. this screen itself).
  bool _waitDialogDismissed = false;
  // Route handle for the wait dialog, so it can be closed via
  // popTrainingWaitDialog's route-keyed removal (waits for the real
  // fade-out to finish, and closes exactly this route) instead of a blind
  // Navigator.pop() -- a blind pop closes whatever is CURRENTLY topmost,
  // which stopped being safe once dashboard_data.dart can independently
  // push its own result dialog on the same root navigator while this one is
  // still open (see the matching fix in dashboard_data.dart). If that
  // happens, a blind pop here closes dashboard's dialog instead, leaving
  // this one stuck on screen until the host manually taps "Continue in
  // background" -- confirmed live 2026-09-21.
  Route<void>? _waitDialogRoute;
  // Set by _applyPropertyRow when a terminal status lands while the wait
  // dialog is still showing. Pushing the conflict/trained dialog right then
  // would stack it on top of the still-open wait dialog; the blind
  // Navigator.pop() in _startIngest's finally block (meant to close the wait
  // dialog) would then pop that new dialog instead, leaving the wait dialog
  // stuck forever. Deferred here and only shown after the wait dialog has
  // actually been popped.
  Future<void> Function()? _pendingResultDialog;
  // Single list, tracked from upload through ingestion completion — status
  // updates in place (queued → processing → done/error) rather than a second
  // "Files Ingested" list appearing below a frozen first one.
  final List<Map<String, String>> _filesToIngest = [];
  String? _ingestedMarkdown;
  String? _officialPropertyName;
  String? _heroImageUrl;
  String? _propertyStatus;
  Map<String, dynamic>? _masterJson;
  // True once the host submitted conflict resolutions but hasn't yet clicked
  // "Update Knowledge" — used to retitle the status badge.
  bool _resolutionsSubmitted = false;
  // Scrape-quality failsafe (2026-09-17): {} normally; {"attempts":1,
  // "next_retry_at":<iso>,...} while a background re-scrape is pending;
  // {"attempts":2,"next_retry_at":null,...} once that retry also came back
  // degraded and Alfred has given up auto-retrying. See
  // migrations/2026-09-17_scrape_retry.sql.
  Map<String, dynamic> _scrapeRetry = {};
  // Restyle R8 (UI only): the real steps of the run, for the wait dialog (its
  // own route, so it listens to this) and for the page.
  final _progress = ValueNotifier<TrainingProgress>(const TrainingProgress());
  // The listing text has landed on the row (first step done).
  bool _hasListing = false;
  // Two polls in a row failed: this screen cannot see the run.
  int _pollFails = 0;
  bool _offline = false;
  // How many questions the host answered (for the done line).
  int _answersGiven = 0;
  // Size in bytes of a file just dropped, until its row exists.
  final Map<String, int> _pendingSizes = {};

  static const _postMergeStatuses = {
    'Merged',
    'Conflict_Pending',
    'Trained',
    'Fully_Trained',
  };

  @override
  void initState() {
    super.initState();
    _propertyId = _generateUuidV4();
    widget.onPropertyIdKnown?.call(_propertyId);
    _urlController.addListener(() => setState(() {}));
    if (widget.showWalkthrough) {
      _walkthroughScreen = WalkthroughScreen.url;
    }
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    _urlController.dispose();
    _scrollController.dispose();
    _propertySub?.cancel();
    _pollTimer?.cancel();
    super.dispose();
  }

  // Phase 2 (2026-09-16): file/scrape/merge processing all runs in background
  // Cloud Tasks workers now (routers/ingest_worker.py), not inside the
  // /api/ingest request — so this realtime listener on the property row is
  // the ONLY source of truth for progress, not a fallback for a dropped SSE
  // connection. ingest_files (jsonb, per-file state/attempts/error) replaces
  // the old file_fingerprints-presence heuristic: failures are recorded
  // directly by the backend now instead of being inferred from absence once
  // the batch looked concluded. Merge also fires automatically server-side
  // once ingest completes (routers/ingest_worker.run_merge_step) — this
  // screen no longer calls /api/merge itself for the Train Now chain.
  void _subscribeToProperty(String propertyId) {
    _propertySub?.cancel();
    _propertySub = Supabase.instance.client
        .from('properties')
        .stream(primaryKey: ['id'])
        .eq('id', propertyId)
        .listen((rows) {
      if (rows.isEmpty) return;
      _applyPropertyRow(rows.first);
      // Lost for a moment: the timer below still reads the row.
    }, onError: (Object _) {});
    // Polling backstop, added 2026-09-16 after a real live run: a tab that
    // calls _subscribeToProperty for a property_id BEFORE the row exists
    // (the common case — Train Now generates the id client-side, the row is
    // inserted moments later by the dispatcher) can end up with a realtime
    // channel that never delivers a single subsequent event, with zero
    // client-visible error — confirmed live: the run finished completely
    // and correctly server-side (all files done, merge ran, landed on
    // Conflict_Pending) while this exact screen sat showing "Queued" and
    // the wait dialog forever, because realtime alone was the only thing
    // driving this screen's state. The OLD SSE-based code had a second,
    // independent path (the stream itself) that masked this same class of
    // gap; Phase 2 removed that redundancy along with SSE. This timer is
    // the replacement redundancy — cheap, and it makes a dropped/never-
    // established realtime subscription self-heal within one tick instead
    // of stranding the tab for the rest of the run.
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) async {
      if (!mounted || !_isIngesting) {
        _pollTimer?.cancel();
        return;
      }
      try {
        final row = await Supabase.instance.client
            .from('properties')
            .select()
            .eq('id', propertyId)
            .maybeSingle();
        if (row != null) _applyPropertyRow(row);
        _pollFails = 0;
        if (_offline && mounted) {
          setState(() => _offline = false);
          _syncProgress();
        }
      } catch (_) {
        // Best-effort backstop only — realtime remains the primary path,
        // and a single failed poll isn't worth surfacing; the next tick
        // retries. After two in a row, only a note on screen (R8, UI only).
        _pollFails++;
        if (_pollFails >= 2 && !_offline && mounted) {
          setState(() => _offline = true);
          _syncProgress();
        }
      }
    });
  }

  void _applyPropertyRow(Map<String, dynamic> row) {
    if (!mounted) return;
    final prevStatus = _propertyStatus;
    final status = row['status'] as String?;
    final ingestFiles = row['ingest_files'] as Map<String, dynamic>? ?? {};
    final heartbeat = row['ingest_heartbeat_at'] as String?;
    // The row is created a moment before its run starts (the column's default
    // status, no heartbeat yet). Read as "not running", it took Stop, the
    // leave question and the 8 s poll away for the whole training.
    if (status == 'Training' && heartbeat == null) return;
    final ingested = row['ingested_markdown'] as String?;
    final scraped = row['scraped_markdown'] as String?;
    const liveStatuses = {'Ingesting', 'Ingested', 'Merging'};
    final stillLive = liveStatuses.contains(status);
    final stalled = stillLive && _heartbeatStale(heartbeat);
    setState(() {
      _propertyStatus = status;
      _ingestedMarkdown = ingested ?? _ingestedMarkdown;
      _masterJson =
          (row['master_json'] as Map<String, dynamic>?) ?? _masterJson;
      _isStalled = stalled;
      _scrapeRetry = (row['scrape_retry'] as Map<String, dynamic>?) ?? {};
      if (scraped != null && scraped.isNotEmpty) _hasListing = true;
      _applyIngestFiles(ingestFiles);
      if (!stillLive) _isIngesting = false;
    });
    if (_officialPropertyName == null && scraped != null) {
      final name = _parseOfficialName(scraped);
      if (name != null) {
        final propertyId = row['id'] as String? ?? _resolvedPropertyId ?? _propertyId;
        setState(() => _officialPropertyName = name);
        _getHeroImageUrl(propertyId).then((url) {
          if (mounted) setState(() => _heroImageUrl = url);
        });
      }
    }
    if (widget.isDev) {
      if (status == 'Ingested' &&
          !_ingestedDialogShown &&
          (ingested?.isNotEmpty ?? false)) {
        _ingestedDialogShown = true;
        _showIngestedDialog(
            _officialPropertyName ?? _nicknameController.text.trim());
      }
      if (status != 'Ingested') _ingestedDialogShown = false;
    }
    // Phase 2 (2026-09-16) made merge auto-fire server-side once ingest
    // completes, so the common case never touches _runMerge()/_onResolved()
    // below anymore -- this is now the only place a fresh merge outcome is
    // ever observed for most runs. Both result dialogs used to fire only
    // from those two now-mostly-bypassed call sites, so a clean no-conflict
    // auto-merge silently never showed anything. Guarded on the actual
    // transition (not just "status is currently X") so a later poll/realtime
    // tick while already in the same terminal status doesn't re-show it.
    if (prevStatus != status) {
      // If the wait dialog is still showing, pushing the result dialog now
      // would race the flowCompleter-triggered pop below — see the
      // _pendingResultDialog field comment. Defer until _startIngest has
      // actually closed the wait dialog.
      final waitDialogActive = _flowCompleter != null &&
          !_flowCompleter!.isCompleted &&
          !_waitDialogDismissed;
      if (status == 'Conflict_Pending') {
        final report =
            (_masterJson?['conflict_report'] as List<dynamic>?) ?? [];
        if (waitDialogActive) {
          _pendingResultDialog = () => _showConflictDialog(report.length);
        } else {
          _showConflictDialog(report.length);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = _conflictSectionKey.currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(ctx,
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeOut,
                alignment: 0.1);
          }
        });
      } else if (waitDialogActive) {
        _pendingResultDialog =
            () => _maybeShowTrainedDialog(prevStatus, status);
      } else {
        _maybeShowTrainedDialog(prevStatus, status);
      }
    }
    // The wait dialog spans the whole ingest+merge chain regardless of
    // dev/non-dev now (both auto-chain server-side) — complete the
    // Completer, and therefore close the dialog, once the run reaches a
    // real terminal state OR is confirmed stalled. Stalling used to be
    // detected by a fixed 6-minute client-side timer; this is the real
    // backend signal instead, so it can fire earlier (a genuine hang) or
    // never (a run that's just slow but still alive).
    const terminalStatuses = {
      'Merged', 'Conflict_Pending', 'Trained', 'Fully_Trained', 'Ingest_Error',
    };
    if (_flowCompleter != null &&
        !_flowCompleter!.isCompleted &&
        (terminalStatuses.contains(status) || stalled)) {
      _flowCompleter!.complete();
      _pollTimer?.cancel();
    }
    _syncProgress();
  }

  // Restyle R8 (UI only): the steps the host sees, from facts this screen
  // already holds. Reads state; changes none of it.
  TrainingProgress _computeProgress() => trainingProgress(
        status: _propertyStatus,
        hasListing: _hasListing,
        fileStatuses: _filesToIngest.map((f) => f['status'] ?? ''),
        stalled: _isStalled,
      ).copyWith(offline: _offline, resuming: _resuming);

  void _syncProgress() => _progress.value = _computeProgress();

  // Replaces each _filesToIngest entry with its authoritative state from the
  // backend's ingest_files map. Entries not yet present in ingest_files
  // (e.g. still mid-upload, Train Now not clicked yet) are left untouched.
  void _applyIngestFiles(Map<String, dynamic> ingestFiles) {
    for (final entry in ingestFiles.entries) {
      final name = entry.key;
      final info = entry.value as Map<String, dynamic>? ?? {};
      final state = info['state'] as String? ?? 'pending';
      final attempts = info['attempts'] as int? ?? 1;
      final error = info['error'] as String?;
      final status = switch (state) {
        'pending' => 'queued',
        'running' => 'processing',
        'done' => 'done',
        'skipped' => 'already_in_db',
        'failed' => 'error',
        _ => 'queued',
      };
      final l10n = AppLocalizations.of(context);
      final message = switch (state) {
        'failed' => fileFailure(l10n, error),
        'running' when attempts > 1 => l10n.r8FileRetrying(attempts),
        _ => '',
      };
      final idx = _filesToIngest.indexWhere((f) => f['file'] == name);
      final row = {'file': name, 'status': status, 'message': message};
      final size = idx >= 0 ? _filesToIngest[idx]['size'] : null;
      if (size != null) row['size'] = size;
      if (idx >= 0) {
        _filesToIngest[idx] = row;
      } else {
        _filesToIngest.add(row);
      }
    }
  }

  // Off the list only once it is gone from storage: the training reads every
  // file it finds there.
  Future<void> _removeFile(int index) async {
    final file = _filesToIngest[index];
    try {
      await deleteUpload(_resolvedPropertyId ?? _propertyId, file['file']!);
      if (mounted) setState(() => _filesToIngest.remove(file));
    } catch (_) {
      if (mounted) _showError(AppLocalizations.of(context).r8EditRemoveFailed);
    }
  }

  bool _heartbeatStale(String? heartbeatIso) {
    if (heartbeatIso == null) return true;
    final ts = DateTime.tryParse(heartbeatIso);
    if (ts == null) return true;
    // Matches ingest_worker.py's STALE_HEARTBEAT_S — same threshold the
    // backend watchdog uses, so the UI and the automatic recovery agree on
    // when a run is genuinely stuck vs. just slow.
    return DateTime.now().toUtc().difference(ts.toUtc()) >
        const Duration(seconds: 90);
  }

  Future<void> _resumeTraining() async {
    if (_resuming) return;
    setState(() => _resuming = true);
    _syncProgress();
    final id = _resolvedPropertyId ?? _propertyId;
    try {
      final session = Supabase.instance.client.auth.currentSession;
      await ApiClient.postJson(
        '/api/ingest/$id/resume',
        const {},
        bearer: session?.accessToken,
      );
      // No local state update here on purpose — _subscribeToProperty's
      // listener picks up the resumed run's progress the moment the backend
      // writes it, same as every other state change on this screen.
    } on ApiException catch (e) {
      _showError(e.userMessage, onRetry: e.retry ? _resumeTraining : null);
    } catch (e) {
      _showError(AppLocalizations.of(context).r8ErrResume,
          onRetry: _resumeTraining);
    } finally {
      if (mounted) {
        setState(() => _resuming = false);
        _syncProgress();
      }
    }
  }

  // "Fix link" / "Try again" on the failed screen was accepted: the backend is
  // already running again, so follow it here.
  void _followLinkRun(String url) {
    if (!mounted) return;
    if (url.isNotEmpty) _urlController.text = url;
    setState(() {
      _isIngesting = true;
      _propertyStatus = 'Ingesting';
      _scrapeRetry = {};
      _pollFails = 0;
    });
    _syncProgress();
    _subscribeToProperty(_resolvedPropertyId ?? _propertyId);
  }

  Future<void> _fixLink() async {
    final l10n = AppLocalizations.of(context);
    final id = _resolvedPropertyId ?? _propertyId;
    final retry = retryScrape(l10n, id);
    var sent = '';
    await showLinkFix(
      context,
      {
        'id': id,
        'airbnb_url': _urlController.text.trim(),
        'status': 'Ingest_Error',
        'scrape_retry': _scrapeRetry,
      },
      send: (url) {
        sent = url;
        return retry(url);
      },
      onSent: () => _followLinkRun(sent),
    );
  }

  GlobalKey _keyFor(WalkthroughScreen screen) => switch (screen) {
        WalkthroughScreen.url => _urlSectionKey,
        WalkthroughScreen.upload => _uploadSectionKey,
        WalkthroughScreen.train => _trainSectionKey,
      };

  void _goToWalkthroughScreen(WalkthroughScreen screen) {
    setState(() => _walkthroughScreen = screen);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keyFor(screen).currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
            alignment: 0.1);
      }
    });
  }

  void _dismissWalkthrough() => setState(() => _walkthroughScreen = null);

  Widget _walkthroughHighlight({
    required WalkthroughScreen screen,
    required Widget child,
  }) {
    return WalkthroughHighlight(
      key: _keyFor(screen),
      active: _walkthroughScreen == screen,
      child: child,
    );
  }

  String _generateUuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  void _onFileAdded(String filename) {
    setState(() {
      _filesToIngest.add({
        'file': filename,
        'status': 'processing',
        'message': '',
        if (_pendingSizes[filename] != null)
          'size': '${_pendingSizes[filename]}',
      });
      _pendingSizes.remove(filename);
    });
  }

  void _onFileResult(String filename, bool success) {
    setState(() {
      final idx = _filesToIngest.indexWhere((e) => e['file'] == filename);
      if (idx >= 0) {
        _filesToIngest[idx] = {
          'file': filename,
          'status': success ? 'queued' : 'error',
          'message':
              success ? '' : AppLocalizations.of(context).r8FileUploadFailed,
          if (_filesToIngest[idx]['size'] != null)
            'size': _filesToIngest[idx]['size']!,
        };
      }
    });
  }

  Future<void> _startIngest() async {
    final typed = _urlController.text.trim();
    if (typed.isEmpty || _isIngesting) return;
    // With https:// added; the dev button may send anything.
    final url = checkAirbnbLink(typed).url ?? typed;

    setState(() {
      _isIngesting = true;
      _isStalled = false;
      _waitDialogDismissed = false;
      _resolvedPropertyId = null;
      _ingestedMarkdown = null;
      _officialPropertyName = null;
      _heroImageUrl = null;
      _propertyStatus = null;
      _masterJson = null;
      _ingestedDialogShown = false;
      _hasListing = false;
      _offline = false;
      _pollFails = 0;
      _takenUrl = null;
    });
    _syncProgress();

    // Start watching the row immediately, using the ID this client already
    // generated (initState) — the dispatcher resolves the canonical
    // property_id (a rename onto an existing same-named property) before it
    // even mints a run, so _propertyId is already correct for the common
    // case; the POST response below still re-subscribes if the resolved ID
    // ever differs (the rename case).
    _flowCompleter = Completer<void>();
    _subscribeToProperty(_propertyId);

    // Train Now (User mode) can take a couple of minutes across scrape +
    // ingest + merge — show the wait dialog for that whole span so it doesn't
    // read as a frozen screen. Dev mode keeps its existing separate
    // Ingest/Merge buttons and completion dialog instead.
    final showWaitDialog = !widget.isDev;
    if (showWaitDialog && mounted) {
      _waitDialogRoute = pushTrainingWaitDialog(
        context,
        barrierColor: AppTheme.trainingBarrierColor,
        builder: (_) => TrainingWaitDialog(
          onRunInBackground: () => setState(() => _waitDialogDismissed = true),
          progress: _progress,
          name: _nicknameController.text.trim(),
          onGoHome: _leave,
        ),
      );
    }

    // Phase 2 (2026-09-16): POST /api/ingest is now a bounded, sub-second
    // dispatcher — it mints a background run and returns immediately. All
    // actual file/scrape/merge processing happens in Cloud Tasks workers and
    // is observed entirely through _subscribeToProperty's realtime listener
    // (started above), not through this request's own response. This
    // replaces the old SSE-stream read plus its three separate client-side
    // timeouts (20s connect / 90s stream / 6min completer) with one plain
    // POST whose only job is confirming the dispatch itself succeeded.
    try {
      final session = Supabase.instance.client.auth.currentSession;
      final data = await ApiClient.postJson(
        '/api/ingest',
        {
          'property_id': _propertyId,
          'property_name': _nicknameController.text.trim(),
          'airbnb_url': url,
        },
        bearer: session?.accessToken,
        timeout: const Duration(seconds: 20),
      );
      final resolvedId = data['property_id'] as String?;
      if (resolvedId != null && resolvedId != _propertyId) {
        setState(() => _resolvedPropertyId = resolvedId);
        widget.onPropertyIdKnown?.call(resolvedId);
        _subscribeToProperty(resolvedId);
      }
      // Wait for the real end of the chain — a genuine terminal status, or a
      // confirmed-stale heartbeat (_subscribeToProperty completes this in
      // both cases; see its own comment). No client-side cap needed: the
      // backend's own watchdog is what used to be a blind 6-minute timer.
      await _flowCompleter?.future;
    } on ApiException catch (e) {
      await _trainFailed(url, e.userMessage, retry: e.retry);
    } catch (e) {
      await _trainFailed(url, AppLocalizations.of(context).r8ErrNoReach,
          retry: true);
    } finally {
      if (showWaitDialog && mounted && !_waitDialogDismissed) {
        await popTrainingWaitDialog(context, _waitDialogRoute);
      }
      _waitDialogRoute = null;
      // Show any result dialog _applyPropertyRow deferred while the wait
      // dialog above was still up, now that it's actually closed.
      final pendingDialog = _pendingResultDialog;
      _pendingResultDialog = null;
      if (pendingDialog != null && mounted) {
        await pendingDialog();
      }
      if (_isStalled && mounted) {
        _showInfo(AppLocalizations.of(context).r8SlowAdd);
      }
      setState(() => _isIngesting = false);
    }
  }

  // A link belongs to one home, so the backend refuses a second one: said under
  // the field, where a Retry could not work. Anything else keeps [message].
  Future<void> _trainFailed(String url, String message,
      {required bool retry}) async {
    if (!mounted) return;
    String? other;
    try {
      if (url.isNotEmpty) {
        other = await linkTakenBy(AppLocalizations.of(context), url,
            exceptId: _propertyId);
      }
    } catch (_) {}
    if (!mounted) return;
    // A home with this very name is the one being added to: not a clash.
    if (other == null || other == _nicknameController.text.trim()) {
      _showError(message, onRetry: retry ? _startIngest : null);
      return;
    }
    setState(() {
      _takenUrl = url;
      _takenBy = other;
    });
    // Train is pinned below the form: bring the field into view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final field = _keyFor(WalkthroughScreen.url).currentContext;
      if (field != null) {
        Scrollable.ensureVisible(field,
            duration: const Duration(milliseconds: 250));
      }
    });
  }

  bool get _linkTaken =>
      _takenUrl != null &&
      checkAirbnbLink(_urlController.text).url == _takenUrl;

  // Host-triggered Stop, first-training-run only (this screen never handles
  // a retrain or conflict resolution, so "in progress here" always means
  // "initial train"). Cancels locally first (stop waiting on the realtime
  // sub/completer, drop the wait dialog's hold) then tells the backend to
  // fence the run -- best-effort: even if that call fails, the run_id fence
  // on the next Train Now click protects against a zombie write either way.
  // Deliberately does not touch _urlController/_nicknameController/
  // _filesToIngest -- the host lands back on the same filled-in form.
  Future<void> _stopIngest() async {
    if (!_isIngesting && !_isMerging) return;
    final propertyId = _resolvedPropertyId ?? _propertyId;

    _propertySub?.cancel();
    _propertySub = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_flowCompleter != null && !_flowCompleter!.isCompleted) {
      _flowCompleter!.complete();
    }

    try {
      final session = Supabase.instance.client.auth.currentSession;
      await ApiClient.postJson(
        '/api/property/$propertyId/cancel-initial-train',
        {},
        bearer: session?.accessToken,
        timeout: const Duration(seconds: 15),
      );
    } catch (_) {
      // Best-effort -- see comment above.
    }

    if (mounted) {
      setState(() {
        _isIngesting = false;
        _isMerging = false;
        _isStalled = false;
        _resolvedPropertyId = null;
        _propertyStatus = null;
      });
    }
  }

  String? _parseOfficialName(String? markdown) {
    if (markdown == null) return null;
    final match = RegExp(r'\*\*Property Name:\*\*\s*(.+)').firstMatch(markdown);
    final name = match?.group(1)?.trim();
    // Gemini writes this literal placeholder when it can't find a real title —
    // treat it as "no name" so callers fall back to the host's nickname instead
    // of displaying the placeholder as if it were real data.
    if (name == null || name.toLowerCase().startsWith('not specified')) {
      return null;
    }
    return name;
  }

  Future<String?> _getHeroImageUrl(String propertyId) async {
    try {
      return await Supabase.instance.client.storage
          .from('Property_assets')
          .createSignedUrl('$propertyId/hero_image/main.jpg', 3600);
    } catch (_) {
      return null;
    }
  }

  Future<void> _runMerge() async {
    final id = _resolvedPropertyId ?? _propertyId;
    final prevStatus = _propertyStatus;
    setState(() => _isMerging = true);
    try {
      final data = await ApiClient.postJson(
        '/api/merge/$id',
        const {},
        bearer: Supabase.instance.client.auth.currentSession?.accessToken,
        // Merge runs Gemini conflict detection over all sources — can take >60s
        // on Render free tier first-hit, especially with multiple uploaded files.
        timeout: const Duration(seconds: 120),
      );
      final newStatus = data['status'] as String?;
      final newMasterJson = data['master_json'] as Map<String, dynamic>?;
      setState(() {
        _propertyStatus = newStatus;
        _masterJson = newMasterJson;
      });
      if (newStatus == 'Conflict_Pending') {
        final report = (newMasterJson?['conflict_report'] as List<dynamic>?) ?? [];
        await _showConflictDialog(report.length);
      } else {
        await _maybeShowTrainedDialog(prevStatus, newStatus);
      }
    } on ApiException catch (e) {
      _showError(e.userMessage, onRetry: e.retry ? _runMerge : null);
    } catch (e) {
      _showError('Merge failed: $e', onRetry: _runMerge);
    } finally {
      setState(() => _isMerging = false);
      if (_flowCompleter != null && !_flowCompleter!.isCompleted) {
        _flowCompleter!.complete();
      }
    }
  }

  void _onResolved(String status, Map<String, dynamic> masterJson) {
    final prevStatus = _propertyStatus;
    setState(() {
      _propertyStatus = status;
      _masterJson = masterJson;
      _resolutionsSubmitted = false;
    });
    _maybeShowTrainedDialog(prevStatus, status);
  }

  Future<void> _maybeShowTrainedDialog(
      String? prevStatus, String? newStatus) async {
    // Fire on Trained (conflict-resolved path) OR Merged with no conflicts
    // (no-conflict path — terminal state on this screen).
    const triggerStatuses = {'Trained', 'Merged'};
    if (!triggerStatuses.contains(newStatus)) return;
    if (prevStatus == newStatus) return;
    final name =
        _officialPropertyName ?? _nicknameController.text.trim();
    await _showTrainedDialog(name, caveat: _scrapeRetryCaveat);
  }

  // Scrape-quality failsafe (2026-09-17) — null when nothing's wrong. While a
  // background re-scrape is pending, Alfred is genuinely trained (on the
  // uploaded files) but shouldn't be presented as fully verified against the
  // listing; once retries are exhausted, tell the host outright rather than
  // silently keep looking "done".
  String? get _scrapeRetryCaveat {
    if (_scrapeRetry['attempts'] == null) return null;
    final gaveUp = _scrapeRetry['next_retry_at'] == null;
    final l10n = AppLocalizations.of(context);
    return gaveUp ? l10n.scrapeCaveatGaveUp : l10n.scrapeCaveatRetry;
  }

  // Phase 3 (2026-09-16) — item 2's "request never reaches the backend"
  // messaging was present but not legible: RequestTimeoutException/
  // ServerException's own userMessage literally says "Tap retry" while this
  // SnackBar had no tappable retry at all (chat_screen.dart's
  // _showApiError already does this correctly — same fix here). onRetry is
  // optional so most call sites are unaffected; pass it (usually
  // `e.retry ? theSameCall : null`) when the failure is plausibly transient.
  void _showError(String msg, {VoidCallback? onRetry}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: context.onFillStyle),
      backgroundColor: context.palette.danger,
      duration: const Duration(seconds: 8),
      action: onRetry == null
          ? null
          : SnackBarAction(
              label: AppLocalizations.of(context).r8Retry,
              textColor: context.palette.onFill,
              onPressed: onRetry),
    ));
  }

  // Non-error status update -- distinct from _showError's danger styling so
  // "still working, nothing's wrong" never reads as a failure.
  void _showInfo(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: context.onFillStyle),
      backgroundColor: context.palette.accent,
      duration: const Duration(seconds: 8),
    ));
  }

  Future<void> _showIngestedDialog(String propertyName) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.65),
      builder: (ctx) => Dialog(
        // Opaque surface backing for the dialog. GlassPanel paints a translucent
        // highlight gradient that overrides its own solid `tint`, so a fully
        // transparent dialog let the dimmed barrier bleed through and crushed
        // text contrast. Backing it with the solid surface keeps the soft glass
        // sheen on top while staying readable.
        backgroundColor: context.palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24)),
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: GlassPanel(
            radius: 24,
            blurSigma: AppTheme.glassBlurSigmaHeavy,
            // Light sheen over the opaque dialog backing above (see Dialog).
            tint: context.palette.glassTintStrong,
            padding: const EdgeInsets.fromLTRB(28, 32, 28, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.palette.brand,
                  ),
                  child: Icon(Icons.check_rounded,
                      color: context.palette.onFill, size: 34),
                ),
                const SizedBox(height: 18),
                Text(
                  propertyName.isNotEmpty ? propertyName : 'Files Ingested',
                  style: GoogleFonts.marcellus(
                      fontSize: 20,
                      fontWeight: FontWeight.w400,
                      color: context.palette.textPrimary),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                Text(
                  'Files ingested successfully.',
                  style: GoogleFonts.manrope(
                      fontSize: 15,
                      height: 1.5,
                      color: context.palette.textPrimary),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                Text(
                  'Next, run Merge to build Sebastian’s master knowledge base. If conflicts are detected between your listing and uploaded documents, you’ll be asked to resolve them before training.',
                  style: GoogleFonts.manrope(
                      fontSize: 13,
                      color: context.palette.textSecondary,
                      height: 1.5),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Center(
                  child: FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Review Details'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Body moved to widgets/training_result_dialogs.dart (2026-09-17) so
  // dashboard_data.dart can show the same result popup for every flow that
  // can finish a training/merge cycle, not just this first-time screen. This
  // screen already shows the conflict questionnaire inline once status is
  // Conflict_Pending, so it needs no onResolve callback.
  Future<void> _showConflictDialog(int conflictCount) async {
    if (!mounted) return;
    await showConflictResultDialog(context, conflictCount,
        _officialPropertyName ?? _nicknameController.text.trim());
  }

  // Same extraction as above. onDismiss pops this screen back to the
  // dashboard -- behavior unchanged from before the extraction.
  Future<void> _showTrainedDialog(String propertyName, {String? caveat}) async {
    if (!mounted) return;
    await showTrainedResultDialog(
      context,
      propertyName,
      propertyId: _resolvedPropertyId ?? _propertyId,
      caveat: caveat,
      onDismiss: () {
        if (mounted) Navigator.of(context).pop();
      },
      // Leave this screen with the property id: the dashboard opens its guest
      // link form (see _openAddProperty).
      onCreateGuestLink: () {
        if (mounted) {
          Navigator.of(context).pop(_resolvedPropertyId ?? _propertyId);
        }
      },
    );
  }

  // Restyle R8: the confirm that used to sit inside the BackButton's closure,
  // unchanged except the words. Used by Cancel / Go to home and by the wait
  // dialog's "Go to home".
  bool get _trainingInProgress =>
      _isIngesting || (!widget.isDev && _isMerging);

  Future<void> _leave() async {
    if (!_trainingInProgress) {
      Navigator.of(context).pop();
      return;
    }
    final l10n = AppLocalizations.of(context);
    // Previously abandoned an in-progress ingest/merge with zero confirmation,
    // likely leaving the property half-created.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.palette.surface,
        title: Text(l10n.r8LeaveTitle),
        content: Text(l10n.r8LeaveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.r8LeaveStay),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.r8LeaveLeave),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  // The walkthrough card, in the page flow above its section when the screen is
  // narrower than 1000 px (docked beside the form from 1000 px, as before).
  Widget _inlineWalkthrough(WalkthroughScreen screen, bool docked) {
    if (_walkthroughScreen != screen || docked) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: AddPropertyWalkthroughPanel(
        current: screen,
        onScreenChange: _goToWalkthroughScreen,
        onDismiss: _dismissWalkthrough,
      ),
    );
  }

  Widget _sectionTitle(String text) => Semantics(
        header: true,
        child: Text(text,
            style: GoogleFonts.manrope(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: context.palette.textPrimary)),
      );

  Widget _buildForm(AppLocalizations l10n, bool docked) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FlowTitle(title: l10n.r8AddTitle, quiet: l10n.r8AddQuiet),
        const SizedBox(height: 24),
        _inlineWalkthrough(WalkthroughScreen.url, docked),
        _walkthroughHighlight(
          screen: WalkthroughScreen.url,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nicknameController,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  // Shrinks rather than cutting the words off on a phone.
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(l10n.r8NameLabel),
                  ),
                  hintText: l10n.r8NameHint,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _urlController,
                decoration: InputDecoration(
                  labelText: l10n.r8LinkLabel,
                  hintText: l10n.r8LinkHint,
                  errorText: linkIssueText(l10n, _urlController.text) ??
                      (_linkTaken ? l10n.rfLinkTaken(_takenBy!) : null),
                  errorMaxLines: 4,
                  helperText: l10n.r8LinkHelper,
                  helperMaxLines: 2,
                  border: const OutlineInputBorder(),
                ),
                keyboardType: TextInputType.url,
              ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        _inlineWalkthrough(WalkthroughScreen.upload, docked),
        _walkthroughHighlight(
          screen: WalkthroughScreen.upload,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sectionTitle(l10n.r8NotesTitle),
              const SizedBox(height: 12),
              if (_walkthroughScreen == null) ...[
                const TipsCard(),
                const SizedBox(height: 12),
              ],
              DropZoneWidget(
                propertyId: _propertyId,
                onFileAdded: _onFileAdded,
                onFileSize: (name, bytes) => _pendingSizes[name] = bytes,
                onFileResult: _onFileResult,
                // Excludes error/timeout entries so a failed upload
                // can be re-dropped under the same filename instead of
                // being permanently rejected as "already in the queue"
                // with no recovery short of renaming the file.
                isDuplicate: (filename) => _filesToIngest.any((e) =>
                    e['file'] == filename &&
                    e['status'] != 'error' &&
                    e['status'] != 'timeout'),
              ),
              const SizedBox(height: 12),
              VoiceRecorderWidget(
                propertyId: _propertyId,
                onFileAdded: _onFileAdded,
                onFileSize: (name, bytes) => _pendingSizes[name] = bytes,
                onRecordingResult: _onFileResult,
              ),
            ],
          ),
        ),
        if (_filesToIngest.isNotEmpty) ...[
          const SizedBox(height: 24),
          _sectionTitle(l10n.r8FilesTitle),
          const SizedBox(height: 8),
          QueuedFileList(
            files: _filesToIngest,
            // Only removable before Train starts -- once ingest is running this
            // list is a read-only status display.
            onRemove: _isIngesting ? null : _removeFile,
            // Mid-upload it would land after the delete.
            canRemove: (f) => f['status'] != 'processing',
          ),
        ],
        _inlineWalkthrough(WalkthroughScreen.train, docked),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildDone(AppLocalizations l10n, TrainingProgress progress,
      String name) {
    final p = context.palette;
    final caveat = _scrapeRetryCaveat;
    final read = l10n.r8DoneRead(progress.filesRead);
    final line = _answersGiven > 0
        ? '$read ${l10n.r8DoneAnswered(_answersGiven)}'
        : read;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrainingView(
          progress: progress,
          name: name,
          title: name.isNotEmpty
              ? l10n.r8DoneTitle(name)
              : l10n.r8DoneTitleNoName,
          quiet: l10n.r8DoneQuiet,
          onResume: _resumeTraining,
        ),
        const SizedBox(height: 20),
        Text(line,
            style: GoogleFonts.manrope(
                fontSize: 14, height: 1.5, color: p.textPrimary)),
        const SizedBox(height: 6),
        Text(l10n.r8DoneNext,
            style: GoogleFonts.manrope(
                fontSize: 14, height: 1.5, color: p.textSecondary)),
        if (caveat != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.warningContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(caveat,
                style: GoogleFonts.manrope(
                    fontSize: 13, color: p.warning, height: 1.5)),
          ),
        ],
      ],
    );
  }

  Widget _buildConflicts(AppLocalizations l10n, TrainingProgress progress,
      String name, List<dynamic>? conflictReport, String effectiveId) {
    final hasReport = conflictReport != null && conflictReport.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrainingView(
          progress: progress,
          name: name,
          title: l10n.r8ConflictTitle,
          quiet: name.isNotEmpty ? name : null,
          onResume: _resumeTraining,
        ),
        if (hasReport) ...[
          const SizedBox(height: 28),
          Container(
            key: _conflictSectionKey,
            child: _sectionTitle(l10n.r8ConflictsHeading),
          ),
          const SizedBox(height: 12),
          ConflictQuestionnaireWidget(
            key: ValueKey(conflictReport.length),
            propertyId: effectiveId,
            conflictReport: conflictReport,
            onResolved: _onResolved,
            onAnswersSubmitted: () => setState(() {
              _resolutionsSubmitted = true;
              _answersGiven = conflictReport.length;
            }),
          ),
        ],
      ],
    );
  }

  // dev-only (English, exempt from the hardcoded-text guard): the manual
  // ingest/merge steps and the raw knowledge, as before the restyle.
  Widget _buildDevPanel(List<dynamic>? conflictReport) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_ingestedMarkdown != null && _ingestedMarkdown!.isNotEmpty) ...[
          const SizedBox(height: 40),
          const Divider(),
          const SizedBox(height: 20),
          if (_heroImageUrl != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(
                _heroImageUrl!,
                height: 220,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (_officialPropertyName != null) ...[
            Text(_officialPropertyName!,
                style: GoogleFonts.marcellus(
                    fontSize: 24,
                    fontWeight: FontWeight.w400,
                    color: context.palette.textPrimary)),
            const SizedBox(height: 4),
          ],
          Text('Extracted Knowledge',
              style: TextStyle(
                  fontSize: 13,
                  color: context.palette.textSecondary,
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: context.palette.surfaceAlt,
              border: Border.all(color: context.palette.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: MarkdownBody(
              data: _ingestedMarkdown!,
              selectable: true,
              styleSheet: _markdownStyleSheet(context),
            ),
          ),
        ],
        if (_propertyStatus != null) ...[
          const SizedBox(height: 40),
          const Divider(),
          const SizedBox(height: 20),
          _buildStatusBadge(_propertyStatus!),
          // Only offer merge when files were actually ingested (not just scraped).
          if (_propertyStatus == 'Ingested' &&
              (_ingestedMarkdown?.isNotEmpty ?? false)) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: _isMerging ? null : _runMerge,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 18),
                textStyle: GoogleFonts.manrope(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1.2),
              ),
              child: _isMerging
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: context.palette.textMuted)),
                        const SizedBox(width: 12),
                        const Text('Merging...'),
                      ],
                    )
                  : const Text('MERGE NOW'),
            ),
          ],
          if (_postMergeStatuses.contains(_propertyStatus)) ...[
            const SizedBox(height: 24),
            _buildMasterJsonViewer(),
          ],
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  // dev-only (English): the old status badge, shown in the dev panel.
  Widget _buildStatusBadge(String status) {
    // Scrape-quality failsafe (2026-09-17): overrides everything below when
    // active. Alfred may genuinely be Trained/Merged underneath, but a real
    // unresolved issue (an unreadable Airbnb link) exists — the badge must
    // not read as "all done" while that's true, or the host has no reason to
    // ever open the fix-link dialog.
    if (_scrapeLinkNeedsAttention) {
      return _statusBadgeRow('Needs Attention', context.palette.warningContainer, context.palette.warning);
    }
    final label = switch (status) {
      'Ingested' => 'Ingested — Ready to Merge',
      // Backend keeps 'Merged' distinct from 'Trained' internally (it's the
      // no-conflict merge path vs. the conflict-resolved path), but the host
      // must never see the raw enum -- both mean the same thing to them.
      'Merged' => 'Trained',
      'Conflict_Pending' => _resolutionsSubmitted
          ? 'Conflicts Resolved — Pending Update'
          : 'Conflicts Pending Review',
      'Trained' => 'Trained',
      'Fully_Trained' => 'Fully Trained',
      // Non-dev must never see raw ingest/merge/scrape vocabulary (e.g.
      // "Ingesting", "Merging", "Ingest Error") -- collapse anything unmapped
      // into one of two safe labels. Dev mode keeps the humanized raw enum
      // since it maps directly to the separate manual buttons it shows
      // (mirrors setup_status.dart's isDev-gated split).
      _ when !widget.isDev && status.contains('Error') => 'Needs Attention',
      _ when !widget.isDev => 'Training in Progress',
      _ => status.replaceAll('_', ' '),
    };
    // Soft-fill using semantic container tokens (ui-ux-pro-max §6 color-semantic).
    final (bg, fg) = switch (status) {
      'Ingested' => (context.palette.warningContainer, context.palette.warning),
      'Merged' || 'Trained' => (context.palette.successContainer, context.palette.success),
      'Conflict_Pending' => (context.palette.warningContainer, context.palette.warning),
      'Fully_Trained' => (context.palette.primaryContainer, context.palette.onPrimaryContainer),
      _ when status.contains('Error') =>
        (context.palette.dangerContainer, context.palette.danger),
      _ => (context.palette.surfaceAlt, context.palette.textSecondary),
    };
    return _statusBadgeRow(label, bg, fg);
  }

  bool get _scrapeLinkNeedsAttention =>
      _scrapeRetry['attempts'] != null && _scrapeRetry['next_retry_at'] == null;

  Widget _statusBadgeRow(String label, Color bg, Color fg) {
    return Row(
      children: [
        Text('Status:',
            style: GoogleFonts.manrope(
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: context.palette.textPrimary)),
        const SizedBox(width: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(label,
              style: GoogleFonts.manrope(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg)),
        ),
      ],
    );
  }

  Widget _buildMasterJsonViewer() {
    if (_masterJson == null) return const SizedBox.shrink();
    final prettyJson = const JsonEncoder.withIndent('  ').convert(_masterJson);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('Master JSON',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.copy_rounded, size: 16),
              tooltip: 'Copy JSON',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: prettyJson));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('JSON copied to clipboard'),
                    duration: Duration(seconds: 2),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          constraints: const BoxConstraints(maxHeight: 400),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: const Color(0xFF1E1E1E),
              borderRadius: BorderRadius.circular(8)),
          child: SingleChildScrollView(
            child: SelectableText(
              prettyJson,
              style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  height: 1.5,
                  color: Color(0xFFD4D4D4)),
            ),
          ),
        ),
      ],
    );
  }

  MarkdownStyleSheet _markdownStyleSheet(BuildContext context) {
    final palette = context.palette;
    final cs = Theme.of(context).colorScheme;
    return MarkdownStyleSheet(
      p: TextStyle(color: palette.textPrimary, fontSize: 13, height: 1.6),
      strong: TextStyle(color: cs.primary, fontWeight: FontWeight.w700),
      em: TextStyle(color: palette.textPrimary, fontStyle: FontStyle.italic),
      h1: GoogleFonts.marcellus(fontSize: 20, fontWeight: FontWeight.w400, color: palette.textPrimary),
      h2: GoogleFonts.marcellus(fontSize: 17, fontWeight: FontWeight.w400, color: palette.textPrimary),
      h3: GoogleFonts.manrope(fontSize: 15, fontWeight: FontWeight.w500, color: palette.textPrimary),
      code: TextStyle(
        color: cs.secondary,
        fontFamily: 'monospace',
        fontSize: 12,
        backgroundColor: palette.surfaceAlt,
      ),
      codeblockDecoration: BoxDecoration(
        color: palette.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      codeblockPadding: const EdgeInsets.all(12),
      blockquote: TextStyle(color: palette.textSecondary, fontStyle: FontStyle.italic),
      blockquoteDecoration: BoxDecoration(
        color: palette.surfaceAlt,
        borderRadius: BorderRadius.circular(6),
        border: Border(left: BorderSide(color: cs.primary, width: 3)),
      ),
      blockquotePadding: const EdgeInsets.all(12),
      listBullet: TextStyle(color: palette.textPrimary),
      a: TextStyle(color: cs.primary, decoration: TextDecoration.underline),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    // !_isMerging guards Train's auto-chained merge (User mode) — without
    // it the button re-enables the moment ingest finishes, while merge is
    // still silently running in the background. The link check keeps a typo
    // or a random link from starting the multi-minute flow; why it is refused
    // shows under the field.
    final urlText = _urlController.text.trim();
    final canIngest = checkAirbnbLink(urlText).url != null &&
        !_linkTaken &&
        // Train is a one-shot action on this screen -- once a status
        // exists the property is already in motion (or done); Ingest_Error
        // shows its own Go to home instead of re-enabling this button.
        _propertyStatus == null &&
        !_isIngesting &&
        !_isMerging;
    final trainingInProgress = _trainingInProgress;
    final effectiveId = _resolvedPropertyId ?? _propertyId;
    final conflictReport = _masterJson?['conflict_report'] as List<dynamic>?;
    final docked =
        _walkthroughScreen != null && MediaQuery.of(context).size.width >= 1000;
    final status = _propertyStatus;
    final progress = _computeProgress();
    final name = _officialPropertyName ?? _nicknameController.text.trim();

    // The page shows one state at a time.
    final isForm = status == null && !_isIngesting && !_isMerging;
    final isConflict = status == 'Conflict_Pending';
    final isDone = _postMergeStatuses.contains(status) && !isConflict;
    final isFailed = status == 'Ingest_Error';

    final Widget body;
    Widget? footer;
    Widget? leading;
    if (isForm) {
      leading = TextButton(onPressed: _leave, child: Text(l10n.r8Cancel));
      body = _buildForm(l10n, docked);
      final hint = urlText.isEmpty ? l10n.r8TrainHintEmpty : null;
      footer = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hint != null && !canIngest)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(hint,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.manrope(
                      fontSize: 13, color: p.textSecondary)),
            ),
          _walkthroughHighlight(
            screen: WalkthroughScreen.train,
            child: FilledButton(
              onPressed: canIngest ? _startIngest : null,
              // dev-only label: INGEST NOW
              child: Text(widget.isDev ? 'INGEST NOW' : l10n.r8Train),
            ),
          ),
        ],
      );
    } else if (isDone) {
      body = _buildDone(l10n, progress, name);
      footer = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(effectiveId),
            child: Text(l10n.r8CreateLink),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.r8GoHome),
          ),
        ],
      );
    } else if (isConflict) {
      leading = TextButton(onPressed: _leave, child: Text(l10n.r8GoHome));
      body = _buildConflicts(l10n, progress, name, conflictReport, effectiveId);
    } else if (isFailed) {
      final linkFailed = _scrapeLinkNeedsAttention &&
          _scrapeRetry['reason'] == 'unreachable';
      body = TrainingView(
        progress: progress,
        name: name,
        failedMessage: linkFailed
            ? '${l10n.rfLinkBlockedHead}. ${l10n.rfLinkBlockedSub}\n$urlText'
            : (_scrapeLinkNeedsAttention ? l10n.scrapeCaveatGaveUp : null),
      );
      footer = linkFailed
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton(onPressed: _fixLink, child: Text(l10n.rfFixLink)),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.r8GoHome),
                ),
              ],
            )
          : FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.r8GoHome),
            );
    } else {
      leading = TextButton(onPressed: _leave, child: Text(l10n.r8GoHome));
      body = TrainingView(
        progress: progress,
        name: name,
        onResume: _resumeTraining,
      );
      // Only while the FIRST training run is actually in flight -- this
      // screen never handles a retrain or conflict resolution, so that's the
      // only case "in progress here" can mean. Maybe forgot a file, wrong
      // URL, etc.
      if (trainingInProgress) {
        footer = Center(
          child: TextButton(
            onPressed: _stopIngest,
            child: Text(l10n.r8Stop,
                style: TextStyle(
                    color: p.danger, fontWeight: FontWeight.w600)),
          ),
        );
      }
    }

    final page = FlowPage(
      controller: _scrollController,
      topBar: FlowTopBar(leading: leading),
      footer: footer,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          body,
          if (widget.isDev) _buildDevPanel(conflictReport),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          AuroraBackground(
            intensity: 0.45,
            child: Padding(
              padding: EdgeInsets.only(right: docked ? 324 : 0),
              child: page,
            ),
          ),
          if (docked)
            Positioned(
              right: 24,
              top: 72,
              width: 300,
              child: AddPropertyWalkthroughPanel(
                current: _walkthroughScreen!,
                onScreenChange: _goToWalkthroughScreen,
                onDismiss: _dismissWalkthrough,
              ),
            ),
        ],
      ),
    );
  }
}
