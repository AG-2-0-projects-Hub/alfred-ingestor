import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

class SetupStep {
  final String headline;
  final String subtext;
  final String actionLabel;
  final IconData icon;
  final Color Function(BuildContext) accent;
  final bool isProcessing;
  const SetupStep({
    required this.headline,
    required this.subtext,
    required this.actionLabel,
    required this.icon,
    required this.accent,
    this.isProcessing = false,
  });
}

// Statuses where training already finished — matches the walkthrough's own
// _wtReadyStatuses in property_detail_drawer.dart.
const _trainedStatuses = {'Trained', 'Active', 'Resolved', 'Merged'};

// Statuses where the background ingest worker is genuinely still supposed to
// be running (Phase 2, 2026-09-16) — used both to render a plain "still
// working" step and, when the row's heartbeat has gone stale, the "Resume
// Training" step below instead.
const _liveStatuses = {'Ingesting', 'Training', 'Ingested', 'Merging'};

SetupStep? nextStepFor(
  String status, {
  bool hasIngestedFiles = false,
  bool hasMasterJson = false,
  bool hasQueuedFiles = false,
  // True when ingest_heartbeat_at is older than the staleness threshold
  // while status is still one of _liveStatuses — the background worker has
  // gone quiet (Cloud Run instance recycled, an unrecoverable crash, etc.)
  // and the host has a real action to take instead of an indefinite spinner.
  bool isStalled = false,
  // Non-dev hosts must only ever see "Train"/"Retrain"/"Resolve" — never the
  // raw internal pipeline words (Ingest/Merge). Dev keeps the literal stage
  // names since those map directly to the separate manual buttons it shows.
  bool isDev = false,
  // Strings (restyle R8). Null keeps English so a caller that has not been
  // updated yet (the drawer) still compiles; pass AppLocalizations.of(context).
  AppLocalizations? l10n,
}) {
  final l = l10n ?? lookupAppLocalizations(const Locale('en'));
  if (isStalled && _liveStatuses.contains(status)) {
    return SetupStep(
      headline: l.r8SetupStalledHead,
      subtext: l.r8SetupStalledSub,
      actionLabel: l.r8SetupResume,
      icon: Icons.refresh_rounded,
      accent: (ctx) => ctx.palette.warning,
    );
  }
  // A file dropped into an already-trained property's "Add New Files" only
  // uploads to storage — nothing else in this switch below covers a
  // post-training status, so without this branch the file sat at "Queued"
  // forever with no way to trigger the retrain that would pick it up.
  if (hasQueuedFiles && _trainedStatuses.contains(status)) {
    return SetupStep(
      headline: l.r8SetupNewHead,
      subtext: l.r8SetupNewSub,
      // dev-only: the literal stage name
      actionLabel: isDev ? 'Update Training' : l.r8SetupRetrain,
      icon: Icons.sync_rounded,
      accent: (ctx) => Theme.of(ctx).colorScheme.primary,
    );
  }
  switch (status) {
    case 'Scraped':
      return SetupStep(
        headline: l.r8SetupScrapedHead,
        subtext: l.r8SetupScrapedSub,
        // dev-only: the literal stage name
        actionLabel: isDev ? 'Continue Setup' : l.r8SetupTrain,
        icon: Icons.upload_file_rounded,
        accent: (ctx) => Theme.of(ctx).colorScheme.primary,
      );
    case 'Ingesting':
    case 'Training':
      return SetupStep(
        headline: l.r8SetupProcessingHead,
        subtext: l.r8SetupProcessingSub,
        actionLabel: '',
        icon: Icons.hourglass_top_rounded,
        accent: (ctx) => Theme.of(ctx).colorScheme.secondary,
        isProcessing: true,
      );
    case 'Ingested':
      // Non-dev: this is a transient mid-chain state now (edit_property_screen
      // auto-merges right after a successful ingest) — show it as still
      // processing rather than as a separate actionable "Merge Now" step.
      if (!isDev) {
        return SetupStep(
          headline: l.r8SetupTrainingHead,
          subtext: l.r8SetupTrainingSub,
          actionLabel: '',
          icon: Icons.hourglass_top_rounded,
          accent: (ctx) => Theme.of(ctx).colorScheme.secondary,
          isProcessing: true,
        );
      }
      return SetupStep(
        // dev-only: the manual merge step
        headline: 'Build the master profile',
        subtext: 'Merge the file data into one profile so Sebastian can use it.',
        actionLabel: 'Merge Now',
        icon: Icons.merge_rounded,
        accent: (ctx) => Theme.of(ctx).colorScheme.primary,
      );
    // Added 2026-09-16 (Phase 2): merge now runs as a background worker step
    // triggered automatically once ingest completes (no longer a manual
    // client-side call), for both Dev and non-Dev — 'Merging' is the visible
    // in-flight state for that, same "just wait" treatment as 'Ingested' got
    // before merge became server-driven.
    case 'Merging':
      return SetupStep(
        headline: l.r8SetupMergingHead,
        subtext: l.r8SetupMergingSub,
        actionLabel: '',
        icon: Icons.hourglass_top_rounded,
        accent: (ctx) => Theme.of(ctx).colorScheme.secondary,
        isProcessing: true,
      );
    case 'Ingest_Error':
      return SetupStep(
        headline: l.r8SetupErrHead,
        subtext: l.r8SetupErrSub,
        actionLabel: l.r8Retry,
        icon: Icons.refresh_rounded,
        accent: (ctx) => ctx.palette.warning,
      );
    case 'Conflict_Pending':
      return SetupStep(
        headline: l.r8SetupConflictHead,
        subtext: l.r8SetupConflictSub,
        actionLabel: l.r8SetupResolve,
        icon: Icons.warning_amber_rounded,
        accent: (ctx) => ctx.palette.warning,
      );
    case 'Merged':
      if (hasMasterJson) return null;
      // Non-dev shouldn't reach this state at all (Ingested auto-chains
      // straight through merge), but keep a safe, on-vocabulary fallback.
      return SetupStep(
        headline: l.r8SetupMergedHead,
        subtext: l.r8SetupMergedSub,
        // dev-only: the literal stage name
        actionLabel: isDev ? 'Train Sebastian' : l.r8SetupTrain,
        icon: Icons.auto_awesome_rounded,
        accent: (ctx) => Theme.of(ctx).colorScheme.primary,
      );
    default:
      // A first-run Stop clears status/ingest_run_id but never soft-deletes
      // the row (2026-09-19) — the only way a never-trained property (no
      // master_json) ends up with an empty status. Give it a real recovery
      // path instead of silently falling through with no banner at all.
      if (status.isEmpty && !hasMasterJson) {
        return SetupStep(
          headline: l.r8SetupIncompleteHead,
          subtext: l.r8SetupIncompleteSub,
          actionLabel: l.r8SetupResume,
          icon: Icons.pause_circle_outline_rounded,
          accent: (ctx) => ctx.palette.warning,
        );
      }
      return null;
  }
}
