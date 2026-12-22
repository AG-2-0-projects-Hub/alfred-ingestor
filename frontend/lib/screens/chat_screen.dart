import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:web/web.dart' as web;
// Guest voice recording uses the browser's native MediaRecorder (see the voice
// section below), not the `record` package — its web resampler truncated audio.
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../services/locale_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/aurora_background.dart';
import '../widgets/chat_text.dart';
import '../widgets/guest/guest_parts.dart';
import '../utils/chat_system_messages.dart';

/// What the guest gets. Never an empty chat until the chat has actually opened.
enum _ChatStatus { opening, open, brokenLink, couldNotOpen, closed }

class ChatScreen extends StatefulWidget {
  final String bookingId;
  const ChatScreen({super.key, required this.bookingId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  String? _conversationId;
  String? _propertyName;
  String _hostName = '';
  String _mode = 'autopilot';
  List<Map<String, dynamic>> _messages = [];
  // Guest messages shown instantly on send, before the realtime stream
  // delivers the persisted row (which then prunes them).
  final List<Map<String, dynamic>> _optimistic = [];
  bool _isWaiting = false;
  bool _isRecording = false;
  _ChatStatus _status = _ChatStatus.opening;
  bool _rateLimited = false;
  // Why the held voice note did not go out; null when it simply isn't sent yet.
  String? _voiceError;
  // Guest Supabase client — scoped to this booking's JWT; separate from the
  // global singleton so the host's auth session is never affected.
  SupabaseClient? _guestClient;
  // JWT state — fetched from /api/guest-token on init and re-fetched on expiry.
  String? _guestToken;
  int _guestTokenExpiry = 0; // unix seconds
  // Voice recording uses the browser's NATIVE MediaRecorder, not the `record`
  // package. record_web routes audio through an AudioWorklet + a hand-rolled JS
  // resampler that drops samples (badly on mobile Safari) — two attempts to tame
  // it still lost ~10% on desktop and ~40% on a phone. MediaRecorder captures
  // losslessly on every browser; we convert its output to WAV with the browser's
  // own decoder (see _finalizeRecording), which is the only format Gemini reads.
  web.MediaRecorder? _mediaRecorder;
  web.MediaStream? _micStream;
  final List<web.Blob> _recordChunks = [];
  Timer? _recordTimer;
  int _recordSeconds = 0;
  bool _processingVoice = false;
  /// A finished, WAV-encoded take held for review. Non-null == "recorded, not
  /// yet sent".
  Uint8List? _pendingVoiceWav;
  final _controller = TextEditingController();
  final _inputFocus = FocusNode();

  /// The `chat_media` bucket rejects anything larger with a 413. Check it here
  /// so the guest gets "that photo is too big" instead of a raw StorageException.
  static const int _maxMediaBytes = 10 * 1024 * 1024;

  /// Hard cap on a voice note. Also keeps us clear of [_maxMediaBytes]: at
  /// 48kHz mono 16-bit (see [_startRecording]) WAV runs ~96 KB/s, so 60s is
  /// ~5.8 MB. The old 44.1kHz *stereo* default was ~176 KB/s — a full minute
  /// came to ~10.6 MB and was rejected *after* the guest had recorded it.
  static const int _maxRecordSeconds = 60;

  static String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  static String _clock(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  final _scrollController = ScrollController();
  StreamSubscription<List<Map<String, dynamic>>>? _subscription;
  StreamSubscription<List<Map<String, dynamic>>>? _convSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _modeSubscription;

  // Returns the current guest JWT, refreshing it if it has expired or is
  // within 5 minutes of expiry. Called by the SupabaseClient accessToken getter.
  Future<String> _getOrRefreshToken() async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (_guestToken != null && _guestTokenExpiry - now > 300) {
      return _guestToken!;
    }
    try {
      final data = await ApiClient.postJson(
        '/api/guest-token',
        {'booking_id': widget.bookingId},
        timeout: const Duration(seconds: 20),
      );
      _guestToken = data['access_token'] as String;
      _guestTokenExpiry = now + (data['expires_in'] as int? ?? 86400);
      // Header identity is resolved server-side — RLS blocks the anon guest
      // from reading the properties table, so it comes back with the token.
      final pn = (data['property_name'] as String?)?.trim();
      final hn = (data['host_name'] as String?)?.trim();
      // The guest's language: the whole page follows it, system lines included,
      // rather than dropping a line of English into a Spanish conversation.
      final lang = (data['language'] as String?)?.trim();
      localeController.setGuestLanguage(lang);
      if (mounted &&
          ((pn != null && pn.isNotEmpty) || (hn != null && hn.isNotEmpty))) {
        setState(() {
          if (pn != null && pn.isNotEmpty) _propertyName = pn;
          if (hn != null && hn.isNotEmpty) _hostName = hn;
        });
      }
      // Keep the realtime socket's auth in sync on refresh so RLS keeps
      // letting the live messages stream through (first authed in bootstrap).
      _guestClient?.realtime.setAuth(_guestToken);
    } on ConversationClosedException {
      // Property deleted — never fall back to a stale token; let the caller
      // flip the UI into the terminal closed state.
      rethrow;
    } catch (_) {
      // If the refresh fails (no network, server down), return the stale
      // token if we have one so the UI stays functional. With no token at all
      // the error goes up and the chat does not open.
      if (_guestToken != null) return _guestToken!;
      rethrow;
    }
    return _guestToken!;
  }

  // Returns the dedicated guest SupabaseClient, creating it on first call.
  // Using a separate client keeps the host's global auth session untouched.
  SupabaseClient get _db {
    if (_guestClient == null) {
      // In practice this app never reaches ChatScreen with these unset —
      // main() validates and fails loudly on boot before runApp() — but this
      // guard keeps that failure mode explicit here too rather than a bare
      // null-check crash, in case chat routing is ever reached before boot
      // validation runs.
      final url = dotenv.env['SUPABASE_URL'];
      final anonKey = dotenv.env['SUPABASE_ANON_KEY'];
      if (url == null || url.isEmpty || anonKey == null || anonKey.isEmpty) {
        throw StateError(
            'SUPABASE_URL/SUPABASE_ANON_KEY not configured — cannot open guest chat.');
      }
      _guestClient = SupabaseClient(
        url,
        anonKey,
        accessToken: _getOrRefreshToken,
      );
    }
    return _guestClient!;
  }

  @override
  void initState() {
    super.initState();
    if (widget.bookingId.trim().isEmpty) {
      _status = _ChatStatus.brokenLink;
    } else {
      _bootstrapGuestSession();
    }
  }

  // Fetches the guest JWT, authenticates the realtime socket with it (so RLS
  // lets the live messages stream through — the bare anon key carries no
  // booking_id claim), then loads and watches the conversation. The chat only
  // opens if all of that worked; also the "Try again" button.
  Future<void> _bootstrapGuestSession() async {
    setState(() => _status = _ChatStatus.opening);
    try {
      await _getOrRefreshToken();
      if (!mounted) return;
      await _db.realtime.setAuth(_guestToken);
      await _loadConversation().timeout(const Duration(seconds: 20));
    } on ConversationClosedException {
      // The property was deleted.
      return _show(_ChatStatus.closed);
    } on NotFoundException {
      return _show(_ChatStatus.brokenLink);
    } catch (e) {
      _rateLimited = e is ServerException && e.statusCode == 429;
      return _show(_ChatStatus.couldNotOpen);
    }
    if (!mounted) return;
    _show(_ChatStatus.open);
    _watchConversation();
  }

  void _show(_ChatStatus status) {
    if (mounted) setState(() => _status = status);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _convSubscription?.cancel();
    _modeSubscription?.cancel();
    _recordTimer?.cancel();
    if (_isRecording) {
      try {
        _mediaRecorder?.stop();
      } catch (_) {}
    }
    _stopMic();
    _controller.dispose();
    _inputFocus.dispose();
    _scrollController.dispose();
    _guestClient?.dispose();
    _guestClient = null;
    super.dispose();
  }

  Future<void> _loadConversation() async {
    // The header (property + host name) is already populated from the
    // guest-token response, so we only need the conversation row here.
    final result = await _db
        .from('conversations')
        .select('id, mode')
        .eq('booking_id', widget.bookingId)
        .maybeSingle();
    if (result != null && mounted) {
      setState(() {
        _conversationId = result['id'] as String;
        _mode = (result['mode'] as String?) ?? 'autopilot';
      });
      _subscribeToMessages(result['id'] as String);
    }
  }

  void _watchConversation() {
    _convSubscription?.cancel();
    _modeSubscription?.cancel();
    // Stream the conversation row by booking_id. Always update _mode from
    // incoming rows (do NOT early-return once a conversation exists — the
    // host taking over flips mode from 'autopilot' to 'intervene' and the
    // guest must see the hand-over line without a refresh).
    _modeSubscription = _db
        .from('conversations')
        .stream(primaryKey: ['id'])
        .eq('booking_id', widget.bookingId)
        .listen((rows) {
          if (!mounted || rows.isEmpty) return;
          final row = rows.first;
          final newMode = (row['mode'] as String?) ?? 'autopilot';
          if (_mode != newMode) {
            setState(() => _mode = newMode);
          }
          if (_conversationId == null) {
            _loadConversation();
          }
        });
  }

  void _subscribeToMessages(String conversationId) {
    _subscription?.cancel();
    _subscription = _db
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('conversation_id', conversationId)
        .order('created_at', ascending: true)
        .listen((data) {
          if (mounted) {
            setState(() {
              _messages = data;
              pruneSent(_optimistic, data, 'guest');
            });
            _scrollToBottom();
            _syncModeFromMessageStream(data);
          }
        });
  }

  // Piggyback on the (reliable) messages stream to keep _mode in sync even
  // when the conversations stream silently drops. Walks backwards from the
  // most recent message; the first "mode-defining" event wins:
  //   - system marker → use its implied mode
  //   - escalated AI message that hasn't been resolved → 'intervene'
  //     (covers the emergency case before the host has interacted at all)
  void _syncModeFromMessageStream(List<Map<String, dynamic>> data) {
    for (int i = data.length - 1; i >= 0; i--) {
      final m = data[i];
      if (m['sender_type'] == 'system') {
        final inferred = ChatSystemMessages.inferModeFromSystemMessage(
          (m['content'] as String?) ?? '',
        );
        if (inferred != null) {
          if (_mode != inferred) setState(() => _mode = inferred);
          return;
        }
        continue;
      }
      if (m['is_escalated_interaction'] == true &&
          m['resolution_status'] != 'resolved') {
        if (_mode != 'intervene') setState(() => _mode = 'intervene');
        return;
      }
    }
  }

  // A lazy list only guesses where its end is until it has built it, so look
  // again on arrival (seen: a chat with a long welcome opened short of the end).
  void _scrollToBottom([int tries = 4]) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      // The later looks run after a layout, when the end is known better.
      if (tries < 4 && position.extentAfter <= 1) return;
      await _scrollController.animateTo(
        position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: AppTheme.standardEasing,
      );
      if (tries > 1 && mounted) _scrollToBottom(tries - 1);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _sendMessage({Map<String, dynamic>? retry}) async {
    final text =
        retry == null ? _controller.text.trim() : retry['content'] as String;
    if (text.isEmpty || _isWaiting) return;
    if (retry == null) {
      _controller.clear();
      // Keep the caret in the field. Enter otherwise drops focus, so a guest
      // firing off several quick messages has to click back in each time —
      // which pushed them outside the burst window and split one thought into
      // several turns.
      _inputFocus.requestFocus();
    }
    // Optimistically render the guest's own bubble immediately so it never
    // looks like the message was dropped while Alfred is thinking. The realtime
    // messages stream later delivers the persisted row and prunes this entry.
    final bubble = retry ??
        <String, dynamic>{
          'sender_type': 'guest',
          'content': text,
          'message_type': 'text',
          // Rows already here, so an earlier "yes" can't stand in for this one.
          '_before': {for (final m in _messages) m['id']},
        };
    setState(() {
      _isWaiting = true;
      bubble.remove('_error');
      if (retry == null) _optimistic.add(bubble);
    });
    _scrollToBottom();

    try {
      await ApiClient.postJson(
        '/api/messages/web-incoming',
        {'booking_id': widget.bookingId, 'message': text},
      );
    } on ConversationClosedException {
      _show(_ChatStatus.closed);
    } on NotFoundException {
      _show(_ChatStatus.brokenLink);
    } catch (e) {
      // The bubble stays, says so, and offers a retry.
      if (mounted) {
        setState(() => bubble['_error'] =
            e is ServerException && e.statusCode == 429 ? 'rate' : 'failed');
        _scrollToBottom();
      }
    } finally {
      if (mounted) setState(() => _isWaiting = false);
    }
    if (mounted && _conversationId == null && bubble['_error'] == null) {
      try {
        await _loadConversation();
      } catch (_) {
        // Sent fine; the conversation stream picks it up.
      }
    }
  }

  AppLocalizations get _l10n => AppLocalizations.of(context);

  void _say(String message, {Duration duration = const Duration(seconds: 4)}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(duration: duration, content: Text(message)));
  }

  /// Photos and voice notes need the conversation row. Says why when there is none.
  Future<bool> _hasConversation() async {
    if (_conversationId == null) {
      try {
        await _loadConversation();
      } catch (_) {
        if (mounted) _say(_l10n.r9GuestOffline);
        return false;
      }
    }
    if (!mounted) return false;
    if (_conversationId != null) return true;
    _say(_l10n.r9GuestTextFirst);
    return false;
  }

  Future<void> _pickAndSendImage() async {
    if (!await _hasConversation()) return;
    // Several photos are ONE turn — the web equivalent of a Telegram album — so
    // Alfred addresses them together instead of replying once per image.
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;

    // Reject oversized images up front, naming the offender — the bucket would
    // otherwise fail the upload with a raw 413 after the guest waited for it.
    final tooBig = result.files.where(
        (f) => (f.bytes?.length ?? 0) > _maxMediaBytes);
    if (tooBig.isNotEmpty) {
      if (!mounted) return;
      final f = tooBig.first;
      _say(_l10n.r9GuestPhotoTooBig(f.name, _mb(f.bytes!.length)),
          duration: const Duration(seconds: 5));
      return;
    }

    final sent = <Map<String, String>>[];
    try {
      for (final file in result.files) {
        final bytes = file.bytes;
        if (bytes == null) continue;
        final ext = file.extension?.toLowerCase() ?? 'jpg';
        final contentType = ext == 'png' ? 'image/png' : 'image/jpeg';
        final filename =
            'img_${DateTime.now().microsecondsSinceEpoch}_${sent.length}.$ext';
        final storagePath = '$_conversationId/chat_media/$filename';

        await _db.storage.from('chat_media').uploadBinary(
              storagePath,
              bytes,
              fileOptions: FileOptions(contentType: contentType, upsert: false),
            );
        await _db.from('messages').insert({
          'conversation_id': _conversationId,
          'sender_type': 'guest',
          'content': '[image]',
          'message_type': 'image',
          'media_url': storagePath,
          'status': 'delivered',
        });
        sent.add({'url': storagePath, 'kind': 'image', 'mime': contentType});
      }
    } catch (e) {
      if (mounted) _say(_friendlyUploadError(e, voice: false));
    }
    // The photos that did arrive are answered, even if a later one failed.
    if (sent.isEmpty) return;
    // Ask Sebastian to analyze them + respond, in a single turn (skipped
    // server-side if the host has taken over). The reply arrives via the
    // realtime messages stream.
    try {
      await ApiClient.postJson('/api/messages/web-incoming', {
        'booking_id': widget.bookingId,
        'media_items': sent,
      });
    } catch (_) {
      // Non-fatal — the images are delivered; only the auto-reply is missed.
    }
  }

  /// Guests should never be shown a StorageException. Keep the full detail in
  /// the console for us; give them something they can act on.
  String _friendlyUploadError(Object e, {required bool voice}) {
    debugPrint('chat_media upload failed (${voice ? 'voice' : 'image'}): $e');
    final err = e.toString().toLowerCase();
    if (err.contains('413') ||
        err.contains('maximum allowed size') ||
        err.contains('too large')) {
      return voice ? _l10n.r9GuestVoiceRejected : _l10n.r9GuestPhotoRejected;
    }
    return voice ? _l10n.r9GuestVoiceFailed : _l10n.r9GuestPhotoFailed;
  }

  /// Sanity check on the finished WAV: what the header claims vs the wall clock
  /// we counted. Prints to the console so a bad take reports itself instead of
  /// being argued about. (Note: counting "one…ten" out loud takes ~9s, not 10 —
  /// audio ≈ wall clock, or a touch over, is correct, not truncation.)
  void _auditWav(Uint8List bytes, int wallClockSeconds) {
    if (bytes.length < 44) return;
    final bd = ByteData.sublistView(bytes);
    final channels = bd.getUint16(22, Endian.little);
    final rate = bd.getUint32(24, Endian.little);
    final byteRate = bd.getUint32(28, Endian.little);
    final dataLen = bd.getUint32(40, Endian.little);
    if (byteRate == 0) return;
    final audioSeconds = dataLen / byteRate;
    debugPrint(
      'voice: ${rate}Hz ${channels}ch — audio ${audioSeconds.toStringAsFixed(2)}s '
      'vs wallclock ${wallClockSeconds}s',
    );
    if (wallClockSeconds > 2 && audioSeconds < wallClockSeconds * 0.9) {
      debugPrint('voice: SHORT — captured audio is well under the timer.');
    }
  }

  void _stopRecordTimer() {
    _recordTimer?.cancel();
    _recordTimer = null;
  }

  void _stopMic() {
    final s = _micStream;
    if (s != null) {
      for (final t in s.getTracks().toDart) {
        t.stop();
      }
    }
    _micStream = null;
  }

  Future<void> _startRecording() async {
    // The conversation already exists — /api/guest-token creates it with the
    // welcome message — so a null id here just means the load hasn't landed.
    if (!await _hasConversation()) return;
    try {
      // getUserMedia is the only call that makes the browser show its mic
      // prompt, so we go straight to it (never gate on a permission query —
      // desktop reports "prompt" as false and the mic would be unreachable).
      // A real denial surfaces as an exception below.
      final stream = await web.window.navigator.mediaDevices
          .getUserMedia(web.MediaStreamConstraints(audio: true.toJS))
          .toDart;
      _micStream = stream;
      _recordChunks.clear();

      final rec = web.MediaRecorder(stream);
      rec.ondataavailable = ((web.BlobEvent e) {
        if (e.data.size > 0) _recordChunks.add(e.data);
      }).toJS;
      rec.onstop = ((web.Event _) {
        _finalizeRecording();
      }).toJS;
      _mediaRecorder = rec;
      rec.start(); // one blob delivered at stop()

      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _pendingVoiceWav = null;
        _recordSeconds = 0;
        _voiceError = null;
      });
      _stopRecordTimer();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_isRecording) return;
        setState(() => _recordSeconds++);
        if (_recordSeconds >= _maxRecordSeconds) {
          // Hard cap. Stop into review — never auto-send.
          _stopRecording();
        }
      });
    } catch (e) {
      if (!mounted) return;
      _stopMic();
      // getUserMedia's failure modes need distinct advice — "blocked" and "no
      // microphone" are different problems, and a raw DOMException helps nobody.
      final err = e.toString().toLowerCase();
      var message = err.contains('notfound') || err.contains('devicesnotfound')
          ? _l10n.r9GuestNoMic
          : err.contains('notallowed') ||
                  err.contains('permission') ||
                  err.contains('denied')
              ? _l10n.r9GuestMicBlocked
              : err.contains('notreadable') || err.contains('trackstart')
                  ? _l10n.r9GuestMicBusy
                  : _l10n.r9GuestMicFailed;
      // Browsers inside other apps often refuse the microphone outright.
      if (RegExp(r'Instagram|FBA[NV]|FB_IAB|WhatsApp|; wv\)')
          .hasMatch(web.window.navigator.userAgent)) {
        message = '$message ${_l10n.r9GuestInApp}';
      }
      debugPrint('voice recording failed: $e');
      _say(message, duration: const Duration(seconds: 6));
    }
  }

  /// Stop recording and hold the take for review — do NOT send it. Stopping the
  /// MediaRecorder fires `onstop` → [_finalizeRecording], which decodes the take
  /// to WAV. mic → stop → (brief "preparing") → review (discard | send).
  Future<void> _stopRecording() async {
    // Re-entrancy: the 60s cap can fire at the same instant the guest taps stop.
    if (_mediaRecorder == null || !_isRecording) return;
    _stopRecordTimer();
    if (!mounted) return;
    setState(() {
      _isRecording = false;
      _processingVoice = true;
    });
    try {
      _mediaRecorder!.stop(); // async → onstop → _finalizeRecording
    } catch (e) {
      debugPrint('voice stop failed: $e');
      _stopMic();
      if (mounted) setState(() => _processingVoice = false);
    }
  }

  /// onstop handler: assemble the recorded blob, decode it with the browser's
  /// OWN decoder (correct on every device — this is what record_web's buggy JS
  /// resampler failed to be), and re-encode as mono 16-bit WAV, the one audio
  /// format Gemini reads.
  Future<void> _finalizeRecording() async {
    _stopMic();
    try {
      final parts = <JSAny>[for (final b in _recordChunks) b].toJS;
      final blob = web.Blob(parts);
      final arrayBuffer = await blob.arrayBuffer().toDart;

      final ctx = web.AudioContext();
      final audioBuffer = await ctx.decodeAudioData(arrayBuffer).toDart;
      await ctx.close().toDart;

      final wav = _encodeWavMono16(audioBuffer);
      _mediaRecorder = null;
      if (!mounted) return;
      setState(() {
        _processingVoice = false;
        _pendingVoiceWav = wav;
      });
    } catch (e) {
      debugPrint('voice finalize failed: $e');
      _mediaRecorder = null;
      if (!mounted) return;
      setState(() {
        _processingVoice = false;
        _pendingVoiceWav = null;
        _recordSeconds = 0;
      });
      _say(_l10n.r9GuestPrepareFailed);
    }
  }

  /// Encode an AudioBuffer as a mono, 16-bit PCM WAV at its native sample rate.
  /// No resampling — the buffer is already at the browser's decode rate, so
  /// there is nothing to drop. Mono keeps the file well under the 10 MB cap.
  Uint8List _encodeWavMono16(web.AudioBuffer buffer) {
    final sampleRate = buffer.sampleRate.toInt();
    final frames = buffer.length;
    final channels = buffer.numberOfChannels;

    final ch0 = buffer.getChannelData(0).toDart;
    Float32List mono;
    if (channels <= 1) {
      mono = ch0;
    } else {
      final ch1 = buffer.getChannelData(1).toDart;
      mono = Float32List(frames);
      for (var i = 0; i < frames; i++) {
        mono[i] = (ch0[i] + ch1[i]) * 0.5;
      }
    }

    final dataLen = frames * 2; // 16-bit mono
    final out = ByteData(44 + dataLen);
    void writeStr(int off, String s) {
      for (var i = 0; i < s.length; i++) {
        out.setUint8(off + i, s.codeUnitAt(i));
      }
    }

    writeStr(0, 'RIFF');
    out.setUint32(4, 36 + dataLen, Endian.little);
    writeStr(8, 'WAVE');
    writeStr(12, 'fmt ');
    out.setUint32(16, 16, Endian.little);       // PCM chunk size
    out.setUint16(20, 1, Endian.little);        // audio format = PCM
    out.setUint16(22, 1, Endian.little);        // channels = mono
    out.setUint32(24, sampleRate, Endian.little);
    out.setUint32(28, sampleRate * 2, Endian.little); // byte rate
    out.setUint16(32, 2, Endian.little);        // block align
    out.setUint16(34, 16, Endian.little);       // bits per sample
    writeStr(36, 'data');
    out.setUint32(40, dataLen, Endian.little);

    var off = 44;
    for (var i = 0; i < frames; i++) {
      var s = mono[i];
      if (s > 1) s = 1; else if (s < -1) s = -1;
      out.setInt16(off, (s < 0 ? s * 0x8000 : s * 0x7FFF).round(), Endian.little);
      off += 2;
    }
    return out.buffer.asUint8List();
  }

  /// Throw the take away. Only reachable from the review state — never while
  /// recording, where it would be one mis-tap away from destroying the message.
  /// A low-cost undo snackbar (rather than a blocking confirm dialog) covers
  /// the mis-tap case without adding a second tap to the normal discard path.
  void _discardPendingVoice() {
    if (!mounted) return;
    final discardedWav = _pendingVoiceWav;
    final discardedSeconds = _recordSeconds;
    setState(() {
      _pendingVoiceWav = null;
      _recordSeconds = 0;
    });
    if (discardedWav == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_l10n.r9GuestDiscarded),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: _l10n.r9GuestUndo,
          onPressed: () {
            if (!mounted) return;
            // Guard against overwriting a newer take: if the guest recorded
            // (and is reviewing) a fresh take within the undo window,
            // _pendingVoiceWav is no longer null — restoring the discarded
            // one would silently clobber it.
            if (_pendingVoiceWav != null) return;
            setState(() {
              _pendingVoiceWav = discardedWav;
              _recordSeconds = discardedSeconds;
            });
          },
        ),
      ),
    );
  }

  /// Upload and send the take the guest reviewed and approved.
  Future<void> _sendPendingVoice() async {
    final bytes = _pendingVoiceWav;
    if (bytes == null || _conversationId == null) return;
    final recordedSeconds = _recordSeconds;
    setState(() {
      _pendingVoiceWav = null;
      _recordSeconds = 0;
      _voiceError = null;
    });
    const mime = 'audio/wav';
    try {
      _auditWav(bytes, recordedSeconds);
      if (bytes.length > _maxMediaBytes) {
        if (!mounted) return;
        _say(_l10n.r9GuestVoiceTooBig(_mb(bytes.length)),
            duration: const Duration(seconds: 5));
        return;
      }
      final filename = 'voice_${DateTime.now().millisecondsSinceEpoch}.wav';
      final storagePath = '$_conversationId/chat_media/$filename';
      await _db.storage
          .from('chat_media')
          .uploadBinary(
            storagePath,
            bytes,
            fileOptions: const FileOptions(contentType: mime, upsert: false),
          );
      await _db.from('messages').insert({
        'conversation_id': _conversationId,
        'sender_type': 'guest',
        'content': '[voice message]',
        'message_type': 'audio',
        'media_url': storagePath,
        'status': 'delivered',
      });
      // Ask Alfred to transcribe + respond (skipped server-side if the host has
      // taken over). The reply arrives via the realtime messages stream.
      try {
        await ApiClient.postJson('/api/messages/web-incoming', {
          'booking_id': widget.bookingId,
          'media_url': storagePath,
          'media_kind': 'audio',
          'media_mime': mime,
        });
      } catch (_) {
        // Non-fatal — the voice note is delivered; only the auto-reply is missed.
      }
    } catch (e) {
      if (!mounted) return;
      final message = _friendlyUploadError(e, voice: true);
      if (_isRecording || _pendingVoiceWav != null) {
        _say(message);
        return;
      }
      // Keep the take: the review bar says why and Send tries again.
      setState(() {
        _pendingVoiceWav = bytes;
        _recordSeconds = recordedSeconds;
        _voiceError = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: true,
      body: AuroraBackground(
        intensity: 0.45,
        child: Column(
          children: [
            GuestHeader(homeName: _propertyName),
            Expanded(
              child: _status == _ChatStatus.open
                  ? _buildThread()
                  : _buildStatus(),
            ),
            if (_status == _ChatStatus.open) _buildInputBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text(
          _l10n.r9GuestEmpty,
          textAlign: TextAlign.center,
          style: GoogleFonts.manrope(
              color: context.palette.textSecondary, fontSize: 14, height: 1.5),
        ),
      ),
    );
  }

  Widget _buildThread() {
    final visible = [
      ..._withHostJoined(_dedupeSystemMarkers(_messages)),
      // Handed over with no line stored for it (yet): say it at the end.
      if (_mode == 'intervene' && !_handOverShown)
        <String, dynamic>{
          'sender_type': 'system',
          'content': ChatSystemMessages.intervene,
        },
      ..._optimistic,
    ];
    if (visible.isEmpty && !_isWaiting) return _buildEmptyState();
    return LayoutBuilder(
      builder: (context, box) => ListView.builder(
        controller: _scrollController,
        padding: EdgeInsets.symmetric(
            horizontal: max(16, (box.maxWidth - guestColumnWidth) / 2),
            vertical: 8),
        itemCount: visible.length + (_isWaiting ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == visible.length) return _buildTypingIndicator();
          return _buildBubble(visible[index],
              first: index == 0 ||
                  visible[index - 1]['sender_type'] !=
                      visible[index]['sender_type']);
        },
      ),
    );
  }

  // Is the hand-over already told: its own line, or the host writing?
  bool get _handOverShown {
    for (final m in _messages.reversed) {
      if (m['sender_type'] == 'host') return true;
      if (m['sender_type'] == 'system') {
        return ChatSystemMessages.inferModeFromSystemMessage(
                (m['content'] as String?) ?? '') ==
            'intervene';
      }
    }
    return false;
  }

  // "You are now speaking with your host" belongs above the host's first reply
  // after a hand-over, never before anyone has written.
  List<Map<String, dynamic>> _withHostJoined(
      List<Map<String, dynamic>> messages) {
    final out = <Map<String, dynamic>>[];
    var hostHere = false;
    for (final m in messages) {
      if (m['sender_type'] == 'system') hostHere = false;
      if (m['sender_type'] == 'host' && !hostHere) {
        out.add({
          'sender_type': 'system',
          'content': ChatSystemMessages.hostJoined,
        });
        hostHere = true;
      }
      out.add(m);
    }
    return out;
  }

  // Everything that replaces the chat and its input bar. In the guest's
  // language once we know it, the phone's until then.
  Widget _buildStatus() {
    final l10n = _l10n;
    return switch (_status) {
      _ChatStatus.closed => GuestNotice(
          icon: Icons.lock_outline_rounded,
          title: l10n.r9GuestClosedTitle,
          body: l10n.r9GuestClosedBody,
        ),
      _ChatStatus.brokenLink => GuestNotice(
          icon: Icons.link_off_rounded,
          title: l10n.r9GuestBrokenLink,
        ),
      _ChatStatus.couldNotOpen => GuestNotice(
          icon: Icons.cloud_off_rounded,
          title: l10n.r9GuestCouldNotOpen,
          body: _rateLimited ? l10n.r9GuestWait : null,
          action: FilledButton(
            onPressed: _bootstrapGuestSession,
            child: Text(l10n.r9GuestRetry),
          ),
        ),
      _ => Center(
          child: CircularProgressIndicator(semanticsLabel: l10n.r9GuestOpening)),
    };
  }

  Widget _buildImageBubble(String storagePath) {
    final publicUrl = Supabase.instance.client.storage
        .from('chat_media')
        .getPublicUrl(storagePath);
    return Container(
      constraints: const BoxConstraints(maxWidth: 280),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          publicUrl,
          fit: BoxFit.cover,
          semanticLabel: _l10n.r9GuestImage,
          loadingBuilder: (_, child, loadingProgress) {
            if (loadingProgress == null) return child;
            return Container(
              width: 200,
              height: 150,
              color: context.palette.surfaceAlt,
              child: Center(
                child: CircularProgressIndicator(color: context.palette.primary),
              ),
            );
          },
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
    );
  }

  // Collapses runs of consecutive identical system markers into one. A
  // double-submit/retry race (or legacy data) can insert two back-to-back
  // "__SYS_INTERVENE__" rows, which would otherwise render as two identical
  // "You are now speaking with …" lines. Non-system messages always break a run.
  List<Map<String, dynamic>> _dedupeSystemMarkers(
      List<Map<String, dynamic>> messages) {
    final out = <Map<String, dynamic>>[];
    for (final m in messages) {
      if (m['sender_type'] == 'system' && out.isNotEmpty) {
        final prev = out.last;
        if (prev['sender_type'] == 'system' &&
            prev['content'] == m['content']) {
          continue;
        }
      }
      out.add(m);
    }
    return out;
  }

  Widget _buildBubble(Map<String, dynamic> msg, {required bool first}) {
    final l10n = _l10n;
    if (msg['sender_type'] == 'system') {
      return GuestSystemLine(ChatSystemMessages.formatForGuest(
        msg['content'] as String,
        hostName: _hostName,
        // The page's language: the guest's, else the phone's.
        language: l10n.localeName,
      ));
    }
    final from = switch (msg['sender_type']) {
      'guest' => GuestSender.guest,
      'host' => GuestSender.host,
      _ => GuestSender.assistant,
    };
    final mine = from == GuestSender.guest;
    final error = msg['_error'] as String?;
    final content = switch (msg['message_type'] as String? ?? 'text') {
      'image' => _buildImageBubble(msg['media_url'] as String),
      'audio' => _AudioBubble(storagePath: msg['media_url'] as String),
      _ => GuestBubble(
          text: msg['content'] as String, from: from, failed: error != null),
    };
    final row = GuestRow(
      mine: mine,
      sender: !first || mine
          ? null
          : from == GuestSender.assistant
              ? l10n.butlerName
              : _hostName.isEmpty
                  ? l10n.r9GuestHost
                  : _hostName,
      time: guestTime(context, msg['created_at']),
      child: content,
    );
    if (error == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        row,
        RetryLine(
          label: error == 'rate'
              ? l10n.r9GuestNotSentRate
              : l10n.r9GuestNotSent,
          onPressed: _isWaiting ? null : () => _sendMessage(retry: msg),
        ),
      ],
    );
  }

  Widget _buildTypingIndicator() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: context.palette.brand,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const _TypingDots(),
      ),
    );
  }

  /// While recording. The ONLY control is Stop, and it sits exactly where the
  /// mic button was — so the tap that started the recording is the same tap that
  /// ends it. Nothing destructive is reachable here: an X in the mic's position
  /// meant the instinctive "I'm done" tap deleted the message instead.
  Widget _buildRecordingBar() {
    final remaining = _maxRecordSeconds - _recordSeconds;
    final nearLimit = remaining <= 10;
    final danger = context.palette.danger;

    return Row(
      children: [
        const SizedBox(width: 8),
        const _RecordingDot(),
        const SizedBox(width: 12),
        Text(
          _clock(_recordSeconds),
          style: GoogleFonts.manrope(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: nearLimit ? danger : context.palette.textPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            nearLimit
                ? _l10n.r9GuestSecondsLeft(remaining)
                : _l10n.r9GuestRecordingMax(_clock(_maxRecordSeconds)),
            style: GoogleFonts.manrope(
              fontSize: 12,
              color: nearLimit ? danger : context.palette.textMuted,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        _StopRecordingButton(onPressed: _stopRecording),
      ],
    );
  }

  /// The brief moment between Stop and the take being decoded to WAV.
  Widget _buildVoiceProcessingBar() {
    return Row(
      children: [
        const SizedBox(width: 12),
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2, color: context.palette.primary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            _l10n.r9GuestPreparing,
            style: GoogleFonts.manrope(
                fontSize: 13, color: context.palette.textSecondary),
          ),
        ),
      ],
    );
  }

  /// After Stop: the take is held, not sent. Discard sits to the LEFT of Send,
  /// away from where the guest's finger already is.
  Widget _buildVoiceReviewBar() {
    return Row(
      children: [
        const SizedBox(width: 10),
        Icon(Icons.graphic_eq_rounded,
            size: 18, color: context.palette.primary),
        const SizedBox(width: 10),
        Text(
          _clock(_recordSeconds),
          style: GoogleFonts.manrope(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: context.palette.textPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _voiceError ?? _l10n.r9GuestVoiceReady,
            style: GoogleFonts.manrope(
                fontSize: 12,
                color: _voiceError == null
                    ? context.palette.textMuted
                    : context.palette.danger),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          onPressed: _discardPendingVoice,
          tooltip: _l10n.r9GuestDelete,
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
          color: context.palette.danger,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        ),
        const SizedBox(width: 4),
        GoldSend(
          onPressed: _isWaiting ? null : _sendPendingVoice,
          label: _l10n.r9GuestSendVoice,
        ),
      ],
    );
  }

  Widget _buildInputBar() {
    return SafeArea(
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: guestColumnWidth),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: _isRecording
                ? GuestPill(child: _buildRecordingBar())
                : _processingVoice
                    ? GuestPill(child: _buildVoiceProcessingBar())
                    : _pendingVoiceWav != null
                        ? GuestPill(child: _buildVoiceReviewBar())
                        : GuestComposer(
                            controller: _controller,
                            focusNode: _inputFocus,
                            busy: _isWaiting,
                            onSend: _sendMessage,
                            onPhoto: _pickAndSendImage,
                            onMic: _startRecording,
                          ),
          ),
        ),
      ),
    );
  }
}

/// Stop. A glowing red square, in the mic button's own position — so the tap
/// that starts a recording is the tap that ends it, and nothing destructive is
/// reachable while recording.
class _StopRecordingButton extends StatefulWidget {
  final VoidCallback onPressed;
  const _StopRecordingButton({required this.onPressed});

  @override
  State<_StopRecordingButton> createState() => _StopRecordingButtonState();
}

class _StopRecordingButtonState extends State<_StopRecordingButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glow;

  @override
  void initState() {
    super.initState();
    _glow = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _glow.stop();
      _glow.value = 1.0;
    } else if (!_glow.isAnimating) {
      _glow.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final danger = context.palette.danger;
    return AnimatedBuilder(
      animation: _glow,
      builder: (_, __) {
        final t = _glow.value;
        return Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: danger.withValues(alpha: 0.35 + 0.35 * t),
                blurRadius: 8 + 10 * t,
                spreadRadius: 1 + 2 * t,
              ),
            ],
          ),
          child: IconButton(
            onPressed: widget.onPressed,
            tooltip: AppLocalizations.of(context).r9GuestStop,
            icon: const Icon(Icons.stop_rounded, size: 20),
            style: IconButton.styleFrom(
              backgroundColor: danger,
              foregroundColor: context.palette.onFill,
              padding: const EdgeInsets.all(12),
            ),
          ),
        );
      },
    );
  }
}

/// The "you are being recorded" tell, with its own ticker.
class _RecordingDot extends StatefulWidget {
  const _RecordingDot();

  @override
  State<_RecordingDot> createState() => _RecordingDotState();
}

class _RecordingDotState extends State<_RecordingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Honour "reduce motion": a guest who asked the OS for no animation should
    // still SEE that they are recording — so we pin the glow on rather than
    // hiding it.
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _pulse.stop();
      _pulse.value = 1.0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final danger = context.palette.danger;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (_, __) {
        final t = _pulse.value;
        return Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: danger,
            boxShadow: [
              BoxShadow(
                color: danger.withValues(alpha: 0.45 + 0.40 * t),
                blurRadius: 6 + 10 * t,
                spreadRadius: 1 + 2 * t,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AudioBubble extends StatefulWidget {
  final String storagePath;
  const _AudioBubble({required this.storagePath});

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
    final l10n = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.palette.borderStrong),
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
            tooltip: _playing ? l10n.r9GuestPause : l10n.r9GuestPlay,
            color: context.palette.primary,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              l10n.r9GuestVoiceMessage,
              style: GoogleFonts.manrope(
                fontSize: 13,
                color: context.palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Three-dot typing indicator with a 240ms stagger per dot.
class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 18,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(3, (i) {
              final phase = ((_ctrl.value - i * 0.18) % 1.0).clamp(0.0, 1.0);
              final opacity = 0.3 + 0.7 * (1 - (phase * 2 - 1).abs());
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.palette.onFill.withValues(alpha: opacity),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}
