import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';

/// Pieces of the old dashboard body, moved as they were (R0, 2026-12-18) so
/// the Home, Chats and Properties tabs share one loading / error / empty
/// treatment.

/// Spinner while the first load runs, the "try again" card when it failed,
/// otherwise [builder]. Before one load has succeeded an empty list means "we
/// don't know", never "this host has no properties".
class LoadGate extends StatelessWidget {
  final DashboardData data;
  final Widget Function() builder;
  const LoadGate({super.key, required this.data, required this.builder});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (data.loading) {
      return Center(child: CircularProgressIndicator(color: palette.primary));
    }
    if (!data.loadedOnce) return DashboardLoadError(data: data);
    return builder();
  }
}

class DashboardLoadError extends StatelessWidget {
  final DashboardData data;
  const DashboardLoadError({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded,
                size: 48, color: palette.textSecondary),
            const SizedBox(height: 16),
            Text(
              l10n.dashLoadError,
              textAlign: TextAlign.center,
              style: GoogleFonts.manrope(
                  fontSize: 15, color: palette.textPrimary, height: 1.5),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: data.loadProperties,
              child: Text(l10n.dashTryAgain),
            ),
          ],
        ),
      ),
    );
  }
}

/// A host with no properties yet: one sentence and the gold button.
class DashboardEmpty extends StatelessWidget {
  final DashboardData data;
  const DashboardEmpty({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = AppLocalizations.of(context);
    return LayoutBuilder(builder: (ctx, constraints) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(40, 40, 40, 40),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.brand,
                    ),
                    child: Icon(Icons.home_work_rounded,
                        size: 48, color: palette.onFill),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    l10n.dashWelcomeTitle,
                    style: GoogleFonts.marcellus(
                        fontSize: 22,
                        fontWeight: FontWeight.w400,
                        color: palette.textPrimary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.dashWelcomeBody,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.manrope(
                        fontSize: 14,
                        color: palette.textSecondary,
                        height: 1.5),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: data.openAddProperty,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(l10n.dashAddFirst),
                    style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 14)),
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

/// The four host-impact tiles (`get_host_stats`), as the old dashboard drew
/// them. Hidden when the stats did not load.
class HostStatsStrip extends StatelessWidget {
  final Map<String, dynamic>? stats;
  final double topInset;
  const HostStatsStrip({super.key, required this.stats, required this.topInset});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    if (s == null) return const SizedBox.shrink();
    final palette = context.palette;
    final l10n = AppLocalizations.of(context);
    final replies = '${s['alfred_replies'] ?? 0}';
    final hours = '${hoursNumber(s['hours_saved'])}h';
    final autop = s['autopilot_rate'] == null
        ? '—'
        : '${(s['autopilot_rate'] as num).round()}%';
    final guests = '${s['guests_helped'] ?? 0}';
    final tiles = <Widget>[
      _tile(palette, Icons.smart_toy_outlined, replies, l10n.dashStatReplies),
      _tile(palette, Icons.schedule_rounded, hours, l10n.dashStatHours),
      _tile(palette, Icons.auto_mode_rounded, autop, l10n.dashStatAutopilot),
      _tile(palette, Icons.groups_outlined, guests, l10n.dashStatGuests),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(16, topInset, 16, 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (int i = 0; i < tiles.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              tiles[i],
            ],
          ],
        ),
      ),
    );
  }

  Widget _tile(AppPalette palette, IconData icon, String value, String label) {
    return Container(
      constraints: const BoxConstraints(minWidth: 116),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: palette.glassTint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: palette.primary),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: GoogleFonts.marcellus(
                  fontSize: 18,
                  fontWeight: FontWeight.w400,
                  color: palette.textPrimary,
                ),
              ),
              Text(
                label,
                style: GoogleFonts.manrope(
                    fontSize: 11, color: palette.textSecondary),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// hours_saved (a numeric like 1.9 or 2.0) → "1.9" / "2".
String hoursNumber(dynamic v) {
  final n = (v is num) ? v : 0;
  final s = n.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}
