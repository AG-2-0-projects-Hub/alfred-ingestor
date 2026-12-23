import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../widgets/auth/auth_card.dart';
import 'app_shell.dart';

class AuthScreen extends StatefulWidget {
  /// True when the host just arrived from the "confirm your email" link. The
  /// session that link created has been dropped on purpose (it would otherwise
  /// sign anyone holding the email straight in), so tell them why they're here.
  final bool justConfirmed;

  /// True when the host arrived via a password-reset link that turned out to
  /// be expired or already used (main.dart already tried and failed to
  /// establish a recovery session). Shows a banner offering to send a new one.
  final bool recoveryLinkExpired;

  /// Where to land after a successful sign-in instead of the dashboard (the
  /// escalation alert's conversation link). Also shows the "sign in to open
  /// this conversation" notice.
  final Widget? returnTo;

  const AuthScreen({
    super.key,
    this.justConfirmed = false,
    this.recoveryLinkExpired = false,
    this.returnTo,
  });

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _isLogin = true;
  bool _isLoading = false;
  bool _showPassword = false;
  // A key into the texts, not a String, so a visible error follows a language switch.
  String Function(AppLocalizations)? _fieldError;

  /// Set once a sign-up succeeds but returns no session, i.e. the account needs
  /// email confirmation. The form is replaced by a "check your inbox" panel.
  String? _awaitingConfirmationFor;

  /// Set when sign-up silently hit an email that's already registered.
  /// Supabase returns the same session==null shape as a real new sign-up here
  /// (anti-enumeration by design) and sends no email, so the generic
  /// "check your inbox" panel would leave the host waiting for an email that
  /// was never going to arrive.
  String? _alreadyRegisteredEmail;

  /// True while showing the "forgot password" mini-form instead of the normal
  /// sign-in/sign-up form. Only ever reachable from sign-in mode.
  bool _showForgotPassword = false;

  /// Set once a password-reset email has been sent; swaps the mini-form for a
  /// "check your inbox" panel, mirroring _awaitingConfirmationFor.
  String? _resetSentTo;

  bool _isSendingReset = false;
  bool _isResendingConfirmation = false;

  static const _minPasswordLength = 8;

  final _passwordFocus = FocusNode();
  final _confirmFocus = FocusNode();

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  /// Sign-up only. Returns (error message, the field to send them back to), or
  /// (null, null) when the input is good.
  (String Function(AppLocalizations)?, FocusNode?) _validateSignUp(
      String password, String confirm) {
    if (password.length < _minPasswordLength) {
      return ((l) => l.authPasswordTooShort(_minPasswordLength), _passwordFocus);
    }
    // A host's account holds their guests' conversations, so make the password
    // do some work: an 8-char all-lowercase password is barely a password.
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
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      // Was a silent no-op — tapping Sign In/Sign Up with a blank field did
      // nothing visible, reading as a broken button.
      setState(() => _fieldError = (l) => l.authMissingCredentials);
      return;
    }

    if (!_isLogin) {
      final (problem, focusOn) = _validateSignUp(password, _confirmController.text);
      if (problem != null) {
        setState(() => _fieldError = problem);
        // Put the caret back in the offending field. Without this the form lost
        // focus after a rejected submit and the password field became
        // un-editable until a page reload.
        focusOn?.requestFocus();
        return;
      }
    }

    setState(() {
      _isLoading = true;
      _fieldError = null;
    });
    try {
      if (_isLogin) {
        await Supabase.instance.client.auth
            .signInWithPassword(email: email, password: password)
            .timeout(authTimeout);
      } else {
        final redirectTo = '${Uri.base.scheme}://${Uri.base.host}';
        final res = await Supabase.instance.client.auth
            .signUp(
              email: email,
              password: password,
              emailRedirectTo: redirectTo,
            )
            .timeout(authTimeout);
        // With email confirmation on, sign-up returns a user but NO session.
        // Sending them to the dashboard anyway left them signed out but looking
        // signed in — no email, no stats, and nothing loadable. Show the
        // confirmation step instead, and never navigate without a session.
        if (res.session == null) {
          // Supabase's documented signal for "this email already has an
          // account": identities comes back empty instead of containing the
          // new email-provider identity. No error is thrown (anti-enumeration
          // by design), so this is the only way to tell it apart from a real
          // new sign-up.
          final alreadyRegistered = res.user?.identities?.isEmpty ?? false;
          // A real new account: let the password manager save it now.
          if (!alreadyRegistered) TextInput.finishAutofillContext();
          if (mounted) {
            setState(() {
              if (alreadyRegistered) {
                _alreadyRegisteredEmail = email;
              } else {
                _awaitingConfirmationFor = email;
              }
            });
          }
          return;
        }
      }
      // Signed in: this is what makes the browser offer to save the login.
      // Only after success, so a mistyped password is never saved.
      TextInput.finishAutofillContext();
      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
              builder: (_) => widget.returnTo ?? const AppShell()),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _fieldError = (l) => authErrorText(l, e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Re-sends the signup confirmation email. Neither "check your inbox"
  /// screen previously offered a way to resend if the email didn't arrive
  /// (spam filter, typo, delay) — the only action was "Back to sign in".
  Future<void> _resendConfirmation() async {
    final email = _awaitingConfirmationFor;
    if (email == null || _isResendingConfirmation) return;
    setState(() {
      _isResendingConfirmation = true;
      _fieldError = null;
    });
    try {
      await Supabase.instance.client.auth
          .resend(type: OtpType.signup, email: email)
          .timeout(authTimeout);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context).authConfirmationResent)),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _fieldError = (l) => l.authResendFailed);
    } finally {
      if (mounted) setState(() => _isResendingConfirmation = false);
    }
  }

  /// Sends the Supabase password-reset email. No `redirectTo` is passed: the
  /// The `flow=recovery` marker on redirectTo is how main.dart tells this
  /// link apart from a signup-confirmation link — both are a bare PKCE
  /// `?code=` otherwise. Supabase's default email template (unconfigurable on
  /// projects without custom SMTP — confirmed empirically on prod) still
  /// works fine here: redirectTo's own query params ride along with whatever
  /// `code` Supabase appends, so no template edit is needed on either project.
  Future<void> _sendPasswordReset() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() => _fieldError = (l) => l.authMissingEmail);
      return;
    }
    setState(() {
      _isSendingReset = true;
      _fieldError = null;
    });
    try {
      final redirectTo = '${Uri.base.scheme}://${Uri.base.host}/?flow=recovery';
      await Supabase.instance.client.auth
          .resetPasswordForEmail(email, redirectTo: redirectTo)
          .timeout(authTimeout);
      if (mounted) setState(() => _resetSentTo = email);
    } catch (e) {
      if (mounted) setState(() => _fieldError = (l) => authErrorText(l, e));
    } finally {
      if (mounted) setState(() => _isSendingReset = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthPage(child: _buildForm());

  /// Changes which step the card shows; an old error does not follow.
  void _go(VoidCallback change) => setState(() {
        _fieldError = null;
        change();
      });

  void _backToSignIn() => _go(() {
        _awaitingConfirmationFor = null;
        _alreadyRegisteredEmail = null;
        _resetSentTo = null;
        _showForgotPassword = false;
        _isLogin = true;
        _passwordController.clear();
        _confirmController.clear();
      });

  /// A step with nothing to fill in: what happened, one button, one link.
  Widget _buildStep(
    AppLocalizations l10n, {
    required IconData icon,
    required String title,
    required String body,
    required String action,
    required VoidCallback onAction,
    required String link,
    required VoidCallback? onLink,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Icon(icon, size: 40, color: context.palette.primary),
        ),
        const SizedBox(height: 16),
        AuthHeading(title, body: body),
        if (_fieldError != null) AuthError(_fieldError!(l10n)),
        const SizedBox(height: 24),
        AuthButton(label: action, onPressed: onAction),
        const SizedBox(height: 8),
        Center(child: AuthLink(label: link, onPressed: onLink)),
      ],
    );
  }

  // ── "Forgot password" mini-form ───────────────────────────────────────────
  Widget _buildForgotPasswordForm(AppLocalizations l10n) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthHeading(l10n.authResetTitle, body: l10n.authResetSubtitle),
        const SizedBox(height: 24),
        TextField(
          controller: _emailController,
          decoration: InputDecoration(labelText: l10n.authEmailLabel),
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          autofocus: true,
          onSubmitted: (_) => _isSendingReset ? null : _sendPasswordReset(),
        ),
        if (_fieldError != null) AuthError(_fieldError!(l10n)),
        const SizedBox(height: 24),
        AuthButton(
          label: l10n.authSendResetLink,
          busy: _isSendingReset,
          onPressed: _sendPasswordReset,
        ),
        const SizedBox(height: 8),
        Center(
          child: AuthLink(
            label: l10n.authBackToSignIn,
            onPressed: _isSendingReset
                ? null
                : () => _go(() => _showForgotPassword = false),
          ),
        ),
      ],
    );
  }

  /// A line above the form saying why they are here.
  Widget _notice(IconData icon, Color color, String text, {Widget? action}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  style: GoogleFonts.manrope(
                      fontSize: 13, color: context.palette.textPrimary),
                ),
              ),
            ],
          ),
          if (action != null)
            Align(alignment: Alignment.centerRight, child: action),
        ],
      ),
    );
  }

  // ── Login / Sign-up form ──────────────────────────────────────────────────
  Widget _buildForm() {
    final l10n = AppLocalizations.of(context);
    // "Confirm your email": sign-up returned no session.
    if (_awaitingConfirmationFor != null) {
      return _buildStep(
        l10n,
        icon: Icons.mark_email_unread_outlined,
        title: l10n.authConfirmEmailTitle,
        body: l10n.authConfirmationSent(_awaitingConfirmationFor!),
        action: l10n.authBackToSignIn,
        onAction: _backToSignIn,
        link: _isResendingConfirmation
            ? l10n.authResending
            : l10n.authResendEmail,
        onLink: _isResendingConfirmation ? null : _resendConfirmation,
      );
    }
    // Sign-up hit an already-registered email.
    if (_alreadyRegisteredEmail != null) {
      return _buildStep(
        l10n,
        icon: Icons.info_outline,
        title: l10n.authAlreadyRegisteredTitle,
        body: l10n.authAlreadyRegisteredBody,
        action: l10n.authResetPassword,
        onAction: () => _go(() {
          _alreadyRegisteredEmail = null;
          _showForgotPassword = true;
        }),
        link: l10n.authBackToSignIn,
        onLink: _backToSignIn,
      );
    }
    // "Check your inbox" after a password-reset email is sent.
    if (_resetSentTo != null) {
      return _buildStep(
        l10n,
        icon: Icons.mark_email_unread_outlined,
        title: l10n.authCheckEmailTitle,
        body: l10n.authResetSent(_resetSentTo!),
        action: l10n.authBackToSignIn,
        onAction: () => _go(() {
          _resetSentTo = null;
          _showForgotPassword = false;
        }),
        link: _isSendingReset ? l10n.authResending : l10n.authResendEmail,
        onLink: _isSendingReset ? null : _sendPasswordReset,
      );
    }
    if (_showForgotPassword) return _buildForgotPasswordForm(l10n);

    final p = context.palette;
    // Marks the fields as a login form for the browser's password manager
    // (Flutter web draws its own fields, so without this none is offered).
    // cancel on dispose: only a successful sign-in/sign-up saves (see _submit).
    return AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.returnTo != null)
            _notice(Icons.lock_outline, p.primary,
                l10n.authSignInToOpenConversation),
          if (widget.justConfirmed)
            _notice(Icons.check_circle_outline, p.primary,
                l10n.authEmailConfirmed),
          if (widget.recoveryLinkExpired)
            _notice(
              Icons.error_outline,
              p.danger,
              l10n.authResetLinkInvalid,
              action: AuthLink(
                label: l10n.authSendNewOne,
                onPressed: () => _go(() => _showForgotPassword = true),
              ),
            ),
          AuthHeading(
            _isLogin ? l10n.authWelcomeBack : l10n.authCreateAccount,
            body: _isLogin ? l10n.authSignInSubtitle : l10n.authSignUpSubtitle,
          ),
          const SizedBox(height: 24),
          // Email
          TextField(
            controller: _emailController,
            decoration: InputDecoration(labelText: l10n.authEmailLabel),
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofocus: true,
            // On web only the first hint counts: "username" is what password
            // managers pair with the password.
            autofillHints: const [AutofillHints.username, AutofillHints.email],
          ),
          const SizedBox(height: 16),
          // Password
          TextField(
            controller: _passwordController,
            focusNode: _passwordFocus,
            autofillHints: [
              _isLogin ? AutofillHints.password : AutofillHints.newPassword
            ],
            onChanged: (_) {
              if (_fieldError != null) setState(() => _fieldError = null);
            },
            decoration: InputDecoration(
              labelText: l10n.authPasswordLabel,
              helperText: _isLogin
                  ? null
                  : l10n.authPasswordHelper(_minPasswordLength),
              helperMaxLines: 3,
              suffixIcon: PasswordEye(
                shown: _showPassword,
                onPressed: () =>
                    setState(() => _showPassword = !_showPassword),
              ),
            ),
            obscureText: !_showPassword,
            textInputAction:
                _isLogin ? TextInputAction.done : TextInputAction.next,
            onSubmitted: (_) => _isLoading ? null : _submit(),
          ),
          if (_isLogin)
            Align(
              alignment: Alignment.centerRight,
              child: AuthLink(
                label: l10n.authForgotPassword,
                onPressed: _isLoading
                    ? null
                    : () => _go(() => _showForgotPassword = true),
              ),
            ),
          // Confirm password — sign-up only. A typo here otherwise locks the
          // host out of an account they can no longer guess the password to.
          if (!_isLogin) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _confirmController,
              focusNode: _confirmFocus,
              autofillHints: const [AutofillHints.newPassword],
              onChanged: (_) {
                if (_fieldError != null) setState(() => _fieldError = null);
              },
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
          ],
          if (_fieldError != null) AuthError(_fieldError!(l10n)),
          const SizedBox(height: 20),
          // Primary action
          AuthButton(
            label: _isLogin ? l10n.authSignInButton : l10n.authSignUpButton,
            busy: _isLoading,
            onPressed: _submit,
          ),
          const SizedBox(height: 20),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 8),
          // Toggle login/signup
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                _isLogin ? l10n.authNoAccount : l10n.authHaveAccount,
                style: GoogleFonts.manrope(
                    fontSize: 13, color: p.textSecondary),
              ),
              AuthLink(
                label: _isLogin ? l10n.authSignUpLink : l10n.authSignInLink,
                onPressed: _isLoading
                    ? null
                    : () => _go(() {
                          _isLogin = !_isLogin;
                          _confirmController.clear();
                        }),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
