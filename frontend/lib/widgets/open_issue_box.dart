import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_theme.dart';
import '../utils/escalation_reason.dart';

/// The one box that says "this chat needs you" in both live-chat views: sits in
/// the side panel right under the Mode switch (on a phone, under the switch
/// above the conversation). Shown only while an issue is open, in either mode.
/// It says why in plain words, never the stored code, and has the one way out:
/// Mark as Resolved. Red alert style for an emergency, amber otherwise.
///
/// Gold goes to whatever the host does next: with Alfred in charge that is
/// Mark as Resolved (here, filled); with the host live it is Send, so this
/// button steps back to an outline.
///
/// Under 600 px (a phone, or the popup on one) the box is ONE row: "Open
/// issue" over the reason on the left, the button on the right. The messages
/// keep the room; the alert style (amber / red) is the same as the big box.
class OpenIssueBox extends StatelessWidget {
  final String? reason;
  final bool hostLive; // mode == intervene
  final bool resolving;
  final VoidCallback? onResolve; // null = disabled
  const OpenIssueBox({
    super.key,
    required this.reason,
    required this.hostLive,
    required this.resolving,
    required this.onResolve,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final emergency = isEmergencyReason(reason);
    final ink = emergency ? p.skins.dangerInk : p.skins.warningInk;
    final label = resolving ? 'Resolving…' : 'Mark as Resolved';
    final icon = resolving
        ? SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: ink),
          )
        : const Icon(Icons.check_circle_outline_rounded, size: 18);

    if (MediaQuery.sizeOf(context).width < 600) {
      final small = ButtonStyle(
        visualDensity: VisualDensity.compact,
        minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
        padding:
            const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
        textStyle: WidgetStatePropertyAll(
            GoogleFonts.manrope(fontSize: 12.5, fontWeight: FontWeight.w700)),
      );
      return Semantics(
        container: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          decoration: p.alert(emergency: emergency),
          child: Row(
            children: [
              Expanded(
                child: Column(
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
                      const SizedBox(width: 5),
                      Text('Open issue',
                          style: GoogleFonts.manrope(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: ink)),
                    ]),
                    const SizedBox(height: 2),
                    Text(
                      escalationWords(reason),
                      style: GoogleFonts.manrope(
                          fontSize: 12.5, height: 1.3, color: p.textPrimary),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              hostLive
                  ? OutlinedButton(
                      onPressed: onResolve, style: small, child: Text(label))
                  : FilledButton(
                      onPressed: onResolve, style: small, child: Text(label)),
            ],
          ),
        ),
      );
    }

    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: p.alert(emergency: emergency),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  emergency
                      ? Icons.warning_amber_rounded
                      : Icons.notifications_active_outlined,
                  color: ink,
                  size: 16,
                ),
                const SizedBox(width: 6),
                Text(
                  'Open issue',
                  style: GoogleFonts.manrope(
                      fontSize: 12, fontWeight: FontWeight.w700, color: ink),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              escalationWords(reason),
              style: GoogleFonts.manrope(
                  fontSize: 13, height: 1.35, color: p.textPrimary),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: hostLive
                  ? OutlinedButton.icon(
                      onPressed: onResolve, icon: icon, label: Text(label))
                  : FilledButton.icon(
                      onPressed: onResolve, icon: icon, label: Text(label)),
            ),
          ],
        ),
      ),
    );
  }
}
