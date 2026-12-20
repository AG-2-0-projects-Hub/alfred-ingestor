import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import 'alert_row.dart';
import 'profile_parts.dart';

/// Email alerts (double opt-in): connected = confirmed and on; pending = a
/// confirmation link was e-mailed and is neither used nor expired. Alerts only
/// ever go to a confirmed address — the backend enforces it, this mirrors the
/// row so the right state shows.
class EmailRow extends StatefulWidget {
  const EmailRow({super.key});

  @override
  State<EmailRow> createState() => _EmailRowState();
}

class _EmailRowState extends State<EmailRow> {
  final _address = TextEditingController();
  bool _loading = true;
  bool _loadError = false;
  bool _connected = false;
  DateTime? _pendingUntil;
  bool _formOpen = false;
  bool _requesting = false;
  bool _dropping = false;
  String? _error;
  Timer? _poll;
  final _formKey = GlobalKey();

  SupabaseClient get _db => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _address.dispose();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      await _refresh();
      if (!mounted) return;
      _startPoll(); // no-op unless a confirmation is pending
    } catch (_) {
      if (!mounted) return;
      _loadError = true;
    }
    setState(() => _loading = false);
  }

  /// Mirrors the host_profiles row. Pending only counts while its expiry is
  /// still in the future.
  Future<void> _refresh() async {
    final row = await _db
        .from('host_profiles')
        .select('notification_email, escalation_email_enabled, '
            'escalation_email_confirm_expires_at')
        .eq('id', _db.auth.currentUser?.id ?? '')
        .maybeSingle()
        .timeout(const Duration(seconds: 20));
    if (!mounted) return;
    final until = DateTime.tryParse(
        row?['escalation_email_confirm_expires_at'] as String? ?? '');
    setState(() {
      _connected = row?['escalation_email_enabled'] as bool? ?? false;
      _pendingUntil =
          (until != null && until.isAfter(DateTime.now())) ? until : null;
      final address = row?['notification_email'] as String?;
      if (address != null) _address.text = address;
    });
  }

  /// The address's owner confirms from their inbox: poll the owner-scoped row
  /// (capped at 10 minutes) and flip to connected when it lands.
  void _startPoll() {
    _poll?.cancel();
    if (_pendingUntil == null) return;
    _poll = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (timer.tick >= 200) {
        timer.cancel();
        return;
      }
      try {
        await _refresh();
      } catch (_) {
        // transient: the next tick retries
      }
      if (!mounted || _pendingUntil == null) timer.cancel();
    });
  }

  /// Asks the backend to e-mail a confirmation link. Also serves as "Resend".
  /// Nothing is switched on until the owner confirms.
  Future<void> _request() async {
    if (_requesting) return;
    final l10n = AppLocalizations.of(context);
    final address = _address.text.trim();
    if (!address.contains('@')) {
      setState(() => _error = l10n.r6EmailInvalid);
      return;
    }
    setState(() {
      _requesting = true;
      _error = null;
    });
    try {
      final token = _db.auth.currentSession?.accessToken;
      await ApiClient.postJson('/api/host/escalation-email',
          {'email': address, 'enabled': true},
          bearer: token);
      try {
        await _refresh();
      } catch (_) {
        // The email is out, only reading the row back failed: show it as
        // pending and let the poll read the real row.
        if (mounted) {
          setState(() => _pendingUntil =
              DateTime.now().add(const Duration(minutes: 10)));
        }
      }
      if (!mounted) return;
      _formOpen = false;
      _startPoll();
    } on ServerException catch (e) {
      if (mounted) {
        setState(() => _error = switch (e.statusCode) {
              400 => l10n.r6EmailInvalid,
              429 => l10n.r6EmailTooMany,
              502 => l10n.r6EmailSendFailed,
              _ => e.userMessage,
            });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    } catch (_) {
      if (mounted) setState(() => _error = l10n.r6EmailSendFailed);
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  /// Disconnect (connected) and Cancel (pending) are the same call: the backend
  /// clears the address, the flag and any pending confirmation.
  Future<void> _drop() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _dropping = true;
      _error = null;
    });
    try {
      final token = _db.auth.currentSession?.accessToken;
      await ApiClient.postJson('/api/host/escalation-email',
          {'email': '', 'enabled': false},
          bearer: token);
      _poll?.cancel();
      if (mounted) {
        setState(() {
          _connected = false;
          _pendingUntil = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    } catch (_) {
      if (mounted) setState(() => _error = l10n.r6EmailFailed);
    } finally {
      if (mounted) setState(() => _dropping = false);
    }
  }

  /// Turning a confirmed address off erases it, so it asks first.
  Future<void> _confirmDrop() async {
    final address = _address.text.trim();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final l10n = AppLocalizations.of(ctx);
        return AlertDialog(
          title: Text(l10n.r6DisconnectEmailTitle),
          content: Text(l10n.r6DisconnectEmailBody(address)),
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
    await _drop();
  }

  void _openForm() {
    setState(() => _formOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _formKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
            alignment: 1.0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final title = l10n.r6EmailTitle;
    final ready = !_loading && !_loadError;
    final pending = ready && !_connected && _pendingUntil != null;
    final idle = ready && !_connected && _pendingUntil == null;
    final address = _address.text.trim();
    final small = GoogleFonts.manrope(fontSize: 12, color: p.textSecondary);

    return AlertRow(
      title: title,
      status: _connected
          ? address
          : pending
              ? l10n.r6Pending
              : null,
      statusColor: pending ? p.warning : p.textSecondary,
      line: l10n.r6EmailLine,
      control: _loading
          ? const Busy()
          : _connected
              ? AlertSwitch(
                  label: title,
                  value: true,
                  onChanged: _dropping ? null : (_) => _confirmDrop(),
                )
              : idle && !_formOpen
                  ? OutlinedButton(
                      onPressed: _openForm,
                      child: Text(l10n.r6Connect,
                          semanticsLabel: l10n.r6ConnectName(title)),
                    )
                  : null,
      onHelp: () => showAlertHelp(
        context,
        (l) => l.r6EmailHelpTitle,
        (l) => [
          for (final line in [
            l.r6EmailHelp1,
            l.r6EmailHelp2,
            l.r6EmailHelp3,
            l.r6EmailHelp4,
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
        if (pending) ...[
          const SizedBox(height: 8),
          Text(l10n.r6EmailWaiting(address), style: small),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _requesting ? null : _request,
                child: Text(_requesting ? l10n.r6Sending : l10n.r6Resend),
              ),
              TextButton(
                onPressed: _dropping ? null : _drop,
                child: Text(l10n.r6Cancel),
              ),
            ],
          ),
        ],
        if (idle && _formOpen) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _address,
            keyboardType: TextInputType.emailAddress,
            onSubmitted: (_) => _request(),
            decoration: InputDecoration(labelText: l10n.r6EmailField),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: _formKey,
            onPressed: _requesting ? null : _request,
            child: Text(_requesting ? l10n.r6Sending : l10n.r6EmailSend),
          ),
          const SizedBox(height: 6),
          Text(l10n.r6EmailNote, style: small),
        ],
        if (_error != null) InlineNote(_error!),
      ],
    );
  }
}
