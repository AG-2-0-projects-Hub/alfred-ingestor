import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/theme_controller.dart';
import '../app_window.dart';

/// Light or dark, for this device.
Future<void> showAppearanceView(BuildContext context) =>
    AppWindow.show(context, (ctx) {
      final l10n = AppLocalizations.of(ctx);
      return AppWindow(
        title: l10n.r6Appearance,
        quietLine: l10n.r6AppearanceLine,
        child: ListenableBuilder(
          listenable: themeController,
          builder: (context, _) => Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (dark, icon, label) in [
                (false, Icons.light_mode_rounded, l10n.r6Light),
                (true, Icons.dark_mode_rounded, l10n.r6Dark),
              ])
                ChoiceChip(
                  avatar: Icon(icon, size: 18),
                  showCheckmark: false,
                  label: Text(label),
                  selected: themeController.isDark == dark,
                  onSelected: (_) {
                    if (themeController.isDark != dark) {
                      themeController.toggle();
                    }
                  },
                ),
            ],
          ),
        ),
      );
    });
