import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'glass_panel.dart';
import 'training/tips_card.dart';

/// The 3 screens of the Add Property walkthrough panel. Deliberately never
/// referred to as "steps" elsewhere in the app — that word is reserved for
/// guide.html's own 1-6 step numbering, and reusing it here caused real
/// confusion between the two. The screen decides where it sits: docked beside
/// the form from 1000 px, in the page flow above the highlighted section below.
enum WalkthroughScreen { url, upload, train }

class AddPropertyWalkthroughPanel extends StatelessWidget {
  final WalkthroughScreen current;
  final ValueChanged<WalkthroughScreen> onScreenChange;
  final VoidCallback onDismiss;

  const AddPropertyWalkthroughPanel({
    super.key,
    required this.current,
    required this.onScreenChange,
    required this.onDismiss,
  });

  static const _order = [
    WalkthroughScreen.url,
    WalkthroughScreen.upload,
    WalkthroughScreen.train,
  ];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = AppLocalizations.of(context);
    final index = _order.indexOf(current);
    final isLast = index == _order.length - 1;

    final (title, body) = switch (current) {
      WalkthroughScreen.url => (l10n.r8WtUrlTitle, l10n.r8WtUrlBody),
      WalkthroughScreen.upload => (
          l10n.r8WtUploadTitle,
          null, // rendered as the shared tips list below
        ),
      WalkthroughScreen.train => (l10n.r8WtTrainTitle, l10n.r8WtTrainBody),
    };

    Widget bullets(List<String> tips) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final tip in tips)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text('•  $tip',
                    style: GoogleFonts.manrope(
                        fontSize: 13,
                        height: 1.4,
                        color: palette.textSecondary)),
              ),
          ],
        );

    return GlassPanel(
      radius: 20,
      blurSigma: AppTheme.glassBlurSigmaHeavy,
      tint: palette.glassTintHeavy,
      padding: const EdgeInsets.fromLTRB(18, 12, 10, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                l10n.r8WtCount(index + 1, _order.length),
                style: GoogleFonts.manrope(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                  color: palette.brand,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: l10n.r8WtClose,
                onPressed: onDismiss,
                icon: Icon(Icons.close_rounded,
                    size: 18, color: palette.textSecondary),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.manrope(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                if (body != null)
                  Text(
                    body,
                    style: GoogleFonts.manrope(
                        fontSize: 13.5,
                        height: 1.5,
                        color: palette.textSecondary),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.r8TipsGold.toUpperCase(),
                          style: GoogleFonts.manrope(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                              color: palette.warning)),
                      const SizedBox(height: 4),
                      bullets(goldTips(l10n)),
                      const SizedBox(height: 8),
                      Text(l10n.r8TipsAlso.toUpperCase(),
                          style: GoogleFonts.manrope(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                              color: palette.success)),
                      const SizedBox(height: 4),
                      bullets(alsoHelpsTips(l10n)),
                      Text(l10n.r8TipsClosing,
                          style: GoogleFonts.manrope(
                              fontSize: 12.5,
                              fontStyle: FontStyle.italic,
                              color: palette.textSecondary)),
                    ],
                  ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    if (index > 0)
                      TextButton(
                        onPressed: () => onScreenChange(_order[index - 1]),
                        child: Text(l10n.r8Back),
                      ),
                    const Spacer(),
                    FilledButton(
                      onPressed: isLast
                          ? onDismiss
                          : () => onScreenChange(_order[index + 1]),
                      child: Text(isLast ? l10n.r8WtDone : l10n.r8WtNext),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
