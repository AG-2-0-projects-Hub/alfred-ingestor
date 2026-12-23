import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../app_window.dart';
import '../auth/auth_card.dart' show PasswordEye;
import 'profile_logic.dart';
import 'profile_parts.dart';

/// Change password while signed in: the current one is checked by signing in
/// with it, then the new one is set. Pops true when it changed.
class ChangePasswordDialog extends StatefulWidget {
  const ChangePasswordDialog({super.key});

  static Future<bool?> show(BuildContext context) => AppWindow.show<bool>(
      context, (_) => const ChangePasswordDialog());

  @override
  State<ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  bool _shown = false;
  String? _error;

  static const _timeout = Duration(seconds: 20);

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final problem = passwordProblem(
        current: _current.text, next: _next.text, repeat: _repeat.text);
    if (problem != null) {
      setState(() => _error = switch (problem) {
            PasswordProblem.missingCurrent => l10n.r6PwMissing,
            PasswordProblem.short => l10n.r6PwShort,
            PasswordProblem.weak => l10n.r6PwWeak,
            PasswordProblem.mismatch => l10n.r6PwMismatch,
            PasswordProblem.same => l10n.r6PwSame,
          });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await _change(l10n);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  /// Null = changed. Its own method with an explicit `return null`: with a
  /// `String? error;` local set only in the catches, the release web build
  /// (dart2js, Dart 3.11.4) handed the success path a non-null leftover object
  /// and the dialog never closed.
  Future<String?> _change(AppLocalizations l10n) async {
    final auth = Supabase.instance.client.auth;
    try {
      // A failed sign-in leaves the session as it was.
      await auth
          .signInWithPassword(
              email: auth.currentUser?.email ?? '', password: _current.text)
          .timeout(_timeout);
      await auth
          .updateUser(UserAttributes(password: _next.text))
          .timeout(_timeout);
      return null;
    } on AuthException catch (e) {
      return switch (e.code) {
        'invalid_credentials' => l10n.r6PwWrong,
        'same_password' => l10n.r6PwSame,
        'weak_password' => l10n.r6PwWeak,
        _ => l10n.r6PwFailed,
      };
    } catch (_) {
      return l10n.r6PwFailed;
    }
  }

  Widget _field(TextEditingController c, String label, String hint,
          {bool last = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: TextField(
          controller: c,
          obscureText: !_shown,
          autofillHints: [hint],
          textInputAction:
              last ? TextInputAction.done : TextInputAction.next,
          onSubmitted: last ? (_) => _submit() : null,
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: PasswordEye(
                shown: _shown,
                onPressed: () => setState(() => _shown = !_shown)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppWindow(
      title: l10n.r6ChangePassword,
      quietLine: l10n.r6PasswordRules,
      maxWidth: 440,
      footer: FilledButton(
        onPressed: _busy ? null : _submit,
        child: _busy ? const Busy() : Text(l10n.r6ChangePassword),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _field(_current, l10n.r6CurrentPassword, AutofillHints.password),
          _field(_next, l10n.r6NewPassword, AutofillHints.newPassword),
          _field(_repeat, l10n.r6RepeatPassword, AutofillHints.newPassword,
              last: true),
          if (_error != null) InlineNote(_error!),
        ],
      ),
    );
  }
}
