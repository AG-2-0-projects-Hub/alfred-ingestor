// Which stays a home's Reservations window lists, pure so it can be unit-tested.

typedef Stay = Map<String, dynamic>;

/// [now]: confirmed stays running; [upcoming]: confirmed, by check-in;
/// [undated]: no confirmed dates yet (`stay_timezone` null, so the stored dates
/// are placeholders). Past stays are History's, and a guest whose chats are all
/// archived is left out.
({List<Stay> now, List<Stay> upcoming, List<Stay> undated}) groupStays(
    Iterable<Stay> guests, Iterable<Stay> conversations, DateTime now) {
  final open = <Object?>{}, archived = <Object?>{};
  for (final c in conversations) {
    (c['archived_at'] == null ? open : archived).add(c['booking_id']);
  }
  final running = <Stay>[], upcoming = <Stay>[], undated = <Stay>[];
  DateTime? at(Object? raw) => DateTime.tryParse('$raw');
  for (final g in guests) {
    final id = g['booking_id'];
    if (archived.contains(id) && !open.contains(id)) continue;
    if (g['stay_timezone'] == null) {
      undated.add(g);
      continue;
    }
    final from = at(g['check_in']), to = at(g['check_out']);
    if (from == null || to == null || !now.isBefore(to)) continue;
    (now.isBefore(from) ? upcoming : running).add(g);
  }
  for (final list in [running, upcoming]) {
    list.sort((a, b) => at(a['check_in'])!.compareTo(at(b['check_in'])!));
  }
  return (now: running, upcoming: upcoming, undated: undated);
}
