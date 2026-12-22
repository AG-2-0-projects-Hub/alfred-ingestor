import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

/// A host with no homes yet: a welcome, the three real steps and one gold
/// button. Scrolls always, so pull-to-refresh works on it.
class FirstRun extends StatelessWidget {
  final String? name;
  final VoidCallback onAdd;
  const FirstRun({super.key, required this.name, required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    // The floating top pill and bottom bar take their room as padding.
    final pad = MediaQuery.paddingOf(context);
    final quiet = GoogleFonts.manrope(
        fontSize: 14, height: 1.5, color: p.textSecondary);
    return LayoutBuilder(builder: (context, box) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
            16, pad.top + 16, 16, max(pad.bottom, 32)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minHeight: max(
                  0, box.maxHeight - pad.top - 16 - max(pad.bottom, 32))),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      name == null
                          ? l10n.r9Welcome
                          : l10n.r9WelcomeNamed(name!),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.marcellus(
                          fontSize: 28, height: 1.15, color: p.textPrimary),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(l10n.r9WelcomeBody, style: quiet),
                  const SizedBox(height: 20),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: p.border),
                      boxShadow: p.cardShadow,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Step(Icons.link_rounded, l10n.r9Step1Title,
                            l10n.r9Step1Body),
                        _Step(Icons.auto_stories_outlined, l10n.r9Step2Title,
                            l10n.r9Step2Body),
                        _Step(Icons.send_rounded, l10n.r9Step3Title,
                            l10n.r9Step3Body),
                        const SizedBox(height: 4),
                        FilledButton.icon(
                          onPressed: onAdd,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 12),
                          ),
                          icon: const Icon(Icons.add_rounded),
                          label: Text(l10n.dashAddFirst,
                              textAlign: TextAlign.center),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _Step extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  const _Step(this.icon, this.title, this.body);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: p.brand.withValues(alpha: 0.16),
              ),
              child: Icon(icon, size: 18, color: p.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: GoogleFonts.manrope(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary)),
                  const SizedBox(height: 2),
                  Text(body,
                      style: GoogleFonts.manrope(
                          fontSize: 13,
                          height: 1.45,
                          color: p.textSecondary)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
