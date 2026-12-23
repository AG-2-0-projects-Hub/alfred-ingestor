// The guest chat's pieces. No blur anywhere: this page has to stay fast on a
// slow phone. No web imports, so the unit tests can draw them.
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../chat_text.dart';
import '../larium_logo.dart';

/// The thread and the composer stay readable on a wide screen.
const guestColumnWidth = 720.0;

/// The home's name as guests see it, over who is answering. Grows with the text.
class GuestHeader extends StatelessWidget {
  final String? homeName;
  const GuestHeader({super.key, required this.homeName});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    // A phone on its side keeps the name to one line.
    final short = MediaQuery.sizeOf(context).height < 480;
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: SafeArea(
        bottom: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: guestColumnWidth),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  const LariumMark(size: 36),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            homeName ?? l10n.butlerName,
                            maxLines: short ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.marcellus(
                                fontSize: 19,
                                height: 1.2,
                                color: p.textPrimary),
                          ),
                        ),
                        if (homeName != null)
                          Text(
                            l10n.r9GuestAssistant(l10n.butlerName),
                            style: GoogleFonts.manrope(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: p.textSecondary),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "15:10", or "14 dic · 15:10" for an older day. Null when there is no time.
String? guestTime(BuildContext context, Object? createdAt) {
  final at = DateTime.tryParse(createdAt?.toString() ?? '')?.toLocal();
  if (at == null) return null;
  final m = MaterialLocalizations.of(context);
  final time = m.formatTimeOfDay(TimeOfDay.fromDateTime(at),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
  return DateUtils.isSameDay(at, DateTime.now())
      ? time
      : '${m.formatShortMonthDay(at)} · $time';
}

/// One message's place in the thread: who (on the first of a run), what, when.
class GuestRow extends StatelessWidget {
  final bool mine;
  final String? sender;
  final String? time;
  final Widget child;
  const GuestRow(
      {super.key,
      required this.mine,
      required this.child,
      this.sender,
      this.time});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final small = GoogleFonts.manrope(
        fontSize: 11, fontWeight: FontWeight.w600, color: p.textSecondary);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (sender != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
              child: Text(sender!, style: small),
            ),
          LayoutBuilder(
            builder: (context, box) => ConstrainedBox(
              constraints:
                  BoxConstraints(maxWidth: min(520, box.maxWidth * 0.86)),
              child: child,
            ),
          ),
          if (time != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 3, 4, 0),
              child: Text(time!, style: small),
            ),
        ],
      ),
    );
  }
}

enum GuestSender { guest, host, assistant }

class GuestBubble extends StatelessWidget {
  final String text;
  final GuestSender from;
  final bool failed;
  const GuestBubble(
      {super.key, required this.text, required this.from, this.failed = false});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final mine = from == GuestSender.guest;
    final (bg, fg) = switch (from) {
      GuestSender.guest => (p.surface, p.textPrimary),
      GuestSender.host => (p.hostBubble, p.onHostBubble),
      GuestSender.assistant => (p.brand, p.onFill),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(mine ? 16 : 4),
          bottomRight: Radius.circular(mine ? 4 : 16),
        ),
        border: failed
            ? Border.all(color: p.danger, width: 1.5)
            : mine
                ? Border.all(color: p.borderStrong)
                : from == GuestSender.host && p.hostBubbleEdge.a > 0
                    ? Border.all(color: p.hostBubbleEdge)
                    : null,
      ),
      child: MessageText(
        text,
        style: GoogleFonts.manrope(color: fg, fontSize: 14, height: 1.45),
      ),
    );
  }
}

/// A hand-over or resume line: the lantern and gold words, in the middle.
class GuestSystemLine extends StatelessWidget {
  final String text;
  const GuestSystemLine(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        children: [
          ExcludeSemantics(
              child: Icon(Icons.wb_incandescent_outlined,
                  size: 18, color: p.skins.warningInk)),
          const SizedBox(height: 4),
          MessageText(
            text,
            textAlign: TextAlign.center,
            style: GoogleFonts.manrope(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                height: 1.45,
                color: p.skins.warningInk),
          ),
        ],
      ),
    );
  }
}

/// What replaces the chat when it cannot be shown.
class GuestNotice extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;
  const GuestNotice(
      {super.key,
      required this.icon,
      required this.title,
      this.body,
      this.action});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: p.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: p.textSecondary),
              const SizedBox(height: 16),
              Text(title,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.marcellus(
                      fontSize: 18, color: p.textPrimary)),
              if (body != null) ...[
                const SizedBox(height: 10),
                Text(body!,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.manrope(
                        fontSize: 14, height: 1.5, color: p.textSecondary)),
              ],
              if (action != null) ...[const SizedBox(height: 20), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// The rounded bar at the bottom: the composer, and the recording states.
class GuestPill extends StatelessWidget {
  final Widget child;
  final bool focused;
  const GuestPill({super.key, required this.child, this.focused = false});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
            color: focused ? p.primary : p.borderStrong,
            width: focused ? 1.5 : 1),
      ),
      child: child,
    );
  }
}

/// The round gold send.
class GoldSend extends StatelessWidget {
  final VoidCallback? onPressed;
  final String label;
  const GoldSend({super.key, required this.onPressed, required this.label});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return IconButton(
      onPressed: onPressed,
      tooltip: label,
      icon: const Icon(Icons.send_rounded, size: 20),
      style: IconButton.styleFrom(
        backgroundColor: p.hand,
        foregroundColor: p.onHand,
        disabledBackgroundColor: p.border,
        minimumSize: const Size(48, 48),
      ),
    );
  }
}

/// Photo, the words, the microphone, and send.
class GuestComposer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool busy;
  final VoidCallback onSend;
  final VoidCallback onPhoto;
  final VoidCallback onMic;
  const GuestComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.busy,
    required this.onSend,
    required this.onPhoto,
    required this.onMic,
  });

  Widget _tool(BuildContext context, IconData icon, String label,
          VoidCallback onPressed) =>
      IconButton(
        onPressed: busy ? null : onPressed,
        tooltip: label,
        icon: Icon(icon, size: 20),
        color: context.palette.textSecondary,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        padding: EdgeInsets.zero,
      );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: ListenableBuilder(
            listenable: focusNode,
            builder: (context, field) =>
                GuestPill(focused: focusNode.hasFocus, child: field!),
            child: Row(
              children: [
                _tool(context, Icons.image_outlined, l10n.r9GuestPhoto,
                    onPhoto),
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    decoration: InputDecoration(
                      hintText: l10n.r9GuestHint,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 12),
                      hintStyle: GoogleFonts.manrope(
                          color: p.textMuted, fontSize: 14),
                    ),
                    style: GoogleFonts.manrope(fontSize: 14),
                    onSubmitted: (_) => onSend(),
                    textInputAction: TextInputAction.send,
                  ),
                ),
                _tool(context, Icons.mic_none_rounded, l10n.r9GuestRecord,
                    onMic),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        GoldSend(onPressed: busy ? null : onSend, label: l10n.r9GuestSend),
      ],
    );
  }
}
