import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/airbnb_link.dart';
import '../utils/guest_name.dart';
import '../utils/hold_text.dart';
import '../utils/property_phase.dart';
import '../utils/setup_status.dart';
import '../widgets/drop_zone.dart';
import '../widgets/file_thumbnail.dart';
import '../widgets/property/link_fix.dart';
import '../widgets/stored_file_row.dart';
import '../widgets/setup_status_banner.dart';
import '../widgets/voice_recorder.dart';
import '../widgets/conflict_questionnaire.dart';
import '../widgets/aurora_background.dart';
import '../widgets/glass_panel.dart';
import '../widgets/training_wait_dialog.dart';
import '../widgets/training/file_row.dart';
import '../widgets/training/flow_page.dart';
import '../widgets/training/training_steps.dart';

class EditPropertyScreen extends StatefulWidget {
  final Map<String, dynamic> property;
  final bool isDev;
  // Called right after a conflict resolution succeeds, in addition to the
  // normal local state update -- lets a caller (dashboard_data.dart) learn
  // about it immediately instead of only finding out once realtime/the poll
  // catches up (which was the source of the "trained" popup's 5-7s lag).
  final VoidCallback? onResolved;

  const EditPropertyScreen({
    super.key,
    required this.property,
    this.isDev = false,
    this.onResolved,
  });

  @override
  State<EditPropertyScreen> createState() => _EditPropertyScreenState();
}

class _EditPropertyScreenState extends State<EditPropertyScreen> {
  late final TextEditingController _nicknameController;
  final _conflictSectionKey = GlobalKey();
  late final String _propertyId;
  late Map<String, String> _existingFiles;
  final Set<String> _deletedFiles = {};
  bool _isIngesting = false;
  bool _isMerging = false;
  bool _isDeletingFile = false;
  // True once the host taps TrainingWaitDialog's "Continue in background" —
  // guards _hideTrainingWaitDialog's pop() so it doesn't try to pop a dialog
  // that's already gone.
  bool _waitDialogDismissed = false;
  // Tracks whether a TrainingWaitDialog is actually on screen right now —
  // needed once User-mode ingest auto-chains into merge (each phase used to
  // show/hide its own dialog independently, one click apart; chaining them
  // means the ingest phase may already have closed its dialog before the
  // outer finally runs). Without this, _hideTrainingWaitDialog's pop() could
  // fire with no dialog left to pop, closing the whole screen instead.
  bool _waitDialogOpen = false;
  // The specific route this screen's own wait dialog was pushed as — closed
  // via popTrainingWaitDialog (removeRoute), not a blind Navigator.pop(),
  // since dashboard_data.dart can now independently push its own result
  // dialog on the same root navigator while this dialog is still open; a
  // blind pop() here could close that one instead and strand this one.
  Route<void>? _waitDialogRoute;
  // Single list, tracked from upload through ingestion completion — status
  // updates in place (queued → processing → done/error) rather than a second
  // "Files Ingested" list appearing below a frozen first one.
  final List<Map<String, String>> _filesToIngest = [];
  String? _ingestedMarkdown;
  String? _propertyStatus;
  Map<String, dynamic>? _masterJson;
  // The latest full property row (realtime or poll), for the guest-name field.
  Map<String, dynamic>? _row;
  StreamSubscription<List<Map<String, dynamic>>>? _propertySub;
  // Polling backstop alongside _propertySub — see _subscribeToProperty.
  Timer? _pollTimer;
  // Spans the whole ingest+merge chain for the wait dialog (Phase 2,
  // 2026-09-16 — merge now fires server-side automatically, so this screen
  // no longer needs its old two-separate-dialogs-per-phase handling).
  Completer<void>? _flowCompleter;
  // True once ingest_heartbeat_at has gone stale while status is still live
  // (Ingesting/Ingested/Merging) — see _heartbeatStale.
  bool _isStalled = false;
  bool _resuming = false;
  // Restyle R8 (UI only): the real steps of the run for the wait dialog.
  final _progress = ValueNotifier<TrainingProgress>(const TrainingProgress());
  bool _hasListing = false;
  int _pollFails = 0;
  bool _offline = false;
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
    _propertyId = widget.property['id'] as String;
    _nicknameController = TextEditingController(
        text: widget.property['name'] as String? ?? '');
    final raw = widget.property['file_fingerprints'] as Map<String, dynamic>? ?? {};
    _existingFiles = raw.map((k, v) => MapEntry(k, v.toString()));
    _propertyStatus = widget.property['status'] as String?;
    _masterJson = widget.property['master_json'] as Map<String, dynamic>?;
    _hasListing =
        (widget.property['scraped_markdown'] as String?)?.isNotEmpty ?? false;
    _subscribeToProperty();
    // Arriving here specifically to resolve conflicts (e.g. the
    // conflict-found popup's Resolve button) should land the host looking at
    // the conflicts, not the top of a long form they have to scroll through
    // themselves.
    if (_propertyStatus == 'Conflict_Pending') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _conflictSectionKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 400),
              curve: Curves.easeOut,
              alignment: 0.1);
        }
      });
    }
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    _propertySub?.cancel();
    _pollTimer?.cancel();
    super.dispose();
  }

  // Phase 2 (2026-09-16): file/scrape/merge processing all runs in background
  // Cloud Tasks workers now (routers/ingest_worker.py), not inside the
  // /api/ingest request — so this realtime listener on the property row is
  // the ONLY source of truth for progress, not a fallback for a dropped
  // connection/reload. ingest_files (jsonb, per-file state/attempts/error)
  // replaces the old file_fingerprints-presence heuristic: failures are
  // recorded directly by the backend now instead of inferred from absence
  // once the batch looked concluded. Merge also fires automatically
  // server-side once ingest completes — this screen no longer calls
  // /api/merge itself for the User-mode chain (Dev keeps its manual button).
  void _subscribeToProperty() {
    _propertySub = Supabase.instance.client
        .from('properties')
        .stream(primaryKey: ['id'])
        .eq('id', _propertyId)
        .listen((rows) {
      if (rows.isEmpty) return;
      _applyPropertyRow(rows.first);
      // Lost for a moment: _startPolling still reads the row.
    }, onError: (Object _) {});
  }

  // Polling backstop, added 2026-09-16 after a real live run on
  // add_property_screen.dart: a realtime subscription can silently never
  // deliver a single event for a run's whole duration, with zero
  // client-visible error — confirmed live (backend finished completely and
  // correctly; the screen watching it sat frozen the entire time). Started
  // alongside _startIngest, stopped once the run concludes — see
  // add_property_screen.dart's _subscribeToProperty for the full writeup.
  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) async {
      // _resuming added 2026-09-17 -- _resumeTraining reuses this same
      // backstop now that it also waits on _flowCompleter.
      // ... or while a link sent from here is being read.
      final reading = const {'Ingesting', 'Ingested', 'Merging'}
              .contains(_propertyStatus) ||
          linkState(_home) == LinkState.reading;
      if (!mounted || !(_isIngesting || _resuming || reading)) {
        _pollTimer?.cancel();
        return;
      }
      try {
        final row = await Supabase.instance.client
            .from('properties')
            .select()
            .eq('id', _propertyId)
            .maybeSingle();
        if (row != null) _applyPropertyRow(row);
        _pollFails = 0;
        if (_offline && mounted) {
          setState(() => _offline = false);
          _syncProgress();
        }
      } catch (_) {
        // Best-effort backstop only — the next tick retries. After two in a
        // row, only a note on screen (R8, UI only).
        _pollFails++;
        if (_pollFails >= 2 && !_offline && mounted) {
          setState(() => _offline = true);
          _syncProgress();
        }
      }
    });
  }

  /// The home as this screen last saw it: what it was opened with, plus every
  /// row read since.
  Map<String, dynamic> get _home => {...widget.property, ...?_row};

  // "Fix link" / "Try again" was accepted: show the new state here.
  Future<void> _onLinkSent() async {
    try {
      final row = await Supabase.instance.client
          .from('properties')
          .select()
          .eq('id', _propertyId)
          .maybeSingle();
      if (row != null) _applyPropertyRow(row);
    } catch (_) {
      // The realtime listener and the timer below still pick it up.
    }
    if (mounted) _startPolling();
  }

  void _applyPropertyRow(Map<String, dynamic> row) {
    if (!mounted) return;
    final status = row['status'] as String?;
    final raw = row['file_fingerprints'] as Map<String, dynamic>? ?? {};
    final ingestFiles = row['ingest_files'] as Map<String, dynamic>? ?? {};
    final heartbeat = row['ingest_heartbeat_at'] as String?;
    const liveStatuses = {'Ingesting', 'Ingested', 'Merging'};
    final stillLive = liveStatuses.contains(status);
    final stalled = stillLive && _heartbeatStale(heartbeat);
    setState(() {
      _row = row;
      _propertyStatus = status;
      _existingFiles = raw.map((k, v) => MapEntry(k, v.toString()));
      _masterJson = row['master_json'] as Map<String, dynamic>?;
      _ingestedMarkdown = row['ingested_markdown'] as String? ?? _ingestedMarkdown;
      _isStalled = stalled;
      if ((row['scraped_markdown'] as String?)?.isNotEmpty ?? false) {
        _hasListing = true;
      }
      _applyIngestFiles(ingestFiles);
      if (!stillLive) _isIngesting = false;
      if (status != 'Ingested') _isMerging = false;
    });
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

  // Restyle R8 (UI only): reads state this screen already holds.
  TrainingProgress _computeProgress() => trainingProgress(
        status: _propertyStatus,
        hasListing: _hasListing,
        fileStatuses: _filesToIngest.map((f) => f['status'] ?? ''),
        stalled: _isStalled,
      ).copyWith(offline: _offline, resuming: _resuming);

  void _syncProgress() => _progress.value = _computeProgress();

  // Replaces each _filesToIngest entry with its authoritative state from the
  // backend's ingest_files map. Entries not yet present in ingest_files
  // (e.g. still mid-upload, before Re-ingest is clicked) are left untouched.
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
      final entryRow = {'file': name, 'status': status, 'message': message};
      final size = idx >= 0 ? _filesToIngest[idx]['size'] : null;
      if (size != null) entryRow['size'] = size;
      if (idx >= 0) {
        _filesToIngest[idx] = entryRow;
      } else {
        _filesToIngest.add(entryRow);
      }
    }
  }

  bool _heartbeatStale(String? heartbeatIso) {
    if (heartbeatIso == null) return true;
    final ts = DateTime.tryParse(heartbeatIso);
    if (ts == null) return true;
    // Matches ingest_worker.py's STALE_HEARTBEAT_S.
    return DateTime.now().toUtc().difference(ts.toUtc()) >
        const Duration(seconds: 90);
  }

  // Founder feedback, 2026-09-17: this used to fire silently -- tap it and
  // nothing visible happened while the backend actually re-dispatched work
  // in the background, indistinguishable from the button doing nothing at
  // all. Now mirrors _startIngest's wait-dialog + completer pattern so
  // there's always a visible "Alfred is working on it" signal, closing only
  // once the real outcome (a genuine terminal status, or a fresh stall) is
  // known -- never immediately after the dispatch call returns.
  Future<void> _resumeTraining() async {
    if (_resuming) return;
    setState(() {
      _resuming = true;
      _isStalled = false;
    });
    _flowCompleter = Completer<void>();
    _startPolling();
    _syncProgress();
    _showTrainingWaitDialog();
    try {
      final session = Supabase.instance.client.auth.currentSession;
      await ApiClient.postJson(
        '/api/ingest/$_propertyId/resume',
        const {},
        bearer: session?.accessToken,
      );
      await _flowCompleter?.future;
    } on ApiException catch (e) {
      _showError(e.userMessage, onRetry: e.retry ? _resumeTraining : null);
    } catch (e) {
      _showError(AppLocalizations.of(context).r8ErrResume,
          onRetry: _resumeTraining);
    } finally {
      _hideTrainingWaitDialog();
      if (_isStalled && mounted) {
        _showInfo(AppLocalizations.of(context).r8SlowEdit);
      }
      if (mounted) setState(() => _resuming = false);
    }
  }

  Future<void> _deleteExistingFile(String filename) async {
    setState(() => _isDeletingFile = true);
    // A file that stays in storage would be read again by a re-train: it only
    // leaves the list once it is really gone.
    try {
      await deleteUpload(_propertyId, filename);
    } catch (_) {
      if (mounted) {
        setState(() => _isDeletingFile = false);
        _showError(AppLocalizations.of(context).r8EditRemoveFailed);
      }
      return;
    }
    try {
      final updated = Map<String, String>.from(_existingFiles)..remove(filename);
      await Supabase.instance.client
          .from('properties')
          .update({'file_fingerprints': updated})
          .eq('id', _propertyId);
      if (mounted) setState(() {
        _existingFiles = updated;
        _deletedFiles.add(filename);
        _filesToIngest.removeWhere((f) => f['file'] == filename);
      });
    } catch (e) {
      _showError(AppLocalizations.of(context).r8EditRemoveFailed);
    } finally {
      if (mounted) setState(() => _isDeletingFile = false);
    }
  }

  Future<void> _confirmDeleteFile(String filename) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(AppLocalizations.of(context).r8EditRemoveTitle),
        content: Text(AppLocalizations.of(context).r8EditRemoveBody(filename)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(AppLocalizations.of(context).r8Cancel)),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: context.palette.danger, foregroundColor: context.palette.onFill),
            child: Text(AppLocalizations.of(context).r8Remove),
          ),
        ],
      ),
    );
    if (confirmed == true) await _deleteExistingFile(filename);
  }

  // ✕ on a file that waits for the next training, or that could not be read.
  Future<void> _removeQueued(int index) async {
    final file = _filesToIngest[index];
    final name = file['file']!;
    // A new copy of a file Sebastian already knows: the same delete, so ask.
    if (_existingFiles.containsKey(name)) return _confirmDeleteFile(name);
    try {
      await deleteUpload(_propertyId, name);
      // A failed file is also on the last run's list, which "Try again" reads.
      final run = Map<String, dynamic>.of(
          _home['ingest_files'] as Map<String, dynamic>? ?? const {});
      if (run.remove(name) != null) {
        await Supabase.instance.client
            .from('properties')
            .update({'ingest_files': run}).eq('id', _propertyId);
        _row = {...?_row, 'ingest_files': run};
      }
      if (mounted) setState(() => _filesToIngest.remove(file));
    } catch (_) {
      if (mounted) _showError(AppLocalizations.of(context).r8EditRemoveFailed);
    }
  }

  void _onFileAdded(String filename) {
    setState(() {
      final idx = _filesToIngest.indexWhere((e) => e['file'] == filename);
      final entry = {
        'file': filename,
        'status': 'processing',
        'message': '',
        if (_pendingSizes[filename] != null)
          'size': '${_pendingSizes[filename]}',
      };
      _pendingSizes.remove(filename);
      // Update in place if this filename is already in the list (e.g. from a
      // completed previous batch, now no longer cleared away) rather than
      // adding a second row for the same file.
      if (idx >= 0) {
        _filesToIngest[idx] = entry;
      } else {
        _filesToIngest.add(entry);
      }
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

  // Shown for the duration of a User-mode Retry (ingest) or Merge run — each
  // is its own guided-banner click/wait here (unlike Add Property's single
  // continuous Train Now), so each gets its own popup around its own span.
  // Dev mode keeps its plain button spinner, no popup.
  void _showTrainingWaitDialog() {
    if (widget.isDev || !mounted) return;
    _waitDialogDismissed = false;
    _waitDialogOpen = true;
    _waitDialogRoute = pushTrainingWaitDialog(
      context,
      barrierColor: AppTheme.trainingBarrierColor,
      builder: (_) => TrainingWaitDialog(
        onRunInBackground: () => _waitDialogDismissed = true,
        progress: _progress,
        name: _nicknameController.text.trim(),
        onGoHome: () {
          if (mounted) Navigator.of(context).pop();
        },
      ),
    );
  }

  void _hideTrainingWaitDialog() {
    if (widget.isDev || !mounted || _waitDialogDismissed || !_waitDialogOpen) {
      return;
    }
    _waitDialogOpen = false;
    popTrainingWaitDialog(context, _waitDialogRoute);
    _waitDialogRoute = null;
  }

  Future<void> _startIngest() async {
    if (_isIngesting) return;

    setState(() {
      _isIngesting = true;
      _isStalled = false;
      _ingestedMarkdown = null;
      _propertyStatus = null;
      _masterJson = null;
    });
    // Spans the whole ingest+merge chain now (merge fires server-side
    // automatically — see _subscribeToProperty) rather than each phase
    // showing/hiding its own dialog.
    _flowCompleter = Completer<void>();
    _startPolling();
    _syncProgress();
    _showTrainingWaitDialog();

    // Phase 2 (2026-09-16): POST /api/ingest is now a bounded, sub-second
    // dispatcher — it mints a background run and returns immediately. All
    // actual file/scrape/merge processing happens in Cloud Tasks workers and
    // is observed entirely through _subscribeToProperty's realtime listener,
    // not through this request's own response. Replaces the old SSE-stream
    // read plus its 20s/90s client-side timeouts with one plain POST.
    try {
      final session = Supabase.instance.client.auth.currentSession;
      await ApiClient.postJson(
        '/api/ingest',
        {
          'property_id': _propertyId,
          'property_name': _nicknameController.text.trim(),
          // The live link: the one it was opened with may have been fixed since.
          'airbnb_url': _home['airbnb_url'] as String? ?? '',
        },
        bearer: session?.accessToken,
        timeout: const Duration(seconds: 20),
      );
      // Wait for the real end of the chain — a genuine terminal status, or a
      // confirmed-stale heartbeat (_subscribeToProperty completes this in
      // both cases). No client-side cap needed: the backend's own watchdog
      // is what used to be handled by a blind timeout here.
      await _flowCompleter?.future;
    } on ApiException catch (e) {
      _showError(e.userMessage, onRetry: e.retry ? _startIngest : null);
    } catch (e) {
      _showError(AppLocalizations.of(context).r8ErrNoReach,
          onRetry: _startIngest);
    } finally {
      _hideTrainingWaitDialog();
      if (_isStalled && mounted) {
        _showInfo(AppLocalizations.of(context).r8SlowEdit);
      }
      if (mounted) setState(() => _isIngesting = false);
    }
  }

  // Guards the transition into merge: a permanently-failed file (exhausted
  // its retries) still lets the batch as a whole reach "Ingested" server-side
  // (backend/routers/ingest.py — partial failures don't block training), but
  // that file's content silently never makes it in. Surface that instead of
  // letting it pass unnoticed.
  bool get _hasFailedFiles => _filesToIngest
      .any((f) => f['status'] == 'error' || f['status'] == 'timeout');

  // Returns true if it's fine to proceed to merge — either nothing failed,
  // or the host explicitly chose to continue anyway.
  Future<bool> _confirmFailedFiles() async {
    if (!_hasFailedFiles) return true;
    final failedNames = _filesToIngest
        .where((f) => f['status'] == 'error' || f['status'] == 'timeout')
        .map((f) => f['file'])
        .join(', ');
    final proceed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(AppLocalizations.of(context).r8EditFailedTitle),
        content:
            Text(AppLocalizations.of(context).r8EditFailedBody(failedNames)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(AppLocalizations.of(context).r8GoBack)),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(AppLocalizations.of(context).r8Continue),
          ),
        ],
      ),
    );
    return proceed == true;
  }

  // Dev's manual "Merge Now" button / a non-dev fallback from the guided
  // banner — either way, still gate on failed files first.
  Future<void> _confirmAndMerge() async {
    if (!await _confirmFailedFiles()) return;
    await _runMerge();
  }

  Future<void> _runMerge() async {
    setState(() => _isMerging = true);
    _showTrainingWaitDialog();
    try {
      final data = await ApiClient.postJson(
        '/api/merge/$_propertyId',
        const {},
        bearer: Supabase.instance.client.auth.currentSession?.accessToken,
        // Merge runs Gemini conflict detection over all sources — can take >60s
        // on Render free tier first-hit, especially with multiple uploaded files.
        timeout: const Duration(seconds: 120),
      );
      setState(() {
        _propertyStatus = data['status'] as String?;
        _masterJson = data['master_json'] as Map<String, dynamic>?;
      });
    } on ApiException catch (e) {
      _showError(e.userMessage, onRetry: e.retry ? _runMerge : null);
    } catch (e) {
      _showError('Merge failed: $e', onRetry: _runMerge); // dev-only text
    } finally {
      _hideTrainingWaitDialog();
      if (mounted) setState(() => _isMerging = false);
    }
  }

  void _onResolved(String status, Map<String, dynamic> masterJson) {
    setState(() {
      _propertyStatus = status;
      _masterJson = masterJson;
    });
    widget.onResolved?.call();
  }

  // Phase 3 (2026-09-16) — item 2's "request never reaches the backend"
  // messaging was present but not legible: RequestTimeoutException/
  // ServerException's own userMessage literally says "Tap retry" while this
  // SnackBar had no tappable retry at all (matches chat_screen.dart's
  // _showApiError pattern now). onRetry is optional so most call sites are
  // unaffected; pass it when the failure is plausibly transient.
  void _showError(String msg, {VoidCallback? onRetry}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: context.onFillStyle),
      backgroundColor: context.palette.danger,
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
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg, style: context.onFillStyle), backgroundColor: context.palette.accent));
  }

  // Item 1 (partial-failure summary), Phase 2, 2026-09-16 — a run can finish
  // (status past 'Ingesting') with some individual files failed; the guided
  // banner above only reacts to the whole-run 'Ingest_Error' status, so this
  // is the visible, non-blocking counterpart for a partial failure. The
  // stalled case is handled by nextStepFor's isStalled branch instead (shown
  // above, not here) so the two don't double up.
  Widget _buildFailedFilesBanner(BuildContext context) {
    if (_isStalled || _isIngesting) return const SizedBox.shrink();
    final failedCount =
        _filesToIngest.where((f) => f['status'] == 'error').length;
    if (failedCount == 0) return const SizedBox.shrink();
    final palette = context.palette;
    final l10n = AppLocalizations.of(context);
    final total = _filesToIngest.length;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.warningContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.warning.withValues(alpha: 0.4)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber_rounded, size: 18, color: palette.warning),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.r8PartialTitle(failedCount, total),
                    style: GoogleFonts.manrope(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.r8PartialBody,
                    style: GoogleFonts.manrope(
                        fontSize: 13, color: palette.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: _resuming ? null : _resumeTraining,
                    child: _resuming
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(l10n.r8Retry),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const _trainedStatuses = {'Trained', 'Active', 'Resolved', 'Merged'};

  void _handleNextStepAction(SetupStep step) {
    // Dispatch per-status action: for most steps, the screen itself is the action
    // (user uploads files, clicks RE-INGEST, or resolves conflicts here)
    final status = _propertyStatus ?? '';
    // Stalled (Phase 2, 2026-09-16) applies across every live status
    // uniformly — checked first so it isn't shadowed by a status-specific
    // branch below (e.g. 'Ingested' would otherwise route into
    // _confirmAndMerge instead of actually resuming the stuck run).
    if (_isStalled) {
      _resumeTraining();
      return;
    }
    if (_trainedStatuses.contains(status) &&
        _filesToIngest.any((f) => f['status'] == 'queued')) {
      // Same re-ingest call as the Ingest_Error retry below — a newly added
      // file on an already-trained property needs the identical trigger.
      _startIngest();
    } else if (status == 'Scraped') {
      // With the manual RE-INGEST button hidden (User mode), this is the only
      // way to kick off ingestion once files are queued — a no-op before that.
      if (_filesToIngest.any((f) => f['status'] == 'queued')) _startIngest();
    } else if (status == 'Ingested') {
      _confirmAndMerge();
    } else if (status == 'Ingest_Error') {
      _startIngest();
    } else if (status.isEmpty && _masterJson == null) {
      // "Training incomplete" (2026-09-19) -- a first-run Stop left this row
      // with no live run and no master_json. Same trigger as Scraped/
      // Ingest_Error: /api/ingest re-dispatches from scratch, hash_guard
      // skips whatever was already fingerprinted before Stop was clicked.
      _startIngest();
    }
    // Conflict_Pending: conflicts panel is visible below; Merged: no train endpoint yet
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

  Widget _sectionTitle(String text) => Semantics(
        header: true,
        child: Text(text,
            style: GoogleFonts.manrope(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: context.palette.textPrimary)),
      );

  Widget _fileRow(String name, {required bool last}) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: p.border)),
      ),
      child: StoredFileRow(
        propertyId: _propertyId,
        name: name,
        trailing: _isDeletingFile
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2))
            : IconButton(
                icon: Icon(Icons.delete_outline, size: 20, color: p.danger),
                tooltip: l10n.r8RemoveFile(name),
                onPressed: () => _confirmDeleteFile(name),
              ),
      ),
    );
  }

  Widget _removedRow(String name, {required bool last}) {
    final p = context.palette;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.remove_circle_outline, size: 20, color: p.danger),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.manrope(
                fontSize: 14,
                color: p.textMuted,
                decoration: TextDecoration.lineThrough,
                decorationColor: p.textMuted,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: p.dangerContainer,
              border: Border.all(color: p.danger.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(AppLocalizations.of(context).r8EditRemoved,
                style: GoogleFonts.manrope(
                    fontSize: 12,
                    color: p.danger,
                    fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    final canIngest =
        _filesToIngest.any((f) => f['status'] == 'queued') && !_isIngesting;
    final conflictReport = _masterJson?['conflict_report'] as List<dynamic>?;
    final airbnbUrl = _home['airbnb_url'] as String? ?? '';
    final link = _isIngesting || _isMerging || _resuming
        ? LinkState.ok
        : linkState(_home);
    final names = [..._existingFiles.keys, ..._deletedFiles];

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FlowTitle(title: l10n.r8EditTitle, quiet: l10n.r8EditQuiet),
        const SizedBox(height: 24),
        // Guided next-step banner. _isIngesting/_isMerging null out
        // _propertyStatus for the duration of the call (see _startIngest/
        // _runMerge), so nextStepFor() alone would go blank mid-flight —
        // show an explicit processing state instead, UNLESS the run is
        // confirmed stalled (Phase 2, 2026-09-16), in which case fall
        // through to nextStepFor so its isStalled branch (Resume
        // Training) renders instead of an indefinite spinner.
        Builder(builder: (ctx) {
          final step = (_isIngesting || _isMerging) && !_isStalled
              ? SetupStep(
                  headline: _isIngesting
                      ? l10n.r8SetupProcessingHead
                      : l10n.r8SetupMergingHead,
                  subtext: _isIngesting
                      ? l10n.r8SetupProcessingSub
                      : l10n.r8SetupMergingSub,
                  actionLabel: '',
                  icon: Icons.hourglass_top_rounded,
                  accent: (c) => Theme.of(c).colorScheme.secondary,
                  isProcessing: true,
                )
              : nextStepFor(
                  _propertyStatus ?? '',
                  hasMasterJson: _masterJson != null,
                  hasQueuedFiles:
                      _filesToIngest.any((f) => f['status'] == 'queued'),
                  isStalled: _isStalled,
                  isDev: widget.isDev,
                  l10n: l10n,
                );
          var displayStep = step;
          // The shared nextStepFor()'s 'Resolve' action is real in
          // the drawer (navigates here) but a confirmed no-op on this
          // screen itself, since _handleNextStepAction has nothing to
          // do for Conflict_Pending -- the conflicts panel is already
          // visible right below. Overridden here only (not in
          // nextStepFor) so the drawer's own working button is
          // untouched. Founder-specified copy, 2026-09-19.
          if (displayStep != null && _propertyStatus == 'Conflict_Pending') {
            displayStep = SetupStep(
              headline: displayStep.headline,
              subtext: l10n.r8SetupConflictScroll,
              actionLabel: '',
              icon: displayStep.icon,
              accent: displayStep.accent,
            );
          }
          // A link that can't be opened replaces the "files didn't finish"
          // step.
          if (displayStep == null || link == LinkState.blocked) {
            return const SizedBox.shrink();
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: SetupStatusBanner(
              step: displayStep,
              onAction: () => _handleNextStepAction(displayStep!),
              // The conflict answers below are the gold step there.
              secondary: _propertyStatus == 'Conflict_Pending',
            ),
          );
        }),

        if (link != LinkState.ok)
          Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: LinkBanner(home: _home, onSent: _onLinkSent),
          ),

        // The host's own name for it (editable)
        TextField(
          controller: _nicknameController,
          decoration: InputDecoration(
            labelText: l10n.r8EditNameLabel,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 20),
        _GuestNameField(propertyId: _propertyId, row: _row),
        // Airbnb link: what it is, open it, change it.
        if (airbnbUrl.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(airbnbUrl,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.manrope(
                  fontSize: 13, color: p.textSecondary)),
          Wrap(spacing: 8, children: [
            TextButton.icon(
              onPressed: () => launchUrl(
                // A link saved without https:// would open our own site.
                Uri.parse(checkAirbnbLink(airbnbUrl).url ??
                    (airbnbUrl.contains('://')
                        ? airbnbUrl
                        : 'https://$airbnbUrl')),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: Text(l10n.r8EditOpenLink),
            ),
            TextButton.icon(
              onPressed: _isIngesting || _isMerging
                  ? null
                  : () => showLinkFix(context, _home, onSent: _onLinkSent),
              icon: const Icon(Icons.link_rounded, size: 16),
              label: Text(l10n.rfChangeLink),
            ),
          ]),
        ],

        // Existing files
        const SizedBox(height: 20),
        _sectionTitle(l10n.r8EditFilesTitle),
        const SizedBox(height: 8),
        if (names.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(l10n.r8EditNoFiles,
                style: GoogleFonts.manrope(
                    color: p.textSecondary, fontSize: 14)),
          )
        else
          GlassPanel(
            radius: 16,
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < _existingFiles.length; i++)
                  _fileRow(_existingFiles.keys.elementAt(i),
                      last: i == names.length - 1),
                // Deleted files (visual tombstones)
                for (var i = 0; i < _deletedFiles.length; i++)
                  _removedRow(_deletedFiles.elementAt(i),
                      last: _existingFiles.length + i == names.length - 1),
              ],
            ),
          ),

        // Out-of-date warning banner
        if (_deletedFiles.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.warningContainer,
              border: Border.all(color: p.warning.withValues(alpha: 0.5)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: p.warning, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(l10n.r8EditStale,
                      style: GoogleFonts.manrope(
                          fontSize: 13, color: p.textPrimary)),
                ),
              ],
            ),
          ),
        ],

        // Add new files
        const SizedBox(height: 28),
        _sectionTitle(l10n.r8EditAddFiles),
        const SizedBox(height: 12),
        DropZoneWidget(
          propertyId: _propertyId,
          onFileAdded: _onFileAdded,
          onFileSize: (name, bytes) => _pendingSizes[name] = bytes,
          onFileResult: _onFileResult,
        ),
        const SizedBox(height: 12),
        VoiceRecorderWidget(
          propertyId: _propertyId,
          onFileAdded: _onFileAdded,
          onFileSize: (name, bytes) => _pendingSizes[name] = bytes,
          onRecordingResult: _onFileResult,
        ),
        if (_filesToIngest.isNotEmpty) ...[
          const SizedBox(height: 16),
          QueuedFileList(
            files: _filesToIngest,
            onRemove: _isIngesting || _isMerging || _resuming || _isDeletingFile
                ? null
                : _removeQueued,
            canRemove: (f) => f['status'] == 'queued' || f['status'] == 'error',
          ),
        ],
        // The banner's button again, where the host just added the file.
        if (canIngest &&
            !widget.isDev &&
            _trainedStatuses.contains(_propertyStatus)) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _startIngest,
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.sync_rounded, size: 18),
            label: Text(l10n.r8SetupRetrain),
          ),
        ],
        _buildFailedFilesBanner(context),

        // dev-only (English, exempt from the hardcoded-text guard): the manual
        // re-ingest / merge buttons and the raw knowledge. User mode drives
        // this from the guided banner above instead (see _handleNextStepAction).
        if (widget.isDev) ...[
          const SizedBox(height: 28),
          OutlinedButton(
            onPressed: canIngest ? _startIngest : null,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 18),
              textStyle: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 1.4),
            ),
            child: _isIngesting
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.5, color: p.textMuted)),
                      const SizedBox(width: 12),
                      const Text('Ingesting...'),
                    ],
                  )
                : const Text('RE-INGEST'),
          ),
        ],

        if (widget.isDev &&
            _ingestedMarkdown != null &&
            _ingestedMarkdown!.isNotEmpty) ...[
          const SizedBox(height: 40),
          const Divider(),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: p.surfaceAlt,
              border: Border.all(color: p.border),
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
          // Dev only — User mode's banner already chains straight into
          // merge from _handleNextStepAction's 'Ingested' case.
          if (widget.isDev &&
              _propertyStatus == 'Ingested' &&
              (_ingestedMarkdown?.isNotEmpty ?? false)) ...[
            OutlinedButton(
              onPressed: _isMerging ? null : _confirmAndMerge,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 18),
                textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.4),
              ),
              child: _isMerging
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2.5, color: p.textMuted)),
                        const SizedBox(width: 12),
                        const Text('Merging...'),
                      ],
                    )
                  : const Text('MERGE NOW'),
            ),
          ],
          // Conflict resolution first — the action — then the JSON below.
          if (_propertyStatus == 'Conflict_Pending' &&
              conflictReport != null &&
              conflictReport.isNotEmpty) ...[
            const SizedBox(height: 28),
            Container(
              key: _conflictSectionKey,
              child: _sectionTitle(l10n.r8ConflictsHeading),
            ),
            const SizedBox(height: 12),
            ConflictQuestionnaireWidget(
              key: ValueKey(conflictReport.length),
              propertyId: _propertyId,
              conflictReport: conflictReport,
              onResolved: _onResolved,
            ),
          ],
          if (_postMergeStatuses.contains(_propertyStatus)) ...[
            // Non-dev previously had no completion state here at all —
            // once a retrain finished, the whole block below was
            // isDev-gated, leaving them on the form with no signal it
            // was done and no way back.
            if (!widget.isDev) ...[
              const SizedBox(height: 24),
              // Not while a file still waits for its training.
              if (!canIngest)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: p.successContainer,
                    border: Border.all(color: p.success.withValues(alpha: 0.4)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.check_circle_rounded,
                          color: p.success, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(l10n.r8EditUpToDate,
                            style: GoogleFonts.manrope(
                                color: p.textPrimary, fontSize: 14)),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.r8GoHome),
              ),
            ],
            if (widget.isDev && _masterJson != null) ...[
              const SizedBox(height: 24),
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
                      final jsonStr =
                          const JsonEncoder.withIndent('  ').convert(_masterJson);
                      Clipboard.setData(ClipboardData(text: jsonStr));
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
                    const JsonEncoder.withIndent('  ').convert(_masterJson),
                    style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        height: 1.5,
                        color: Color(0xFFD4D4D4)),
                  ),
                ),
              ),
            ],
          ],
        ],
        const SizedBox(height: 24),
      ],
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AuroraBackground(
        intensity: 0.45,
        child: FlowPage(
          maxWidth: 720,
          topBar: FlowTopBar(
            leading: IconButton(
              tooltip: l10n.r8Back,
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          body: body,
        ),
      ),
    );
  }
}

/// "Name guests see" with its own Save: it writes the column directly, not
/// with Train Now. [row] is the latest property row, null until it arrives.
class _GuestNameField extends StatefulWidget {
  const _GuestNameField({required this.propertyId, required this.row});
  final String propertyId;
  final Map<String, dynamic>? row;

  @override
  State<_GuestNameField> createState() => _GuestNameFieldState();
}

class _GuestNameFieldState extends State<_GuestNameField> {
  final _controller = TextEditingController();
  String _saved = ''; // the column as last seen; never set reads as ''
  bool _saving = false;
  bool? _ok; // the last Save's result; null = nothing to report

  @override
  void initState() {
    super.initState();
    _take(widget.row);
  }

  @override
  void didUpdateWidget(_GuestNameField old) {
    super.didUpdateWidget(old);
    if (!identical(widget.row, old.row)) _take(widget.row);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // A newer row (a retrain, the Trained popup) updates the box, but never
  // over something the host is in the middle of typing.
  void _take(Map<String, dynamic>? row) {
    if (row == null) return;
    final saved = row['guest_facing_name'] as String? ?? '';
    final untouched = cleanGuestName(_controller.text) == _saved;
    _saved = saved;
    if (untouched && _controller.text != saved) _controller.text = saved;
  }

  bool get _changed =>
      widget.row != null && cleanGuestName(_controller.text) != _saved;

  Future<void> _save() async {
    if (!_changed || _saving) return;
    final name = cleanGuestName(_controller.text);
    setState(() {
      _saving = true;
      _ok = null;
    });
    final ok = await saveGuestName(widget.propertyId, name);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _ok = ok;
      if (ok) {
        _saved = name;
        _controller.text = name;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final fallback = row == null ? '' : guestNameFallback(row);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                enabled: row != null,
                inputFormatters: [if (_saving) holdText],
                maxLength: kGuestNameMaxLength,
                decoration: InputDecoration(
                  labelText: AppLocalizations.of(context).r8GuestNameLabel,
                  counterText: '',
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() => _ok = null),
                onSubmitted: (_) => _save(),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _changed && !_saving ? _save : null,
              child: Text(_saving
                  ? AppLocalizations.of(context).r8Saving
                  : AppLocalizations.of(context).r8Save),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 5, 12, 0),
          child: Text(
            switch (_ok) {
              true => AppLocalizations.of(context).r8EditGuestSaved,
              false => AppLocalizations.of(context).guestNameSaveFailed,
              null => fallback.isEmpty
                  ? AppLocalizations.of(context).r8EditGuestHelp
                  : AppLocalizations.of(context)
                      .r8EditGuestHelpFallback(fallback),
            },
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: switch (_ok) {
                true => context.palette.success,
                false => context.palette.danger,
                null => context.palette.textSecondary,
              },
            ),
          ),
        ),
      ],
    );
  }
}
