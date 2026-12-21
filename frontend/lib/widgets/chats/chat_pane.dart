import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../chat_live_dialog.dart';

/// The chat beside the Chats list (desktop), or filling the tab when the
/// window was narrowed with a chat open ([onBack] shows the "back to chats"
/// row). The chat is the existing [ChatLiveDialog], embedded. It is keyed by
/// booking, so moving between the two layouts keeps it (and the reply being
/// typed), and another chat starts a fresh one.
class ChatPane extends StatelessWidget {
  final DashboardData data;
  final String bookingId;
  final String propertyId;
  final VoidCallback onClose;
  final VoidCallback? onBack;

  /// One quiet line above the chat (the chat was archived elsewhere).
  final String? note;
  const ChatPane({
    super.key,
    required this.data,
    required this.bookingId,
    required this.propertyId,
    required this.onClose,
    this.onBack,
    this.note,
  });

  /// Below this the chat's own one-column layout is used, as on a phone.
  static const _twoColumnsFrom = 760.0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return LayoutBuilder(builder: (context, box) {
      // The chat decides between its one- and two-column layouts from the
      // screen's width. Inside the pane the room is the pane's, so it is told
      // that (and that is all it reads: typing and sending do not depend on it).
      final mq = MediaQuery.of(context);
      final width = box.maxWidth < _twoColumnsFrom ? 599.0 : box.maxWidth;
      return MediaQuery(
        data: mq.copyWith(size: Size(width, box.maxHeight)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (onBack != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: onBack,
                  style: TextButton.styleFrom(
                      foregroundColor: p.textPrimary,
                      minimumSize: const Size(44, 44),
                      visualDensity: VisualDensity.standard),
                  icon: const Icon(Icons.chevron_left_rounded),
                  label: Text(l10n.shellNavChats,
                      semanticsLabel: l10n.r2BackToChats),
                ),
              ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Row(children: [
                    Icon(Icons.info_outline_rounded,
                        size: 16, color: p.textSecondary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(note!,
                          style: GoogleFonts.manrope(
                              fontSize: 13, color: p.textPrimary)),
                    ),
                  ]),
                ),
              ),
            Expanded(
              child: KeyedSubtree(
                key: GlobalObjectKey('chat-pane-$bookingId'),
                child: ChatLiveDialog(
                  embedded: true,
                  bookingId: bookingId,
                  propertyId: propertyId,
                  propertyName: data.propertyNameOf(propertyId),
                  onResolved: data.onChatResolved,
                  onClose: onClose,
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

/// The quiet pane while no chat is chosen.
class ChatPaneEmpty extends StatelessWidget {
  const ChatPaneEmpty({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: p.border),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.chat_bubble_outline_rounded,
              size: 32, color: p.textSecondary),
          const SizedBox(height: 12),
          Text(l10n.r2PaneEmpty,
              textAlign: TextAlign.center,
              style: GoogleFonts.manrope(
                  fontSize: 14, color: p.textSecondary, height: 1.45)),
        ],
      ),
    );
  }
}
