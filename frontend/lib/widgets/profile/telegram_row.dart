import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import 'alert_row.dart';
import 'profile_parts.dart';

/// Telegram: host-escalation alerts and reply-from-Telegram. Connect mints a
/// link (server side); the switch off is a disconnect, after a confirmation.
class TelegramRow extends StatefulWidget {
  const TelegramRow({super.key});

  @override
  State<TelegramRow> createState() => _TelegramRowState();
}

class _TelegramRowState extends State<TelegramRow> {
  bool _loading = true;
  bool _loadError = false;
  String? _chatId; // non-null once linked
  String? _activeBookingId; // non-null while a reply is locked to a guest
  String? _link; // set after generating a connect link
  bool _connecting = false;
  bool _disconnecting = false;
  bool _copied = false;
  String? _error;
  Timer? _poll;
  final _linkKey = GlobalKey();

  SupabaseClient get _db => Supabase.instance.client;
  String? get _uid => _db.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      final row = await _db
          .from('host_profiles')
          .select('telegram_chat_id, active_conversation_booking_id')
          .eq('id', _uid ?? '')
          .maybeSingle()
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      _chatId = row?['telegram_chat_id'] as String?;
      _activeBookingId = row?['active_conversation_booking_id'] as String?;
    } catch (_) {
      if (!mounted) return;
      _loadError = true;
    }
    setState(() => _loading = false);
  }

  Future<void> _connect() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      final token = _db.auth.currentSession?.accessToken;
      final data = await ApiClient.postJson(
        '/api/host/telegram/link-code',
        const {},
        bearer: token,
      );
      if (!mounted) return;
      setState(() => _link = data['telegram_link'] as String?);
      // The QR appears below the fold of the window: bring it into view.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _linkKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
              alignment: 1.0);
        }
      });
      // The host taps the link/QR in Telegram and it links server side: poll
      // the owner-scoped row and flip to connected. Capped at 10 minutes,
      // the link's own expiry; stops when this window closes.
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 3), (timer) async {
        if (timer.tick >= 200) {
          timer.cancel();
          // The link has expired: back to Connect, which makes a new one.
          if (mounted) setState(() => _link = null);
          return;
        }
        try {
          final row = await _db
              .from('host_profiles')
              .select('telegram_chat_id')
              .eq('id', _uid ?? '')
              .maybeSingle();
          final chatId = row?['telegram_chat_id'] as String?;
          if (chatId != null && mounted) {
            timer.cancel();
            setState(() {
              _chatId = chatId;
              _link = null;
            });
          }
        } catch (_) {
          // transient: the next tick retries
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    } catch (_) {
      if (mounted) setState(() => _error = l10n.r6LinkFailed);
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _confirmDisconnect() async {
    final hasActive = _activeBookingId != null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final l10n = AppLocalizations.of(ctx);
        return AlertDialog(
          title: Text(l10n.r6DisconnectTelegramTitle),
          content: Text(hasActive
              ? l10n.r6DisconnectTelegramActive
              : l10n.r6DisconnectTelegramBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.r6Cancel),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l10n.r6Disconnect),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await _disconnect();
  }

  Future<void> _disconnect() async {
    final uid = _uid;
    if (uid == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _disconnecting = true;
      _error = null;
    });
    try {
      // Row-level policy only (id = auth.uid()), so no backend endpoint is
      // needed (unlike Connect, which mints a server-only code).
      await _db.from('host_profiles').update({
        'telegram_chat_id': null,
        'active_conversation_booking_id': null,
      }).eq('id', uid).timeout(const Duration(seconds: 20));
      if (mounted) {
        setState(() {
          _chatId = null;
          _activeBookingId = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = l10n.r6DisconnectFailed);
    } finally {
      if (mounted) setState(() => _disconnecting = false);
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _link!));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final title = l10n.r6TelegramTitle;
    final connected = _chatId != null;
    final waiting = !connected && _link != null;

    return AlertRow(
      title: title,
      status: connected
          ? l10n.r6Connected
          : waiting
              ? l10n.r6Waiting
              : null,
      statusColor: waiting ? p.warning : null,
      line: l10n.r6TelegramLine,
      control: _loading
          ? const Busy()
          : _loadError || waiting
              ? null
              : connected
                  ? AlertSwitch(
                      label: title,
                      value: true,
                      onChanged: _disconnecting
                          ? null
                          : (_) => _confirmDisconnect(),
                    )
                  : OutlinedButton(
                      onPressed: _connecting ? null : _connect,
                      child: _connecting
                          ? const Busy()
                          : Text(l10n.r6Connect,
                              semanticsLabel: l10n.r6ConnectName(title)),
                    ),
      onHelp: () => showAlertHelp(
        context,
        (l) => l.r6TgHelpTitle,
        (l) => [
          for (final line in [
            l.r6TgHelp1,
            l.r6TgHelp2,
            l.r6TgHelp3,
            l.r6TgHelp4,
            l.r6TgHelp5,
          ])
            line.split('**'),
        ],
      ),
      below: [
        if (_loadError) ...[
          InlineNote(l10n.r6AlertLoadError),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: _load, child: Text(l10n.r6Retry)),
          ),
        ],
        if (waiting) ...[
          const SizedBox(height: 8),
          Text(l10n.r6TelegramScan,
              style:
                  GoogleFonts.manrope(fontSize: 12, color: p.textSecondary)),
          const SizedBox(height: 10),
          // On a phone the QR can't be scanned by the same device: one tap
          // opens the link in the Telegram app (founder, 2026-12-21).
          Center(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.send_rounded, size: 18),
              label: Text(l10n.r6OpenTelegram),
              onPressed: () => launchUrl(Uri.parse(_link!),
                  mode: LaunchMode.externalApplication),
            ),
          ),
          const SizedBox(height: 10),
          Center(
            key: _linkKey,
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: QrImageView(data: _link!, size: 140),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(_link!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.robotoMono(
                        fontSize: 12, color: p.textSecondary)),
              ),
              IconButton(
                icon: Icon(
                    _copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 18),
                tooltip: _copied ? l10n.pushCopied : l10n.r6CopyLink,
                onPressed: _copy,
              ),
            ],
          ),
        ],
        if (_error != null) InlineNote(_error!),
      ],
    );
  }
}
