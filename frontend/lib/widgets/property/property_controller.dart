import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/setup_status.dart';

/// The open home's row, kept fresh while the property page is shown (restyle
/// R4; moved as it was from the old drawer). The list query has no photos or
/// welcome setting, so the page fetches the full row once and then follows the
/// realtime stream. Updates are merged, never replaced, so a narrow select
/// cannot drop a column the stream delivered.
class PropertyController extends ChangeNotifier {
  PropertyController({
    required Map<String, dynamic> initial,
    required this.isDev,
    required this.onRefresh,
  }) : property = Map<String, dynamic>.from(initial);

  Map<String, dynamic> property;
  final bool isDev;

  /// Reloads the dashboard's list (`DashboardData.loadProperties`).
  final VoidCallback onRefresh;

  /// True once the home was soft-deleted (here or from another device).
  bool gone = false;

  StreamSubscription<List<Map<String, dynamic>>>? _sub;
  bool _disposed = false;

  String get id => property['id'] as String;
  String get status => property['status'] as String? ?? '';
  bool get hasConflict => property['Conflict_status'] == 'pending';
  Map<String, dynamic>? get masterJson =>
      property['master_json'] as Map<String, dynamic>?;

  void start() {
    _sub = Supabase.instance.client
        .from('properties')
        .stream(primaryKey: ['id'])
        .eq('id', id)
        .listen((rows) {
      if (rows.isEmpty) return;
      _merge(rows.first);
    });
    refresh();
  }

  void _merge(Map<String, dynamic> row) {
    if (_disposed) return;
    property = <String, dynamic>{...property, ...row};
    if (row['deleted_at'] != null) gone = true;
    notifyListeners();
  }

  /// Local change (e.g. master_json after "add knowledge").
  void patch(Map<String, dynamic> changes) {
    if (_disposed) return;
    property = <String, dynamic>{...property, ...changes};
    notifyListeners();
  }

  /// Guaranteed fresh fetch, independent of the realtime connection's timing
  /// (added 2026-09-17: a reopened drawer briefly showed a resolved home as
  /// still in conflict).
  Future<void> refresh() async {
    try {
      final data = await Supabase.instance.client
          .from('properties')
          .select(
              'id, name, status, airbnb_url, created_at, master_json, file_fingerprints, Conflict_status, scrape_retry, ingest_heartbeat_at, curated_photos, main_photo_url, welcome_also_english, guest_facing_name, deleted_at')
          .eq('id', id)
          .single();
      _merge(data);
      onRefresh();
    } catch (_) {}
  }

  /// The next thing waiting on the host, if anything.
  SetupStep? setupStep(AppLocalizations l) => nextStepFor(
        status,
        hasMasterJson: property['master_json'] != null,
        isDev: isDev,
        l10n: l,
      );

  // Scrape-quality failsafe (2026-09-17): the background retry gave up, the
  // host needs to fix the Airbnb link.
  bool get scrapeLinkNeedsAttention {
    final retry = property['scrape_retry'] as Map<String, dynamic>?;
    return retry != null &&
        retry['attempts'] != null &&
        retry['next_retry_at'] == null;
  }

  bool get scrapeLinkRetrying =>
      (property['scrape_retry'] as Map<String, dynamic>?)?['retrying'] == true;

  /// 'unreachable' (the fetch failed) or anything else (loaded but incomplete).
  bool get scrapeLinkUnreachable =>
      (property['scrape_retry'] as Map<String, dynamic>?)?['reason'] ==
      'unreachable';

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    super.dispose();
  }
}
