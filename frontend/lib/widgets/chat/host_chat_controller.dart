import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/api_client.dart';
import '../../utils/chat_system_messages.dart';
import '../chat_text.dart';
import '../guest_stay_panel.dart';
import 'chat_drafts.dart';

enum ChatLoad { loading, ready, noAccess, failed }

/// One host chat: what is loaded and watched, and everything the host can do to
/// it. The chat window, the Chats pane and /chat-live all use this one, so they
/// cannot drift apart again.
class HostChatController extends ChangeNotifier {
  HostChatController({
    required this.bookingId,
    required this.propertyId,
    this.onResolved,
  })  : draft = ChatDrafts.of(
            Supabase.instance.client.auth.currentUser?.id ?? '', bookingId),
        stay = GuestStay(bookingId, propertyId) {
    input.text = draft.text;
    input.addListener(_keepDraft);
    draft.addListener(notifyListeners);
  }

  final String bookingId;
  final String propertyId;

  /// Resolve and archive call this, so the dashboard refreshes at once.
  final VoidCallback? onResolved;

  final ChatDraft draft;
  final GuestStay stay;
  final input = TextEditingController();

  ChatLoad load = ChatLoad.loading;
  String guestName = '';
  String? guestChatUrl;
  String? conversationId;
  List<Map<String, dynamic>> messages = [];
  String mode = 'autopilot';
  String? escalationReason;
  bool requiresAttention = false;
  bool archived = false;
  bool switching = false;

  /// A send is taking the chat over: the words in the box are already on their
  /// way, so the box holds them until the bubble is queued.
  bool takingOver = false;
  bool resolving = false;

  /// Realtime reported an error and nothing has arrived since.
  bool stale = false;

  /// The host took the chat by sending: the view offers the way back.
  bool tookOver = false;

  StreamSubscription<List<Map<String, dynamic>>>? _messagesSub;
  StreamSubscription<List<Map<String, dynamic>>>? _conversationSub;
  bool _disposed = false;

  // A chat is "escalated" only when the backend flagged it. A manual switch to
  // "I answer" sets neither, so no Resolve button for that.
  bool get isEscalated => requiresAttention || escalationReason != null;
  bool get isSending => draft.outbox.any((b) => b['status'] == 'sending');
  List<Map<String, dynamic>> get display =>
      [...messages, ..._demoMessages, if (!demo) ...draft.outbox];

  SupabaseClient get _db => Supabase.instance.client;
  String? get _token => _db.auth.currentSession?.accessToken;
  static const _wait = Duration(seconds: 15);

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _messagesSub?.cancel();
    _conversationSub?.cancel();
    draft.removeListener(notifyListeners);
    input.dispose();
    stay.dispose();
    super.dispose();
  }

  void _keepDraft() {
    if (!demo) draft.text = input.text;
  }

  Future<void> start() async {
    load = ChatLoad.loading;
    notifyListeners();
    try {
      // RLS returns the guest only to the property's owner, so no row means
      // "not yours (or gone)", never an empty chat.
      final guest = await _db
          .from('guests')
          .select('guest_chat_url, name')
          .eq('booking_id', bookingId)
          .maybeSingle()
          .timeout(_wait);
      if (_disposed) return;
      if (guest == null) {
        load = ChatLoad.noAccess;
        notifyListeners();
        return;
      }
      // Read once, so the switch and Archive work before realtime first speaks.
      final row = await _db
          .from('conversations')
          .select('id, mode, escalation_reason, requires_attention, archived_at')
          .eq('booking_id', bookingId)
          .maybeSingle()
          .timeout(_wait);
      if (_disposed) return;
      guestChatUrl = guest['guest_chat_url'] as String?;
      guestName = (guest['name'] as String?) ?? '';
      if (row != null) {
        _read(row);
        conversationId ??= row['id'] as String?;
      }
      load = ChatLoad.ready;
      notifyListeners();
      if (conversationId != null) _watchMessages();
      _watchConversation();
      unawaited(stay.load());
    } catch (_) {
      load = ChatLoad.failed;
      notifyListeners();
    }
  }

  void _read(Map<String, dynamic> row) {
    archived = row['archived_at'] != null;
    // The walkthrough's staged escalation is not in the database.
    if (_demoEscalated) return;
    mode = row['mode'] as String? ?? 'autopilot';
    escalationReason = row['escalation_reason'] as String?;
    requiresAttention = row['requires_attention'] == true;
    if (mode != 'intervene') tookOver = false;
  }

  /// Watches both streams again (the "Not updating" line's button).
  void reconnect() {
    stale = false;
    notifyListeners();
    if (conversationId != null) _watchMessages();
    _watchConversation();
  }

  void _lost(Object _) {
    stale = true;
    notifyListeners();
  }

  void _watchConversation() {
    _conversationSub?.cancel();
    _conversationSub = _db
        .from('conversations')
        .stream(primaryKey: ['id'])
        .eq('booking_id', bookingId)
        .listen((rows) {
          if (_disposed || rows.isEmpty) return;
          stale = false;
          _read(rows.first);
          if (conversationId == null) {
            conversationId = rows.first['id'] as String;
            _watchMessages();
          }
          notifyListeners();
        }, onError: _lost);
  }

  void _watchMessages() {
    _messagesSub?.cancel();
    _messagesSub = _db
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('conversation_id', conversationId!)
        .order('created_at', ascending: true)
        .listen((rows) {
          if (_disposed) return;
          stale = false;
          messages = List.of(rows);
          pruneSent(draft.outbox, rows, 'host');
          notifyListeners();
          // An escalation can land while the chat is open, and the
          // conversations event can lag or drop: the messages say so too.
          final open = rows.any((m) =>
              m['is_escalated_interaction'] == true &&
              m['resolution_status'] == null);
          if (open && !isEscalated) unawaited(_refreshFlags());
        }, onError: _lost);
  }

  Future<void> _refreshFlags() async {
    try {
      final row = await _db
          .from('conversations')
          .select('mode, escalation_reason, requires_attention, archived_at')
          .eq('id', conversationId!)
          .maybeSingle();
      if (_disposed || row == null) return;
      _read(row);
      notifyListeners();
    } catch (_) {}
  }

  /// False = not switched (the old mode stays on screen).
  Future<bool> setMode(String next) async {
    if (conversationId == null || switching) return false;
    switching = true;
    notifyListeners();
    try {
      await _db
          .from('conversations')
          .update({'mode': next})
          .eq('id', conversationId!)
          .timeout(_wait);
    } catch (_) {
      switching = false;
      notifyListeners();
      return false;
    }
    mode = next;
    if (next != 'intervene') tookOver = false;
    notifyListeners();
    // Markers, not words: each viewer renders their own side. Both steps are
    // best-effort, the mode is already saved.
    try {
      await _db.from('messages').insert(<String, dynamic>{
        'conversation_id': conversationId,
        'sender_type': 'system',
        'content': next == 'intervene'
            ? ChatSystemMessages.intervene
            : ChatSystemMessages.resume,
        'status': 'delivered',
      }).timeout(_wait);
    } catch (_) {}
    try {
      // Tells a Telegram or WhatsApp guest who is answering now.
      await ApiClient.postJson(
        '/api/conversations/announce-transition',
        {
          'conversation_id': conversationId,
          'kind': next == 'intervene' ? 'intervene' : 'resume',
        },
        bearer: _token,
        timeout: const Duration(seconds: 8),
        retryOnDrop: false,
      );
    } catch (_) {}
    switching = false;
    notifyListeners();
    return true;
  }

  /// Sending while Sebastian answers takes the chat first. False = could not.
  Future<bool> takeOver() async {
    if (demo) {
      mode = 'intervene';
      return true;
    }
    if (mode == 'intervene') return true;
    takingOver = true;
    final ok = await setMode('intervene');
    takingOver = false;
    if (ok) tookOver = true;
    notifyListeners();
    return ok;
  }

  /// Sends [text], or resends a failed bubble. The bubble is queued (and the
  /// box emptied) before the first wait, and lives in the draft until its saved
  /// row arrives. A dropped connection is never retried on its own: the guest
  /// could get the message twice.
  Future<void> post(String text, {Map<String, dynamic>? retry}) async {
    if (demo) {
      demoReplied = true;
      input.clear();
      _demo('host', text);
      notifyListeners();
      return;
    }
    if (conversationId == null) return;
    final bubble = retry ??
        <String, dynamic>{
          'sender_type': 'host',
          'content': text,
          'created_at': DateTime.now().toIso8601String(),
          '_before': {for (final m in messages) m['id']},
        };
    bubble
      ..remove('_error')
      ..['status'] = 'sending';
    if (retry == null) {
      draft.outbox.add(bubble);
      // The chat may have been closed while the take-over was saving.
      if (!_disposed) input.clear();
      draft.text = '';
    }
    draft.warning = null;
    draft.changed();
    try {
      final result = await ApiClient.postJson(
        '/api/messages/host-send',
        {'conversation_id': conversationId, 'message': text},
        bearer: _token,
        retryOnDrop: false,
      );
      // WhatsApp refuses free messages 24 h after the guest's last one: the
      // message is saved but the guest has not got it.
      final delivery = result['delivery'] as String?;
      if (delivery != null && delivery.isNotEmpty) draft.warning = delivery;
    } catch (_) {
      bubble['_error'] = true;
    } finally {
      bubble.remove('status');
      draft.changed();
    }
  }

  /// Null = resolved; otherwise what to tell the host ('' = no detail).
  Future<String?> resolve() async {
    if (resolving) return '';
    resolving = true;
    notifyListeners();
    try {
      if (demo) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        _demo('system', ChatSystemMessages.resumeAfterResolve);
      } else {
        // The backend writes the "resolved" line itself (it also does for a
        // resolve from Telegram).
        await ApiClient.postJson(
          '/api/conversations/resolve',
          {'booking_id': bookingId},
          bearer: _token,
        );
      }
      mode = 'autopilot';
      escalationReason = null;
      requiresAttention = false;
      tookOver = false;
      _demoEscalated = false;
      if (!demo) onResolved?.call();
      return null;
    } on ApiException catch (e) {
      return e.userMessage;
    } catch (_) {
      return '';
    } finally {
      resolving = false;
      notifyListeners();
    }
  }

  /// Null = archived.
  Future<String?> archive() async {
    if (conversationId == null) return '';
    try {
      await ApiClient.archiveConversation(conversationId!, bearer: _token);
      onResolved?.call();
      return null;
    } on ApiException catch (e) {
      return e.userMessage;
    } catch (_) {
      return '';
    }
  }

  // ── The walkthrough's local demo (nothing is written) ────────────────────
  // No real guest has written at that point, so the escalation, the reply and
  // the resolve are staged here.
  bool demo = false;
  bool demoReplied = false;
  bool _demoEscalated = false;
  final List<Map<String, dynamic>> _demoMessages = [];

  void _demo(String sender, String content, {bool escalated = false}) {
    _demoMessages.add({
      'id': 'wt-demo-${_demoMessages.length}',
      'sender_type': sender,
      'content': content,
      'status': 'delivered',
      'created_at': DateTime.now().toIso8601String(),
      if (escalated) 'is_escalated_interaction': true,
    });
  }

  void demoEscalate(
      {required String question,
      required String answer,
      required String reason}) {
    if (_demoEscalated || _demoMessages.isNotEmpty) return;
    _demoEscalated = true;
    mode = 'intervene';
    escalationReason = reason;
    requiresAttention = true;
    _demo('guest', question);
    _demo('ai', answer, escalated: true);
    notifyListeners();
  }

  /// Back from the "escalated" step: as it was before it.
  void demoUndo() {
    _demoEscalated = false;
    _demoMessages.clear();
    mode = 'autopilot';
    escalationReason = null;
    requiresAttention = false;
    notifyListeners();
  }

  /// The walkthrough ended: the staged messages go, the box gets back what the
  /// host had typed, and the chat's real mode is read again.
  void demoEnd() {
    demo = false;
    demoUndo();
    input.text = draft.text;
    if (conversationId != null) unawaited(_refreshFlags());
  }
}
