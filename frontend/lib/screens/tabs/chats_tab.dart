import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../../widgets/chat_row.dart';
import '../../widgets/dashboard_parts.dart';
import 'tab_title.dart';

/// Chats, for now (R0): the active chats of every home as pills with the
/// home's name, the ones that need the host first (the one conversation order).
/// Tap opens the live chat. R2 replaces this.
class ChatsTab extends StatelessWidget {
  final DashboardData data;
  const ChatsTab({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final l10n = AppLocalizations.of(context);
    return LoadGate(
      data: data,
      builder: () {
        final chats = data.allChats;
        return RefreshIndicator(
          color: context.palette.primary,
          onRefresh: data.loadProperties,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
                16, pad.top, 16, pad.bottom < 24 ? 24 : pad.bottom),
            children: [
              TabTitle(l10n.shellNavChats),
              if (chats.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
                  child: Text(
                    l10n.chatsEmpty,
                    style: GoogleFonts.manrope(
                        fontSize: 14, color: context.palette.textSecondary),
                  ),
                )
              else
                for (final c in chats)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChatRow(
                        key: ValueKey(c['id'] ?? c['booking_id']),
                        data: data,
                        conv: c),
                  ),
            ],
          ),
        );
      },
    );
  }
}
