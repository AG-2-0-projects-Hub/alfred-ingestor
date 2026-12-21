import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../utils/guest_state.dart';
import '../../utils/relative_time.dart';
import 'chat_row_card.dart';

/// A chat that is not in the active list: an archived one ("Pasados", a home's
/// chat history), or, with [archived] false, an active chat of one home (the
/// old "Host Chat" window). Same look as [ChatRow]; the line is the stay.
class PastChatRow extends StatelessWidget {
  /// The map [PastChats] hands out.
  final Map<String, dynamic> row;
  final String home;
  final bool archived;
  final bool selected;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  const PastChatRow({
    super.key,
    required this.row,
    required this.home,
    required this.onTap,
    this.archived = true,
    this.selected = false,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final guest = (row['guestName'] as String?)?.isNotEmpty == true
        ? row['guestName'] as String
        : l10n.r2Guest;
    final from = parseTime(row['stay_check_in']);
    final to = parseTime(row['stay_check_out']);
    final line = from != null && to != null
        ? l10n.r2PastStay(dayRange(from, to, l10n.localeName))
        : archived
            ? l10n.r2PastArchived
            : l10n.r2NoStayDates;
    final at = parseTime(row['at']);
    final time = at == null
        ? ''
        : archived
            ? dayLabel(at, l10n.localeName)
            : relativeTime(at, l10n);
    return ChatRowCard(
      guest: guest,
      home: home,
      line: line,
      time: time,
      selected: selected,
      focusNode: focusNode,
      state: CardState.neutral,
      chip: archived
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(100),
                border: Border.all(color: p.textSecondary.withValues(alpha: 0.5)),
              ),
              child: Text(l10n.r2PastTag,
                  style: GoogleFonts.manrope(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: p.textSecondary)),
            )
          : null,
      semanticsLabel:
          '$guest, $home. ${archived ? '${l10n.r2PastTag}. ' : ''}$line${time.isEmpty ? '' : '. $time'}',
      onTap: onTap,
    );
  }
}
