import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../services/locale_controller.dart';
import '../theme/app_theme.dart';
import 'dashboard_screen.dart';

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
        await Supabase.instance.client.auth.signInWithPassword(
          email: email,
          password: password,
        );
      } else {
        final redirectTo = '${Uri.base.scheme}://${Uri.base.host}';
        final res = await Supabase.instance.client.auth.signUp(
          email: email,
          password: password,
          emailRedirectTo: redirectTo,
        );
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
              builder: (_) => widget.returnTo ?? const DashboardScreen()),
        );
      }
    } on AuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_serverMessage(context, e), style: context.onFillStyle), backgroundColor: context.palette.danger),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(AppLocalizations.of(context).authGenericError, style: context.onFillStyle),
              backgroundColor: context.palette.danger),
        );
      }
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
    setState(() => _isResendingConfirmation = true);
    try {
      await Supabase.instance.client.auth.resend(
        type: OtpType.signup,
        email: email,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context).authConfirmationResent)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(AppLocalizations.of(context).authResendFailed, style: context.onFillStyle),
              backgroundColor: context.palette.danger),
        );
      }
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
      await Supabase.instance.client.auth.resetPasswordForEmail(
        email,
        redirectTo: redirectTo,
      );
      if (mounted) setState(() => _resetSentTo = email);
    } on AuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_serverMessage(context, e), style: context.onFillStyle), backgroundColor: context.palette.danger),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(AppLocalizations.of(context).authGenericError, style: context.onFillStyle),
              backgroundColor: context.palette.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingReset = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.palette.background,
      body: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 900;
              if (isWide) return _buildWideLayout();
              return _buildNarrowLayout();
            }),
          ),
          const Positioned(
              top: 12, right: 12, child: SafeArea(child: _LanguageMenu())),
        ],
      ),
    );
  }

  // ── Two-panel layout for desktop ─────────────────────────────────────────
  Widget _buildWideLayout() {
    return Row(
      children: [
        // Left: brand panel
        Expanded(
          flex: 5,
          child: _buildBrandPanel(),
        ),
        // Right: form panel
        Expanded(
          flex: 4,
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 40),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: _buildForm(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Single-column layout for mobile ──────────────────────────────────────
  Widget _buildNarrowLayout() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 24),
              _buildLogo(large: false),
              const SizedBox(height: 32),
              _buildForm(),
            ],
          ),
        ),
      ),
    );
  }

  // ── Brand panel (left side on desktop) ───────────────────────────────────
  Widget _buildBrandPanel() {
    final l10n = AppLocalizations.of(context);
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: AppTheme.nightArt,
          stops: [0.0, 0.55, 1.0],
        ),
      ),
      child: Stack(
        children: [
          // Subtle pattern overlay
          Positioned.fill(
            child: CustomPaint(painter: _DotPatternPainter()),
          ),
          // Content
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 56, vertical: 64),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildLogo(large: true, light: true),
                const Spacer(),
                Text(
                  l10n.authHeroTitle,
                  style: GoogleFonts.marcellus(
                    fontSize: AppTheme.responsiveFontSize(context, 42),
                    color: Colors.white,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  l10n.authHeroBody,
                  style: GoogleFonts.manrope(
                    fontSize: 17,
                    color: Colors.white.withValues(alpha: 0.82),
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 40),
                _buildFeaturePill(
                    Icons.smart_toy_outlined, l10n.authPillKnows),
                const SizedBox(height: 14),
                _buildFeaturePill(
                    Icons.schedule_outlined, l10n.authPillNight),
                const SizedBox(height: 14),
                _buildFeaturePill(
                    Icons.sentiment_satisfied_alt_outlined,
                    l10n.authPillLoved),
                const Spacer(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeaturePill(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            label,
            style: GoogleFonts.manrope(
              fontSize: 14,
              color: Colors.white.withValues(alpha: 0.9),
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLogo({required bool large, bool light = false}) {
    final color = light ? Colors.white : context.palette.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: large ? 44 : 36,
          height: large ? 44 : 36,
          decoration: BoxDecoration(
            color: light
                ? Colors.white.withValues(alpha: 0.2)
                : context.palette.primaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.home_work_rounded,
            color: color,
            size: large ? 26 : 20,
          ),
        ),
        const SizedBox(width: 10),
        Text(
          'Alfred',
          style: GoogleFonts.marcellus(
            fontSize: large ? 28 : 22,
            fontWeight: FontWeight.w400,
            color: color,
          ),
        ),
      ],
    );
  }

  // ── "Confirm your email" step (sign-up returned no session) ───────────────
  Widget _buildAwaitingConfirmation() {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.mark_email_unread_outlined,
            size: 44, color: context.palette.primary),
        const SizedBox(height: 20),
        Text(
          l10n.authConfirmEmailTitle,
          style: GoogleFonts.marcellus(
            fontSize: 26,
            fontWeight: FontWeight.w400,
            color: context.palette.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          l10n.authConfirmationSent(_awaitingConfirmationFor!),
          style: GoogleFonts.manrope(
            fontSize: 14,
            height: 1.5,
            color: context.palette.textSecondary,
          ),
        ),
        const SizedBox(height: 28),
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: () => setState(() {
              _awaitingConfirmationFor = null;
              _isLogin = true;
              _passwordController.clear();
              _confirmController.clear();
            }),
            child: Text(
              l10n.authBackToSignIn,
              style: GoogleFonts.manrope(
                  fontSize: 15, fontWeight: FontWeight.w500),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: TextButton(
            onPressed: _isResendingConfirmation ? null : _resendConfirmation,
            child: Text(
              _isResendingConfirmation
                  ? l10n.authResending
                  : l10n.authResendEmail,
              style: GoogleFonts.manrope(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.palette.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Notice shown when sign-up hit an already-registered email ────────────
  Widget _buildAlreadyRegistered() {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.info_outline, size: 44, color: context.palette.primary),
        const SizedBox(height: 20),
        Text(
          l10n.authAlreadyRegisteredTitle,
          style: GoogleFonts.marcellus(
            fontSize: 26,
            fontWeight: FontWeight.w400,
            color: context.palette.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          l10n.authAlreadyRegisteredBody,
          style: GoogleFonts.manrope(
            fontSize: 14,
            height: 1.5,
            color: context.palette.textSecondary,
          ),
        ),
        const SizedBox(height: 28),
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: () => setState(() {
              _alreadyRegisteredEmail = null;
              _showForgotPassword = true;
            }),
            child: Text(
              l10n.authResetPassword,
              style: GoogleFonts.manrope(
                  fontSize: 15, fontWeight: FontWeight.w500),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: TextButton(
            onPressed: () => setState(() {
              _alreadyRegisteredEmail = null;
              _isLogin = true;
              _passwordController.clear();
              _confirmController.clear();
            }),
            child: Text(
              l10n.authBackToSignIn,
              style: GoogleFonts.manrope(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.palette.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── "Check your inbox" step after a password-reset email is sent ─────────
  Widget _buildResetSent() {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.mark_email_unread_outlined,
            size: 44, color: context.palette.primary),
        const SizedBox(height: 20),
        Text(
          l10n.authCheckEmailTitle,
          style: GoogleFonts.marcellus(
            fontSize: 26,
            fontWeight: FontWeight.w400,
            color: context.palette.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          l10n.authResetSent(_resetSentTo!),
          style: GoogleFonts.manrope(
            fontSize: 14,
            height: 1.5,
            color: context.palette.textSecondary,
          ),
        ),
        const SizedBox(height: 28),
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: () => setState(() {
              _resetSentTo = null;
              _showForgotPassword = false;
            }),
            child: Text(
              l10n.authBackToSignIn,
              style: GoogleFonts.manrope(
                  fontSize: 15, fontWeight: FontWeight.w500),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: TextButton(
            onPressed: _isSendingReset ? null : _sendPasswordReset,
            child: Text(
              _isSendingReset ? l10n.authResending : l10n.authResendEmail,
              style: GoogleFonts.manrope(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.palette.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── "Forgot password" mini-form ───────────────────────────────────────────
  Widget _buildForgotPasswordForm() {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.authResetTitle,
          style: GoogleFonts.marcellus(
            fontSize: 26,
            fontWeight: FontWeight.w400,
            color: context.palette.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.authResetSubtitle,
          style: GoogleFonts.manrope(
            fontSize: 14,
            color: context.palette.textSecondary,
          ),
        ),
        const SizedBox(height: 32),
        TextField(
          controller: _emailController,
          decoration: InputDecoration(
            labelText: l10n.authEmailLabel,
            prefixIcon: const Icon(Icons.email_outlined),
          ),
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          autofocus: true,
          onSubmitted: (_) => _isSendingReset ? null : _sendPasswordReset(),
        ),
        if (_fieldError != null) ...[
          const SizedBox(height: 12),
          Text(
            _fieldError!(l10n),
            style: GoogleFonts.manrope(
                fontSize: 13, color: context.palette.danger),
          ),
        ],
        const SizedBox(height: 24),
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: _isSendingReset ? null : _sendPasswordReset,
            child: _isSendingReset
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: context.palette.textMuted,
                    ),
                  )
                : Text(
                    l10n.authSendResetLink,
                    style: GoogleFonts.manrope(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: TextButton(
            onPressed: _isSendingReset
                ? null
                : () => setState(() {
                      _showForgotPassword = false;
                      _fieldError = null;
                    }),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              l10n.authBackToSignIn,
              style: GoogleFonts.manrope(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.palette.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Login / Sign-up form ──────────────────────────────────────────────────
  Widget _buildForm() {
    if (_awaitingConfirmationFor != null) return _buildAwaitingConfirmation();
    if (_alreadyRegisteredEmail != null) return _buildAlreadyRegistered();
    if (_resetSentTo != null) return _buildResetSent();
    if (_showForgotPassword) return _buildForgotPasswordForm();

    final l10n = AppLocalizations.of(context);

    // Marks the fields as a login form for the browser's password manager
    // (Flutter web draws its own fields, so without this none is offered).
    // cancel on dispose: only a successful sign-in/sign-up saves (see _submit).
    return AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.returnTo != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: context.palette.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.lock_outline,
                    size: 18, color: context.palette.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.authSignInToOpenConversation,
                    style: GoogleFonts.manrope(
                        fontSize: 13, color: context.palette.textPrimary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
        if (widget.justConfirmed) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: context.palette.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.check_circle_outline,
                    size: 18, color: context.palette.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.authEmailConfirmed,
                    style: GoogleFonts.manrope(
                        fontSize: 13, color: context.palette.textPrimary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
        if (widget.recoveryLinkExpired) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: context.palette.danger.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.error_outline,
                    size: 18, color: context.palette.danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.authResetLinkInvalid,
                    style: GoogleFonts.manrope(
                        fontSize: 13, color: context.palette.textPrimary),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _showForgotPassword = true),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    l10n.authSendNewOne,
                    style: GoogleFonts.manrope(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: context.palette.primary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
        Text(
          _isLogin ? l10n.authWelcomeBack : l10n.authCreateAccount,
          style: GoogleFonts.marcellus(
            fontSize: 26,
            fontWeight: FontWeight.w400,
            color: context.palette.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _isLogin
              ? l10n.authSignInSubtitle
              : l10n.authSignUpSubtitle,
          style: GoogleFonts.manrope(
            fontSize: 14,
            color: context.palette.textSecondary,
          ),
        ),
        const SizedBox(height: 32),
        // Email
        TextField(
          controller: _emailController,
          decoration: InputDecoration(
            labelText: l10n.authEmailLabel,
            prefixIcon: const Icon(Icons.email_outlined),
          ),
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
            helperMaxLines: 2,
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: IconButton(
                icon: Icon(
                  _showPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 20,
                  color: context.palette.textMuted,
                ),
                splashRadius: 22,
                tooltip: _showPassword
                    ? l10n.authHidePassword
                    : l10n.authShowPassword,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: EdgeInsets.zero,
                onPressed: () =>
                    setState(() => _showPassword = !_showPassword),
              ),
            ),
          ),
          obscureText: !_showPassword,
          textInputAction:
              _isLogin ? TextInputAction.done : TextInputAction.next,
          onSubmitted: (_) => _isLoading ? null : _submit(),
        ),
        if (_isLogin) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _isLoading
                  ? null
                  : () => setState(() {
                        _showForgotPassword = true;
                        _fieldError = null;
                      }),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                l10n.authForgotPassword,
                style: GoogleFonts.manrope(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.palette.primary,
                ),
              ),
            ),
          ),
        ],
        // Confirm password — sign-up only. A typo here otherwise locks the host
        // out of an account they can no longer guess the password to.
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
              prefixIcon: const Icon(Icons.lock_outline),
            ),
            obscureText: !_showPassword,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _isLoading ? null : _submit(),
          ),
        ],
        if (_fieldError != null) ...[
          const SizedBox(height: 12),
          Text(
            _fieldError!(l10n),
            style: GoogleFonts.manrope(
                fontSize: 13, color: context.palette.danger),
          ),
        ],
        const SizedBox(height: 24),
        // Primary action
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: _isLoading ? null : _submit,
            child: _isLoading
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: context.palette.textMuted,
                    ),
                  )
                : Text(
                    _isLogin ? l10n.authSignInButton : l10n.authSignUpButton,
                    style: GoogleFonts.manrope(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 20),
        // Toggle login/signup
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _isLogin ? l10n.authNoAccount : l10n.authHaveAccount,
              style: GoogleFonts.manrope(
                  fontSize: 13, color: context.palette.textSecondary),
            ),
            TextButton(
              onPressed: _isLoading
                  ? null
                  : () => setState(() {
                        _isLogin = !_isLogin;
                        _fieldError = null;
                        _confirmController.clear();
                      }),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                _isLogin ? l10n.authSignUpLink : l10n.authSignInLink,
                style: GoogleFonts.manrope(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.palette.primary,
                ),
              ),
            ),
          ],
        ),
      ],
      ),
    );
  }
}

/// Supabase's messages are English; the common ones are translated.
String _serverMessage(BuildContext context, AuthException e) {
  final l10n = AppLocalizations.of(context);
  if (l10n.localeName == 'en') return e.message;
  return switch (e.code) {
    'invalid_credentials' => l10n.authErrorInvalidCredentials,
    'email_not_confirmed' => l10n.authErrorEmailNotConfirmed,
    'weak_password' => l10n.authErrorWeakPassword,
    'email_address_invalid' => l10n.authErrorInvalidEmail,
    'over_email_send_rate_limit' ||
    'over_request_rate_limit' =>
      l10n.authErrorTooManyAttempts,
    _ => e.message,
  };
}

/// Globe + the current language's own name; opens a menu of every language.
class _LanguageMenu extends StatefulWidget {
  const _LanguageMenu();

  @override
  State<_LanguageMenu> createState() => _LanguageMenuState();
}

class _LanguageMenuState extends State<_LanguageMenu> {
  // MenuAnchor needs the button's node to move focus between it and the menu.
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    final style = GoogleFonts.manrope(fontSize: 13, fontWeight: FontWeight.w600);
    return MenuAnchor(
      childFocusNode: _focus,
      // Lines the menu's right edge up with the button's, inside the screen.
      alignmentOffset: const Offset(-48, 6),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(p.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.border),
        )),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
      ),
      menuChildren: [
        for (final locale in pickerLocales)
          // Screen readers hear a radio choice, so the current one is marked.
          MergeSemantics(
              child: Semantics(
            inMutuallyExclusiveGroup: true,
            checked: locale.languageCode == l10n.localeName,
            child: MenuItemButton(
              onPressed: () => localeController.choose(locale.languageCode),
              style: MenuItemButton.styleFrom(
                minimumSize: const Size(140, 44),
                foregroundColor: p.textPrimary,
                textStyle: style,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              trailingIcon: locale.languageCode == l10n.localeName
                  ? Icon(Icons.check_rounded, size: 18, color: p.primary)
                  : const SizedBox(width: 18),
              child: Text(lookupAppLocalizations(locale).languageName),
            ),
          )),
      ],
      builder: (context, menu, _) => Tooltip(
        message: l10n.languageLabel,
        child: OutlinedButton.icon(
          focusNode: _focus,
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          style: OutlinedButton.styleFrom(
            backgroundColor: p.surface,
            foregroundColor: p.textPrimary,
            side: BorderSide(color: p.border),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            textStyle: style,
          ),
          icon: const Icon(Icons.language_rounded, size: 18),
          label: Text(l10n.languageName),
        ),
      ),
    );
  }
}

// ── Subtle dot-grid background for brand panel ────────────────────────────
class _DotPatternPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..style = PaintingStyle.fill;
    const spacing = 28.0;
    const radius = 1.5;
    for (double x = 0; x < size.width; x += spacing) {
      for (double y = 0; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
