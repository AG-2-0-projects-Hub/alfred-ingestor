// The name guests see for a home: properties.guest_facing_name, else the same
// fallback chain as backend/routers/guest_auth.py `_resolve_identity`.

import 'package:supabase_flutter/supabase_flutter.dart';

const int kGuestNameMaxLength = 40;
const String kGuestNameSaveError =
    "Couldn't save the name. Check your connection and try again.";
const _timeout = Duration(seconds: 15);

/// One line, single spaces. '' means the host wants no name.
String cleanGuestName(String raw) => raw.replaceAll(RegExp(r'\s+'), ' ').trim();

/// What guests are shown when no name is saved. [row] is a properties row with
/// `name` and `master_json`.
String guestNameFallback(Map<String, dynamic> row) {
  final master = row['master_json'];
  final identity = master is Map ? master['property_identity'] : null;
  final id = identity is Map ? identity : const {};
  for (final candidate in [
    id['listing_name'],
    id['property_name'],
    id['name'],
    id['property_complex_name'],
    row['name'],
  ]) {
    if (candidate is String && candidate.trim().isNotEmpty) {
      return candidate.trim();
    }
  }
  return '';
}

/// What guests see: the saved name, else the fallback.
String guestNameShown(String? saved, String fallback) {
  final name = cleanGuestName(saved ?? '');
  return name.isEmpty ? fallback : name;
}

/// The saved name (null = never set) and the fallback; null if unreadable.
Future<({String? saved, String fallback})?> loadGuestName(
    String propertyId) async {
  try {
    final row = await Supabase.instance.client
        .from('properties')
        .select('name, guest_facing_name, master_json')
        .eq('id', propertyId)
        .maybeSingle()
        .timeout(_timeout);
    if (row == null) return null;
    return (
      saved: row['guest_facing_name'] as String?,
      fallback: guestNameFallback(row),
    );
  } catch (_) {
    return null;
  }
}

/// True only when a row was really written: RLS and an expired session give
/// zero rows rather than an error.
Future<bool> saveGuestName(String propertyId, String name) async {
  try {
    final rows = await Supabase.instance.client
        .from('properties')
        .update({'guest_facing_name': cleanGuestName(name)})
        .eq('id', propertyId)
        .select('id')
        .timeout(_timeout);
    return rows.isNotEmpty;
  } catch (_) {
    return false;
  }
}
