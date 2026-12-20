import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/utils/guest_state.dart';
import 'package:the_ingestor/utils/home_summary.dart';

final now = DateTime.utc(2026, 12, 19, 18);
String at(Duration d) => now.add(d).toIso8601String();
const day = Duration(days: 1);

/// A chat as the dashboard holds it. [from]/[to] are stay offsets from now.
Map<String, dynamic> conv(String id,
        {bool needs = false,
        String? reason,
        String mode = 'autopilot',
        bool wrote = false,
        Duration? from,
        Duration? to,
        bool confirmed = true,
        String home = 'p1'}) =>
    {
      'id': id,
      'booking_id': 'b-$id',
      'property_id': home,
      'guestName': id,
      'requires_attention': needs,
      'escalation_reason': reason,
      'mode': mode,
      'has_guest_message': wrote,
      'stay_check_in': from == null ? null : at(from),
      'stay_check_out': to == null ? null : at(to),
      'stay_timezone':
          from == null || !confirmed ? null : 'America/Mexico_City',
    };

Map<String, dynamic> guest(String id,
        {required Duration out, bool confirmed = true}) =>
    {
      'booking_id': 'b-$id',
      'property_id': 'p1',
      'name': id,
      'check_in': at(out - day * 3),
      'check_out': at(out),
      'stay_timezone': confirmed ? 'America/Mexico_City' : null,
    };

bool never(String _) => false;

({String? who, CardLine line}) pick(List<Map<String, dynamic>> convs,
    {bool Function(String) active = never}) {
  final sorted = [...convs]..sort((a, b) => compareConversations(a, b, now));
  final g = cardGuest(sorted, alfredActive: active, now: now);
  return (who: g.conv?['id'] as String?, line: g.line);
}

void main() {
  test('greeting borders', () {
    GreetingTime at_(int h) => greetingTime(DateTime(2026, 12, 19, h));
    expect(at_(4), GreetingTime.night);
    expect(at_(5), GreetingTime.morning);
    expect(at_(11), GreetingTime.morning);
    expect(at_(12), GreetingTime.afternoon);
    expect(at_(18), GreetingTime.afternoon);
    expect(at_(19), GreetingTime.night);
  });

  test('first name: nickname, else display name, else none', () {
    expect(firstName('  Ilse Marie ', 'Other'), 'Ilse');
    expect(firstName('', 'Ana Pérez'), 'Ana');
    expect(firstName(null, '   '), isNull);
    expect(firstName(null, null), isNull);
  });

  test('summary counts urgent, needs and homes with a running stay', () {
    final s = homeSummary([
      conv('a', needs: true, reason: 'emergency_fire'),
      conv('b', needs: true),
      conv('c', from: -day, to: day),
      conv('d', from: -day, to: day),
      conv('e', from: -day, to: day, home: 'p2'),
      conv('f', from: day, to: day * 2, home: 'p3'),
      conv('g', from: -day, to: day, confirmed: false, home: 'p4'),
    ], now);
    expect(s, (urgent: 1, needs: 1, homesWithGuests: 2));
    expect(homeSummary([], now), (urgent: 0, needs: 0, homesWithGuests: 0));
  });

  group('card guest', () {
    final ended = conv('ended', wrote: true, from: -day * 3, to: -day);
    final upcoming = conv('upcoming', from: day, to: day * 3);

    test('an ended guest who wrote never wins over an upcoming quiet one', () {
      // conversationPriority ranks the ended one first; the card must not.
      expect(conversationPriority(ended, now),
          lessThan(conversationPriority(upcoming, now)));
      expect(pick([ended, upcoming]),
          (who: 'upcoming', line: CardLine.upcoming));
    });

    test('order: needs > writing/answering > in stay > upcoming > other', () {
      final stay = conv('stay', from: -day, to: day);
      final host = conv('host', mode: 'intervene', wrote: true);
      final other = conv('other', wrote: true);
      expect(pick([stay, conv('n', needs: true), host]).line, CardLine.needs);
      expect(pick([stay, host, upcoming]), (who: 'host', line: CardLine.answering));
      expect(pick([stay, conv('w', wrote: true)], active: (id) => id == 'w'),
          (who: 'w', line: CardLine.writing));
      expect(pick([other, upcoming, stay]).line, CardLine.inStay);
      expect(pick([other, upcoming]).line, CardLine.upcoming);
      expect(pick([other, ended]), (who: 'other', line: CardLine.wrote));
      expect(pick([conv('q'), ended]), (who: 'q', line: CardLine.unused));
      expect(pick([ended]), (who: 'ended', line: CardLine.ended));
      expect(pick([]), (who: null, line: CardLine.none));
    });

    test('the nearest upcoming stay wins', () {
      final later = conv('later', wrote: true, from: day * 5, to: day * 7);
      expect(pick([later, upcoming]).who, 'upcoming');
    });

    test('emergency before a plain needs-you', () {
      expect(
          pick([
            conv('n', needs: true),
            conv('e', needs: true, reason: 'emergency_fire'),
          ]),
          (who: 'e', line: CardLine.emergency));
    });

    test('unconfirmed past dates are not an ended stay', () {
      expect(
          pick([conv('u', from: -day * 3, to: -day, confirmed: false)]).line,
          CardLine.unused);
    });

    test('an ended chat leaves the card neutral', () {
      CardState wash(List<Map<String, dynamic>> c) =>
          homeCardState(c, alfredActive: never, now: now);
      expect(wash([ended]), CardState.neutral);
      expect(wash([ended, conv('q')]), CardState.neutral);
      expect(wash([ended, conv('n', needs: true)]), CardState.amber);
    });
  });

  group('bell homes', () {
    Map<String, dynamic> home(String id, String status,
            {bool trained = true, Map<String, dynamic>? retry}) =>
        {
          'id': id,
          'status': status,
          'master_json': trained ? <String, dynamic>{} : null,
          'scrape_retry': retry,
        };
    final gaveUp = {'attempts': 2, 'next_retry_at': null};

    test('one row per home, most pressing first', () {
      final rows = homeNeeds([
        home('nolink', 'Trained'),
        home('link', 'Trained', retry: gaveUp),
        home('stopped', '', trained: false),
        home('error', 'Ingest_Error'),
        home('conflict', 'Conflict_Pending'),
        home('linked', 'Trained'),
        home('training', 'Training'),
      ], {
        'linked'
      });
      expect([for (final r in rows) r.home['id']],
          ['conflict', 'error', 'stopped', 'training', 'link', 'nolink']);
    });

    test('a link being read again is not a problem', () {
      expect(
          setupNeed(home('r', 'Trained', retry: {...gaveUp, 'retrying': true})),
          isNull);
    });

    test('dot: chats or problems, never a home that only lacks a link', () {
      final onlyNoLink = homeNeeds([home('a', 'Trained')], {});
      expect(bellDot(0, onlyNoLink), isFalse);
      expect(bellDot(1, onlyNoLink), isTrue);
      expect(bellDot(0, homeNeeds([home('b', 'Conflict_Pending')], {})), isTrue);
      expect(bellDot(0, []), isFalse);
    });
  });

  group('ended stays', () {
    List<(String, EndedStay)> rows(List<Map<String, dynamic>> guests,
            List<Map<String, dynamic>> convs,
            {Set<String> archived = const {}}) =>
        [
          for (final r in endedStays(guests, convs, archived, now))
            (r.guest['name'] as String, r.kind),
        ];
    Map<String, dynamic> open(String id, {bool needs = false}) =>
        conv(id, needs: needs);

    test('A archived, B ended today, C archivable', () {
      expect(
          rows([
            guest('a', out: -const Duration(hours: 3)),
            guest('b', out: -const Duration(hours: 5)),
            guest('c', out: -day * 2),
          ], [
            open('b'),
            open('c')
          ], archived: {
            'b-a'
          }),
          [
            ('a', EndedStay.archived),
            ('b', EndedStay.ended),
            ('c', EndedStay.archivable),
          ]);
    });

    test('the 24 h border', () {
      const almost = Duration(hours: 23, minutes: 59);
      const full = Duration(hours: 24);
      expect(rows([guest('x', out: -almost)], [open('x')]),
          [('x', EndedStay.ended)]);
      expect(rows([guest('x', out: -full)], [open('x')]),
          [('x', EndedStay.archivable)]);
      expect(rows([guest('x', out: -almost)], [], archived: {'b-x'}),
          [('x', EndedStay.archived)]);
      expect(rows([guest('x', out: -full)], [], archived: {'b-x'}), isEmpty);
    });

    test('no row: unconfirmed, needs host, still staying, never had a chat', () {
      expect(rows([guest('x', out: -day, confirmed: false)], [open('x')]),
          isEmpty);
      expect(rows([guest('x', out: -day * 2)], [open('x', needs: true)]),
          isEmpty);
      expect(rows([guest('x', out: day)], [open('x')]), isEmpty);
      expect(rows([guest('x', out: -const Duration(hours: 3))], []), isEmpty);
    });

    test('only recent, confirmed stays without a chat are looked up', () {
      expect(
          endedWithoutChat([
            guest('a', out: -const Duration(hours: 3)),
            guest('old', out: -day * 2),
            guest('open', out: -const Duration(hours: 3)),
            guest('u', out: -const Duration(hours: 3), confirmed: false),
          ], [
            open('open')
          ], now),
          ['b-a']);
    });
  });
}
