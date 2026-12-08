import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/relative_time.dart';
import '../utils/chat_system_messages.dart';
import '../utils/walkthrough_prefs.dart';
import 'chat_text.dart';
import 'guest_stay_panel.dart';
import 'walkthrough_highlight.dart';
import 'walkthrough_tip_panel.dart';

enum _EscalationState { none, active, resolved }

/// Glassmorphic modal containing the same two-panel chat layout as
/// [ChatLiveScreen]. Opens via [ChatLiveDialog.show] on top of
/// PropertyExpandedView so the user stays on the dashboard.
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

  const ChatLiveDialog({
    super.key,
    required this.bookingId,
    required this.propertyId,
    required this.propertyName,
    this.onResolved,
    this.continueWalkthrough = false,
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
      barrierLabel: 'Close chat',
      barrierColor: Colors.black54,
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
  String? _conversationId;
  String? _guestChatUrl;
  String _guestName = 'the guest';
  bool _copiedLink = false;
  bool _copiedTg = false;
  bool _copiedWa = false;

  /// Telegram deep link for this booking, built from the bot username env var.
  /// Null when the app wasn't configured with a bot username.
  ///
  /// t.me and telegram.me are interchangeable official front-ends for the same
  /// deep link. We use **t.me**, and TELEGRAM_LINK_DOMAIN is left unset.
  ///
  /// The lever exists because on 2026-07-13 t.me stopped resolving and we
  /// switched to telegram.me — but that turned out to be a global Telegram
  /// outage, not anything on our side, and it resolved. Keep the escape hatch,
  /// leave it unset.
  String? get _telegramUrl {
    final u = dotenv.env['TELEGRAM_BOT_USERNAME']?.trim();
    if (u == null || u.isEmpty) return null;
    final domain = (dotenv.env['TELEGRAM_LINK_DOMAIN']?.trim().isNotEmpty ?? false)
        ? dotenv.env['TELEGRAM_LINK_DOMAIN']!.trim()
        : 't.me';
    return 'https://$domain/${u.replaceFirst('@', '')}?start=${widget.bookingId}';
  }

  /// WhatsApp deep link for this booking, built from the shared Alfred number.
  /// Null when the app wasn't configured with one.
  ///
  /// Unlike Telegram's `?start=`, which carries the booking id invisibly,
  /// wa.me can only carry it inside a PREFILLED MESSAGE the guest is free to
  /// edit or delete before sending. The id therefore sits at the end of the
  /// text, and routers/whatsapp.py parses it back out — with a spoken fallback
  /// for when it never arrives. Keep this string in step with the backend's
  /// version in messages.create_guest.
  String? get _whatsappUrl {
    final raw = dotenv.env['WHATSAPP_NUMBER']?.trim();
    if (raw == null || raw.isEmpty) return null;
    // wa.me wants E.164 digits only — no '+', spaces or punctuation.
    final number = raw.replaceAll(RegExp(r'\D'), '');
    if (number.isEmpty) return null;
    final text = Uri.encodeComponent(
      'Hola Alfred, mi reserva es ${widget.bookingId}',
    );
    return 'https://wa.me/$number?text=$text';
  }
  List<Map<String, dynamic>> _messages = [];
  // The host's replies the server has not confirmed yet: sending, or failed.
  final List<Map<String, dynamic>> _outbox = [];
  String _mode = 'autopilot';
  String? _escalationReason;
  bool _requiresAttention = false;

  // A conversation is "escalated" only when the backend flagged it
  // (requires_attention + escalation_reason). A manual Intervene toggle sets
  // neither — so the resolve button must not appear just because mode==intervene.
  bool get _isEscalated => _requiresAttention || _escalationReason != null;
  bool _isSending = false;
  bool _isResolving = false;
  final _hostController = TextEditingController();
  final _scrollController = ScrollController();
  StreamSubscription<List<Map<String, dynamic>>>? _subscription;
  StreamSubscription<List<Map<String, dynamic>>>? _convSubscription;

  // Part C steps 3-9 of the post-training walkthrough (steps 1-2 happen in
  // GenerateGuestLinkDialog — see walkthrough.md). _wtStep is internal
  // (0-6); the tip panel displays it offset by 2 ("3 of 9" .. "9 of 9") via
  // WalkthroughTipPanel's own stepIndex/stepCount. Docked via a real Overlay
  // entry, same reason as Part B and Part C steps 1-2 (see their _wtOverlay
  // comments) — and driven by a ValueNotifier rather than
  // OverlayEntry.markNeedsBuild(), which was confirmed unreliable there.
  //
  // No real guest has messaged yet at this point in the walkthrough (the
  // booking was just created), so _conversationId is still null — the
  // escalate/reply/resolve demo at steps 6-7 is simulated entirely locally
  // (see _wtTriggerEscalation/_wtPrefillReply and the demo branches in
  // _sendHostMessage/_resolveIssue) rather than hitting the real backend.
  int? _wtStep;
  bool _wtEscalationShown = false;
  // Step 4 ("Your turn") is a two-phase gate: Send is the only enabled
  // action until it's used, then the highlight moves to Mark Issue as
  // Resolved and that becomes the only enabled action — never both at once.
  bool _wtReplySent = false;
  final _wtHeaderKey = GlobalKey();
  final _wtLinksKey = GlobalKey();
  final _wtModeKey = GlobalKey();
  final _wtPillKey = GlobalKey();
  final _wtResolveKey = GlobalKey();
  final _wtSendKey = GlobalKey();
  final _wtDockLink = LayerLink();
  OverlayEntry? _wtOverlay;
  final _wtStepNotifier = ValueNotifier<int?>(null);

  @override
  void initState() {
    super.initState();
    _loadConversation();
    // Also re-checked here (not just at the GenerateGuestLinkDialog step that
    // sets continueWalkthrough) in case the viewport narrowed between the two
    // — the tip panel is hidden below this width (see the
    // ValueListenableBuilder's own screenW < 1000 check below), so never
    // start the walkthrough state without it: that would silently lock the
    // chat into "Intervene" mode with injected demo messages and no visible
    // way to progress.
    if (widget.continueWalkthrough &&
        MediaQuery.sizeOf(context).width >= 1000) {
      _wtStep = 0;
      _wtStepNotifier.value = 0;
    }
  }

  @override
  void dispose() {
    _wtOverlay?.remove();
    _wtOverlay = null;
    _wtStepNotifier.dispose();
    _subscription?.cancel();
    _convSubscription?.cancel();
    _hostController.dispose();
    _scrollController.dispose();
    super.dispose();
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
    _wtStepInfo(next).onEnter?.call();
  }

  void _wtBack() {
    if (_wtStep == null || _wtStep == 0) return;
    // Leaving step 3 ("Escalated") the way we came: undo the demo escalation
    // it staged, so Back actually returns to step 2's exact state instead of
    // leaving the escalated message and Intervene mode live. Re-clears
    // _wtEscalationShown too, so re-entering step 3 later stages it fresh.
    if (_wtStep == 3) {
      _wtEscalationShown = false;
      setState(() {
        _mode = 'autopilot';
        _escalationReason = null;
        _requiresAttention = false;
        _messages = _messages
            .where((m) => m['id'] != 'wt-demo-guest' && m['id'] != 'wt-demo-ai')
            .toList();
      });
    }
    _setWtStep(_wtStep! - 1);
  }

  // Step 4 ("Your turn")'s tip-panel Next: clicking it instead of Send should
  // still complete the step for real -- send the pre-filled reply (if not
  // already sent) and resolve, same as the Send + Mark Issue as Resolved
  // path, rather than just skipping ahead with the message unsent and the
  // mode still stuck on Intervene. _resolveIssue's wasStep4 branch already
  // advances via _wtNext() once it resets the mode, so this doesn't call it.
  void _wtHandleNext() {
    if (_wtStep == 4) {
      if (!_wtReplySent) _sendHostMessage();
      _resolveIssue();
      return;
    }
    _wtNext();
  }

  void _wtFinish() {
    _setWtStep(null);
    WalkthroughPrefs.markGuestLinkWalkthroughSeen();
  }

  _WtStepInfo _wtStepInfo(int step) {
    switch (step) {
      case 0:
        return const _WtStepInfo(
          'Always know who and where',
          TextSpan(
              text: "This is my live view of that guest's conversation — "
                  "the header always shows the property and who's booked."),
          hasBack: false,
        );
      case 1:
        return const _WtStepInfo(
          'Same links, right here too',
          TextSpan(text: 'Handy to resend without leaving this view.'),
        );
      case 2:
        return const _WtStepInfo(
          "Right now, I'm on Autopilot",
          TextSpan(
              text: "I'm handling this conversation myself. Watch what "
                  "happens when a guest asks something I'm not fully "
                  "confident about →"),
        );
      case 3:
        return _WtStepInfo(
          'Escalated — I flagged this for you',
          const TextSpan(children: [
            TextSpan(text: 'I switch us to '),
            TextSpan(
                text: 'Intervene',
                style: TextStyle(fontWeight: FontWeight.bold)),
            TextSpan(
                text: " automatically whenever something needs your OK, or "
                    "anything I'm not confident about. You can also "),
            TextSpan(
                text: 'flip to Intervene',
                style: TextStyle(fontWeight: FontWeight.bold)),
            TextSpan(text: ' yourself anytime, escalation or not.'),
          ]),
          onEnter: _wtTriggerEscalation,
        );
      case 4:
        return _WtStepInfo(
          'Your turn',
          const TextSpan(children: [
            TextSpan(text: "I've drafted a reply below — hit "),
            TextSpan(
                text: 'Send',
                style: TextStyle(fontWeight: FontWeight.bold)),
            TextSpan(text: " first. Once it's sent, click "),
            TextSpan(
                text: 'Mark Issue as Resolved',
                style: TextStyle(fontWeight: FontWeight.bold)),
            TextSpan(
                text: " so I can resume control — resolving before the "
                    "guest actually has an answer would leave them "
                    "hanging."),
          ]),
          onEnter: _wtPrefillReply,
        );
      case 5:
        return _WtStepInfo(
          'All yours again',
          TextSpan(children: [
            const TextSpan(text: 'Nice work — Back on '),
            const TextSpan(
                text: 'Autopilot',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const TextSpan(
                text: ", I've resumed handling this conversation myself. "
                    "Questions along the way? Check the "),
            const TextSpan(
                text: 'FAQ',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const TextSpan(
                text: '. Want to run through everything again sometime? '
                    "The full tutorial's always in the Host Setup Guide. "),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Icon(Icons.help_outline_rounded,
                  size: 14, color: context.palette.textSecondary),
            ),
          ]),
          hasBack: false,
        );
      default:
        return const _WtStepInfo(
          'See it from both sides',
          TextSpan(
              text: "Now, go use the test links you already generated — "
                  "use your preferred channel link and talk to me as if "
                  "you were the guest, and see both sides in action."),
          hasBack: false,
          isLast: true,
        );
    }
  }

  // Fake, local-only escalation demo. Originally guarded on
  // `_conversationId == null`, on the assumption no conversation would exist
  // yet at this point — wrong: GenerateGuestLinkDialog's steps 1-2 (which run
  // right before this) always call the real backend to create one, so that
  // guard silently blocked the demo for every host, every time. Gated on
  // _wtEscalationShown instead — purely about not re-injecting the fake
  // messages if the host goes Back then Next through this step again.
  void _wtTriggerEscalation() {
    if (_wtEscalationShown) return;
    _wtEscalationShown = true;
    setState(() {
      _mode = 'intervene';
      _escalationReason = 'Guest asked about early check-in — outside my confidence';
      _requiresAttention = true;
      _messages = [
        ..._messages,
        <String, dynamic>{
          'id': 'wt-demo-guest',
          'sender_type': 'guest',
          'content': 'Is early check-in possible tomorrow?',
          'status': 'delivered',
          'created_at': DateTime.now().toIso8601String(),
        },
        <String, dynamic>{
          'id': 'wt-demo-ai',
          'sender_type': 'ai',
          'content': "I'm not fully confident about early check-in — "
              "flagging this for the host to confirm.",
          'status': 'delivered',
          'created_at': DateTime.now().toIso8601String(),
          'is_escalated_interaction': true,
        },
      ];
    });
    _scrollToBottom();
  }

  void _wtPrefillReply() {
    _wtReplySent = false;
    _hostController.text =
        "Yes, early check-in is available — I'll make sure it's ready before they arrive.";
  }

  void _ensureWtOverlayInserted() {
    if (_wtOverlay != null) return;
    final entry = OverlayEntry(builder: (overlayContext) {
      return ValueListenableBuilder<int?>(
        valueListenable: _wtStepNotifier,
        builder: (_, step, __) {
          final screenW = MediaQuery.of(overlayContext).size.width;
          if (step == null || screenW < 1000) return const SizedBox.shrink();
          final info = _wtStepInfo(step);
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
                title: info.title,
                body: info.body,
                onBack: info.hasBack ? _wtBack : null,
                onNext: _wtHandleNext,
                onClose: _wtFinish,
                isLast: info.isLast,
                pointerSide: WalkthroughPointerSide.left,
                pointerCenter: 56,
              ),
            ),
          );
        },
      );
    });
    _wtOverlay = entry;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Overlay.of(context, rootOverlay: true).insert(entry);
    });
  }

  Future<void> _loadConversation() async {
    // Guest row: chat URL + name. Host name isn't loaded — host system
    // messages are rendered with the guest's name; the host already knows
    // who they are.
    final guest = await Supabase.instance.client
        .from('guests')
        .select('guest_chat_url, name')
        .eq('booking_id', widget.bookingId)
        .maybeSingle();

    // One-shot fetch of the conversation row so _conversationId (and the mode /
    // escalation flags) are available immediately, instead of only when the
    // free-tier realtime stream first fires. Without this, opening a conversation
    // and quickly tapping Archive/Resolve could silently no-op (those handlers
    // bail while _conversationId is still null) — the intermittent "nothing
    // happens on archive" bug, most visible on not-yet-engaged conversations.
    final conv = await Supabase.instance.client
        .from('conversations')
        .select('id, mode, escalation_reason, requires_attention')
        .eq('booking_id', widget.bookingId)
        .maybeSingle();

    if (mounted) {
      setState(() {
        _guestChatUrl = guest?['guest_chat_url'] as String?;
        final gn = guest?['name'] as String?;
        if (gn != null && gn.isNotEmpty) _guestName = gn;
        if (conv != null) {
          _mode = conv['mode'] as String? ?? _mode;
          _escalationReason = conv['escalation_reason'] as String?;
          _requiresAttention = conv['requires_attention'] == true;
          _conversationId ??= conv['id'] as String?;
        }
      });
      if (_conversationId != null) _subscribeToMessages(_conversationId!);
      _watchConversation();
    }
  }

  void _watchConversation() {
    _convSubscription?.cancel();
    _convSubscription = Supabase.instance.client
        .from('conversations')
        .stream(primaryKey: ['id'])
        .eq('booking_id', widget.bookingId)
        .listen((rows) {
          if (!mounted || rows.isEmpty) return;
          final row = rows.first;
          final rowId = row['id'] as String;
          setState(() {
            _mode = row['mode'] as String? ?? 'autopilot';
            _escalationReason = row['escalation_reason'] as String?;
            _requiresAttention = row['requires_attention'] == true;
          });
          if (_conversationId == null) {
            setState(() => _conversationId = rowId);
            _subscribeToMessages(rowId);
          }
        });
  }

  Future<void> _copyGuestLink() async {
    if (_guestChatUrl == null) return;
    await Clipboard.setData(ClipboardData(text: _guestChatUrl!));
    if (mounted) {
      setState(() => _copiedLink = true);
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => _copiedLink = false);
      });
    }
  }

  Future<void> _copyTelegramLink() async {
    final url = _telegramUrl;
    if (url == null) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      setState(() => _copiedTg = true);
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => _copiedTg = false);
      });
    }
  }

  Future<void> _copyWhatsappLink() async {
    final url = _whatsappUrl;
    if (url == null) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      setState(() => _copiedWa = true);
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => _copiedWa = false);
      });
    }
  }

  Future<void> _insertSystemMessage(String content) async {
    if (_conversationId == null) return;
    await Supabase.instance.client.from('messages').insert(<String, dynamic>{
      'conversation_id': _conversationId,
      'sender_type': 'system',
      'content': content,
      'status': 'delivered',
    });
  }

  void _subscribeToMessages(String conversationId) {
    _subscription?.cancel();
    _subscription = Supabase.instance.client
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('conversation_id', conversationId)
        .order('created_at', ascending: true)
        .listen((data) {
          if (mounted) {
            setState(() {
              if (_wtStep != null) {
                // A real message can land while the walkthrough demo is
                // active — its own final step explicitly invites the host to
                // trigger this, by opening their own guest link. Replacing
                // _messages wholesale would silently wipe the locally
                // injected wt-demo-* bubbles the host is mid-tutorial on, so
                // merge instead: keep the demo messages, refresh everything
                // real underneath them.
                final demoMessages = _messages.where(
                    (m) => (m['id'] as String?)?.startsWith('wt-demo-') ?? false);
                _messages = [...data, ...demoMessages];
              } else {
                _messages = data;
              }
              pruneSent(_outbox, data, 'host');
            });
            _scrollToBottom();
            // An escalation can land while this dialog is open. Detect it from
            // the messages themselves — scanning ALL rows, since the last one is
            // usually the __SYS_INTERVENE__ marker, not the escalated reply —
            // then pull the authoritative flags. This is the reliable fallback
            // when the conversations realtime event lags or drops.
            final hasUnresolvedEscalation = data.any((m) =>
                m['is_escalated_interaction'] == true &&
                m['resolution_status'] == null);
            if (hasUnresolvedEscalation && !_isEscalated) {
              _refreshEscalationReason();
            }
          }
        });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: AppTheme.standardEasing,
        );
      }
    });
  }

  Future<void> _setMode(String mode, {bool announce = false}) async {
    if (_conversationId == null) return;
    await Supabase.instance.client
        .from('conversations')
        .update({'mode': mode}).eq('id', _conversationId!);
    if (mounted) setState(() => _mode = mode);
    // Markers, not formatted text — each viewer renders their own perspective.
    if (mode == 'intervene') {
      await _insertSystemMessage(ChatSystemMessages.intervene);
    } else {
      await _insertSystemMessage(ChatSystemMessages.resume);
    }
    // Manual toggles push the same notice to a Telegram-linked guest. The
    // auto-escalation path (announce:false) is skipped — the backend already
    // notified Telegram when it inserted the escalation marker.
    if (announce) {
      try {
        await ApiClient.postJson(
          '/api/conversations/announce-transition',
          {
            'conversation_id': _conversationId,
            'kind': mode == 'intervene' ? 'intervene' : 'resume',
          },
          bearer: Supabase.instance.client.auth.currentSession?.accessToken,
        );
      } catch (_) {
        // Best-effort — never let a notice failure break the mode switch.
      }
    }
  }

  // Targeted single-row refresh used when the conversations stream may have
  // missed an update (e.g. after a backgrounded tab, or a new escalation
  // arriving while the dialog is open). Pulls the authoritative mode +
  // escalation flags so the Resolve button appears live even if the
  // conversations realtime event lagged or dropped (free-tier). Cheap.
  Future<void> _refreshEscalationReason() async {
    if (_conversationId == null) return;
    final row = await Supabase.instance.client
        .from('conversations')
        .select('mode, escalation_reason, requires_attention')
        .eq('id', _conversationId!)
        .maybeSingle();
    if (!mounted || row == null) return;
    setState(() {
      _mode = row['mode'] as String? ?? _mode;
      _escalationReason = row['escalation_reason'] as String?;
      _requiresAttention = row['requires_attention'] == true;
    });
  }

  Future<void> _resolveIssue() async {
    if (_isResolving) return;
    // Walkthrough demo — resolve locally instead of calling the real
    // endpoint. Gated on _wtStep alone (not _conversationId == null, which is
    // never true here — see _wtTriggerEscalation): the walkthrough's own real
    // "Test walkthrough" conversation always exists by this point, but the
    // escalation it's resolving was only ever staged locally, never written.
    if (_wtStep != null) {
      final wasStep4 = _wtStep == 4;
      setState(() => _isResolving = true);
      await Future.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;
      setState(() {
        _mode = 'autopilot';
        _escalationReason = null;
        _requiresAttention = false;
        _isResolving = false;
        _messages = [
          ..._messages,
          <String, dynamic>{
            'id': 'wt-demo-resolved',
            'sender_type': 'system',
            'content': ChatSystemMessages.resumeAfterResolve,
            'status': 'delivered',
            'created_at': DateTime.now().toIso8601String(),
          },
        ];
      });
      // Resolving IS the completed action for this step — advance rather
      // than making the host find and click a separate Next.
      if (wasStep4) _wtNext();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Issue resolved. Alfred is back on autopilot.', style: context.onFillStyle),
          backgroundColor: context.palette.success,
        ),
      );
      return;
    }
    setState(() => _isResolving = true);
    try {
      await ApiClient.postJson(
        '/api/conversations/resolve',
        {'booking_id': widget.bookingId},
        bearer: Supabase.instance.client.auth.currentSession?.accessToken,
      );
      if (mounted) {
        setState(() {
          _mode = 'autopilot';
          _escalationReason = null;
          _requiresAttention = false;
        });
        // The __SYS_RESOLVED__ marker is now inserted by the backend itself
        // (routers/messages._resolve_conversation_core) so it also fires for
        // a Telegram-originated resolve — inserting it here too would leave a
        // duplicate marker for this (dashboard) path.
        widget.onResolved?.call();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Issue resolved. Alfred is back on autopilot.', style: context.onFillStyle),
              backgroundColor: context.palette.success,
            ),
          );
        }
      }
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.userMessage)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to resolve: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isResolving = false);
    }
  }

  Future<void> _archiveConversation() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.palette.surface,
        title: const Text('Archive conversation?'),
        content: Text(
          'The reservation may still be active. If the guest sends a new '
          'message, it will move back to Active Conversations.',
          style: GoogleFonts.manrope(fontSize: 13, color: context.palette.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (confirmed != true || _conversationId == null) return;
    try {
      await ApiClient.postJson(
        '/api/conversations/archive',
        {'conversation_id': _conversationId},
        bearer: Supabase.instance.client.auth.currentSession?.accessToken,
      );
      // Reuse the dashboard's optimistic-refresh callback so the archived
      // conversation drops off the active list immediately.
      widget.onResolved?.call();
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Conversation archived.')),
        );
      }
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.userMessage)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to archive: $e')),
        );
      }
    }
  }

  Future<void> _sendHostMessage({Map<String, dynamic>? retry}) async {
    final text =
        retry == null ? _hostController.text.trim() : retry['content'] as String;
    if (text.isEmpty || _isSending) return;
    // Walkthrough demo — simulate the send locally rather than hitting the
    // real endpoint. Gated on _wtStep alone — see _resolveIssue's comment.
    if (_wtStep != null) {
      _hostController.clear();
      setState(() {
        if (_wtStep == 4) _wtReplySent = true;
        _messages = [
          ..._messages,
          <String, dynamic>{
            'id': 'wt-demo-host-${DateTime.now().millisecondsSinceEpoch}',
            'sender_type': 'host',
            'content': text,
            'status': 'delivered',
            'created_at': DateTime.now().toIso8601String(),
          },
        ];
      });
      _scrollToBottom();
      return;
    }
    if (_conversationId == null) return;
    if (retry == null) _hostController.clear();

    // Kept outside _messages (which the stream replaces) until its row arrives.
    final bubble = retry ??
        <String, dynamic>{
          'sender_type': 'host',
          'content': text,
          'created_at': DateTime.now().toIso8601String(),
          '_before': {for (final m in _messages) m['id']},
        };
    setState(() {
      _isSending = true;
      bubble
        ..remove('_error')
        ..['status'] = 'sending';
      if (retry == null) _outbox.add(bubble);
    });
    _scrollToBottom();

    try {
      final result = await ApiClient.postJson(
        '/api/messages/host-send',
        {'conversation_id': _conversationId, 'message': text},
        bearer: Supabase.instance.client.auth.currentSession?.accessToken,
      );

      // WhatsApp — and only WhatsApp — refuses free-form messages more than 24h
      // after the guest's last one. The message IS saved (so the optimistic
      // bubble stays), but the guest has NOT received it. Saying nothing here
      // would let the host believe they had answered someone they hadn't.
      final delivery = result['delivery'] as String?;
      if (delivery != null && delivery.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(delivery, style: context.onFillStyle),
            duration: const Duration(seconds: 8),
            backgroundColor: context.palette.warning,
          ),
        );
      }
    } catch (_) {
      // The words stay on screen, say so, and offer a retry.
      bubble['_error'] = true;
    } finally {
      if (mounted) {
        setState(() {
          _isSending = false;
          bubble.remove('status');
        });
        // The retry line adds height under the last bubble.
        if (bubble['_error'] != null) _scrollToBottom();
      }
    }
  }

  Widget _wtHighlight({required GlobalKey key, required bool active, required Widget child}) {
    return WalkthroughHighlight(key: key, active: active, child: child);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final screenW = MediaQuery.of(context).size.width;
    final isMobile = screenW < 600;
    final insetPadding = isMobile
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 16)
        : const EdgeInsets.symmetric(horizontal: 24, vertical: 32);

    // The dialog is normally centered at up to 1320px wide, which leaves too
    // little side margin at common desktop widths to dock a 300px walkthrough
    // panel beside it without it running off-screen. While the walkthrough is
    // showing, shrink the card and pin it to the left instead of centering it,
    // guaranteeing real room on the right for the panel to dock into.
    final showWtPanel = _wtStep != null && screenW >= 1000;
    final card = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: showWtPanel ? (screenW - 360).clamp(600, 1320) : 1320,
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            decoration: BoxDecoration(
              color: palette.glassTintStrong,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: palette.glassBorderStrong),
            ),
            child: Column(
              children: [
                _buildDialogAppBar(isMobile),
                const Divider(height: 1),
                Expanded(child: _buildBody(isMobile)),
              ],
            ),
          ),
        ),
      ),
    );

    _ensureWtOverlayInserted();
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: insetPadding,
      alignment: showWtPanel ? Alignment.centerLeft : Alignment.center,
      child: CompositedTransformTarget(link: _wtDockLink, child: card),
    );
  }

  Widget _buildDialogAppBar(bool isMobile) {
    final palette = context.palette;
    final isEmergency = _escalationReason?.startsWith('emergency_') == true;
    final modeColor = _mode == 'intervene'
        ? palette.warning
        : (isEmergency
            ? palette.danger
            : (_escalationReason != null ? palette.warning : palette.primary));
    final modeLabel = _mode == 'intervene'
        ? 'Intervene'
        : (_escalationReason != null ? 'Needs Attention' : 'Autopilot');

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: _wtHighlight(
                  key: _wtHeaderKey,
                  active: _wtStep == 0,
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.propertyName.isEmpty ? 'Live Chat' : widget.propertyName,
                      style: GoogleFonts.marcellus(
                        fontSize: 17,
                        fontWeight: FontWeight.w400,
                        color: palette.primary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.person_outline_rounded,
                            size: 12, color: palette.textMuted),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            _guestName,
                            style: GoogleFonts.manrope(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: palette.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '· ${widget.bookingId}',
                            style: GoogleFonts.manrope(
                                fontSize: 11, color: palette.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                  ),
                ),
              ),
              // Phone: the Mode toggle right below already shows the mode, so the
              // pill gives its room to the property/guest name.
              if (!isMobile) _wtHighlight(
                key: _wtPillKey,
                active: _wtStep == 2 || _wtStep == 3,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: modeColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: modeColor.withValues(alpha: 0.45)),
                  ),
                  child: Text(
                    modeLabel,
                    style: GoogleFonts.manrope(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: modeColor,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              // On mobile the guest-link panel moves out of view (the conversation
              // takes the full width), so expose it from the app bar instead.
              if (isMobile && _guestChatUrl != null)
                IconButton(
                  icon: const Icon(Icons.link_rounded),
                  tooltip: 'Guest links',
                  onPressed: _showGuestLinkSheet,
                  color: palette.textMuted,
                ),
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: Icon(Icons.more_vert_rounded, color: palette.textMuted),
                color: palette.surface,
                onSelected: (v) {
                  if (v == 'archive') _archiveConversation();
                },
                itemBuilder: (_) => [
                  PopupMenuItem<String>(
                    value: 'archive',
                    child: Row(
                      children: [
                        Icon(Icons.archive_outlined,
                            size: 16, color: palette.textSecondary),
                        const SizedBox(width: 8),
                        const Text('Archive conversation'),
                      ],
                    ),
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
                onPressed: () {
                  // Previously only the tip panel's own close icon called
                  // _wtFinish() — dismissing via this main close button (the more
                  // obvious one) left the walkthrough unmarked, so it re-ran on
                  // the next guest link generated.
                  if (_wtStep != null) _wtFinish();
                  Navigator.of(context).pop();
                },
                color: palette.textMuted,
              ),
            ],
          ),
          // Third header line: the guest's stay (wraps on narrow widths).
          const SizedBox(height: 2),
          GuestStayPanel(
            bookingId: widget.bookingId,
            propertyId: widget.propertyId,
            compact: isMobile,
          ),
        ],
      ),
    );
  }

  /// Bottom sheet holding the guest-link panel — used on mobile, where the
  /// side panel is collapsed so the conversation can take the full width.
  void _showGuestLinkSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 8, bottom: 16),
          child: _buildGuestLinkSection(),
        ),
      ),
    );
  }

  /// The messages area (empty state or the scrolling bubble list). Extracted so
  /// the desktop two-pane layout and the mobile stacked layout share one source.
  List<Map<String, dynamic>> get _displayMessages => [..._messages, ..._outbox];

  Widget _buildMessagesList() {
    if (_displayMessages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.chat_bubble_outline_rounded,
                size: 40, color: context.palette.border),
            const SizedBox(height: 12),
            Text(
              'No messages yet.',
              style: GoogleFonts.manrope(
                  color: context.palette.textMuted, fontSize: 13),
            ),
          ],
        ),
      );
    }
    final states = _computeEscalationWindow();
    final isEmergency = _escalationReason?.startsWith('emergency_') == true;
    final messages = _displayMessages;
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(16),
      itemCount: messages.length,
      itemBuilder: (_, i) => _buildBubble(
        messages[i],
        escalationState: states[i],
        isEmergency: isEmergency,
      ),
    );
  }

  /// Mobile: conversation takes the full width; mode toggle + resolve/banner
  /// sit above it, the reply box below. Guest links live in a bottom sheet
  /// (app-bar link icon). Avoids the fixed 320px side panel crushing the chat.
  Widget _buildMobileBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildModeToggle(),
        if (_mode == 'intervene' && _isEscalated) _buildResolveButton(),
        if (_mode == 'autopilot' && _escalationReason != null)
          _buildUnresolvedBanner(),
        const Divider(height: 1),
        Expanded(child: _buildMessagesList()),
        if (_mode == 'intervene') _buildHostInput(),
      ],
    );
  }

  Widget _buildBody(bool isMobile) {
    if (isMobile) return _buildMobileBody();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: Column(
            children: [
              Container(
                width: double.infinity,
                color: context.palette.surfaceAlt,
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'Conversation',
                  style: GoogleFonts.manrope(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                      color: context.palette.textSecondary),
                  textAlign: TextAlign.center,
                ),
              ),
              const Divider(height: 1),
              Expanded(child: _buildMessagesList()),
              // The reply box lives under the conversation, never in the side
              // panel, so nothing in the panel can push it off-screen.
              if (_mode == 'intervene') _buildHostInput(),
            ],
          ),
        ),
        const VerticalDivider(width: 1, thickness: 1),
        SizedBox(
          width: 320,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _wtHighlight(
                  key: _wtLinksKey,
                  active: _wtStep == 1,
                  child: _buildGuestLinkSection(),
                ),
                _wtHighlight(
                  key: _wtModeKey,
                  active: _wtStep == 2 || _wtStep == 3,
                  child: _buildModeToggle(),
                ),
                if (_mode == 'intervene' && _isEscalated) _buildResolveButton(),
                if (_mode == 'autopilot' && _escalationReason != null)
                  _buildUnresolvedBanner(),
                if (_mode == 'autopilot')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: Text(
                      'Alfred is handling this conversation. Switch to Intervene to reply.',
                      style: GoogleFonts.manrope(
                        color: context.palette.textSecondary,
                        fontSize: 12,
                        height: 1.5,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGuestLinkSection() {
    if (_guestChatUrl == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Guest Chat Link',
                style: GoogleFonts.manrope(
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                    color: context.palette.textPrimary),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: context.palette.surfaceAlt,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: context.palette.border),
                ),
                child: Text(
                  _guestChatUrl!,
                  style: GoogleFonts.manrope(
                      fontSize: 11, color: context.palette.textSecondary),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _copiedLink ? null : _copyGuestLink,
                  icon: Icon(
                    _copiedLink
                        ? Icons.check_circle_outline_rounded
                        : Icons.copy_rounded,
                    size: 16,
                  ),
                  label: Text(_copiedLink ? 'Copied!' : 'Copy Guest Link'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _copiedLink
                        ? context.palette.success
                        : context.palette.primary,
                    side: BorderSide(
                        color: _copiedLink
                            ? context.palette.success
                            : context.palette.border),
                  ),
                ),
              ),
              if (_copiedLink) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle_rounded,
                        size: 12, color: context.palette.success),
                    const SizedBox(width: 4),
                    Text(
                      'Link copied to clipboard.',
                      style: GoogleFonts.manrope(
                          fontSize: 11, color: context.palette.success),
                    ),
                  ],
                ),
              ],
              // WhatsApp first — it is the primary channel for the MX/LATAM
              // beta, so it is the link a host should reach for by default.
              if (_whatsappUrl != null) ...[
                const SizedBox(height: 16),
                Text(
                  'Guest WhatsApp Link',
                  style: GoogleFonts.manrope(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                      color: context.palette.textPrimary),
                ),
                const SizedBox(height: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: context.palette.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: context.palette.border),
                  ),
                  child: Text(
                    _whatsappUrl!,
                    style: GoogleFonts.manrope(
                        fontSize: 11, color: context.palette.textSecondary),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 6),
                // The booking id travels inside the prefilled message, so a
                // guest who clears it arrives unrecognised. Alfred recovers by
                // asking them to reopen the link, but the host should know why.
                Text(
                  'Opens WhatsApp with a message ready to send. The guest must '
                  'send it as-is so Alfred can match their booking.',
                  style: GoogleFonts.manrope(
                      fontSize: 10, color: context.palette.textSecondary),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _copiedWa ? null : _copyWhatsappLink,
                    icon: Icon(
                      _copiedWa
                          ? Icons.check_circle_outline_rounded
                          : Icons.copy_rounded,
                      size: 16,
                    ),
                    label: Text(_copiedWa ? 'Copied!' : 'Copy WhatsApp Link'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _copiedWa
                          ? context.palette.success
                          : context.palette.primary,
                      side: BorderSide(
                          color: _copiedWa
                              ? context.palette.success
                              : context.palette.border),
                    ),
                  ),
                ),
              ],
              if (_telegramUrl != null) ...[
                const SizedBox(height: 16),
                Text(
                  'Guest Telegram Link',
                  style: GoogleFonts.manrope(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                      color: context.palette.textPrimary),
                ),
                const SizedBox(height: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: context.palette.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: context.palette.border),
                  ),
                  child: Text(
                    _telegramUrl!,
                    style: GoogleFonts.manrope(
                        fontSize: 11, color: context.palette.textSecondary),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _copiedTg ? null : _copyTelegramLink,
                    icon: Icon(
                      _copiedTg
                          ? Icons.check_circle_outline_rounded
                          : Icons.copy_rounded,
                      size: 16,
                    ),
                    label: Text(_copiedTg ? 'Copied!' : 'Copy Telegram Link'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _copiedTg
                          ? context.palette.success
                          : context.palette.primary,
                      side: BorderSide(
                          color: _copiedTg
                              ? context.palette.success
                              : context.palette.border),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 24),
      ],
    );
  }

  Widget _buildModeToggle() {
    final isAutopilot = _mode == 'autopilot';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mode',
            style: GoogleFonts.manrope(
                fontWeight: FontWeight.w600,
                fontSize: 12,
                color: context.palette.textPrimary),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: context.palette.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: context.palette.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _modeButton(
                    label: 'Autopilot',
                    active: isAutopilot,
                    activeColor: context.palette.primary,
                    onTap: isAutopilot
                        ? null
                        : () => _setMode('autopilot', announce: true),
                  ),
                ),
                Expanded(
                  child: _modeButton(
                    label: 'Intervene',
                    active: !isAutopilot,
                    activeColor: context.palette.warning,
                    onTap: !isAutopilot
                        ? null
                        : () => _setMode('intervene', announce: true),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeButton({
    required String label,
    required bool active,
    required Color activeColor,
    required VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        focusColor: activeColor.withValues(alpha: 0.15),
        hoverColor: activeColor.withValues(alpha: 0.08),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: active ? context.palette.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : [],
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: GoogleFonts.manrope(
              color: active ? activeColor : context.palette.textMuted,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }

  // Classifies each message as part of an active escalation, a resolved
  // escalation, or neither, so the bubble renderer can colour the WHOLE chain
  // (guest trigger → Alfred's escalation reply → host replies → guest
  // follow-ups → resolve) amber while active and green once resolved.
  //
  // The window closes on the `__SYS_RESOLVED__` marker — which is inserted last,
  // after the host's replies — NOT on the escalated reply's resolution_status
  // (that sits early in the chain and would wrongly exclude everything after it).
  List<_EscalationState> _computeEscalationWindow() {
    final messages = _displayMessages;
    final out =
        List<_EscalationState>.filled(messages.length, _EscalationState.none);
    bool inWindow = false;
    int windowStart = -1;
    for (int i = 0; i < messages.length; i++) {
      final m = messages[i];
      final content = m['content'];
      // Open at the escalation trigger: the guest message right before an
      // escalated reply, or the escalated reply itself. (A manual Intervene is
      // not an escalation, so it intentionally does not open a window.)
      if (!inWindow &&
          m['sender_type'] == 'guest' &&
          i + 1 < messages.length &&
          messages[i + 1]['is_escalated_interaction'] == true) {
        inWindow = true;
        windowStart = i;
      }
      if (!inWindow && m['is_escalated_interaction'] == true) {
        inWindow = true;
        windowStart = i;
      }
      if (inWindow) out[i] = _EscalationState.active;
      // Resolve marker → flip the ENTIRE span green and close the window.
      if (inWindow && content == ChatSystemMessages.resumeAfterResolve) {
        for (int j = windowStart; j <= i; j++) {
          out[j] = _EscalationState.resolved;
        }
        inWindow = false;
        windowStart = -1;
      } else if (inWindow && content == ChatSystemMessages.resume) {
        // Manual resume without a formal resolve: stop the window but leave the
        // span amber (unresolved) — nothing was actually resolved.
        inWindow = false;
        windowStart = -1;
      }
    }
    return out;
  }

  Widget _buildResolveButton() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SizedBox(
        width: double.infinity,
        child: _wtHighlight(
          key: _wtResolveKey,
          active: _wtStep == 4 && _wtReplySent,
          child: OutlinedButton.icon(
          onPressed: (_isResolving || (_wtStep == 4 && !_wtReplySent))
              ? null
              : _resolveIssue,
          icon: _isResolving
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.palette.textMuted,
                  ),
                )
              : const Icon(Icons.check_circle_outline_rounded, size: 18),
          label: Text(_isResolving ? 'Resolving…' : 'Mark Issue as Resolved'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          ),
        ),
      ),
    );
  }

  Widget _buildUnresolvedBanner() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: context.palette.alert(emergency: false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: context.palette.warning, size: 15),
              const SizedBox(width: 6),
              Text(
                'Open issue',
                style: GoogleFonts.manrope(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: context.palette.warning,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _escalationReason ??
                'Unresolved escalation. Alfred is active but this was not formally resolved.',
            style: GoogleFonts.manrope(
                fontSize: 11, color: context.palette.textPrimary),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _isResolving ? null : _resolveIssue,
              style: OutlinedButton.styleFrom(
                foregroundColor: context.palette.warning,
                side: BorderSide(color: context.palette.warning),
                padding: const EdgeInsets.symmetric(vertical: 6),
                textStyle: GoogleFonts.manrope(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
              child: _isResolving
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: context.palette.warning))
                  : const Text('Mark as Resolved'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBubble(
    Map<String, dynamic> msg, {
    required _EscalationState escalationState,
    required bool isEmergency,
  }) {
    final senderType = msg['sender_type'] as String;

    if (senderType == 'system') {
      final text = ChatSystemMessages.formatForHost(
        msg['content'] as String,
        guestName: _guestName,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: MessageText(
            text,
            style: GoogleFonts.manrope(
              fontSize: 11,
              color: context.palette.textMuted,
              fontStyle: FontStyle.italic,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final isGuest = senderType == 'guest';
    final messageType = msg['message_type'] as String? ?? 'text';
    if (messageType == 'image') {
      final publicUrl = Supabase.instance.client.storage
          .from('chat_media')
          .getPublicUrl(msg['media_url'] as String);
      return Align(
        alignment: isGuest ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          constraints: const BoxConstraints(maxWidth: 280),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              publicUrl,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: 200,
                height: 80,
                color: context.palette.surfaceAlt,
                child: Center(
                  child: Icon(Icons.broken_image_outlined,
                      color: context.palette.textMuted),
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (messageType == 'audio') {
      return _AudioBubble(
        storagePath: msg['media_url'] as String,
        isGuest: isGuest,
      );
    }
    final isHost = senderType == 'host';
    final isEscalated = msg['is_escalated_interaction'] == true;
    final usedLearned = msg['used_learned_knowledge'] == true;
    final isActive = escalationState == _EscalationState.active;
    final isResolved = escalationState == _EscalationState.resolved;

    Color bgColor;
    Color textColor = context.palette.textPrimary;
    BorderRadius radius;
    Border? border;
    List<BoxShadow>? glow;
    // Alfred's own and the host's own messages are solid; only they set it.
    var solid = false;

    if (isGuest) {
      if (isResolved) {
        bgColor = context.palette.successContainer;
        border = Border.all(color: context.palette.success, width: 1.5);
      } else if (isActive && isEmergency) {
        bgColor = context.palette.emergencyFill;
        border = Border.all(color: context.palette.danger, width: 1.5);
        glow = context.palette.glowEmergency;
      } else if (isActive) {
        bgColor = context.palette.needsYouFill;
        border = Border.all(color: context.palette.hand, width: 1.5);
        glow = context.palette.glowNeedsYou;
      } else {
        bgColor = context.palette.surface;
        border = Border.all(color: context.palette.border);
      }
      radius = const BorderRadius.only(
        topLeft: Radius.circular(14),
        topRight: Radius.circular(14),
        bottomLeft: Radius.circular(14),
        bottomRight: Radius.circular(3),
      );
    } else if (isHost) {
      radius = const BorderRadius.only(
        topLeft: Radius.circular(3),
        topRight: Radius.circular(14),
        bottomLeft: Radius.circular(14),
        bottomRight: Radius.circular(14),
      );
      // Host replies made during the intervention are part of the chain, so
      // they take the same amber (active) / green (resolved) treatment.
      if (isResolved) {
        bgColor = context.palette.successContainer;
        border = Border.all(color: context.palette.success, width: 1.5);
      } else if (isActive && isEmergency) {
        bgColor = context.palette.emergencyFill;
        border = Border.all(color: context.palette.danger, width: 1.5);
        glow = context.palette.glowEmergency;
      } else if (isActive) {
        bgColor = context.palette.needsYouFill;
        border = Border.all(color: context.palette.hand, width: 1.5);
        glow = context.palette.glowNeedsYou;
      } else {
        bgColor = context.palette.textPrimary;
        textColor = context.palette.background;
        solid = true;
      }
    } else if (isResolved) {
      bgColor = context.palette.successContainer;
      border = Border.all(color: context.palette.success, width: 1.5);
      radius = BorderRadius.circular(12);
    } else if (isEscalated && isEmergency) {
      bgColor = context.palette.emergencyFill;
      border = Border.all(color: context.palette.danger, width: 1.5);
      glow = context.palette.glowEmergency;
      radius = BorderRadius.circular(12);
    } else if (isEscalated) {
      bgColor = context.palette.needsYouFill;
      border = Border.all(color: context.palette.hand, width: 1.5);
      glow = context.palette.glowNeedsYou;
      radius = BorderRadius.circular(12);
    } else {
      bgColor = context.palette.brand;
      textColor = context.palette.onFill;
      solid = true;
      radius = const BorderRadius.only(
        topLeft: Radius.circular(3),
        topRight: Radius.circular(14),
        bottomLeft: Radius.circular(14),
        bottomRight: Radius.circular(14),
      );
    }

    final senderLabel = isGuest
        ? 'Guest'
        : isHost
            ? 'You'
            : isResolved
                ? 'Alfred — resolved'
                : isEscalated && isEmergency
                    ? 'Alfred — EMERGENCY 🚨'
                    : isEscalated
                        ? 'Alfred — needs attention'
                        : 'Alfred';

    final quiet = solid ? textColor.withValues(alpha: 0.8) : null;
    final senderColor = quiet ?? (isGuest
        ? (isResolved
            ? context.palette.success
            : isActive && isEmergency
                ? context.palette.danger
                : isActive
                    ? context.palette.warning
                    : context.palette.primary)
        : isHost
            ? context.palette.textSecondary
            : isResolved
                ? context.palette.success
                : isEscalated && isEmergency
                    ? context.palette.danger
                    : isEscalated
                        ? context.palette.warning
                        : context.palette.textMuted);

    final isSending = msg['status'] == 'sending';
    final failed = msg['_error'] != null;
    final ts = parseTime(msg['created_at']);
    final bubble = Align(
      alignment: isGuest ? Alignment.centerRight : Alignment.centerLeft,
      child: Opacity(
        opacity: isSending || failed ? 0.6 : 1.0,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
          constraints: const BoxConstraints(maxWidth: 420),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: radius,
            border: border,
            boxShadow: glow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                senderLabel,
                style: GoogleFonts.manrope(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: senderColor,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 3),
              MessageText(
                msg['content'] as String,
                style: GoogleFonts.manrope(fontSize: 13, color: textColor, height: 1.5),
              ),
              if (!isGuest && !isHost && usedLearned) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: context.palette.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: context.palette.accent.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bolt_rounded,
                          size: 11, color: context.palette.accent),
                      const SizedBox(width: 4),
                      Text(
                        'Resolved via automated learning',
                        style: GoogleFonts.manrope(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: context.palette.accent,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                isSending ? 'Sending…' : (ts != null ? relativeTime(ts) : ''),
                style: GoogleFonts.manrope(
                  fontSize: 10,
                  color: quiet ?? context.palette.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!failed) return bubble;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        bubble,
        RetryLine(
          label: 'Not sent · Tap to retry',
          onPressed: _isSending ? null : () => _sendHostMessage(retry: msg),
        ),
      ],
    );
  }

  Widget _buildHostInput() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _hostController,
              decoration: InputDecoration(
                hintText: 'Reply to guest…',
                hintStyle: GoogleFonts.manrope(
                    fontSize: 13, color: context.palette.textMuted),
                filled: true,
                fillColor: context.palette.surfaceAlt,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide(color: context.palette.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide(color: context.palette.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide:
                      BorderSide(color: context.palette.primary, width: 1.5),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
              ),
              style: GoogleFonts.manrope(fontSize: 13),
              onSubmitted: (_) => _sendHostMessage(),
              textInputAction: TextInputAction.send,
            ),
          ),
          const SizedBox(width: 8),
          WalkthroughHighlight(
            key: _wtSendKey,
            active: _wtStep == 4 && !_wtReplySent,
            borderRadius: 22,
            padding: 2,
            child: IconButton(
              onPressed: _isSending ? null : _sendHostMessage,
              icon: const Icon(Icons.send_rounded, size: 18),
              style: IconButton.styleFrom(
                backgroundColor: context.palette.brand,
                foregroundColor: context.palette.onFill,
                disabledBackgroundColor: context.palette.border,
                disabledForegroundColor: context.palette.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Copy + behaviour for one of chat_live_dialog's 7 internal walkthrough
/// steps (displayed as "3 of 9" .. "9 of 9" — see _wtStepInfo).
class _WtStepInfo {
  final String title;
  final InlineSpan body;
  final VoidCallback? onEnter;
  final bool hasBack;
  final bool isLast;

  const _WtStepInfo(
    this.title,
    this.body, {
    this.onEnter,
    this.hasBack = true,
    this.isLast = false,
  });
}

class _AudioBubble extends StatefulWidget {
  final String storagePath;
  final bool isGuest;
  const _AudioBubble({required this.storagePath, required this.isGuest});

  @override
  State<_AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends State<_AudioBubble> {
  late final AudioPlayer _player;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    _player = AudioPlayer();
    _player.onPlayerStateChanged.listen((state) {
      if (mounted) setState(() => _playing = state == PlayerState.playing);
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_playing) {
      await _player.pause();
    } else {
      final url = Supabase.instance.client.storage
          .from('chat_media')
          .getPublicUrl(widget.storagePath);
      await _player.play(UrlSource(url));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: widget.isGuest ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: widget.isGuest
              ? context.palette.primaryContainer
              : context.palette.surfaceAlt,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.palette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              onPressed: _togglePlay,
              icon: Icon(
                _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 22,
              ),
              tooltip: _playing ? 'Pause' : 'Play',
              color: context.palette.primary,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            ),
            const SizedBox(width: 6),
            Text(
              'Voice message',
              style: GoogleFonts.manrope(
                  fontSize: 13, color: context.palette.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}
