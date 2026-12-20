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

/// hours_saved (a numeric like 1.9 or 2.0) → "1.9" / "2".
String hoursNumber(dynamic v) {
  final n = (v is num) ? v : 0;
  final s = n.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}
