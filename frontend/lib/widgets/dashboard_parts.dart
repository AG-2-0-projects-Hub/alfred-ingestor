import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import 'auth/first_run.dart';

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

/// A host with no properties yet, on Home and on Properties.
class DashboardEmpty extends StatelessWidget {
  final DashboardData data;
  const DashboardEmpty({super.key, required this.data});

  @override
  Widget build(BuildContext context) =>
      FirstRun(name: data.hostFirstName, onAdd: data.openAddProperty);
}

/// hours_saved (a numeric like 1.9 or 2.0) → "1.9" / "2".
String hoursNumber(dynamic v) {
  final n = (v is num) ? v : 0;
  final s = n.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}
