import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../app_window.dart';

/// One channel of "How we alert you": title with a short status, one quiet
/// line, the control at the right; anything else goes below, only when it
/// applies.
class AlertRow extends StatelessWidget {
  final String title;
  final String? status;
  final Color? statusColor;
  final String line;
  final Widget? control;
  final List<Widget> below;
  final VoidCallback onHelp;
  const AlertRow({
    super.key,
    required this.title,
    this.status,
    this.statusColor,
    required this.line,
    this.control,
    this.below = const [],
    required this.onHelp,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(title,
                          style: GoogleFonts.manrope(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary)),
                      if (status != null)
                        Text(status!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.manrope(
                                fontSize: 12,
                                color: statusColor ?? p.success)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(line,
                      style: GoogleFonts.manrope(
                          fontSize: 12, color: p.textSecondary)),
                ],
              ),
            ),
            if (control != null) ...[const SizedBox(width: 12), control!],
          ],
        ),
        ...below,
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onHelp,
            child: Text(l10n.pushHowToUse,
                semanticsLabel: '${l10n.pushHowToUse}: $title',
                style: const TextStyle(fontSize: 12)),
          ),
        ),
      ],
    );
  }
}

/// The switch of a channel, named for screen readers after its row.
class AlertSwitch extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const AlertSwitch(
      {super.key,
      required this.label,
      required this.value,
      required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // The theme's outline is so pale that an OFF switch read as greyed out
    // (and a greyed one as live): solid muted when tappable, faded when not.
    final off = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.selected)) return null;
      return states.contains(WidgetState.disabled)
          ? p.textMuted.withValues(alpha: 0.35)
          : p.textMuted;
    });
    return MergeSemantics(
      child: Semantics(
        label: label,
        child: Switch(
          value: value,
          onChanged: onChanged,
          thumbColor: off,
          trackOutlineColor: off,
        ),
      ),
    );
  }
}

/// "How to use", as a window at every width. In [lines], odd-indexed parts are
/// bold (plain / bold / plain ...).
Future<void> showAlertHelp(
        BuildContext context,
        String Function(AppLocalizations) title,
        List<List<String>> Function(AppLocalizations) lines) =>
    AppWindow.show(context, (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final p = ctx.palette;
      final style = GoogleFonts.manrope(
          fontSize: 13, height: 1.5, color: p.textSecondary);
      return AppWindow(
        title: title(l10n),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final parts in lines(l10n))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(child: Text('•  ', style: style)),
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: [
                          for (var i = 0; i < parts.length; i++)
                            TextSpan(
                              text: parts[i],
                              style: i.isOdd
                                  ? TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: p.textPrimary)
                                  : null,
                            ),
                        ]),
                        style: style,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    });
