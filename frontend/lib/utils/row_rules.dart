// The rules of a Properties row (restyle R3), pure so they can be unit-tested.

import 'home_summary.dart';
import 'property_phase.dart';
import 'relative_time.dart';

/// What a row offers: [fix] is the setup step's button, [delete] "Eliminar",
/// [menu] the ⋮ of a ready home, [open] whether tapping opens the details
/// (never during a first training or a retraining).
({HomeNeed? fix, bool delete, bool menu, bool open}) rowActions(
    Map<String, dynamic> home) {
  final phase = propertyPhase(home);
  final training = phase == PropertyPhase.processing;
  final fix = training ? null : setupNeed(home);
  return (
    fix: fix,
    delete: training || fix == HomeNeed.stopped,
    menu: phase == PropertyPhase.ready,
    open: !training,
  );
}

/// The confirmed stay a ready home's line speaks about: the one in progress,
/// else the next one. Null when there is none.
({bool staying, DateTime from, DateTime to})? currentStay(
    Iterable<Map<String, dynamic>> convs, DateTime now) {
  DateTime? from, to;
  for (final c in convs) {
    if (c['archived_at'] != null || c['stay_timezone'] == null) continue;
    final ci = parseTime(c['stay_check_in']);
    final co = parseTime(c['stay_check_out']);
    if (ci == null || co == null || !now.isBefore(co)) continue;
    if (from == null || ci.isBefore(from)) {
      from = ci;
      to = co;
    }
  }
  if (from == null) return null;
  return (staying: !now.isBefore(from), from: from, to: to!);
}
