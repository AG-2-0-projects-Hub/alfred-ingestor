import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../glass_panel.dart';

// The tips are shared with guide.html's Step 3 ("Gold for Sebastian" / "Also
// helps"): keep both in sync by hand when either changes.
List<String> goldTips(AppLocalizations l) =>
    [l.r8TipGold1, l.r8TipGold2, l.r8TipGold3, l.r8TipGold4];

List<String> alsoHelpsTips(AppLocalizations l) => [
      l.r8TipAlso1,
      l.r8TipAlso2,
      l.r8TipAlso3,
      l.r8TipAlso4,
      l.r8TipAlso5,
      l.r8TipAlso6,
      l.r8TipAlso7,
    ];

/// "What helps Sebastian most": closed by default so the drop zone stays near
/// the top; one tap opens both lists (restyle R8).
class TipsCard extends StatefulWidget {
  const TipsCard({super.key});

  @override
  State<TipsCard> createState() => _TipsCardState();
}

class _TipsCardState extends State<TipsCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return GlassPanel(
      radius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _open,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => setState(() => _open = !_open),
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Icon(Icons.lightbulb_outline_rounded,
                        size: 20, color: p.warning),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(l10n.r8TipsTitle,
                          style: GoogleFonts.manrope(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: p.textPrimary)),
                    ),
                    Icon(
                        _open
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        color: p.textSecondary),
                  ],
                ),
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _group(context, l10n.r8TipsGold, Icons.star_rounded,
                      p.warning, p.warningContainer, goldTips(l10n)),
                  const SizedBox(height: 10),
                  _group(context, l10n.r8TipsAlso, Icons.check_rounded,
                      p.success, p.successContainer, alsoHelpsTips(l10n)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                    child: Text(l10n.r8TipsClosing,
                        style: GoogleFonts.manrope(
                            fontSize: 13,
                            fontStyle: FontStyle.italic,
                            color: p.textSecondary)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _group(BuildContext context, String label, IconData icon, Color color,
      Color container, List<String> tips) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: container,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 8),
            Text(label,
                style: GoogleFonts.manrope(
                    fontSize: 13, fontWeight: FontWeight.w600, color: color)),
          ]),
          const SizedBox(height: 8),
          for (final tip in tips)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('•  $tip',
                  style: GoogleFonts.manrope(
                      fontSize: 13, height: 1.4, color: p.textSecondary)),
            ),
        ],
      ),
    );
  }
}
