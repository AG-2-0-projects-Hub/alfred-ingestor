import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../utils/guest_state.dart';
import '../utils/home_summary.dart';
import '../utils/relative_time.dart';
import 'alfred_writing.dart';
import 'attention_row.dart';
import 'chats/chat_row_card.dart';

/// One active chat of any home (restyle R2): guest, home, the guest's last
/// message or what is going on, the time and a status chip. Used by the Chats
/// tab and the Reply list. A tap opens the live chat, or calls [onOpen] (the
/// Chats tab on desktop opens it beside the list).
class ChatRow extends StatelessWidget {
  final DashboardData data;
  final Map<String, dynamic> conv;
  final VoidCallback? onBeforeOpen;
  final VoidCallback? onOpen;
  final bool selected;
  final FocusNode? focusNode;
  const ChatRow({
    super.key,
    required this.data,
    required this.conv,
    this.onBeforeOpen,
    this.onOpen,
    this.selected = false,
    this.focusNode,
  });

  static CardState _card(GuestState s) => switch (s) {
        GuestState.emergency => CardState.red,
        GuestState.needs => CardState.amber,
        GuestState.alfred || GuestState.stay => CardState.green,
        GuestState.messaged => CardState.messaged,
        GuestState.quiet => CardState.neutral,
      };

  static String _stateWord(AppLocalizations l10n, GuestState s) => switch (s) {
        GuestState.emergency => l10n.r2StateEmergency,
        GuestState.needs => l10n.r2StateNeeds,
        GuestState.alfred => l10n.r2StateWriting,
        GuestState.stay => l10n.r2StateStay,
        GuestState.messaged => l10n.r2StateWrote,
        GuestState.quiet => l10n.r2StateQuiet,
      };

  /// What the row says when the guest's last message is not the point.
  static String _stateLine(AppLocalizations l10n, Map<String, dynamic> c,
      String guest, CardLine line) {
    String dates() {
      final from = parseTime(c['stay_check_in']);
      final to = parseTime(c['stay_check_out']);
      return from == null || to == null
          ? ''
          : dayRange(from, to, l10n.localeName);
    }

    return switch (line) {
      CardLine.writing => l10n.homeLineWriting(guest),
      CardLine.answering => l10n.homeLineAnswering(guest),
      CardLine.inStay => l10n.homeLineInStay(1, guest, dates()),
      CardLine.upcoming => l10n.homeLineUpcoming(guest, dates()),
      CardLine.wrote => l10n.homeLineWroteNoTime(guest),
      CardLine.ended => l10n.homeLineEnded(guest),
      _ => l10n.homeLineUnused(guest),
    };
  }

  Widget? _chip(BuildContext context, AppLocalizations l10n, GuestState s) {
    final p = context.palette;
    final answering = conv['mode'] == 'intervene';
    if (s == GuestState.emergency) return StateTag.urgent(p, l10n);
    if (s == GuestState.needs) return StateTag.needs(p, l10n);
    final fill = Color.alphaBlend(p.accentContainer, p.surface);
    if (s == GuestState.alfred) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration:
            BoxDecoration(color: fill, borderRadius: BorderRadius.circular(100)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const AlfredDots(),
          const SizedBox(width: 6),
          Text(l10n.r2Writing,
              style: GoogleFonts.manrope(
                  fontSize: 11, fontWeight: FontWeight.w700, color: p.accent)),
        ]),
      );
    }
    if (answering) {
      return StateTag(label: l10n.homeTagAnswering, fill: fill, ink: p.accent);
    }
    if (s == GuestState.stay) {
      return StateTag(
          label: l10n.homeTagAutopilot,
          fill: fill,
          ink: p.textPrimary,
          dot: p.success);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pid = conv['property_id'] as String? ?? '';
    final bid = conv['booking_id'] as String? ?? '';
    final id = conv['id'] as String? ?? '';
    final guest = conv['guestName'] as String? ?? l10n.r2Guest;
    final home = data.propertyNameOf(pid);
    final message = data.lastGuestMessage(id);
    final quote = messagePreview(l10n, message);
    final at = parseTime(conv['last_message_at']);

    // Rebuilds when Sebastian's activity changes (a message arrives, 30 s pass).
    return ValueListenableBuilder<Map<String, ConvActivity>>(
      valueListenable: AlfredActivity.instance,
      builder: (context, _, __) {
        final now = DateTime.now();
        final active = AlfredActivity.instance.isActive(id, now);
        final state = guestState(conv, alfredActive: active, now: now);
        final cardLine = cardLineFor(conv, alfredActive: active, now: now);
        final waiting =
            state == GuestState.emergency || state == GuestState.needs;
        final line = waiting
            ? quote ??
                (state == GuestState.emergency
                    ? l10n.homeLineUrgent(guest)
                    : l10n.homeLineWaiting(guest))
            : cardLine == CardLine.ended
                ? _stateLine(l10n, conv, guest, cardLine)
                : quote ?? _stateLine(l10n, conv, guest, cardLine);
        final time = at == null ? '' : relativeTime(at, l10n);
        return ChatRowCard(
          guest: guest,
          home: home,
          line: line,
          time: time,
          chip: _chip(context, l10n, state),
          state: _card(state),
          selected: selected,
          focusNode: focusNode,
          semanticsLabel:
              '$guest, $home. ${_stateWord(l10n, state)}. $line${time.isEmpty ? '' : '. $time'}',
          onTap: () {
            onBeforeOpen?.call();
            if (onOpen != null) {
              onOpen!();
            } else {
              data.openChatLive(bid, pid);
            }
          },
        );
      },
    );
  }
}
