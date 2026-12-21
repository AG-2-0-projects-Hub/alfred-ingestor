import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../glass_panel.dart';
import 'flow_page.dart';
import 'training_steps.dart';

const _factRotateInterval = Duration(seconds: 8);

/// Real Sebastian capabilities (checked against the code) plus plain hosting
/// advice: no invented numbers. Shown under the steps while a run is going.
List<String> trainingFacts(AppLocalizations l) => [
      l.r8Fact1,
      l.r8Fact2,
      l.r8Fact3,
      l.r8Fact4,
      l.r8Fact5,
      l.r8Fact6,
      l.r8Fact7,
      l.r8Fact8,
    ];

/// The body of the training state, used inline on the page and inside the wait
/// dialog: title, the real steps, what is wrong if something is, a note that
/// the host may leave, and the rotating "Did you know" card (restyle R8).
class TrainingView extends StatelessWidget {
  final TrainingProgress progress;

  /// The host's name for the home; empty when none was typed.
  final String name;

  /// Offered only where the host can act (the page, not the dialog).
  final VoidCallback? onResume;

  /// Replaces the generic failed text, e.g. the unreadable-link explanation.
  final String? failedMessage;
  final bool showFacts;

  /// Replace the default title / quiet line (the done and questions views).
  final String? title;
  final String? quiet;

  const TrainingView({
    super.key,
    required this.progress,
    this.name = '',
    this.onResume,
    this.failedMessage,
    this.showFacts = true,
    this.title,
    this.quiet,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FlowTitle(
          title: title ?? l10n.r8TrainTitle,
          quiet: quiet ??
              (name.isEmpty
                  ? l10n.r8TrainQuiet
                  : l10n.r8TrainQuietNamed(name)),
        ),
        const SizedBox(height: 20),
        GlassPanel(
          radius: 20,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: [
              for (var i = 0; i < progress.steps.length; i++)
                _StepRow(
                    step: progress.steps[i],
                    last: i == progress.steps.length - 1),
            ],
          ),
        ),
        ..._notes(context, l10n),
        if (!progress.failedRun && !progress.finished) ...[
          const SizedBox(height: 16),
          Text(l10n.r8LeaveNote,
              textAlign: TextAlign.center,
              style: GoogleFonts.manrope(
                  fontSize: 13, height: 1.4, color: p.textSecondary)),
        ],
        if (showFacts && !progress.failedRun && !progress.finished) ...[
          const SizedBox(height: 16),
          const DidYouKnowCard(),
        ],
      ],
    );
  }

  List<Widget> _notes(BuildContext context, AppLocalizations l10n) {
    final p = context.palette;
    Widget box(Color bg, Color edge, IconData icon, String title, String body,
        {Widget? action}) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(
          liveRegion: true,
          container: true,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: edge.withValues(alpha: 0.4)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: edge),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: GoogleFonts.manrope(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary)),
                      const SizedBox(height: 2),
                      Text(body,
                          style: GoogleFonts.manrope(
                              fontSize: 13, color: p.textSecondary)),
                      if (action != null) ...[
                        const SizedBox(height: 10),
                        action,
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget retryButton(String label) => Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            onPressed: progress.resuming ? null : onResume,
            child: progress.resuming
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(label),
          ),
        );

    return [
      if (progress.offline && !progress.finished && !progress.failedRun)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.cloud_off_rounded, size: 16, color: p.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(l10n.r8Offline,
                      style: GoogleFonts.manrope(
                          fontSize: 13, color: p.textPrimary)),
                ),
              ],
            ),
          ),
        ),
      if (progress.stalled && !progress.failedRun)
        box(p.warningContainer, p.warning, Icons.warning_amber_rounded,
            l10n.r8StalledTitle, l10n.r8StalledBody,
            action: onResume == null ? null : retryButton(l10n.r8Resume))
      else if (progress.failedFiles > 0 && !progress.failedRun)
        box(
            p.warningContainer,
            p.warning,
            Icons.warning_amber_rounded,
            l10n.r8PartialTitle(progress.failedFiles, progress.totalFiles),
            l10n.r8PartialBody,
            action: onResume == null ? null : retryButton(l10n.r8Retry)),
      if (progress.failedRun)
        box(p.dangerContainer, p.danger, Icons.error_outline_rounded,
            l10n.r8FailedTitle, failedMessage ?? l10n.r8FailedBody),
    ];
  }
}

class _StepRow extends StatelessWidget {
  final TrainStep step;
  final bool last;
  const _StepRow({required this.step, required this.last});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final label = switch (step.kind) {
      TrainStepKind.listing => l10n.r8StepListing,
      TrainStepKind.files => step.total > 0 &&
              step.state != TrainStepState.pending
          ? l10n.r8StepFilesN(step.done, step.total)
          : l10n.r8StepFiles,
      TrainStepKind.matching => l10n.r8StepMatch,
      TrainStepKind.ready =>
        step.needsAnswers ? l10n.r8StepAnswers : l10n.r8StepReady,
    };
    final word = switch (step.state) {
      TrainStepState.done => l10n.r8StateDone,
      TrainStepState.active => l10n.r8StateActive,
      TrainStepState.pending => l10n.r8StatePending,
      TrainStepState.failed => l10n.r8StateFailed,
    };
    final color = switch (step.state) {
      TrainStepState.done => p.success,
      TrainStepState.active => p.textPrimary,
      TrainStepState.pending => p.textMuted,
      TrainStepState.failed => p.danger,
    };
    final icon = switch (step.state) {
      TrainStepState.done =>
        Icon(Icons.check_circle_outline_rounded, size: 22, color: p.success),
      TrainStepState.active => SizedBox(
          width: 22,
          height: 22,
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: CircularProgressIndicator(strokeWidth: 2.5, color: p.brand),
          )),
      TrainStepState.pending =>
        Icon(Icons.radio_button_unchecked_rounded, size: 22, color: p.textMuted),
      TrainStepState.failed =>
        Icon(Icons.error_outline_rounded, size: 22, color: p.danger),
    };
    return Semantics(
      container: true,
      label: '$label, $word',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: p.border)),
        ),
        child: Row(
          children: [
            icon,
            const SizedBox(width: 14),
            Expanded(
              child: Text(label,
                  style: GoogleFonts.manrope(
                      fontSize: 15,
                      fontWeight: step.state == TrainStepState.active
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: color)),
            ),
            if (step.state == TrainStepState.done)
              Text(l10n.r8FileDone,
                  style: GoogleFonts.manrope(fontSize: 12, color: p.success)),
          ],
        ),
      ),
    );
  }
}

/// One quiet "Did you know…?" card that changes every 8 s. With reduced motion
/// it changes without the cross-fade.
class DidYouKnowCard extends StatefulWidget {
  const DidYouKnowCard({super.key});

  @override
  State<DidYouKnowCard> createState() => _DidYouKnowCardState();
}

class _DidYouKnowCardState extends State<DidYouKnowCard> {
  int _index = 0;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_factRotateInterval, (_) {
      if (mounted) setState(() => _index++);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final facts = trainingFacts(l10n);
    final fact = facts[_index % facts.length];
    final still = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return AnimatedSwitcher(
      duration: still ? Duration.zero : const Duration(milliseconds: 300),
      child: Container(
        key: ValueKey(_index % facts.length),
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.r8DidYouKnow,
                style: GoogleFonts.manrope(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color: p.textSecondary)),
            const SizedBox(height: 6),
            Text(fact,
                style: GoogleFonts.manrope(
                    fontSize: 13, height: 1.5, color: p.textPrimary)),
          ],
        ),
      ),
    );
  }
}
