import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../utils/chat_system_messages.dart';
import '../../utils/relative_time.dart';
import '../chat_text.dart';

/// A stored system marker as the host reads it. Older rows hold plain words and
/// show as they are.
String hostSystemLine(String content, String guestName, AppLocalizations l10n) =>
    switch (content) {
      ChatSystemMessages.intervene || ChatSystemMessages.takeover =>
        l10n.r5SysIntervene(guestName.isEmpty ? l10n.r5Guest : guestName),
      ChatSystemMessages.resume => l10n.r5SysResume,
      ChatSystemMessages.resumeAfterResolve => l10n.r5SysResolved,
      _ => content,
    };

String _mediaUrl(String path) =>
    Supabase.instance.client.storage.from('chat_media').getPublicUrl(path);

/// One row of a host chat: the guest on the left, Sebastian and the host on the
/// right, system lines centred. An escalation paints its rows amber or red
/// while open and green once resolved.
class HostMessage extends StatelessWidget {
  final Map<String, dynamic> msg;
  final EscalationState escalation;
  final bool emergency;
  final String guestName;

  /// Null = a resend is not possible right now.
  final VoidCallback? onRetry;

  const HostMessage({
    super.key,
    required this.msg,
    required this.escalation,
    required this.emergency,
    required this.guestName,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final sender = msg['sender_type'] as String;
    final name = guestName.isEmpty ? l10n.r5Guest : guestName;

    if (sender == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: MessageText(
            hostSystemLine(msg['content'] as String, name, l10n),
            style: GoogleFonts.manrope(fontSize: 11.5, color: p.textMuted),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final isGuest = sender == 'guest';
    final isHost = sender == 'host';
    final isEscalated = msg['is_escalated_interaction'] == true;
    final resolved = escalation == EscalationState.resolved;
    final active = escalation == EscalationState.active;
    // Sebastian's escalated reply is marked by its own flag, the guest's and
    // host's rows by the chain they belong to.
    final alerting = !resolved &&
        (isGuest || isHost ? active : isEscalated);

    var fill = isGuest
        ? p.surface
        : isHost
            ? p.hostBubble
            : p.brand;
    var ink = isGuest
        ? p.textPrimary
        : isHost
            ? p.onHostBubble
            : p.onFill;
    Border? border = isGuest
        ? Border.all(color: p.border)
        : isHost && p.hostBubbleEdge.a > 0
            ? Border.all(color: p.hostBubbleEdge)
            : null;
    List<BoxShadow>? glow;
    if (resolved) {
      fill = p.successContainer;
      ink = p.textPrimary;
      border = Border.all(color: p.success, width: 1.5);
    } else if (alerting) {
      fill = emergency ? p.emergencyFill : p.needsYouFill;
      ink = p.textPrimary;
      border =
          Border.all(color: emergency ? p.danger : p.hand, width: 1.5);
      glow = emergency ? p.glowEmergency : p.glowNeedsYou;
    }

    final who = isGuest
        ? name.split(' ').first
        : isHost
            ? l10n.r5You
            : resolved
                ? l10n.r5SebastianResolved
                : alerting && emergency
                    ? l10n.r5SebastianEmergency
                    : alerting
                        ? l10n.r5SebastianAttention
                        : l10n.butlerName;
    final whoColor = resolved
        ? p.success
        : alerting
            ? (emergency ? p.skins.dangerInk : p.skins.warningInk)
            : isGuest || isHost
                ? p.textSecondary
                : p.primary;

    final sending = msg['status'] == 'sending';
    final failed = msg['_error'] != null;
    final at = parseTime(msg['created_at']);
    final type = msg['message_type'] as String? ?? 'text';

    final Widget body = switch (type) {
      'image' => _Photo(path: msg['media_url'] as String),
      'audio' => _Voice(path: msg['media_url'] as String),
      _ => Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(isGuest ? 6 : 16),
              bottomRight: Radius.circular(isGuest ? 16 : 6),
            ),
            border: border,
            boxShadow: glow,
          ),
          child: MessageText(
            msg['content'] as String,
            style:
                GoogleFonts.manrope(fontSize: 14, color: ink, height: 1.45),
          ),
        ),
    };

    final meta = GoogleFonts.manrope(
        fontSize: 11.5, fontWeight: FontWeight.w600, color: p.textMuted);
    return Align(
      alignment: isGuest ? Alignment.centerLeft : Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: 0.86,
        child: Column(
          crossAxisAlignment:
              isGuest ? CrossAxisAlignment.start : CrossAxisAlignment.end,
          children: [
            const SizedBox(height: 6),
            Text(who, style: meta.copyWith(color: whoColor)),
            const SizedBox(height: 3),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Opacity(
                  opacity: sending || failed ? 0.6 : 1.0, child: body),
            ),
            if (!isGuest &&
                !isHost &&
                msg['used_learned_knowledge'] == true) ...[
              const SizedBox(height: 4),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.bolt_rounded, size: 12, color: p.primary),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(l10n.r5Learned,
                      style: meta.copyWith(color: p.primary)),
                ),
              ]),
            ],
            const SizedBox(height: 3),
            Text(
              sending
                  ? l10n.r5Sending
                  : (at == null ? '' : relativeTime(at, l10n)),
              style: meta,
            ),
            if (failed) RetryLine(label: l10n.r5NotSent, onPressed: onRetry),
          ],
        ),
      ),
    );
  }
}

/// A photo from the chat; a failed load says so and can be tried again.
class _Photo extends StatefulWidget {
  final String path;
  const _Photo({required this.path});

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  int _attempt = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final url = _mediaUrl(widget.path);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.network(
          url,
          key: ValueKey(_attempt),
          fit: BoxFit.cover,
          semanticLabel: l10n.r5Photo,
          errorBuilder: (_, __, ___) => Material(
            color: p.surfaceAlt,
            child: InkWell(
              onTap: () {
                unawaited(NetworkImage(url).evict());
                setState(() => _attempt++);
              },
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.broken_image_outlined, color: p.textSecondary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(l10n.r5PhotoFailed,
                        style: GoogleFonts.manrope(
                            fontSize: 13, color: p.textPrimary)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Voice extends StatefulWidget {
  final String path;
  const _Voice({required this.path});

  @override
  State<_Voice> createState() => _VoiceState();
}

class _VoiceState extends State<_Voice> {
  // Made on the first tap: a long chat does not open a player per voice note.
  AudioPlayer? _player;
  bool _playing = false;
  bool _failed = false;

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    final player = _player ??= AudioPlayer()
      ..onPlayerStateChanged.listen((state) {
        if (mounted) setState(() => _playing = state == PlayerState.playing);
      });
    try {
      if (_playing) {
        await player.pause();
      } else {
        await player.play(UrlSource(_mediaUrl(widget.path)));
      }
      if (mounted) setState(() => _failed = false);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: _toggle,
            icon: Icon(
              _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 22,
            ),
            tooltip: _playing ? l10n.r5Pause : l10n.r5Play,
            color: p.primary,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              _failed ? l10n.r5VoiceFailed : l10n.r5Voice,
              style:
                  GoogleFonts.manrope(fontSize: 13, color: p.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
