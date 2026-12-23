// The rules behind Home and the bell (restyle R1): what the greeting says, which
// guest a home's card speaks about, what needs the host, and which stays have
// ended. Pure functions over the maps the dashboard already loads. Phase and
// guest state stay in property_phase.dart and guest_state.dart.

import 'guest_state.dart';
import 'property_phase.dart';

enum GreetingTime { morning, afternoon, night }

GreetingTime greetingTime(DateTime now) => switch (now.hour) {
      >= 5 && < 12 => GreetingTime.morning,
      >= 12 && < 19 => GreetingTime.afternoon,
      _ => GreetingTime.night,
    };

/// First word of the nickname, else of the display name; null when neither has one.
String? firstName(String? nickname, String? displayName) {
  for (final raw in [nickname, displayName]) {
    final word = (raw ?? '').trim().split(RegExp(r'\s+')).first;
    if (word.isNotEmpty) return word;
  }
  return null;
}

/// The summary line's three numbers. "With guests" means a confirmed stay that
/// has started ([inStay]), the same rule as the green card.
({int urgent, int needs, int homesWithGuests}) homeSummary(
    Iterable<Map<String, dynamic>> convs, DateTime now) {
  var urgent = 0;
  var needs = 0;
  final homes = <Object?>{};
  for (final c in convs) {
    if (c['archived_at'] != null) continue;
    if (isEmergencyConv(c)) {
      urgent++;
    } else if (c['requires_attention'] == true) {
      needs++;
    }
    if (inStay(c, now)) homes.add(c['property_id']);
  }
  return (urgent: urgent, needs: needs, homesWithGuests: homes.length);
}

DateTime? _instant(Object? raw) => DateTime.tryParse('$raw')?.toUtc();

/// A confirmed stay whose check-out has passed. [checkOut] / [timezone] name the
/// columns: a conversation map carries them as stay_* ([withStay]).
bool _ended(Map<String, dynamic> row, DateTime now,
    {String checkOut = 'stay_check_out', String timezone = 'stay_timezone'}) {
  final co = _instant(row[checkOut]);
  return row[timezone] != null && co != null && !now.toUtc().isBefore(co);
}

/// What a home card's one line is about.
enum CardLine {
  emergency,
  needs,
  writing,
  answering,
  inStay,
  upcoming,
  wrote,
  unused,
  ended,
  none,
}

// Who the card speaks about, best first. An ended stay never wins over another
// guest, even one who has not written yet.
int _rank(CardLine line) => switch (line) {
      CardLine.emergency || CardLine.needs => 0,
      CardLine.writing || CardLine.answering => 1,
      CardLine.inStay => 2,
      CardLine.upcoming => 3,
      CardLine.wrote || CardLine.unused => 4,
      CardLine.ended => 5,
      CardLine.none => 6,
    };

CardLine cardLineFor(Map<String, dynamic> c,
    {required bool alfredActive, required DateTime now}) {
  if (isEmergencyConv(c)) return CardLine.emergency;
  if (c['requires_attention'] == true) return CardLine.needs;
  if (guestState(c, alfredActive: alfredActive, now: now) ==
      GuestState.alfred) {
    return CardLine.writing;
  }
  if (c['mode'] == 'intervene') return CardLine.answering;
  if (inStay(c, now)) return CardLine.inStay;
  final checkIn = _instant(c['stay_check_in']);
  if (c['stay_timezone'] != null &&
      checkIn != null &&
      now.toUtc().isBefore(checkIn)) {
    return CardLine.upcoming;
  }
  if (_ended(c, now)) return CardLine.ended;
  return c['has_guest_message'] == true ? CardLine.wrote : CardLine.unused;
}

/// The one guest a home's card is about. [convs] are the home's active chats in
/// the dashboard's order; among upcoming stays the nearest one wins.
({Map<String, dynamic>? conv, CardLine line}) cardGuest(
    List<Map<String, dynamic>> convs,
    {required bool Function(String conversationId) alfredActive,
    required DateTime now}) {
  Map<String, dynamic>? best;
  var bestLine = CardLine.none;
  for (final c in convs) {
    final line = cardLineFor(c,
        alfredActive: alfredActive(c['id'] as String? ?? ''), now: now);
    final better = _rank(line) < _rank(bestLine) ||
        (line == CardLine.upcoming &&
            bestLine == CardLine.upcoming &&
            _instant(c['stay_check_in'])!
                .isBefore(_instant(best!['stay_check_in'])!));
    if (better) {
      best = c;
      bestLine = line;
    }
  }
  return (conv: best, line: bestLine);
}

/// The card's wash: [cardState] without the guests whose stay is over, so an
/// ended chat leaves the card neutral.
CardState homeCardState(List<Map<String, dynamic>> convs,
        {required bool Function(String conversationId) alfredActive,
        required DateTime now}) =>
    cardState(
        convs.where((c) =>
            cardLineFor(c,
                alfredActive: alfredActive(c['id'] as String? ?? ''),
                now: now) !=
            CardLine.ended),
        alfredActive: alfredActive,
        now: now);

/// Why a home is in the bell, most pressing first.
enum HomeNeed { conflict, failed, stopped, link, noGuestLink }

/// The setup problem a home has, if any.
HomeNeed? setupNeed(Map<String, dynamic> home) => switch (propertyPhase(home)) {
      PropertyPhase.conflict => HomeNeed.conflict,
      PropertyPhase.error => linkState(home) == LinkState.blocked
          ? HomeNeed.link
          : HomeNeed.failed,
      PropertyPhase.stopped || PropertyPhase.stalled => HomeNeed.stopped,
      _ => linkState(home) == LinkState.degraded ? HomeNeed.link : null,
    };

/// The bell's homes, one row each. [withLink]: ids of homes that already have a
/// guest link.
List<({Map<String, dynamic> home, HomeNeed need})> homeNeeds(
    List<Map<String, dynamic>> homes, Set<String> withLink) {
  final rows = <({Map<String, dynamic> home, HomeNeed need})>[];
  for (final need in HomeNeed.values) {
    for (final home in homes) {
      final own = setupNeed(home) ??
          (isPropertyReady(home) && !withLink.contains(home['id'])
              ? HomeNeed.noGuestLink
              : null);
      if (own == need) rows.add((home: home, need: need));
    }
  }
  return rows;
}

/// The bell's gold dot: a chat needs the host, or a home has a problem. A home
/// that merely has no guest link yet does not count.
bool bellDot(int needsHostCount,
        List<({Map<String, dynamic> home, HomeNeed need})> homes) =>
    needsHostCount > 0 || homes.any((h) => h.need != HomeNeed.noGuestLink);

/// A stay that has just ended: already archived (the hourly job), still open for
/// less than a day, or still open after a day (the host can archive it).
enum EndedStay { archived, ended, archivable }

const _endedWindow = Duration(hours: 24);

/// Confirmed guests whose stay is over and have no active chat, inside the day
/// in which the bell still mentions them.
Iterable<String> endedWithoutChat(Iterable<Map<String, dynamic>> guests,
    Iterable<Map<String, dynamic>> activeChats, DateTime now) {
  final active = {for (final c in activeChats) c['booking_id']};
  return [
    for (final g in guests)
      if (_ended(g, now, checkOut: 'check_out') &&
          now.toUtc().difference(_instant(g['check_out'])!) < _endedWindow &&
          !active.contains(g['booking_id']))
        g['booking_id'] as String,
  ];
}

/// The bell's ended-stay rows, latest check-out first. A chat that needs the
/// host is left out (it is already among the chats). [archived]: bookings whose
/// conversation is known to be archived; a guest who never had one gets no row.
List<({Map<String, dynamic> guest, Map<String, dynamic>? conv, EndedStay kind})>
    endedStays(
        Iterable<Map<String, dynamic>> guests,
        Iterable<Map<String, dynamic>> activeChats,
        Set<String> archived,
        DateTime now) {
  final active = {for (final c in activeChats) c['booking_id']: c};
  final rows = <({
    Map<String, dynamic> guest,
    Map<String, dynamic>? conv,
    EndedStay kind
  })>[];
  for (final g in guests) {
    if (!_ended(g, now, checkOut: 'check_out')) continue;
    final recent =
        now.toUtc().difference(_instant(g['check_out'])!) < _endedWindow;
    final conv = active[g['booking_id']];
    if (conv == null) {
      if (recent && archived.contains(g['booking_id'])) {
        rows.add((guest: g, conv: null, kind: EndedStay.archived));
      }
    } else if (conv['requires_attention'] != true) {
      rows.add((
        guest: g,
        conv: conv,
        kind: recent ? EndedStay.ended : EndedStay.archivable
      ));
    }
  }
  rows.sort((a, b) =>
      _instant(b.guest['check_out'])!.compareTo(_instant(a.guest['check_out'])!));
  return rows;
}
