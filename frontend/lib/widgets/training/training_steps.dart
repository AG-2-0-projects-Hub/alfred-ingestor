// What a training run is doing, in the host's words (restyle R8). Pure: it only
// reads facts the screen already has (the property row's status, whether the
// listing was read, the per-file states), so the steps are real and nothing
// here can change how training behaves.

import 'package:flutter/foundation.dart';

enum TrainStepKind { listing, files, matching, ready }

enum TrainStepState { pending, active, done, failed }

@immutable
class TrainStep {
  final TrainStepKind kind;
  final TrainStepState state;

  /// Files step only: files read so far and files in the run.
  final int done;
  final int total;

  /// Ready step only: the run ended with questions for the host.
  final bool needsAnswers;

  const TrainStep(this.kind, this.state,
      {this.done = 0, this.total = 0, this.needsAnswers = false});

  @override
  bool operator ==(Object other) =>
      other is TrainStep &&
      other.kind == kind &&
      other.state == state &&
      other.done == done &&
      other.total == total &&
      other.needsAnswers == needsAnswers;

  @override
  int get hashCode => Object.hash(kind, state, done, total, needsAnswers);
}

@immutable
class TrainingProgress {
  final List<TrainStep> steps;
  final bool stalled;

  /// The run stopped on Ingest_Error.
  final bool failedRun;
  final int failedFiles;
  final int totalFiles;

  /// Merged / Trained / Fully_Trained.
  final bool finished;

  /// Conflict_Pending: Sebastian needs the host's answers.
  final bool needsAnswers;

  /// Two polls in a row failed: the screen cannot see the run (UI only).
  final bool offline;
  final bool resuming;

  const TrainingProgress({
    this.steps = const [],
    this.stalled = false,
    this.failedRun = false,
    this.failedFiles = 0,
    this.totalFiles = 0,
    this.finished = false,
    this.needsAnswers = false,
    this.offline = false,
    this.resuming = false,
  });

  TrainingProgress copyWith({bool? offline, bool? resuming}) => TrainingProgress(
        steps: steps,
        stalled: stalled,
        failedRun: failedRun,
        failedFiles: failedFiles,
        totalFiles: totalFiles,
        finished: finished,
        needsAnswers: needsAnswers,
        offline: offline ?? this.offline,
        resuming: resuming ?? this.resuming,
      );

  /// Files that were read (or were already known).
  int get filesRead {
    for (final s in steps) {
      if (s.kind == TrainStepKind.files) return s.done;
    }
    return 0;
  }
}

const _settledFile = {'done', 'already_in_db', 'file_updated', 'skipped'};
const _failedFile = {'error', 'timeout'};
const _doneStatuses = {'Merged', 'Trained', 'Fully_Trained'};

/// [fileStatuses] are the file rows' status words ('queued', 'processing',
/// 'done', 'already_in_db', 'error', ...). [hasListing]: the listing text is on
/// the row. Statuses: null/'' = a run just dispatched.
TrainingProgress trainingProgress({
  String? status,
  bool hasListing = false,
  Iterable<String> fileStatuses = const [],
  bool stalled = false,
}) {
  final s = status ?? '';
  final finished = _doneStatuses.contains(s);
  final conflict = s == 'Conflict_Pending';
  final failedRun = s == 'Ingest_Error';
  final merging = s == 'Merging' || s == 'Ingested';
  final past = finished || conflict || merging;

  final files = fileStatuses.toList();
  final total = files.length;
  final read = files.where(_settledFile.contains).length;
  final failed = files.where(_failedFile.contains).length;

  final listingDone = hasListing || past;
  final filesDone =
      past || (total > 0 && failed == 0 && read >= total && listingDone);

  final listing = listingDone ? TrainStepState.done : TrainStepState.active;
  final filesState = filesDone
      ? TrainStepState.done
      : listingDone
          ? TrainStepState.active
          : TrainStepState.pending;
  final matching = (finished || conflict)
      ? TrainStepState.done
      : merging
          ? TrainStepState.active
          : TrainStepState.pending;
  final ready = finished
      ? TrainStepState.done
      : conflict
          ? TrainStepState.active
          : TrainStepState.pending;

  var steps = [
    TrainStep(TrainStepKind.listing, listing),
    if (total > 0)
      TrainStep(TrainStepKind.files, filesState, done: read, total: total),
    TrainStep(TrainStepKind.matching, matching),
    TrainStep(TrainStepKind.ready, ready, needsAnswers: conflict),
  ];
  if (failedRun) {
    // The first step that was not finished is where it stopped.
    final i = steps.indexWhere((x) => x.state != TrainStepState.done);
    if (i >= 0) {
      final x = steps[i];
      steps[i] = TrainStep(x.kind, TrainStepState.failed,
          done: x.done, total: x.total, needsAnswers: x.needsAnswers);
    }
  }

  return TrainingProgress(
    steps: steps,
    stalled: stalled,
    failedRun: failedRun,
    failedFiles: failed,
    totalFiles: total,
    finished: finished,
    needsAnswers: conflict,
  );
}

/// "1.4 MB", "680 KB", "12 B"; [decimal] is the locale's decimal separator.
String formatBytes(int bytes, {String decimal = '.'}) {
  String one(double v) {
    final s = v.toStringAsFixed(1);
    final t = s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
    return t.replaceAll('.', decimal);
  }

  if (bytes >= 1024 * 1024) return '${one(bytes / (1024 * 1024))} MB';
  if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
  return '$bytes B';
}
