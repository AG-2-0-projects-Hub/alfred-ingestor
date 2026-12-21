import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'app_window.dart';
import 'shell_glass.dart';
import 'training/training_steps.dart';
import 'training/training_view.dart';

/// Shown for the duration of a Train Now run (User mode). Callers show it via
/// pushTrainingWaitDialog and pop it themselves once ingest+merge finish. It
/// also offers its own "Continue in background" exit: true mid-flight
/// cancellation of the backend job isn't safe (ingest/merge aren't designed to
/// be aborted mid-run), so this dismisses the dialog without touching the
/// in-flight request; the caller still surfaces the eventual result via its
/// normal path once the request completes, whether or not this dialog is still
/// open to see it.
///
/// Restyle R8: a full-screen page under 900 px, a centred window from 900 px.
/// With [progress] it shows the real steps of the run; without it (the drawer's
/// link retry) it keeps the old spinner + headline, with the same facts card.
class TrainingWaitDialog extends StatefulWidget {
  final VoidCallback? onRunInBackground;

  /// "Go to home": leaves the screen under the dialog (the caller asks first).
  final VoidCallback? onGoHome;

  // Lets other flows (e.g. the scrape-link retry) reuse this same wait
  // experience with their own copy instead of duplicating the widget. Null =
  // the default text, in the host's language.
  final String? headline;
  final String? subtext;

  /// The live steps; the caller updates it as the property row changes.
  final ValueListenable<TrainingProgress>? progress;

  /// The host's name for the home, for the quiet line.
  final String name;

  const TrainingWaitDialog({
    super.key,
    this.onRunInBackground,
    this.onGoHome,
    this.headline,
    this.subtext,
    this.progress,
    this.name = '',
  });

  @override
  State<TrainingWaitDialog> createState() => _TrainingWaitDialogState();
}

class _TrainingWaitDialogState extends State<TrainingWaitDialog> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    final mq = MediaQuery.of(context);
    final wide = mq.size.width >= AppWindow.sheetBelow;

    final Widget body = widget.progress == null
        ? _legacyBody(context, l10n)
        : ValueListenableBuilder<TrainingProgress>(
            valueListenable: widget.progress!,
            builder: (_, progress, __) =>
                TrainingView(progress: progress, name: widget.name),
          );

    final goHome = widget.onGoHome == null
        ? null
        : TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onRunInBackground?.call();
              widget.onGoHome!();
            },
            child: Text(l10n.r8GoHome,
                style: GoogleFonts.manrope(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary)),
          );
    final background = widget.onRunInBackground == null
        ? null
        : OutlinedButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onRunInBackground!();
            },
            child: Text(l10n.r8Background),
          );

    final panel = Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: widget.headline ?? l10n.r8TrainTitle,
      child: ShellGlass(
        solid: true,
        radius: wide ? BorderRadius.circular(24) : BorderRadius.zero,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: LayoutBuilder(builder: (context, c) {
              final pin = c.maxHeight >= 420 && background != null;
              return Column(
                mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (goHome != null)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        child: goHome,
                      ),
                    ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          body,
                          if (background != null && !pin) ...[
                            const SizedBox(height: 24),
                            background,
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (pin)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                      child: background,
                    ),
                ],
              );
            }),
          ),
        ),
      ),
    );

    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding:
          wide ? const EdgeInsets.symmetric(horizontal: 40, vertical: 24) : EdgeInsets.zero,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(wide ? 24 : 0)),
      child: wide
          ? ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520), child: panel)
          : SizedBox.expand(child: panel),
    );
  }

  Widget _legacyBody(BuildContext context, AppLocalizations l10n) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Center(
          child: SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          widget.headline ?? l10n.r8TrainTitle,
          textAlign: TextAlign.center,
          style: GoogleFonts.marcellus(
              fontSize: 20, color: p.textPrimary),
        ),
        const SizedBox(height: 4),
        Text(
          widget.subtext ?? l10n.r8TrainQuiet,
          textAlign: TextAlign.center,
          style: GoogleFonts.manrope(fontSize: 13, color: p.textSecondary),
        ),
        const SizedBox(height: 22),
        const DidYouKnowCard(),
      ],
    );
  }
}

// Route-based push/pop for this dialog (2026-09-17) -- a plain
// Navigator.pop() closes whatever route is currently on top, which stopped
// being safe once dashboard_data.dart can independently push its own
// result dialog (training_result_dialogs.dart) on the same root navigator
// while this one is still open: a screen closing "its" wait dialog via a
// blind pop() could actually close the dashboard's dialog instead, stranding
// this one on screen. removeRoute closes exactly the route it was given,
// regardless of what else was pushed on top of it in the meantime.
const _fadeDuration = Duration(milliseconds: 200);

// Keyed by route identity so pushTrainingWaitDialog's own return type (and
// every existing `Route<void>?` field storing it) never has to change --
// this is purely an internal detail of how the close fades out.
final Map<Route<void>, ValueNotifier<bool>> _closingNotifiers = {};

Route<void> pushTrainingWaitDialog(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = false,
  Color? barrierColor,
}) {
  // Starts invisible and flips true a frame after the route is pushed, so
  // AnimatedOpacity below animates it in over _fadeDuration instead of
  // popping straight to opacity 1 on the first frame (founder feedback,
  // 2026-09-19 -- fade-out already existed, fade-in didn't).
  final visible = ValueNotifier<bool>(false);
  final closing = ValueNotifier<bool>(false);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    builder: (ctx) => ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (_, isVisible, child) => ValueListenableBuilder<bool>(
        valueListenable: closing,
        builder: (_, isClosing, child) => AnimatedOpacity(
          opacity: (isVisible && !isClosing) ? 1 : 0,
          duration: _fadeDuration,
          child: child,
        ),
        child: child,
      ),
      child: builder(ctx),
    ),
  );
  _closingNotifiers[route] = closing;
  Navigator.of(context, rootNavigator: true).push(route);
  WidgetsBinding.instance.addPostFrameCallback((_) => visible.value = true);
  return route;
}

// No-op if [route] is null or already gone (e.g. dismissed via "Continue in
// background", or already closed by an earlier call) -- safe to call
// unconditionally in a finally/catch block. Fades the dialog out first
// instead of the instant cut removeRoute would otherwise produce (2026-09-18
// founder feedback) -- still uses removeRoute, not a plain pop, so it closes
// exactly this route regardless of what else was pushed on top meanwhile.
//
// Returns a Future that only completes once the route is actually gone.
// This route stays on the stack (mid-fade) for the ~200ms between setting
// `closing.value = true` and the delayed removeRoute below -- a caller that
// fires a blind Navigator.pop() immediately after calling this (not awaiting
// it) pops whatever is CURRENTLY topmost, which is still this fading route,
// not whatever the caller actually meant to close. Confirmed live
// (2026-09-19): this is why the scrape-link retry's wait dialog cut off
// abruptly instead of fading, AND why the drawer never closed after a
// successful retry -- the drawer's own pop() was consumed by this route
// instead. Callers that pop something else afterward must await this first.
Future<void> popTrainingWaitDialog(BuildContext context, Route<void>? route) async {
  if (route == null || !route.isActive) return;
  final closing = _closingNotifiers.remove(route);
  if (closing == null) {
    Navigator.of(context, rootNavigator: true).removeRoute(route);
    return;
  }
  closing.value = true;
  await Future.delayed(_fadeDuration);
  if (route.isActive) {
    Navigator.of(context, rootNavigator: true).removeRoute(route);
  }
}
