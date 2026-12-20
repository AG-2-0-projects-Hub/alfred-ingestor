import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:audioplayers/audioplayers.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/relative_time.dart';
import '../utils/chat_system_messages.dart';
import '../widgets/aurora_background.dart';
import '../widgets/chat_text.dart';
import '../widgets/guest_links.dart';
import '../widgets/guest_stay_panel.dart';
import '../widgets/open_issue_box.dart';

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
  String? _conversationId;
  String? _guestChatUrl;
  String _guestName = 'the guest';
  String? _propertyName;
  bool _loading = true;
  bool _noAccess = false;
  bool _loadFailed = false;
  List<Map<String, dynamic>> _messages = [];
  // The host's replies the server has not confirmed yet: sending, or failed.
  final List<Map<String, dynamic>> _outbox = [];
  String _mode = 'autopilot';
  String? _escalationReason;
  bool _isSending = false;
  bool _isResolving = false;
  final _hostController = TextEditingController();
  final _scrollController = ScrollController();
  StreamSubscription<List<Map<String, dynamic>>>? _subscription;
  StreamSubscription<List<Map<String, dynamic>>>? _convSubscription;

  @override
  void initState() {
    super.initState();
    _loadConversation();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _convSubscription?.cancel();
    _hostController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadConversation() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      // Guest row: chat URL + name. Host name isn't loaded — host system
      // messages are rendered with the guest's name; the host already knows
      // who they are. RLS only returns this row to the property's owner, so a
      // null here means "not yours (or doesn't exist)" — never render the
      // empty Autopilot defaults for that: the alert email links here during
      // real emergencies.
      final guest = await Supabase.instance.client
          .from('guests')
          .select('guest_chat_url, name')
          .eq('booking_id', widget.bookingId)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));

      if (!mounted) return;
      setState(() {
        _loading = false;
        _noAccess = guest == null;
        _guestChatUrl = guest?['guest_chat_url'] as String?;
        final gn = guest?['name'] as String?;
        if (gn != null && gn.isNotEmpty) _guestName = gn;
      });
      if (guest != null) {
        _watchConversation();
        _loadPropertyName();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  // Header title only; "Live Chat" stays if this fails.
  Future<void> _loadPropertyName() async {
    try {
      final row = await Supabase.instance.client
          .from('properties')
          .select('name')
          .eq('id', widget.propertyId)
          .maybeSingle();
      final n = row?['name'] as String?;
      if (mounted && n != null && n.isNotEmpty) {
        setState(() => _propertyName = n);
      }
    } catch (_) {}
  }

  // Shown instead of the live-chat layout while loading, when the viewer can't
  // read this booking, or when the load itself failed.
  Widget _buildBlocked() {
    final p = context.palette;
    final Widget content;
    if (_loading) {
      content = const CircularProgressIndicator();
    } else {
      final failed = _loadFailed;
      content = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(failed ? Icons.cloud_off_rounded : Icons.lock_outline_rounded,
                size: 40, color: p.textMuted),
            const SizedBox(height: 16),
            Text(
              failed
                  ? "Couldn't load this conversation."
                  : "You don't have access to this conversation.",
              textAlign: TextAlign.center,
              style: GoogleFonts.manrope(
                  fontWeight: FontWeight.w600, fontSize: 16, color: p.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              failed
                  ? 'Check your connection and try again.'
                  : "Are you signed in as this property's host?",
              textAlign: TextAlign.center,
              style: GoogleFonts.manrope(fontSize: 13, color: p.textSecondary),
            ),
            const SizedBox(height: 20),
            if (failed)
              ElevatedButton(
                onPressed: _loadConversation,
                child: const Text('Try again'),
              )
            else
              ElevatedButton(
                onPressed: () => Navigator.of(context)
                    .pushNamedAndRemoveUntil('/dashboard', (_) => false),
                child: const Text('Back to dashboard'),
              ),
          ],
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AuroraBackground(intensity: 0.45, child: Center(child: content)),
    );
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
          });
          if (_conversationId == null) {
            setState(() => _conversationId = rowId);
            _subscribeToMessages(rowId);
          }
        });
  }

  Future<void> _insertSystemMessage(String content) async {
    if (_conversationId == null) return;
    await Supabase.instance.client.from('messages').insert({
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
              _messages = data;
              pruneSent(_outbox, data, 'host');
            });
            _scrollToBottom();
            // Auto-switch to intervene when an escalated AI message arrives
            if (_mode == 'autopilot' &&
                data.isNotEmpty &&
                data.last['is_escalated_interaction'] == true) {
              _setMode('intervene');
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

  Future<void> _setMode(String mode) async {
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
  }

  // Targeted single-row refresh used when the conversations stream may have
  // missed an update (e.g. after a backgrounded tab, or a new escalation
  // arriving right after a resolve). Cheap — fetches just the row we need.
  Future<void> _refreshEscalationReason() async {
    if (_conversationId == null) return;
    final row = await Supabase.instance.client
        .from('conversations')
        .select('escalation_reason')
        .eq('id', _conversationId!)
        .maybeSingle();
    if (!mounted || row == null) return;
    final reason = row['escalation_reason'] as String?;
    if (_escalationReason != reason) {
      setState(() => _escalationReason = reason);
    }
  }

  Future<void> _resolveIssue() async {
    if (_isResolving) return;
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
        });
        // The __SYS_RESOLVED__ marker is now inserted by the backend itself
        // (routers/messages._resolve_conversation_core) so it also fires for
        // a Telegram-originated resolve — inserting it here too would leave a
        // duplicate marker for this (dashboard) path.
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Issue resolved. Sebastian is back on autopilot.', style: context.onFillStyle),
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

  Future<void> _sendHostMessage({Map<String, dynamic>? retry}) async {
    final text =
        retry == null ? _hostController.text.trim() : retry['content'] as String;
    if (text.isEmpty || _conversationId == null || _isSending) return;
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
      await ApiClient.postJson(
        '/api/messages/host-send',
        {'conversation_id': _conversationId, 'message': text},
        bearer: Supabase.instance.client.auth.currentSession?.accessToken,
      );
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

  @override
  Widget build(BuildContext context) {
    if (_loading || _noAccess || _loadFailed) return _buildBlocked();
    final p = context.palette;
    final narrow = MediaQuery.of(context).size.width < 600;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: AppBar(
              backgroundColor: p.glassTint,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              // The way back to the dashboard: the word and mark where there
              // is room, the mark alone on a phone.
              automaticallyImplyLeading: false,
              leadingWidth: narrow ? 60 : 132,
              leading: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _BackToDashboardLogo(withWord: !narrow),
                ),
              ),
              // Guest first, then one quiet line: property · the stay's dates.
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // container: the dates below are their own button; without
                  // these the app bar's title would stop reading the names.
                  Semantics(
                    container: true,
                    child: Text(
                      _guestName,
                      style: GoogleFonts.marcellus(
                          fontWeight: FontWeight.w400,
                          fontSize: 18,
                          color: p.textPrimary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Row(
                    children: [
                      Flexible(
                        child: Semantics(
                          container: true,
                          child: Text(
                            _propertyName ?? 'Live Chat',
                            style: GoogleFonts.manrope(
                                fontSize: 12, color: p.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      GuestStayPanel(
                        bookingId: widget.bookingId,
                        propertyId: widget.propertyId,
                      ),
                    ],
                  ),
                ],
              ),
              actions: [
                // On a phone the guest links move into a bottom sheet so the
                // conversation can take the full width.
                if (narrow && _guestChatUrl != null)
                  IconButton(
                    icon: const Icon(Icons.link_rounded),
                    tooltip: 'Guest links',
                    onPressed: _showGuestLinkSheet,
                    color: p.textMuted,
                  ),
              ],
            ),
          ),
        ),
      ),
      body: AuroraBackground(
        intensity: 0.45,
        child: Padding(
          padding: const EdgeInsets.only(top: kToolbarHeight),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Divider(height: 1),
              Expanded(child: narrow ? _buildNarrowBody() : _buildWideBody()),
            ],
          ),
        ),
      ),
    );
  }

  /// Phone: conversation full width; mode + open-issue box above it, reply box below.
  Widget _buildNarrowBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        _buildModeToggle(),
        if (_escalationReason != null) _buildOpenIssue(),
        const Divider(height: 1),
        Expanded(child: _buildMessagesList()),
        if (_mode == 'intervene') _buildHostInput(),
      ],
    );
  }

  /// Desktop: conversation + reply box on the left, a scrolling control panel
  /// on the right (nothing in it can push the reply box off-screen).
  Widget _buildWideBody() {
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
                _buildGuestLinkSection(),
                _buildModeToggle(),
                if (_escalationReason != null) _buildOpenIssue(),
                if (_mode == 'autopilot')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: Text(
                      'Sebastian is handling this conversation. Switch to Intervene to reply.',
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

  List<Map<String, dynamic>> get _displayMessages => [..._messages, ..._outbox];

  Widget _buildMessagesList() {
    final messages = _displayMessages;
    if (messages.isEmpty) {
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
    final states = ChatSystemMessages.escalationStates(_displayMessages);
    final isEmergency = _escalationReason?.startsWith('emergency_') == true;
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

  Widget _buildGuestLinkSection() {
    if (_guestChatUrl == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: GuestLinks(
            webUrl: _guestChatUrl,
            whatsappUrl: whatsappLinkFor(widget.bookingId),
            telegramUrl: telegramLinkFor(widget.bookingId),
          ),
        ),
        const Divider(height: 24),
      ],
    );
  }

  Widget _buildModeToggle() {
    final isAutopilot = _mode == 'autopilot';
    final phone = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      // Phone: less air under the switch, so the messages keep the room.
      padding: EdgeInsets.fromLTRB(16, 0, 16, phone ? 8 : 16),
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
                    onTap: isAutopilot ? null : () => _setMode('autopilot'),
                  ),
                ),
                Expanded(
                  child: _modeButton(
                    label: 'Intervene',
                    active: !isAutopilot,
                    activeColor: context.palette.warning,
                    onTap: !isAutopilot ? null : () => _setMode('intervene'),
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

  // The open-issue box: why it needs the host, in plain words, and the one way
  // out (shared with the popup). Shown while an issue is open, in either mode.
  Widget _buildOpenIssue() {
    return Padding(
      padding: EdgeInsets.fromLTRB(
          16, 0, 16, MediaQuery.sizeOf(context).width < 600 ? 8 : 16),
      child: OpenIssueBox(
        reason: _escalationReason,
        hostLive: _mode == 'intervene',
        resolving: _isResolving,
        onResolve: _isResolving ? null : _resolveIssue,
      ),
    );
  }

  Widget _buildBubble(
    Map<String, dynamic> msg, {
    required EscalationState escalationState,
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
                  child: Icon(Icons.broken_image_outlined, color: context.palette.textMuted),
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
    final isActive = escalationState == EscalationState.active;
    final isResolved = escalationState == EscalationState.resolved;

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
      bgColor = context.palette.hostBubble;
      textColor = context.palette.onHostBubble;
      // Daylight: a soft tint needs its hairline; Midnight's solid pearl none.
      if (context.palette.hostBubbleEdge.a > 0) {
        border = Border.all(color: context.palette.hostBubbleEdge);
      }
      solid = true;
      radius = const BorderRadius.only(
        topLeft: Radius.circular(3),
        topRight: Radius.circular(14),
        bottomLeft: Radius.circular(14),
        bottomRight: Radius.circular(14),
      );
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
                ? 'Sebastian — resolved'
                : isEscalated && isEmergency
                    ? 'Sebastian — EMERGENCY 🚨'
                    : isEscalated
                        ? 'Sebastian — needs attention'
                        : 'Sebastian';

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
                      Icon(Icons.bolt_rounded, size: 11, color: context.palette.accent),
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
                isSending ? 'Sending…' : (ts != null
                    ? relativeTime(ts, AppLocalizations.of(context))
                    : ''),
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
          IconButton(
            onPressed: _isSending ? null : _sendHostMessage,
            icon: Icon(Icons.send_rounded, size: 18),
            style: IconButton.styleFrom(
              // The one next step while the host has the chat: gold.
              backgroundColor: context.palette.hand,
              foregroundColor: context.palette.onHand,
              disabledBackgroundColor: context.palette.border,
              disabledForegroundColor: context.palette.textMuted,
            ),
          ),
        ],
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
      label: 'Back to dashboard',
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
          color: widget.isGuest ? context.palette.primaryContainer : context.palette.surfaceAlt,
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
              style: GoogleFonts.manrope(fontSize: 13, color: context.palette.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}
