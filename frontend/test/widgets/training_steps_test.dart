import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/widgets/training/training_steps.dart';

List<TrainStepState> states(TrainingProgress p) =>
    p.steps.map((s) => s.state).toList();

void main() {
  test('a run just dispatched: listing active, nothing else', () {
    final p = trainingProgress(status: null);
    expect(p.steps.map((s) => s.kind), [
      TrainStepKind.listing,
      TrainStepKind.matching,
      TrainStepKind.ready,
    ]);
    expect(states(p), [
      TrainStepState.active,
      TrainStepState.pending,
      TrainStepState.pending,
    ]);
  });

  test('files step appears with files and counts settled ones', () {
    final p = trainingProgress(
      status: 'Ingesting',
      hasListing: true,
      fileStatuses: ['done', 'processing', 'already_in_db'],
    );
    final files = p.steps.firstWhere((s) => s.kind == TrainStepKind.files);
    expect(files.state, TrainStepState.active);
    expect(files.done, 2);
    expect(files.total, 3);
    expect(p.steps.first.state, TrainStepState.done);
  });

  test('all files settled marks the files step done', () {
    final p = trainingProgress(
      status: 'Ingesting',
      hasListing: true,
      fileStatuses: ['done', 'done'],
    );
    final files = p.steps.firstWhere((s) => s.kind == TrainStepKind.files);
    expect(files.state, TrainStepState.done);
  });

  test('merging: matching active', () {
    final p = trainingProgress(status: 'Merging', fileStatuses: ['done']);
    expect(p.steps.firstWhere((s) => s.kind == TrainStepKind.matching).state,
        TrainStepState.active);
  });

  test('conflict: ready step is active and needs answers', () {
    final p = trainingProgress(status: 'Conflict_Pending');
    final ready = p.steps.last;
    expect(ready.state, TrainStepState.active);
    expect(ready.needsAnswers, isTrue);
    expect(p.needsAnswers, isTrue);
    expect(p.finished, isFalse);
  });

  test('finished: every step done', () {
    for (final s in ['Merged', 'Trained', 'Fully_Trained']) {
      final p = trainingProgress(status: s, fileStatuses: ['done']);
      expect(p.finished, isTrue);
      expect(p.steps.every((x) => x.state == TrainStepState.done), isTrue);
    }
  });

  test('Ingest_Error marks the first unfinished step failed', () {
    final p = trainingProgress(
        status: 'Ingest_Error', hasListing: true, fileStatuses: ['error']);
    expect(p.failedRun, isTrue);
    expect(p.failedFiles, 1);
    expect(p.steps.firstWhere((s) => s.state == TrainStepState.failed).kind,
        TrainStepKind.files);
  });

  test('stalled and counts pass through; copyWith keeps the rest', () {
    final p = trainingProgress(status: 'Ingesting', stalled: true)
        .copyWith(offline: true, resuming: true);
    expect(p.stalled, isTrue);
    expect(p.offline, isTrue);
    expect(p.resuming, isTrue);
    expect(p.steps.length, 3);
  });

  test('formatBytes', () {
    expect(formatBytes(12), '12 B');
    expect(formatBytes(2048), '2 KB');
    expect(formatBytes(1572864), '1.5 MB');
    expect(formatBytes(1572864, decimal: ','), '1,5 MB');
    expect(formatBytes(1048576), '1 MB');
  });
}
