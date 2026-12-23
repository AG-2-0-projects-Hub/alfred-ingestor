import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../services/push_notification_service.dart';
import '../theme/app_theme.dart';
import '../widgets/auth/auth_card.dart';
import 'auth_screen.dart';
import 'app_shell.dart';

/// Shown only after main.dart has already exchanged a password-recovery
/// link's token_hash for a real session (see `_recoverySessionReady` in
/// main.dart). Lets the host set a new password and lands them in the
/// dashboard directly — no sign-out step, unlike the signup-confirmation
/// flow: clicking the emailed recovery link IS the identity proof for a
/// password reset.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key});

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  final _passwordFocus = FocusNode();
  final _confirmFocus = FocusNode();

  bool _isLoading = false;
  bool _showPassword = false;
  // A key into the texts, not a String, so a visible error follows a language switch.
  String Function(AppLocalizations)? _fieldError;

  static const _minPasswordLength = 8;

  @override
  void initState() {
    super.initState();
    // Safety net: this screen is only ever routed to after main.dart already
    // confirmed a valid recovery session — but if that session is somehow
    // gone by the time this builds, don't show a form that can only fail.
    if (Supabase.instance.client.auth.currentSession == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const AuthScreen(recoveryLinkExpired: true)),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  /// Same rules as auth_screen.dart's sign-up validation, duplicated rather
  /// than shared: only two call sites, and this keeps each screen's
  /// validation self-contained per this codebase's existing convention.
  (String Function(AppLocalizations)?, FocusNode?) _validateNewPassword(
      String password, String confirm) {
    if (password.length < _minPasswordLength) {
      return ((l) => l.authPasswordTooShort(_minPasswordLength), _passwordFocus);
    }
    if (!RegExp(r'[a-z]').hasMatch(password) ||
        !RegExp(r'[A-Z]').hasMatch(password) ||
        !RegExp(r'\d').hasMatch(password)) {
      return ((l) => l.authPasswordTooSimple, _passwordFocus);
    }
    if (password != confirm) {
      return ((l) => l.authPasswordMismatch, _confirmFocus);
    }
    return (null, null);
  }

  Future<void> _submit() async {
    final password = _passwordController.text;
    final confirm = _confirmController.text;
    final (problem, focusOn) = _validateNewPassword(password, confirm);
    if (problem != null) {
      setState(() => _fieldError = problem);
      focusOn?.requestFocus();
      return;
    }

    setState(() {
      _isLoading = true;
      _fieldError = null;
    });
    try {
      await Supabase.instance.client.auth
          .updateUser(UserAttributes(password: password))
          .timeout(authTimeout);
      // Lets the browser offer to save the new password.
      TextInput.finishAutofillContext();
      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const AppShell()),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _fieldError = (l) => authErrorText(l, e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// This screen previously had no way out at all — no back button, no
  /// "nevermind" link — for a host who followed the link by mistake or wants
  /// to abandon the reset. Tears down the recovery session (it must not be
  /// left alive with no way to set a password for it) and returns to sign-in.
  Future<void> _cancel() async {
    if (_isLoading) return;
    await PushNotificationService.disablePushForSignOut();
    await Supabase.instance.client.auth.signOut();
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const AuthScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    void clearError(String _) {
      if (_fieldError != null) setState(() => _fieldError = null);
    }

    return AuthPage(
      child: AutofillGroup(
        onDisposeAction: AutofillContextAction.cancel,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthHeading(l10n.r9ResetTitle, body: l10n.r9ResetSubtitle),
            const SizedBox(height: 24),
            TextField(
              controller: _passwordController,
              focusNode: _passwordFocus,
              autofillHints: const [AutofillHints.newPassword],
              onChanged: clearError,
              decoration: InputDecoration(
                labelText: l10n.r9ResetNewPassword,
                helperText: l10n.authPasswordHelper(_minPasswordLength),
                helperMaxLines: 3,
                suffixIcon: PasswordEye(
                  shown: _showPassword,
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                ),
              ),
              obscureText: !_showPassword,
              textInputAction: TextInputAction.next,
              autofocus: true,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _confirmController,
              focusNode: _confirmFocus,
              autofillHints: const [AutofillHints.newPassword],
              onChanged: clearError,
              decoration: InputDecoration(
                labelText: l10n.authConfirmPasswordLabel,
                suffixIcon: PasswordEye(
                  shown: _showPassword,
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                ),
              ),
              obscureText: !_showPassword,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _isLoading ? null : _submit(),
            ),
            if (_fieldError != null) AuthError(_fieldError!(l10n)),
            const SizedBox(height: 20),
            AuthButton(
              label: l10n.r9ResetButton,
              busy: _isLoading,
              onPressed: _submit,
            ),
            const SizedBox(height: 8),
            Center(
              child: AuthLink(
                label: l10n.r9ResetCancel,
                color: context.palette.textSecondary,
                onPressed: _isLoading ? null : _cancel,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
