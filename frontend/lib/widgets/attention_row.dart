import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../utils/guest_state.dart';
import '../utils/relative_time.dart';
import 'property_card.dart';

/// A small state label (Home's cards, the attention rows).
class StateTag extends StatelessWidget {
  final String label;
  final Color fill;
  final Color ink;
  final IconData? icon;
  final Color? dot;
  const StateTag(
      {super.key,
      required this.label,
      required this.fill,
      required this.ink,
      this.icon,
      this.dot});

  factory StateTag.urgent(AppPalette p, AppLocalizations l10n) => StateTag(
      label: l10n.homeTagUrgent,
      fill: p.danger,
      ink: p.onFill,
      icon: Icons.warning_amber_rounded);

  factory StateTag.needs(AppPalette p, AppLocalizations l10n) =>
      StateTag(label: l10n.homeTagNeeds, fill: p.hand, ink: p.onHand);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (dot != null) ...[
          Icon(Icons.circle, size: 8, color: dot),
          const SizedBox(width: 6),
        ],
        if (icon != null) ...[
          Icon(icon, size: 13, color: ink),
          const SizedBox(width: 4),
        ],
        Text(label,
            style: GoogleFonts.manrope(
                fontSize: 11, fontWeight: FontWeight.w700, color: ink)),
      ]),
    );
  }
}

/// A guest's message as a one-line preview: a photo or voice note by name
/// (its content is a bracket placeholder), null when there is nothing to quote.
String? messagePreview(AppLocalizations l10n, Map<String, dynamic>? message) {
  if (message == null) return null;
  switch (message['message_type']) {
    case 'image':
      return l10n.homePhoto;
    case 'audio':
      return l10n.homeVoice;
  }
  final text = (message['content'] as String? ?? '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return text.isEmpty ? null : text;
}

/// One chat that needs the host, on Home and in the bell: state, time, "guest ·
/// home", what they said, and the way into the chat.
class AttentionRow extends StatelessWidget {
  final DashboardData data;
  final Map<String, dynamic> conv;
  final VoidCallback? onBeforeOpen;

  /// Opens the chat over this page (Home) instead of on the Chats tab.
  final bool here;
  const AttentionRow(
      {super.key,
      required this.data,
      required this.conv,
      this.onBeforeOpen,
      this.here = false});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final emergency = isEmergencyConv(conv);
    final guest = conv['guestName'] as String? ?? 'Guest';
    final pid = conv['property_id'] as String? ?? '';
    final message = data.lastGuestMessage(conv['id'] as String? ?? '');
    final quote = messagePreview(l10n, message);
    final when =
        parseTime(message?['created_at'] ?? conv['last_message_at']);

    void open() {
      onBeforeOpen?.call();
      data.openChatLive(conv['booking_id'] as String? ?? '', pid, here: here);
    }

    final tag =
        emergency ? StateTag.urgent(p, l10n) : StateTag.needs(p, l10n);
    final time = when == null
        ? const SizedBox.shrink()
        : Text(relativeTime(when, l10n),
            style: GoogleFonts.manrope(fontSize: 12, color: p.textPrimary));
    final title = Text(
      '$guest · ${data.propertyNameOf(pid)}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: GoogleFonts.manrope(
          fontSize: 14, fontWeight: FontWeight.w600, color: p.textPrimary),
    );
    Widget? words(int lines) => quote == null
        ? null
        : Text(quote,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.manrope(fontSize: 13, color: p.textPrimary));
    final button = emergency
        ? FilledButton.icon(
            onPressed: open,
            style: FilledButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: p.onFill,
              iconColor: p.onFill,
              minimumSize: const Size(44, 44),
            ),
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label:
                Text(l10n.homeView, semanticsLabel: l10n.homeViewNamed(guest)),
          )
        : OutlinedButton(
            onPressed: open,
            style: OutlinedButton.styleFrom(
              foregroundColor: p.textPrimary,
              side: BorderSide(color: p.textPrimary.withValues(alpha: 0.45)),
              minimumSize: const Size(44, 44),
            ),
            child: Text(l10n.homeReply,
                semanticsLabel: l10n.homeReplyNamed(guest)),
          );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration:
          cardWash(p, emergency ? CardState.red : CardState.amber),
      child: LayoutBuilder(builder: (context, box) {
        if (box.maxWidth >= 640) {
          return Row(children: [
            tag,
            const SizedBox(width: 16),
            ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * 0.35),
                child: title),
            const SizedBox(width: 16),
            Expanded(
              child: Row(children: [
                if (words(1) case final w?) ...[
                  Flexible(child: w),
                  const SizedBox(width: 16),
                ],
                time,
              ]),
            ),
            const SizedBox(width: 16),
            button,
          ]);
        }
        return Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [tag, time],
                ),
                const SizedBox(height: 8),
                title,
                if (words(2) case final w?) ...[
                  const SizedBox(height: 2),
                  w,
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          button,
        ]);
      }),
    );
  }
}
