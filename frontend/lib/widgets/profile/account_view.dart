import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../screens/auth_screen.dart';
import '../../services/api_client.dart';
import '../../services/push_notification_service.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../app_window.dart';
import 'change_password_dialog.dart';
import 'delete_account_dialog.dart';
import 'profile_parts.dart';

/// Password, log out, delete the account.
Future<void> showAccountView(BuildContext context, DashboardData data) =>
    AppWindow.show(context, (ctx) {
      final l10n = AppLocalizations.of(ctx);
      return AppWindow(
        title: l10n.r6Account,
        quietLine: l10n.r6AccountLine,
        child: _Body(data: data),
      );
    });

class _Body extends StatefulWidget {
  final DashboardData data;
  const _Body({required this.data});

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  bool _changed = false;
  bool _deleting = false;
  String? _error;

  Future<void> _changePassword() async {
    setState(() => _changed = false);
    final changed = await ChangePasswordDialog.show(context);
    if (changed == true && mounted) setState(() => _changed = true);
  }

  Future<void> _delete() async {
    final confirmed = await DeleteAccountDialog.show(context);
    if (confirmed != true || !mounted) return;
    final l10n = AppLocalizations.of(context);
    // Kept now: the account goes even if this window is closed meanwhile.
    final navigator = Navigator.of(context);
    final auth = Supabase.instance.client.auth;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      final token = auth.currentSession?.accessToken;
      await ApiClient.postJson('/api/host/delete-account', const {},
          bearer: token);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = e is ApiException ? e.userMessage : l10n.r6DeleteFailed;
      });
      return;
    }
    // The account is gone: whatever fails from here, go back to sign-in, past
    // every dashboard route. The session is a token for a user who doesn't
    // exist.
    try {
      await PushNotificationService.disablePushForSignOut();
    } catch (_) {}
    try {
      await auth.signOut();
    } catch (_) {}
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionRow(
          icon: Icons.lock_outline_rounded,
          label: l10n.r6ChangePassword,
          onTap: _deleting ? null : _changePassword,
        ),
        SectionRow(
          icon: Icons.logout_rounded,
          label: l10n.profileRowLogout,
          onTap: _deleting ? null : widget.data.logout,
        ),
        SectionRow(
          icon: Icons.delete_forever_outlined,
          label: l10n.r6DeleteAccount,
          danger: true,
          last: true,
          onTap: _deleting ? null : _delete,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(l10n.r6DeleteAccountLine,
              style:
                  GoogleFonts.manrope(fontSize: 12, color: p.textSecondary)),
        ),
        if (_deleting)
          const Padding(
              padding: EdgeInsets.only(top: 12), child: Center(child: Busy())),
        if (_changed) InlineNote(l10n.r6PwChanged, bad: false),
        if (_error != null) InlineNote(_error!),
      ],
    );
  }
}
