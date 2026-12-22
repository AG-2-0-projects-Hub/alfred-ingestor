import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../utils/walkthrough_prefs.dart';
import 'aurora_background.dart';
import 'chat/host_chat_controller.dart';
import 'chat/host_chat_view.dart';
import 'shell_glass.dart';
import 'walkthrough_highlight.dart';
import 'walkthrough_tip_panel.dart';

/// The host's chat as a window over the dashboard ([ChatLiveDialog.show]), or
/// filling the Chats tab's pane ([embedded]). The chat itself is [HostChatView];
/// this is the frame around it and the walkthrough's steps 3-9.
class ChatLiveDialog extends StatefulWidget {
  final String bookingId;
  final String propertyId;
  final String propertyName;
  // Fires after the host successfully marks the issue as resolved. The
  // dashboard uses this for optimistic refresh — Supabase realtime can lag
  // several seconds on the free tier, but the host knows the state changed
  // the instant the API returns, so we can refresh dashboard data right then.
  final VoidCallback? onResolved;
  // True when arriving here from GenerateGuestLinkDialog's "Open Host Chat"
  // during Part C of the post-training walkthrough (steps 1-2 happened
  // there) — continues the same 9-step sequence as steps 3-9. See
  // walkthrough.md.
  final bool continueWalkthrough;
  // R2: the Chats tab shows the chat beside its list instead of in a dialog:
  // no Dialog around it, it fills the space it is given, and "Close" / the end
  // of "Archive" call [onClose] instead of popping a route.
  final bool embedded;
  final VoidCallback? onClose;

  const ChatLiveDialog({
    super.key,
    required this.bookingId,
    required this.propertyId,
    required this.propertyName,
    this.onResolved,
    this.continueWalkthrough = false,
    this.embedded = false,
    this.onClose,
  });

  static Future<void> show(
    BuildContext context, {
    required String bookingId,
    required String propertyId,
    required String propertyName,
    VoidCallback? onResolved,
    bool continueWalkthrough = false,
  }) {
    return showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context).r5CloseChat,
      // Light theme: a purple-ink scrim, so the page behind the frosted window
      // reads as soft colour instead of a grey wash (B3c "Frost 1").
      barrierColor: Theme.of(context).brightness == Brightness.light
          ? const Color(0x521B102C)
          : Colors.black54,
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (_, __, ___) => ChatLiveDialog(
        bookingId: bookingId,
        propertyId: propertyId,
        propertyName: propertyName,
        onResolved: onResolved,
        continueWalkthrough: continueWalkthrough,
      ),
      transitionBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<ChatLiveDialog> createState() => _ChatLiveDialogState();
}

class _ChatLiveDialogState extends State<ChatLiveDialog> {
  late final _chat = HostChatController(
    bookingId: widget.bookingId,
    propertyId: widget.propertyId,
    onResolved: widget.onResolved,
  );

  // Part C steps 3-9 of the post-training walkthrough (steps 1-2 happen in
  // GenerateGuestLinkDialog — see walkthrough.md). _wtStep is internal
  // (0-6); the tip panel displays it offset by 2 ("3 of 9" .. "9 of 9") via
  // WalkthroughTipPanel's own stepIndex/stepCount. Docked via a real Overlay
  // entry, same reason as Part B and Part C steps 1-2 (see their _wtOverlay
  // comments) — and driven by a ValueNotifier rather than
  // OverlayEntry.markNeedsBuild(), which was confirmed unreliable there.
  //
  // No real guest has messaged yet at this point in the walkthrough (the
  // booking was just created), so the escalate/reply/resolve demo is staged in
  // the controller and nothing reaches the backend.
  int? _wtStep;
  final _wtKeys = {for (final part in ChatPart.values) part: GlobalKey()};
  final _wtDockLink = LayerLink();
  OverlayEntry? _wtOverlay;
  final _wtStepNotifier = ValueNotifier<int?>(null);
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _chat.start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Also re-checked here (not just at the GenerateGuestLinkDialog step that
    // sets continueWalkthrough) in case the viewport narrowed between the two
    // — the tip panel is hidden below this width, so never start the
    // walkthrough state without it: that would silently lock the chat into
    // "I answer" with staged messages and no visible way to progress.
    final size = MediaQuery.sizeOf(context);
    if (widget.continueWalkthrough && size.width >= 1000 && size.height >= 500) {
      _wtStep = 0;
      _wtStepNotifier.value = 0;
      _chat.demo = true;
      // The reply step's highlight and Resolve's lock follow the demo reply.
      _chat.addListener(_onDemo);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final entry = OverlayEntry(builder: _buildTip);
        _wtOverlay = entry;
        Overlay.of(context, rootOverlay: true).insert(entry);
      });
    }
  }

  @override
  void dispose() {
    _wtOverlay?.remove();
    _wtOverlay = null;
    _wtStepNotifier.dispose();
    _chat.dispose();
    super.dispose();
  }

  void _onDemo() {
    if (mounted && _wtStep != null) setState(() {});
  }

  void _setWtStep(int? step) {
    setState(() => _wtStep = step);
    _wtStepNotifier.value = step;
  }

  void _wtNext() {
    if (_wtStep == null) return;
    if (_wtStep! >= 6) {
      _wtFinish();
      return;
    }
    final next = _wtStep! + 1;
    _setWtStep(next);
    final l10n = AppLocalizations.of(context);
    if (next == 3) {
      _chat.demoEscalate(
        question: l10n.r5WtGuestAsks,
        answer: l10n.r5WtSebastianAsks,
        reason: l10n.r5WtReason,
      );
    } else if (next == 4) {
      _chat.demoReplied = false;
      _chat.input.text = l10n.r5WtDraft;
    }
  }

  void _wtBack() {
    if (_wtStep == null || _wtStep == 0) return;
    // Leaving step 3 ("Escalated") the way we came: undo the staged escalation,
    // so Back returns to step 2 as it was.
    if (_wtStep == 3) _chat.demoUndo();
    _setWtStep(_wtStep! - 1);
  }

  // Step 4 ("Your turn")'s tip-panel Next: pressing it instead of Send still
  // completes the step — send the drafted reply (if not sent) and resolve.
  Future<void> _wtHandleNext() async {
    if (_wtStep != 4) {
      _wtNext();
      return;
    }
    if (!_chat.demoReplied) {
      final typed = _chat.input.text.trim();
      final draft = AppLocalizations.of(context).r5WtDraft;
      await _chat.takeOver();
      await _chat.post(typed.isEmpty ? draft : typed);
    }
    if (await _chat.resolve() == null && mounted && _wtStep == 4) _wtNext();
  }

  void _wtFinish() {
    if (_wtStep == null) return;
    _setWtStep(null);
    _chat.demoEnd();
    WalkthroughPrefs.markGuestLinkWalkthroughSeen();
  }

  /// "**word**" in a tip is bold.
  InlineSpan _rich(String text, [Widget? tail]) {
    final parts = text.split('**');
    return TextSpan(children: [
      for (var i = 0; i < parts.length; i++)
        TextSpan(
          text: parts[i],
          style: i.isOdd ? const TextStyle(fontWeight: FontWeight.bold) : null,
        ),
      if (tail != null)
        WidgetSpan(alignment: PlaceholderAlignment.middle, child: tail),
    ]);
  }

  Widget _buildTip(BuildContext overlayContext) {
    return ValueListenableBuilder<int?>(
      valueListenable: _wtStepNotifier,
      builder: (context, step, __) {
        final screenW = MediaQuery.sizeOf(context).width;
        if (step == null || screenW < 1000) return const SizedBox.shrink();
        final l10n = AppLocalizations.of(context);
        final title = [
          l10n.r5Wt1Title,
          l10n.r5Wt2Title,
          l10n.r5Wt3Title,
          l10n.r5Wt4Title,
          l10n.r5Wt5Title,
          l10n.r5Wt6Title,
          l10n.r5Wt7Title,
        ][step];
        final body = [
          l10n.r5Wt1Body,
          l10n.r5Wt2Body,
          l10n.r5Wt3Body,
          l10n.r5Wt4Body,
          l10n.r5Wt5Body,
          l10n.r5Wt6Body,
          l10n.r5Wt7Body,
        ][step];
        return Positioned(
          width: 300,
          child: CompositedTransformFollower(
            link: _wtDockLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.topRight,
            followerAnchor: Alignment.topLeft,
            offset: const Offset(20, 56),
            child: WalkthroughTipPanel(
              stepIndex: step + 2,
              stepCount: 9,
              title: title,
              body: _rich(
                body,
                step == 5
                    ? Icon(Icons.help_outline_rounded,
                        size: 14, color: context.palette.textSecondary)
                    : null,
              ),
              onBack: step == 0 || step >= 5 ? null : _wtBack,
              onNext: _wtHandleNext,
              onClose: _wtFinish,
              isLast: step == 6,
              pointerSide: WalkthroughPointerSide.left,
              pointerCenter: 56,
            ),
          ),
        );
      },
    );
  }

  Widget _spotlight(ChatPart part, Widget child) {
    final active = switch (part) {
      ChatPart.header => _wtStep == 0,
      ChatPart.links => _wtStep == 1,
      ChatPart.mode => _wtStep == 2 || _wtStep == 3,
      ChatPart.resolve => _wtStep == 4 && _chat.demoReplied,
      ChatPart.send => _wtStep == 4 && !_chat.demoReplied,
    };
    final send = part == ChatPart.send;
    return WalkthroughHighlight(
      key: _wtKeys[part],
      active: active,
      borderRadius: send ? 22 : 14,
      padding: send ? 2 : 6,
      child: child,
    );
  }

  // The dialog pops its route; embedded in the Chats tab it asks its owner.
  void _close() {
    // Closing the chat ends the walkthrough too, or it would run again on the
    // next guest link.
    _wtFinish();
    if (widget.embedded) {
      widget.onClose?.call();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final size = MediaQuery.sizeOf(context);
    // Phones (upright or on their side) get the whole screen.
    final full = !widget.embedded && (size.width < 600 || size.height < 500);
    final touring = _wtStep != null && size.width >= 1000;

    final view = HostChatView(
      chat: _chat,
      home: widget.propertyName,
      leading: full
          ? IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              tooltip: l10n.dashClose,
              color: p.textMuted,
              onPressed: _close,
            )
          : null,
      trailing: full
          ? null
          : IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: l10n.dashClose,
              color: p.textMuted,
              onPressed: _close,
            ),
      onArchived: _close,
      showArchivedNote: !widget.embedded,
      forceSide: touring,
      resolveLocked: _wtStep == 4 && !_chat.demoReplied,
      afterResolve: () {
        if (_wtStep == 4) _wtNext();
      },
      spotlight: widget.continueWalkthrough ? _spotlight : null,
    );

    if (widget.embedded) {
      return Material(
        type: MaterialType.transparency,
        child: ShellGlass(radius: BorderRadius.circular(24), child: view),
      );
    }
    if (full) {
      return Dialog(
        backgroundColor: p.background,
        insetPadding: EdgeInsets.zero,
        shape: const RoundedRectangleBorder(),
        child: SizedBox.expand(
          child: AuroraBackground(
              intensity: 0.45, child: SafeArea(child: view)),
        ),
      );
    }
    // While the tips show, the window gives up room on the right for them.
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      alignment: touring ? Alignment.centerLeft : Alignment.center,
      child: CompositedTransformTarget(
        link: _wtDockLink,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: touring ? (size.width - 360).clamp(600, 1200) : 1200,
            maxHeight: size.height * 0.88,
          ),
          child: ShellGlass(radius: BorderRadius.circular(24), child: view),
        ),
      ),
    );
  }
}
