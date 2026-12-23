import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../services/locale_controller.dart';
import '../../theme/app_theme.dart';
import '../app_window.dart';
import 'email_row.dart';
import 'profile_parts.dart';
import 'push_row.dart';
import 'telegram_row.dart';

/// "Settings": how we alert the host, and the app's language. Everything here
/// applies at once.
Future<void> showSettingsView(BuildContext context) =>
    AppWindow.show(context, (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final p = ctx.palette;
      final divider = Divider(height: 20, color: p.border);
      return AppWindow(
        title: l10n.profileRowSettings,
        quietLine: l10n.r6SettingsLine,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ProfileCard(
              title: l10n.r6AlertsTitle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PushRow(),
                  divider,
                  const TelegramRow(),
                  divider,
                  const EmailRow(),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ProfileCard(
              title: l10n.languageSectionTitle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Chips wrap, so more languages fit.
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final locale in pickerLocales)
                        ChoiceChip(
                          label: Text(
                              lookupAppLocalizations(locale).languageName),
                          selected: locale.languageCode == l10n.localeName,
                          onSelected: (_) =>
                              localeController.choose(locale.languageCode),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(l10n.languageAlertsNote,
                      style: GoogleFonts.manrope(
                          fontSize: 12, color: p.textSecondary)),
                ],
              ),
            ),
          ],
        ),
      );
    });
