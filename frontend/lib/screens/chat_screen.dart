import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:web/web.dart' as web;
// Guest voice recording uses the browser's native MediaRecorder (see the voice
// section below), not the `record` package — its web resampler truncated audio.
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../widgets/aurora_background.dart';
import '../widgets/glass_panel.dart';
import '../utils/chat_system_messages.dart';

/// What the guest gets. Never an empty chat until the chat has actually opened.
enum _ChatStatus { opening, open, brokenLink, couldNotOpen, closed }

class ChatScreen extends StatefulWidget {
  final String bookingId;
  const ChatScreen({super.key, required this.bookingId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen>
    with SingleTickerProviderStateMixin {
  String? _conversationId;
  String? _propertyName;
  String _hostName = '';
  String? _guestLanguage;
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
  final String _closedMessage =
      'This conversation is no longer active. If you still need help, '
      'please contact your host directly through the platform where you '
      'made your booking.';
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
  late final AnimationController _pulseCtrl;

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
      // The guest's language, so the system markers render in it rather than
      // dropping a line of English into a Spanish conversation.
      final lang = (data['language'] as String?)?.trim();
      if (mounted &&
          ((pn != null && pn.isNotEmpty) ||
              (hn != null && hn.isNotEmpty) ||
              (lang != null && lang.isNotEmpty))) {
        setState(() {
          if (pn != null && pn.isNotEmpty) _propertyName = pn;
          if (hn != null && hn.isNotEmpty) _hostName = hn;
          if (lang != null && lang.isNotEmpty) _guestLanguage = lang;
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
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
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
    _pulseCtrl.dispose();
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
    // guest must see the banner appear without a refresh).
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
              _pruneOptimistic(data);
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

  // Drops a guest bubble once ITS persisted row arrives via the stream: each new
  // row takes one bubble (a pending one before a failed one).
  void _pruneOptimistic(List<Map<String, dynamic>> data) {
    for (final row in data) {
      if (_optimistic.isEmpty) return;
      if (row['sender_type'] != 'guest') continue;
      bool takes(Map<String, dynamic> o) =>
          o['content'] == row['content'] &&
          !(o['_before'] as Set).contains(row['id']);
      var i = _optimistic.indexWhere((o) => o['_error'] == null && takes(o));
      if (i < 0) i = _optimistic.indexWhere(takes);
      if (i < 0) continue;
      _optimistic.removeAt(i);
      for (final o in _optimistic) {
        (o['_before'] as Set).add(row['id']);
      }
    }
  }

  Future<void> _pickAndSendImage() async {
    if (_conversationId == null) {
      await _loadConversation();
    }
    if (_conversationId == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Send a text message first to start the conversation.')),
      );
      return;
    }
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Text(
            '${f.name} is ${_mb(f.bytes!.length)} MB — the maximum is 10 MB. '
            'Please send a smaller image.',
          ),
        ),
      );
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
      if (sent.isEmpty) return;

      // Ask Alfred to analyze them + respond, in a single turn (skipped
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_friendlyUploadError(e, 'image'))),
        );
      }
    }
  }

  /// Guests should never be shown a StorageException. Keep the full detail in
  /// the console for us; give them something they can act on.
  String _friendlyUploadError(Object e, String what) {
    debugPrint('chat_media upload failed ($what): $e');
    final err = e.toString().toLowerCase();
    if (err.contains('413') ||
        err.contains('maximum allowed size') ||
        err.contains('too large')) {
      return 'That $what is too large — the maximum is 10 MB.';
    }
    return 'Couldn\'t send that $what. Please check your connection and try again.';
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
    if (_conversationId == null) {
      // The conversation already exists — /api/guest-token creates it with the
      // welcome message — so a null id here just means the load hasn't landed.
      await _loadConversation();
    }
    if (_conversationId == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Send a text message first to start the conversation.')),
      );
      return;
    }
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
      final String message;
      if (err.contains('notfound') || err.contains('devicesnotfound')) {
        message = 'No microphone found. Connect one, or check that microphone '
            'access is enabled in your system settings, then try again.';
      } else if (err.contains('notallowed') ||
          err.contains('permission') ||
          err.contains('denied')) {
        message = 'Microphone blocked. Open the padlock in your browser\'s '
            'address bar, set Microphone to "Allow", then reload and try again.';
      } else if (err.contains('notreadable') || err.contains('trackstart')) {
        message = 'Your microphone is being used by another app. Close it and '
            'try again.';
      } else {
        message = 'Could not start recording. Please try again.';
      }
      debugPrint('voice recording failed: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(duration: const Duration(seconds: 6), content: Text(message)),
      );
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not prepare that recording. Please try again.')),
      );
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
        content: const Text('Recording discarded.'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'Undo',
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            content: Text(
              'That voice note is ${_mb(bytes.length)} MB — the maximum is '
              '10 MB. Please record a shorter one.',
            ),
          ),
        );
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
      final message = _friendlyUploadError(e, 'voice note');
      if (!mounted) return;
      if (_isRecording || _pendingVoiceWav != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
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
      extendBodyBehindAppBar: true,
      resizeToAvoidBottomInset: true,
      appBar: _buildAppBar(),
      body: AuroraBackground(
        intensity: 0.45,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: kToolbarHeight + 24),
              if (_status == _ChatStatus.open && _mode == 'intervene')
                _buildInterventionBanner(),
              Expanded(
                child: _status == _ChatStatus.open
                    ? _buildThread()
                    : _buildStatus(),
              ),
              if (_status == _ChatStatus.open) _buildInputBar(),
            ],
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return PreferredSize(
      preferredSize: const Size.fromHeight(kToolbarHeight),
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: AppBar(
            backgroundColor: context.palette.glassTint,
            elevation: 0,
            surfaceTintColor: Colors.transparent,
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: [context.palette.primary, context.palette.accent],
                    ),
                  ),
                  child: const Icon(Icons.support_agent,
                      color: Colors.white, size: 18),
                ),
                const SizedBox(width: 10),
                // When the official listing name is known, lead with it as the
                // header and keep the Alfred identity as a small concierge tag.
                // Falls back to plain "Alfred" branding when no name is loaded.
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: _propertyName != null
                        ? [
                            Text(
                              _propertyName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w500,
                                  fontSize: 16,
                                  height: 1.1,
                                  color: context.palette.textPrimary),
                            ),
                            Text(
                              'Alfred · Concierge',
                              style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: context.palette.primary),
                            ),
                          ]
                        : [
                            Text('Alfred',
                                style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w300,
                                    fontSize: 18,
                                    color: context.palette.primary)),
                          ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInterventionBanner() {
    final amber = context.palette.warning;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: amber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: amber.withValues(alpha: 0.35)),
              boxShadow: [
                BoxShadow(
                  color: amber.withValues(alpha: 0.22),
                  blurRadius: 18,
                  spreadRadius: -2,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              children: [
                AnimatedBuilder(
                  animation: _pulseCtrl,
                  builder: (_, __) {
                    final t = _pulseCtrl.value;
                    return Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: amber,
                        boxShadow: [
                          BoxShadow(
                            color: amber.withValues(alpha: 0.55 + 0.35 * t),
                            blurRadius: 6 + 6 * t,
                            spreadRadius: 0,
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    ChatSystemMessages.formatForGuest(
                      _hostIsHere
                          ? ChatSystemMessages.hostJoined
                          : ChatSystemMessages.intervene,
                      hostName: _hostName,
                      language: _guestLanguage,
                    ),
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: context.palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text(
          'Send a message to start the conversation.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
              color: context.palette.textSecondary, fontSize: 14, height: 1.5),
        ),
      ),
    );
  }

  Widget _buildThread() {
    final visible = [
      ..._withHostJoined(_dedupeSystemMarkers(_messages)),
      ..._optimistic,
    ];
    if (visible.isEmpty && !_isWaiting) return _buildEmptyState();
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: visible.length + (_isWaiting ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == visible.length) return _buildTypingIndicator();
        return _buildBubble(visible[index]);
      },
    );
  }

  // Has the host written since the last hand-over? Same rule as the backend's
  // _host_is_writing.
  bool get _hostIsHere {
    for (final m in _messages.reversed) {
      if (m['sender_type'] == 'host') return true;
      if (m['sender_type'] == 'system') return false;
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

  // Everything that replaces the chat and its input bar.
  Widget _buildStatus() {
    // No guest language from the server yet, so these follow the phone's.
    final es = WidgetsBinding.instance.platformDispatcher.locale.languageCode ==
        'es';
    return switch (_status) {
      _ChatStatus.closed => _buildNotice(
          Icons.lock_outline_rounded,
          'This conversation has ended',
          body: _closedMessage,
        ),
      _ChatStatus.brokenLink => _buildNotice(
          Icons.link_off_rounded,
          es
              ? 'Este enlace no funciona. Pide uno nuevo a tu anfitrión.'
              : "This link doesn't work. Ask your host for a new one.",
        ),
      _ChatStatus.couldNotOpen => _buildNotice(
          Icons.cloud_off_rounded,
          es ? 'No pudimos abrir tu chat.' : "We couldn't open your chat.",
          body: !_rateLimited
              ? null
              : es
                  ? 'Espera unos minutos e inténtalo de nuevo.'
                  : 'Wait a few minutes, then try again.',
          action: FilledButton(
            onPressed: _bootstrapGuestSession,
            child: Text(es ? 'Reintentar' : 'Try again'),
          ),
        ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }

  Widget _buildNotice(IconData icon, String title,
      {String? body, Widget? action}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: GlassPanel(
          radius: 20,
          blurSigma: 18,
          tint: context.palette.glassTint,
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: context.palette.textSecondary),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: context.palette.textPrimary,
                ),
              ),
              if (body != null) ...[
                const SizedBox(height: 10),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    height: 1.5,
                    color: context.palette.textSecondary,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 20),
                action,
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildImageBubble(String storagePath, bool isGuest) {
    final publicUrl = Supabase.instance.client.storage
        .from('chat_media')
        .getPublicUrl(storagePath);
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
                child: Icon(Icons.broken_image_outlined, color: context.palette.textMuted),
              ),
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

  Widget _buildBubble(Map<String, dynamic> msg) {
    if (msg['sender_type'] == 'system') {
      final text = ChatSystemMessages.formatForGuest(
        msg['content'] as String,
        hostName: _hostName,
        language: _guestLanguage,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: SelectableText(
            text,
            style: GoogleFonts.inter(
              fontSize: 11,
              color: context.palette.textMuted,
              fontStyle: FontStyle.italic,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final isGuest = msg['sender_type'] == 'guest';
    final messageType = msg['message_type'] as String? ?? 'text';
    if (messageType == 'image') {
      return _buildImageBubble(msg['media_url'] as String, isGuest);
    }
    if (messageType == 'audio') {
      return _AudioBubble(
        storagePath: msg['media_url'] as String,
        isGuest: isGuest,
      );
    }
    final bg = isGuest ? context.palette.primary : context.palette.surface;
    final fg = isGuest ? Colors.white : context.palette.textPrimary;
    final bubble = Align(
      alignment: isGuest ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: const BoxConstraints(maxWidth: 520),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isGuest ? 16 : 4),
            bottomRight: Radius.circular(isGuest ? 4 : 16),
          ),
          border: isGuest ? null : Border.all(color: context.palette.border),
          boxShadow: context.palette.cardShadow,
        ),
        child: SelectableText(
          msg['content'] as String,
          style: GoogleFonts.inter(color: fg, fontSize: 14, height: 1.45),
        ),
      ),
    );
    final error = msg['_error'] as String?;
    if (error == null) return bubble;
    final es = ChatSystemMessages.isSpanish(_guestLanguage);
    final label = error == 'rate'
        ? (es
            ? 'No se envió · Espera un momento y reintenta'
            : 'Not sent · Wait a moment, then retry')
        : (es ? 'No se envió · Toca para reintentar' : 'Not sent · Tap to retry');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Opacity(opacity: 0.6, child: bubble),
        TextButton.icon(
          onPressed: _isWaiting ? null : () => _sendMessage(retry: msg),
          style: TextButton.styleFrom(foregroundColor: context.palette.danger),
          icon: const Icon(Icons.error_outline_rounded, size: 16),
          label: Text(label),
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
          color: context.palette.surface,
          border: Border.all(color: context.palette.border),
          borderRadius: BorderRadius.circular(16),
          boxShadow: context.palette.cardShadow,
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
          style: GoogleFonts.inter(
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
                ? '${remaining}s left'
                : 'Recording — max ${_clock(_maxRecordSeconds)}',
            style: GoogleFonts.inter(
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
        Text(
          'Preparing voice note…',
          style: GoogleFonts.inter(
              fontSize: 13, color: context.palette.textSecondary),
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
          style: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: context.palette.textPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _voiceError ?? 'Voice note ready',
            style: GoogleFonts.inter(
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
          tooltip: 'Delete recording',
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
          color: context.palette.danger,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        ),
        const SizedBox(width: 4),
        IconButton(
          onPressed: _isWaiting ? null : _sendPendingVoice,
          tooltip: 'Send voice note',
          icon: const Icon(Icons.send, size: 20),
          style: IconButton.styleFrom(
            backgroundColor: context.palette.primary,
            foregroundColor: Colors.white,
            disabledBackgroundColor: context.palette.border,
            padding: const EdgeInsets.all(12),
          ),
        ),
      ],
    );
  }

  Widget _buildInputBar() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: GlassPanel(
          radius: 28,
          blurSigma: 20,
          tint: context.palette.glassTintStrong,
          padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
          child: _isRecording
              ? _buildRecordingBar()
              : _processingVoice
                  ? _buildVoiceProcessingBar()
                  : _pendingVoiceWav != null
                      ? _buildVoiceReviewBar()
                      : Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _inputFocus,
                  decoration: InputDecoration(
                    hintText: 'Type a message...',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    hintStyle:
                        GoogleFonts.inter(color: context.palette.textMuted, fontSize: 14),
                  ),
                  style: GoogleFonts.inter(fontSize: 14),
                  onSubmitted: (_) => _sendMessage(),
                  textInputAction: TextInputAction.send,
                ),
              ),
              IconButton(
                onPressed: _isWaiting ? null : _pickAndSendImage,
                icon: const Icon(Icons.image_outlined, size: 20),
                color: context.palette.textSecondary,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              ),
              IconButton(
                // Only ever "start" here: once recording, this whole Row is
                // replaced by the recording bar, whose Stop button takes this
                // button's place.
                onPressed: _isWaiting ? null : _startRecording,
                tooltip: 'Record a voice note',
                icon: const Icon(Icons.mic_none_rounded, size: 20),
                color: context.palette.textSecondary,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: _isWaiting ? null : _sendMessage,
                icon: const Icon(Icons.send, size: 20),
                style: IconButton.styleFrom(
                  backgroundColor: context.palette.primary,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: context.palette.border,
                  padding: const EdgeInsets.all(12),
                ),
              ),
            ],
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
            tooltip: 'Stop recording',
            icon: const Icon(Icons.stop_rounded, size: 20),
            style: IconButton.styleFrom(
              backgroundColor: danger,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.all(12),
            ),
          ),
        );
      },
    );
  }
}

/// The "you are being recorded" tell. Its own widget with its own ticker:
/// _ChatScreenState is a SingleTickerProviderStateMixin and its _pulseCtrl is
/// already spoken for by the intervention banner.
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
          color: widget.isGuest ? context.palette.primary : context.palette.surface,
          borderRadius: BorderRadius.circular(16),
          border: widget.isGuest ? null : Border.all(color: context.palette.border),
          boxShadow: context.palette.cardShadow,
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
              color: widget.isGuest ? Colors.white : context.palette.primary,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            ),
            const SizedBox(width: 6),
            Text(
              'Voice message',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: widget.isGuest ? Colors.white : context.palette.textPrimary,
              ),
            ),
          ],
        ),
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
    )..repeat();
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
                    color: context.palette.textSecondary
                        .withValues(alpha: opacity),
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
