import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../widgets/aurora_background.dart';
import '../widgets/chat/host_chat_controller.dart';
import '../widgets/chat/host_chat_view.dart';
import '../widgets/shell_glass.dart';

/// /chat-live: the same chat as the dashboard's window, as a page of its own
/// (alert emails and push notifications link here).
class ChatLiveScreen extends StatefulWidget {
  final String bookingId;
  final String propertyId;

  const ChatLiveScreen({
    super.key,
    required this.bookingId,
    required this.propertyId,
  });

  @override
  State<ChatLiveScreen> createState() => _ChatLiveScreenState();
}

class _ChatLiveScreenState extends State<ChatLiveScreen> {
  late final _chat = HostChatController(
    bookingId: widget.bookingId,
    propertyId: widget.propertyId,
  );
  String _home = '';

  @override
  void initState() {
    super.initState();
    _chat.start();
    _loadHomeName();
  }

  @override
  void dispose() {
    _chat.dispose();
    super.dispose();
  }

  // Header only; "Live chat" stays if this fails.
  Future<void> _loadHomeName() async {
    try {
      final row = await Supabase.instance.client
          .from('properties')
          .select('name')
          .eq('id', widget.propertyId)
          .maybeSingle();
      final name = row?['name'] as String?;
      if (mounted && name != null) setState(() => _home = name);
    } catch (_) {}
  }

  void _toDashboard() => Navigator.of(context)
      .pushNamedAndRemoveUntil('/dashboard', (_) => false);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final framed = size.width >= 600 && size.height >= 500;
    final view = HostChatView(
      chat: _chat,
      home: _home,
      leading: _BackToDashboardLogo(withWord: size.width >= 600),
      onArchived: _toDashboard,
      blockedAction: FilledButton(
        onPressed: _toDashboard,
        child: Text(AppLocalizations.of(context).r5BackToDashboard),
      ),
    );
    return Scaffold(
      body: AuroraBackground(
        intensity: 0.45,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: framed
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: ShellGlass(
                          radius: BorderRadius.circular(24), child: view),
                    )
                  : view,
            ),
          ),
        ),
      ),
    );
  }
}

/// The dashboard's mark (and, where there is room, its word) as ONE tappable
/// "back to the dashboard" at the left of the full-page live chat. Only here,
/// not in the dashboard's popup (the popup already has a close button).
class _BackToDashboardLogo extends StatelessWidget {
  final bool withWord;
  const _BackToDashboardLogo({required this.withWord});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: AppLocalizations.of(context).r5BackToDashboard,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context)
            .pushNamedAndRemoveUntil('/dashboard', (_) => false),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.home_work_outlined, color: p.textPrimary, size: 22),
                if (withWord) ...[
                  const SizedBox(width: 8),
                  Text('Larium',
                      style: GoogleFonts.marcellus(
                          color: p.textPrimary,
                          fontWeight: FontWeight.w400,
                          fontSize: 20,
                          letterSpacing: 0.5)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
