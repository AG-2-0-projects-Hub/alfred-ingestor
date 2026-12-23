import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'app_window.dart';
import 'chat_live_dialog.dart';
import 'chats/chat_filters.dart';
import 'chats/past_chat_row.dart';
import 'chats/past_chats.dart';

/// Lists one home's conversations and opens the tapped one in
/// [ChatLiveDialog]. Doubles as "Chat history" (showArchived: true, the home's
/// past chats; the Chats tab's "Pasados" lists them for every home) and the
/// in-app "Host Chat" entry point (showArchived: false, its active chats).
/// Same rows as the Chats tab, in the app's window frame (restyle R2).
class ArchivedChatsDialog extends StatefulWidget {
  final String propertyId;
  final String propertyName;
  final bool showArchived;

  const ArchivedChatsDialog({
    super.key,
    required this.propertyId,
    required this.propertyName,
    this.showArchived = true,
  });

  @override
  State<ArchivedChatsDialog> createState() => _ArchivedChatsDialogState();
}

class _ArchivedChatsDialogState extends State<ArchivedChatsDialog> {
  late final PastChats _chats = PastChats([widget.propertyId],
      archived: widget.showArchived)
    ..addListener(_onChange)
    ..load();

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _chats.removeListener(_onChange);
    _chats.dispose();
    super.dispose();
  }

  void _openChat(Map<String, dynamic> row) {
    final bookingId = row['booking_id'] as String? ?? '';
    if (bookingId.isEmpty) return;
    // Open the tapped conversation in the same chat window every other entry
    // point uses, stacked on top of this list so closing it returns here.
    ChatLiveDialog.show(
      context,
      bookingId: bookingId,
      propertyId: widget.propertyId,
      propertyName: widget.propertyName,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    final Widget body;
    switch (_chats.state) {
      case PastState.idle:
      case PastState.loading:
        body = const Padding(
          padding: EdgeInsets.all(40),
          child: Center(child: CircularProgressIndicator()),
        );
      case PastState.failed:
        body = ChatsEmpty(
            icon: Icons.cloud_off_rounded,
            text: l10n.r2PastError,
            actionLabel: l10n.dashTryAgain,
            onAction: _chats.load);
      case PastState.ready:
        body = _chats.rows.isEmpty
            ? ChatsEmpty(
                icon: Icons.chat_bubble_outline_rounded,
                text: widget.showArchived
                    ? l10n.r2NoPastHome
                    : l10n.r2NoConvHome)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final r in _chats.rows)
                    PastChatRow(
                      key: ValueKey('hist-${r['id']}'),
                      row: r,
                      home: widget.propertyName,
                      archived: widget.showArchived,
                      onTap: () => _openChat(r),
                    ),
                  if (_chats.capped)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(l10n.r2PastCapped,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.manrope(
                              fontSize: 12, color: p.textSecondary)),
                    ),
                ],
              );
    }
    return AppWindow(
      title: widget.showArchived ? l10n.r3ChatHistory : l10n.r2HostChat,
      quietLine: widget.propertyName,
      closeOnOutsideTap: true,
      child: body,
    );
  }
}
