import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../services/locale_controller.dart';
import '../../theme/app_theme.dart';
import '../aurora_background.dart';
import '../glass_panel.dart';
import '../larium_logo.dart';

/// How long a sign-in call may take before we say the connection failed.
const authTimeout = Duration(seconds: 30);

/// What to say when an auth call fails. Supabase's messages are English, so the
/// common ones are translated; a request that never got an answer says so.
String authErrorText(AppLocalizations l10n, Object e) {
  if (e is TimeoutException ||
      (e is AuthRetryableFetchException && e.statusCode == null)) {
    return l10n.r9AuthOffline;
  }
  if (e is! AuthException) return l10n.authGenericError;
  if (l10n.localeName == 'en') return e.message;
  return switch (e.code) {
    'invalid_credentials' => l10n.authErrorInvalidCredentials,
    'email_not_confirmed' => l10n.authErrorEmailNotConfirmed,
    'weak_password' => l10n.authErrorWeakPassword,
    'same_password' => l10n.r9AuthSamePassword,
    'email_address_invalid' => l10n.authErrorInvalidEmail,
    'over_email_send_rate_limit' ||
    'over_request_rate_limit' =>
      l10n.authErrorTooManyAttempts,
    _ => e.message,
  };
}

/// The page behind sign-in, sign-up, forgot and reset password: the language
/// menu, the mark with the wordmark, and one centred card.
class AuthPage extends StatelessWidget {
  final Widget child;
  const AuthPage({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.background,
      body: AuroraBackground(
        child: SafeArea(
          child: Column(
            children: [
              const Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(12, 12, 12, 4),
                  child: _LanguageMenu(),
                ),
              ),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Center(child: LariumMark(size: 64)),
                          Text(
                            LariumLogo.wordmark,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.marcellus(
                                fontSize: 32, color: p.textPrimary),
                          ),
                          const SizedBox(height: 16),
                          GlassPanel(
                            radius: 24,
                            padding: const EdgeInsets.all(24),
                            child: child,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AuthHeading extends StatelessWidget {
  final String title;
  final String? body;
  const AuthHeading(this.title, {super.key, this.body});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(title,
              style:
                  GoogleFonts.marcellus(fontSize: 26, color: p.textPrimary)),
        ),
        if (body != null) ...[
          const SizedBox(height: 6),
          Text(body!,
              style: GoogleFonts.manrope(
                  fontSize: 14, height: 1.5, color: p.textSecondary)),
        ],
      ],
    );
  }
}

/// The red line under a form. Read out as it appears.
class AuthError extends StatelessWidget {
  final String message;
  const AuthError(this.message, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(
          liveRegion: true,
          container: true,
          child: Text(message,
              style: GoogleFonts.manrope(
                  fontSize: 13, color: context.palette.danger)),
        ),
      );
}

/// The one gold button of a sign-in step.
class AuthButton extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback onPressed;
  const AuthButton(
      {super.key,
      required this.label,
      required this.onPressed,
      this.busy = false});

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy ? null : onPressed,
        // A minimum, so large text can make the button taller.
        style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
        child: busy
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: context.palette.textMuted,
                  semanticsLabel: label,
                ),
              )
            : Text(label,
                textAlign: TextAlign.center,
                style: GoogleFonts.manrope(
                    fontSize: 15, fontWeight: FontWeight.w600)),
      );
}

/// A small underlined-on-focus text link, as used under the forms.
class AuthLink extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  const AuthLink(
      {super.key, required this.label, required this.onPressed, this.color});

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: color ?? context.palette.primary,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          minimumSize: const Size(0, 40),
          textStyle:
              GoogleFonts.manrope(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        child: Text(label, textAlign: TextAlign.center),
      );
}

/// Show/hide for a password field.
class PasswordEye extends StatelessWidget {
  final bool shown;
  final VoidCallback onPressed;
  const PasswordEye({super.key, required this.shown, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: IconButton(
        icon: Icon(
          shown ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          size: 20,
          color: context.palette.textMuted,
        ),
        splashRadius: 22,
        tooltip: shown ? l10n.authHidePassword : l10n.authShowPassword,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        padding: EdgeInsets.zero,
        onPressed: onPressed,
      ),
    );
  }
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
