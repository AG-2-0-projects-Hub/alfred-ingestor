import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_theme.dart';
import '../glass_panel.dart';

/// A titled card of the Perfil tab and its windows.
class ProfileCard extends StatelessWidget {
  final String title;
  final Widget child;
  const ProfileCard({super.key, required this.title, required this.child});

  @override
  Widget build(BuildContext context) => GlassPanel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(title,
                  style: GoogleFonts.marcellus(
                      fontSize: 17, color: context.palette.textPrimary)),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      );
}

/// An icon row that opens something: on the tab, and inside Help and Account.
class SectionRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? status;
  final Color? statusColor;
  final VoidCallback? onTap;
  final bool danger;
  final bool last;
  const SectionRow({
    super.key,
    required this.icon,
    required this.label,
    this.status,
    this.statusColor,
    required this.onTap,
    this.danger = false,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ink = danger ? p.danger : p.textPrimary;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            border:
                last ? null : Border(bottom: BorderSide(color: p.border)),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: danger ? ink : p.textSecondary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style: GoogleFonts.manrope(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: ink)),
                    if (status != null)
                      Text(status!,
                          style: GoogleFonts.manrope(
                              fontSize: 12,
                              color: statusColor ?? p.textSecondary)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  size: 20, color: p.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// One line saying what went wrong (or right), inside a window: a SnackBar
/// would sit behind the sheet.
class InlineNote extends StatelessWidget {
  final String text;
  final bool bad;
  const InlineNote(this.text, {super.key, this.bad = true});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
                bad
                    ? Icons.error_outline_rounded
                    : Icons.check_circle_rounded,
                size: 16,
                color: bad ? p.danger : p.success),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text,
                  style: GoogleFonts.manrope(
                      fontSize: 13, color: p.textPrimary)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The small spinner that stands in for a control while it is busy.
class Busy extends StatelessWidget {
  const Busy({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
}
