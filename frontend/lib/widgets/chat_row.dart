import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import 'conversation_pill.dart';

/// One active chat of any home: the home's name over the guest's pill. Used by
/// the Chats tab and by the Reply list. Tap opens the live chat.
class ChatRow extends StatelessWidget {
  final DashboardData data;
  final Map<String, dynamic> conv;
  final VoidCallback? onBeforeOpen;
  const ChatRow({
    super.key,
    required this.data,
    required this.conv,
    this.onBeforeOpen,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pid = conv['property_id'] as String? ?? '';
    final bid = conv['booking_id'] as String? ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              data.propertyNameOf(pid),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.manrope(
                  fontSize: 12, color: palette.textSecondary),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            // Its own node: the home's name above is read on its own, not inside the button.
            child: Semantics(
              container: true,
              child: ConversationPill(
                conv: conv,
                compact: false,
                onTap: () {
                  onBeforeOpen?.call();
                  data.openChatLive(bid, pid);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
