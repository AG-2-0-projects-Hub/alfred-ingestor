import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData;
import 'package:google_fonts/google_fonts.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../utils/chat_system_messages.dart';
import '../../utils/escalation_reason.dart';
import '../../utils/hold_text.dart';
import '../app_window.dart';
import '../guest_links.dart';
import '../guest_stay_panel.dart';
import '../open_issue_box.dart';
import 'chat_message_list.dart';
import 'host_chat_controller.dart';
import 'message_bubble.dart';

/// The parts the walkthrough can point at.
enum ChatPart { header, links, mode, resolve, send }

/// The host's chat: header, open issue, who answers, the conversation and the
/// reply box, in every mode. Columns and compactness follow the room this box
/// is given (the window, the Chats pane or the whole screen), not the screen.
class HostChatView extends StatefulWidget {
  final HostChatController chat;
  final String home;

  /// Before the guest's name (back arrow, logo) and after the ⋮ (close).
  final Widget? leading;
  final Widget? trailing;

  final VoidCallback onArchived;

  /// Under "You don't have access to this conversation."
  final Widget? blockedAction;

  /// The Chats tab says "archived" itself.
  final bool showArchivedNote;

  /// Two columns whatever the width (the walkthrough points into the panel).
  final bool forceSide;
  final bool resolveLocked;
  final VoidCallback? afterResolve;
  final Widget Function(ChatPart part, Widget child)? spotlight;

  const HostChatView({
    super.key,
    required this.chat,
    required this.home,
    required this.onArchived,
    this.leading,
    this.trailing,
    this.blockedAction,
    this.showArchivedNote = true,
    this.forceSide = false,
    this.resolveLocked = false,
    this.afterResolve,
    this.spotlight,
  });

  /// From here the side panel sits beside the conversation.
  static const sideFrom = 700.0;
  static const sideWidth = 300.0;

  @override
  State<HostChatView> createState() => _HostChatViewState();
}

class _HostChatViewState extends State<HostChatView> {
  // Global keys: a resize moves these between layouts without losing focus,
  // the cursor or the scroll position.
  final _replyKey = GlobalKey();
  final _listKey = GlobalKey();
  final _focus = FocusNode();

  // What just happened ("Issue resolved", "Couldn't switch"), inside the chat:
  // a SnackBar would sit behind a window or a full-screen chat.
  String? _notice;
  bool _noticeBad = false;
  Timer? _noticeTimer;

  HostChatController get chat => widget.chat;

  @override
  void dispose() {
    _noticeTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  Widget _spot(ChatPart part, Widget child) =>
      widget.spotlight?.call(part, child) ?? child;

  void _note(String text, {bool bad = false}) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    setState(() {
      _notice = text;
      _noticeBad = bad;
    });
    _noticeTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  // ── Actions ──────────────────────────────────────────────────────────────
  Future<void> _send([Map<String, dynamic>? retry]) async {
    final c = chat;
    final failed = AppLocalizations.of(context).r5SwitchFailed;
    final text =
        retry == null ? c.input.text.trim() : retry['content'] as String;
    if (text.isEmpty ||
        c.isSending ||
        c.switching ||
        (!c.demo && c.conversationId == null)) {
      return;
    }
    // Writing while Sebastian answers takes the chat first; if that fails the
    // words stay in the box and nothing is sent.
    if (!await c.takeOver()) {
      _note(failed, bad: true);
      return;
    }
    await c.post(text, retry: retry);
  }

  Future<void> _switchTo(String mode) async {
    final failed = AppLocalizations.of(context).r5SwitchFailed;
    if (!await chat.setMode(mode)) _note(failed, bad: true);
  }

  Future<void> _resolve() async {
    final l10n = AppLocalizations.of(context);
    final error = await chat.resolve();
    if (error == null) {
      _note(l10n.r5Resolved);
      widget.afterResolve?.call();
    } else {
      _note(error.isEmpty ? l10n.r5ResolveFailed : error, bad: true);
    }
  }

  Future<void> _archive() async {
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(l10n.r5ArchiveTitle),
        content: Text(l10n.r5ArchiveBody,
            style: GoogleFonts.manrope(fontSize: 13, color: p.textSecondary)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.dashCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.r5ArchiveConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final error = await chat.archive();
    if (error == null) {
      if (mounted) widget.onArchived();
      messenger.showSnackBar(SnackBar(content: Text(l10n.r5Archived)));
    } else {
      _note(error.isEmpty ? l10n.r5ArchiveFailed : error, bad: true);
    }
  }

  Future<void> _copyBookingId() async {
    final copied = AppLocalizations.of(context).r5BookingIdCopied;
    await Clipboard.setData(ClipboardData(text: chat.bookingId));
    _note(copied);
  }

  Widget _links() => GuestLinks(
        guestName: chat.guestName,
        webUrl: chat.guestChatUrl,
        whatsappUrl: whatsappLinkFor(chat.bookingId),
        telegramUrl: telegramLinkFor(chat.bookingId),
      );

  void _showLinks() {
    final title = AppLocalizations.of(context).r5GuestLinks;
    AppWindow.show<void>(
      context,
      (_) => AppWindow(
          title: title, closeOnOutsideTap: true, child: _links()),
    );
  }

  // ── Layout ───────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) => LayoutBuilder(builder: (context, box) {
        final side = widget.forceSide || box.maxWidth >= HostChatView.sideFrom;
        final short = box.maxHeight < 500;
        final ready = chat.load == ChatLoad.ready;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // A keyboard in landscape leaves too little for a header.
            if (box.maxHeight >= 260) ...[
              _header(side, ready),
              const Divider(height: 1),
            ],
            Expanded(
              key: const ValueKey('chat-body'),
              child: !ready
                  ? _blocked()
                  : side
                      ? _twoColumns()
                      : _oneColumn(box.maxWidth, short),
            ),
          ],
        );
      }),
    );
  }

  Widget _header(bool side, bool ready) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    PopupMenuItem<String> item(String value, IconData icon, String label) =>
        PopupMenuItem<String>(
          value: value,
          child: Row(children: [
            Icon(icon, size: 16, color: p.textSecondary),
            const SizedBox(width: 8),
            Flexible(child: Text(label)),
          ]),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(
          widget.leading == null ? 20 : 4, side ? 10 : 6, 4, side ? 10 : 6),
      child: Row(
        children: [
          if (widget.leading != null) ...[
            widget.leading!,
            const SizedBox(width: 4),
          ],
          Expanded(
            child: _spot(
              ChatPart.header,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // container: the dates below are their own button.
                  Semantics(
                    container: true,
                    child: Text(
                      !ready
                          ? l10n.r5LiveChat
                          : chat.guestName.isEmpty
                              ? l10n.r5Guest
                              : chat.guestName,
                      style: GoogleFonts.marcellus(
                          fontSize: side ? 21 : 18, color: p.textPrimary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (ready)
                    Row(children: [
                      Flexible(
                        child: Semantics(
                          container: true,
                          child: Text(
                            widget.home.isEmpty
                                ? l10n.r5LiveChat
                                : widget.home,
                            style: GoogleFonts.manrope(
                                fontSize: 12, color: p.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      GuestStayLine(chat.stay),
                    ]),
                ],
              ),
            ),
          ),
          if (ready)
            PopupMenuButton<String>(
              tooltip: l10n.r5More,
              icon: Icon(Icons.more_vert_rounded, color: p.textMuted),
              color: p.surface,
              onSelected: (v) {
                if (v == 'links') _showLinks();
                if (v == 'copy_id') _copyBookingId();
                if (v == 'archive') _archive();
              },
              itemBuilder: (_) => [
                if (!side && chat.guestChatUrl != null)
                  item('links', Icons.link_rounded, l10n.r5GuestLinks),
                item('copy_id', Icons.tag_rounded, l10n.r5CopyBookingId),
                item('archive', Icons.archive_outlined, l10n.r5Archive),
              ],
            ),
          if (widget.trailing != null) widget.trailing!,
        ],
      ),
    );
  }

  Widget _blocked() {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    if (chat.load == ChatLoad.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final failed = chat.load == ChatLoad.failed;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(failed ? Icons.cloud_off_rounded : Icons.lock_outline_rounded,
                  size: 40, color: p.textMuted),
              const SizedBox(height: 16),
              Text(
                failed ? l10n.r5LoadFailed : l10n.r5NoAccess,
                textAlign: TextAlign.center,
                style: GoogleFonts.manrope(
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                    color: p.textPrimary),
              ),
              const SizedBox(height: 8),
              Text(
                failed ? l10n.r5LoadFailedHint : l10n.r5NoAccessHint,
                textAlign: TextAlign.center,
                style: GoogleFonts.manrope(fontSize: 13, color: p.textSecondary),
              ),
              const SizedBox(height: 20),
              if (failed)
                FilledButton(onPressed: chat.start, child: Text(l10n.r5TryAgain))
              else if (widget.blockedAction != null)
                widget.blockedAction!,
            ],
          ),
        ),
      ),
    );
  }

  Widget? _issue({required bool row}) {
    if (!chat.isEscalated) return null;
    return _spot(
      ChatPart.resolve,
      OpenIssueBox(
        reason: chat.escalationReason,
        row: row,
        resolving: chat.resolving,
        onResolve: chat.resolving || widget.resolveLocked ? null : _resolve,
      ),
    );
  }

  Widget _oneColumn(double width, bool short) {
    final issue = _issue(row: true);
    final mode = _spot(ChatPart.mode, _modeSwitch(caption: !short));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (short && issue != null && width >= 560)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Row(children: [
              Expanded(child: issue),
              const SizedBox(width: 8),
              Expanded(child: mode),
            ]),
          )
        else ...[
          if (issue != null)
            Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: issue),
          Padding(
              padding: EdgeInsets.fromLTRB(12, short ? 6 : 8, 12, 0),
              child: mode),
        ],
        Expanded(child: _conversation(short)),
      ],
    );
  }

  Widget _twoColumns() {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final answering = chat.mode == 'intervene';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _conversation(false)),
        const VerticalDivider(width: 1, thickness: 1),
        SizedBox(
          width: HostChatView.sideWidth,
          // The reply box is never in here, so nothing in the panel can push it
          // off the screen.
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _spot(ChatPart.mode, _modeSwitch(caption: true)),
                const SizedBox(height: 14),
                _issue(row: false) ??
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                              color: p.success, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            answering
                                ? l10n.r5NothingPendingYou
                                : l10n.r5NothingPending,
                            style: GoogleFonts.manrope(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: p.success),
                          ),
                        ),
                      ]),
                    ),
                if (chat.guestChatUrl != null) ...[
                  const SizedBox(height: 18),
                  _spot(ChatPart.links, _links()),
                ],
                const SizedBox(height: 18),
                Text(l10n.r5Stay,
                    style: GoogleFonts.manrope(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                        color: p.textSecondary)),
                const SizedBox(height: 8),
                GuestStayBlock(chat.stay, home: widget.home),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _modeSwitch({required bool caption}) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    // The longer label gets the wider half, so neither wraps in the side panel.
    Widget half(String mode, String label, int flex) {
      final on = chat.mode == mode;
      final onTap = on || chat.switching || chat.conversationId == null
          ? null
          : () => _switchTo(mode);
      return Expanded(
        flex: flex,
        child: Semantics(
          button: true,
          selected: on,
          inMutuallyExclusiveGroup: true,
          child: Material(
            color: on ? p.primaryContainer : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
              side: BorderSide(color: on ? p.primary : Colors.transparent),
            ),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(11),
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                alignment: Alignment.center,
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.manrope(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: on ? p.textPrimary : p.textMuted),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (caption) ...[
          Text(l10n.r5Who,
              style: GoogleFonts.manrope(
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                  color: p.textSecondary)),
          const SizedBox(height: 6),
        ],
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border),
          ),
          child: Row(children: [
            half('autopilot', l10n.r5ModeSebastian, 3),
            const SizedBox(width: 4),
            half('intervene', l10n.r5ModeMe, 2),
          ]),
        ),
      ],
    );
  }

  Widget _line(String text,
      {required Color color,
      IconData icon = Icons.info_outline_rounded,
      Widget? action}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Row(children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: GoogleFonts.manrope(
                    fontSize: 12.5,
                    height: 1.35,
                    color: context.palette.textPrimary)),
          ),
          if (action != null) action,
        ]),
      ),
    );
  }

  Widget _conversation(bool short) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final rows = chat.display;
    final states = ChatSystemMessages.escalationStates(rows);
    final emergency = isEmergencyReason(chat.escalationReason);
    final alfred = chat.mode == 'autopilot';
    final warning = chat.draft.warning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chat.stale)
          _line(l10n.r5Stale,
              color: p.skins.warningInk,
              icon: Icons.sync_problem_rounded,
              action: TextButton(
                  onPressed: chat.reconnect, child: Text(l10n.r5TryAgain))),
        if (widget.showArchivedNote && chat.archived)
          _line(l10n.r5ArchivedNote, color: p.textSecondary),
        Expanded(
          child: Container(
            margin: EdgeInsets.fromLTRB(12, short ? 6 : 10, 12, 0),
            // Sebastian's soft purple edge while he has the chat.
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: alfred ? p.brand.withValues(alpha: 0.55) : p.border),
              boxShadow: alfred ? p.glowAlfred : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: ChatMessageList(
                key: _listKey,
                count: rows.length,
                sending: chat.isSending,
                newLabel: l10n.r5NewMessages,
                empty: Center(
                  child: Text(l10n.r5NoMessages,
                      style: GoogleFonts.manrope(
                          color: p.textMuted, fontSize: 13)),
                ),
                itemBuilder: (_, i) => HostMessage(
                  msg: rows[i],
                  escalation: states[i],
                  emergency: emergency,
                  guestName: chat.guestName,
                  onRetry:
                      chat.isSending ? null : () => _send(rows[i]),
                ),
              ),
            ),
          ),
        ),
        if (warning != null)
          _line(warning,
              color: p.skins.warningInk,
              icon: Icons.warning_amber_rounded,
              action: IconButton(
                tooltip: l10n.dashClose,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () {
                  chat.draft.warning = null;
                  chat.draft.changed();
                },
              )),
        if (_notice != null)
          _line(_notice!,
              color: _noticeBad ? p.skins.warningInk : p.success,
              icon: _noticeBad
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded),
        if (chat.tookOver && !alfred)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
            child: Semantics(
              container: true,
              liveRegion: true,
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                children: [
                  Text(l10n.r5TookOver,
                      style: GoogleFonts.manrope(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary)),
                  TextButton(
                    onPressed:
                        chat.switching ? null : () => _switchTo('autopilot'),
                    child: Text(l10n.r5LetSebastian),
                  ),
                ],
              ),
            ),
          ),
        KeyedSubtree(key: _replyKey, child: _reply(short)),
      ],
    );
  }

  Widget _reply(bool short) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final first = chat.guestName.split(' ').first;
    final hint = chat.mode != 'intervene'
        ? l10n.r5TakeOverHint
        : l10n.r5ReplyHint(first.isEmpty ? l10n.r5Guest : first);
    final busy = chat.isSending ||
        chat.switching ||
        (!chat.demo && chat.conversationId == null);
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(26),
        borderSide: BorderSide(color: c, width: w));
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 8, 12, short ? 8 : 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: chat.input,
              focusNode: _focus,
              // Words typed during a take-over would be cleared by the send.
              // Never readOnly: on the web, toggling it asks Flutter to update
              // a page field that may not exist, and the engine crashes.
              inputFormatters: [if (chat.takingOver) holdText],
              decoration: InputDecoration(
                hintText: hint,
                hintStyle:
                    GoogleFonts.manrope(fontSize: 14, color: p.textMuted),
                filled: true,
                fillColor: p.surfaceAlt,
                border: border(p.border),
                enabledBorder: border(p.border),
                focusedBorder: border(p.primary, 1.5),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20, vertical: 14),
              ),
              style: GoogleFonts.manrope(fontSize: 14),
              // Enter sends and the cursor stays for the next line.
              onEditingComplete: () {},
              onSubmitted: (_) => _send(),
              textInputAction: TextInputAction.send,
            ),
          ),
          const SizedBox(width: 10),
          _spot(
            ChatPart.send,
            IconButton(
              tooltip: l10n.r5Send,
              onPressed: busy ? null : _send,
              icon: const Icon(Icons.send_rounded, size: 20),
              style: IconButton.styleFrom(
                // The one gold button of the view.
                backgroundColor: p.hand,
                foregroundColor: p.onHand,
                disabledBackgroundColor: p.border,
                disabledForegroundColor: p.textMuted,
                minimumSize: const Size(46, 46),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
