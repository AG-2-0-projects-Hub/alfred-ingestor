// B3b visual: the pill / card state rules (plan §3) and the gold-button picker
// (plan §2.6, §2.7). QA scenario T2/T3 are the browser legs.

import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/l10n/app_localizations_en.dart';
import 'package:the_ingestor/l10n/app_localizations_es.dart';
import 'package:the_ingestor/utils/guest_state.dart';
import 'package:the_ingestor/utils/property_phase.dart';

typedef M = Map<String, dynamic>;

final now = DateTime.utc(2026, 12, 9, 12);

M conv({
  String id = 'c1',
  String mode = 'autopilot',
  bool attention = false,
  String? reason,
  bool spoke = false,
  String? checkIn,
  String? checkOut,
  String? tz,
  String? archivedAt,
}) =>
    {
      'id': id,
      'mode': mode,
      'requires_attention': attention,
      'escalation_reason': reason,
      'has_guest_message': spoke,
      'stay_check_in': checkIn,
      'stay_check_out': checkOut,
      'stay_timezone': tz,
      'archived_at': archivedAt,
    };

// A stay that is running at `now`, with its dates confirmed.
M inStayConv({bool spoke = false, String mode = 'autopilot', String id = 'c1'}) =>
    conv(
      id: id,
      spoke: spoke,
      mode: mode,
      checkIn: '2026-12-08T15:00:00Z',
      checkOut: '2026-12-10T11:00:00Z',
      tz: 'America/Mexico_City',
    );

GuestState state(M c, {bool active = false}) =>
    guestState(c, alfredActive: active, now: now);

void main() {
  group('inStay', () {
    test('needs confirmed dates: no timezone means not staying', () {
      final c = inStayConv()..['stay_timezone'] = null;
      expect(inStay(c, now), isFalse);
    });
    test('check-in is inclusive, check-out exclusive (instants)', () {
      final c = conv(
          checkIn: '2026-12-09T12:00:00Z',
          checkOut: '2026-12-09T13:00:00Z',
          tz: 'UTC');
      expect(inStay(c, DateTime.utc(2026, 12, 9, 11, 59, 59)), isFalse);
      expect(inStay(c, DateTime.utc(2026, 12, 9, 12)), isTrue);
      expect(inStay(c, DateTime.utc(2026, 12, 9, 12, 59, 59)), isTrue);
      expect(inStay(c, DateTime.utc(2026, 12, 9, 13)), isFalse);
    });
    test('compares instants across offsets, not local dates', () {
      // 23:30 in Mexico City on the 8th is 05:30Z on the 9th.
      final c = conv(
          checkIn: '2026-12-08T23:30:00-06:00',
          checkOut: '2026-12-09T23:30:00-06:00',
          tz: 'America/Mexico_City');
      expect(inStay(c, DateTime.utc(2026, 12, 9, 5, 29)), isFalse);
      expect(inStay(c, DateTime.utc(2026, 12, 9, 5, 30)), isTrue);
    });
    test('missing or unparseable dates are not a stay', () {
      expect(inStay(conv(tz: 'UTC'), now), isFalse);
      expect(
          inStay(conv(checkIn: 'x', checkOut: 'y', tz: 'UTC'), now), isFalse);
    });
  });

  group('guestState priority', () {
    test('emergency > needs > alfred > stay > messaged > quiet', () {
      expect(
          state(conv(attention: true, reason: 'emergency_fire', spoke: true),
              active: true),
          GuestState.emergency);
      expect(
          state(conv(attention: true, reason: 'unknown_question', spoke: true),
              active: true),
          GuestState.needs);
      expect(state(inStayConv(spoke: true), active: true), GuestState.alfred);
      expect(state(inStayConv(spoke: true)), GuestState.stay);
      expect(state(conv(spoke: true)), GuestState.messaged);
      expect(state(conv()), GuestState.quiet);
    });
    test('an emergency reason without requires_attention is not an emergency',
        () {
      expect(state(conv(reason: 'emergency_fire', spoke: true)),
          GuestState.messaged);
    });
    test('a fresh link (no guest message yet) never lights purple', () {
      expect(state(conv(), active: true), GuestState.quiet);
    });
    test('a host-live (intervene) chat is never purple', () {
      expect(state(inStayConv(spoke: true, mode: 'intervene'), active: true),
          GuestState.stay);
      expect(state(conv(spoke: true, mode: 'intervene'), active: true),
          GuestState.messaged);
    });
    test('purple does not reorder the list', () {
      final a = inStayConv(spoke: true, id: 'a');
      final b = conv(spoke: true, id: 'b');
      // Same priority whether or not Alfred is active: activity is not an input.
      expect(conversationPriority(a, now) < conversationPriority(b, now), isTrue);
    });
    test('list order: emergency, needs, host live, stay, messaged, quiet', () {
      final order = [
        conv(attention: true, reason: 'emergency_gas'),
        conv(attention: true, reason: 'unknown_question'),
        conv(mode: 'intervene', spoke: true),
        inStayConv(spoke: true),
        conv(spoke: true),
        conv(),
      ];
      final shuffled = [...order]..shuffle();
      shuffled.sort((x, y) =>
          conversationPriority(x, now).compareTo(conversationPriority(y, now)));
      expect(shuffled, order);
    });
  });

  group('compareConversations: one order every load', () {
    M chat(String booking, String? last,
            {bool spoke = true, String mode = 'autopilot', bool attention = false}) =>
        {
          'id': 'id-$booking',
          'booking_id': booking,
          'mode': mode,
          'requires_attention': attention,
          'escalation_reason': attention ? 'unknown_question' : null,
          'has_guest_message': spoke,
          'last_message_at': last,
        };
    List<String> order(List<M> list) =>
        ([...list]..sort((a, b) => compareConversations(a, b, now)))
            .map((c) => c['booking_id'] as String)
            .toList();

    test('same bucket: the newest message is on top', () {
      final list = [
        chat('old', '2026-12-09T08:00:00Z'),
        chat('new', '2026-12-09T11:30:00Z'),
        chat('mid', '2026-12-09T10:00:00Z'),
      ];
      expect(order(list), ['new', 'mid', 'old']);
    });

    test('shuffled input always gives the same order', () {
      final list = [
        chat('a', '2026-12-09T09:00:00Z'),
        chat('b', '2026-12-09T11:00:00Z'),
        chat('c', '2026-12-09T11:00:00Z'), // same time as b: booking id decides
        chat('d', null), // no message time: last of its bucket
        chat('e', '2026-12-09T10:00:00Z', attention: true), // another bucket
        chat('f', '2026-12-09T07:00:00Z', mode: 'intervene'),
        chat('g', '2026-12-09T06:00:00Z', spoke: false),
      ];
      final want = order(list);
      expect(want, ['e', 'f', 'b', 'c', 'a', 'd', 'g']);
      for (var i = 0; i < 50; i++) {
        expect(order([...list]..shuffle()), want);
      }
    });

    test('the bucket still beats recency', () {
      final list = [
        chat('recent-but-quiet', '2026-12-09T11:59:00Z', spoke: false),
        chat('old-but-needs-you', '2026-12-01T00:00:00Z', attention: true),
      ];
      expect(order(list), ['old-but-needs-you', 'recent-but-quiet']);
    });

    test('purple does not reorder: activity is not an input', () {
      final a = chat('a', '2026-12-09T09:00:00Z');
      final b = chat('b', '2026-12-09T10:00:00Z');
      // Alfred writing in "a" changes its pill colour, not its place.
      expect(order([a, b]), ['b', 'a']);
      expect(order([b, a]), ['b', 'a']);
    });
  });

  group('cardState', () {
    bool none(String _) => false;
    CardState card(List<M> cs, {Set<String> active = const {}}) =>
        cardState(cs, alfredActive: active.contains, now: now);

    test('no guests: neutral', () => expect(card([]), CardState.neutral));
    test('a quiet guest: neutral', () => expect(card([conv()]), CardState.neutral));
    test('someone has written: messaged',
        () => expect(card([conv(spoke: true)]), CardState.messaged));
    test('a guest in their stay: green',
        () => expect(card([inStayConv()]), CardState.green));
    test('Sebastian active: green (never purple)', () {
      expect(card([conv(id: 'x', spoke: true)], active: {'x'}), CardState.green);
    });
    test('needs you beats green; emergency beats needs', () {
      final needs = conv(id: 'n', attention: true, reason: 'x', spoke: true);
      final emergency =
          conv(id: 'e', attention: true, reason: 'emergency_gas', spoke: true);
      expect(card([inStayConv(), needs]), CardState.amber);
      expect(card([needs, inStayConv(), emergency]), CardState.red);
    });
    test('archived conversations do not count', () {
      expect(
          card([
            conv(attention: true, reason: 'emergency_gas', archivedAt: '2026-12-01')
          ]),
          CardState.neutral);
    });
    test('active map ignored when empty', () {
      expect(cardState([conv(spoke: true)], alfredActive: none, now: now),
          CardState.messaged);
    });
  });

  group('propertyPhase', () {
    M prop(String status, {bool master = false, String? beat}) => {
          'id': status,
          'status': status,
          'master_json': master ? <String, dynamic>{} : null,
          'ingest_heartbeat_at': beat,
        };
    final fresh = DateTime.now().toUtc().toIso8601String();
    final old =
        DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String();

    test('ready: trained statuses, or ingested with a master_json', () {
      for (final s in ['Trained', 'Active', 'Resolved', 'Merged']) {
        expect(propertyPhase(prop(s)), PropertyPhase.ready, reason: s);
      }
      expect(propertyPhase(prop('Ingested', master: true)), PropertyPhase.ready);
      expect(propertyPhase(prop('Ingested', beat: fresh)),
          PropertyPhase.processing);
    });
    test('processing vs stalled by heartbeat', () {
      expect(propertyPhase(prop('Training', beat: fresh)),
          PropertyPhase.processing);
      expect(propertyPhase(prop('Training', beat: old)), PropertyPhase.stalled);
      expect(propertyPhase(prop('Merging')), PropertyPhase.stalled);
    });
    test('conflict, error, stopped, other', () {
      expect(propertyPhase(prop('Conflict_Pending')), PropertyPhase.conflict);
      expect(propertyPhase(prop('Ingest_Error')), PropertyPhase.error);
      expect(propertyPhase(prop('')), PropertyPhase.stopped);
      expect(propertyPhase(prop('', master: true)), PropertyPhase.other);
      expect(propertyPhase(prop('Scraped')), PropertyPhase.other);
    });
    test('the not-ready reasons the menu shows, in both languages', () {
      final en = AppLocalizationsEn();
      expect(notReadyReason(en, PropertyPhase.processing), 'Still training');
      expect(notReadyReason(en, PropertyPhase.stalled), 'Still training');
      expect(notReadyReason(en, PropertyPhase.conflict), 'Resolve conflicts first');
      expect(notReadyReason(en, PropertyPhase.error), 'Training failed');
      expect(notReadyReason(en, PropertyPhase.stopped), 'Training stopped');
      expect(notReadyReason(AppLocalizationsEs(), PropertyPhase.processing),
          'Todavía entrenando');
    });
  });

  group('pickGold: one gold button in the shell', () {
    M p(String id, String status, {bool master = false}) => {
          'id': id,
          'status': status,
          'master_json': master ? <String, dynamic>{} : null,
          'ingest_heartbeat_at': DateTime.now().toUtc().toIso8601String(),
        };

    test('no properties: none (the empty state has its own gold button)', () {
      expect(pickGold([], 0), GoldKind.none);
      expect(pickGold([], 2), GoldKind.none);
    });
    test('a guest needs the host: Reply, whatever else is true', () {
      expect(pickGold([p('a', 'Trained'), p('b', 'Conflict_Pending')], 1),
          GoldKind.reply);
      expect(pickGold([p('a', 'Training')], 3), GoldKind.reply);
    });
    test('calm with a ready property: + New link', () {
      expect(pickGold([p('a', 'Trained'), p('b', 'Training')], 0),
          GoldKind.newLink);
    });
    test('calm but nothing ready: none (disabled, with a reason)', () {
      expect(pickGold([p('a', 'Training')], 0), GoldKind.none);
      expect(pickGold([p('a', 'Conflict_Pending'), p('b', 'Error')], 0),
          GoldKind.none);
    });
  });

  group('activeChats: Reply and the Chats tab', () {
    M c(String id, {bool attention = false, String? reason, bool archived = false,
        String last = '2026-12-09T10:00:00Z', String mode = 'autopilot'}) =>
        {
          'id': id,
          'booking_id': 'b$id',
          'property_id': 'p1',
          'requires_attention': attention,
          'escalation_reason': reason,
          'archived_at': archived ? '2026-12-01T00:00:00Z' : null,
          'last_message_at': last,
          'mode': mode,
          'has_guest_message': true,
        };

    test('needs-host only: emergency first, archived and calm ones left out', () {
      final rows = activeChats([
        c('calm'),
        c('needs', attention: true, reason: 'host_requested'),
        c('fire', attention: true, reason: 'emergency_fire'),
        c('old', attention: true, archived: true),
      ], now, needsHostOnly: true);
      expect([for (final r in rows) r['id']], ['fire', 'needs']);
    });
    test('all active chats keep the one order, newest first inside a bucket', () {
      final rows = activeChats([
        c('quietOld', last: '2026-12-01T10:00:00Z'),
        c('quietNew', last: '2026-12-09T11:00:00Z'),
        c('needs', attention: true),
      ], now);
      expect([for (final r in rows) r['id']], ['needs', 'quietNew', 'quietOld']);
    });
    test('nothing needs the host: empty', () {
      expect(activeChats([c('a'), c('b')], now, needsHostOnly: true), isEmpty);
    });
  });
}
