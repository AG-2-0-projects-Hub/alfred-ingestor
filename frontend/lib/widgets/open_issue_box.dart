import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../utils/escalation_reason.dart';

/// The one thing that says "this chat needs you": one row under the header, or
/// a box in the side panel. Shown only while an issue is open, whoever is
/// answering. It says why in plain words, never the stored code, and has the
/// one way out: Resolve. Red for an emergency, amber otherwise. Resolve is
/// never gold: the gold button of this view is Send.
class OpenIssueBox extends StatelessWidget {
  final String? reason;
  final bool row;
  final bool resolving;
  final VoidCallback? onResolve; // null = disabled
  const OpenIssueBox({
    super.key,
    required this.reason,
    required this.row,
    required this.resolving,
    required this.onResolve,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final emergency = isEmergencyReason(reason);
    final ink = emergency ? p.skins.dangerInk : p.skins.warningInk;

    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(
            emergency
                ? Icons.warning_amber_rounded
                : Icons.notifications_active_outlined,
            color: ink,
            size: 16,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(l10n.r5OpenIssue,
                style: GoogleFonts.manrope(
                    fontSize: 12.5, fontWeight: FontWeight.w800, color: ink)),
          ),
        ]),
        const SizedBox(height: 2),
        Text(
          escalationWords(reason, l10n),
          style: GoogleFonts.manrope(
              fontSize: 12.5, height: 1.3, color: p.textPrimary),
          maxLines: row ? 2 : 3,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );

    final button = OutlinedButton(
      onPressed: onResolve,
      style: OutlinedButton.styleFrom(
        foregroundColor: p.textPrimary,
        side: BorderSide(color: ink),
        minimumSize: Size(row ? 0 : double.infinity, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle:
            GoogleFonts.manrope(fontSize: 13, fontWeight: FontWeight.w700),
      ),
      child: Text(resolving ? l10n.r5Resolving : l10n.r5Resolve),
    );

    return Semantics(
      container: true,
      child: Container(
        padding: row
            ? const EdgeInsets.fromLTRB(12, 8, 8, 8)
            : const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: p.alert(emergency: emergency, radius: 14),
        child: row
            ? Row(children: [
                Expanded(child: words),
                const SizedBox(width: 8),
                button,
              ])
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [words, const SizedBox(height: 10), button],
              ),
      ),
    );
  }
}
