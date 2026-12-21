import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/utils/chat_list.dart';

Map<String, dynamic> chat(String id,
        {String guest = 'Ana',
        String home = 'p1',
        bool needs = false,
        String? reason,
        String? last,
        Object? archived}) =>
    {
      'id': id,
      'booking_id': 'b$id',
      'property_id': home,
      'guestName': guest,
      'requires_attention': needs,
      'escalation_reason': reason,
      'last_message_at': last,
      'archived_at': archived,
    };

String name(String pid) => {'p1': 'Casa Jacaranda', 'p2': 'Ñandú Loft'}[pid] ?? '';

void main() {
  group('foldText', () {
    test('drops accents and capitals', () {
      expect(foldText('María Ñandú'), 'maria nandu');
      expect(foldText('ÁÉÍÓÚ üñ'), 'aeiou un');
    });
    test('leaves other characters alone', () {
      expect(foldText('Daniel-Ortega 2'), 'daniel-ortega 2');
    });
  });

  group('matchesQuery', () {
    test('finds the guest or the home, ignoring accents and capitals', () {
      expect(matchesQuery('MARIA', 'María López', 'Casa'), isTrue);
      expect(matchesQuery('nandu', 'Ana', 'Ñandú Loft'), isTrue);
      expect(matchesQuery('xyz', 'Ana', 'Casa'), isFalse);
    });
    test('an empty or blank query matches everything', () {
      expect(matchesQuery('', 'Ana', 'Casa'), isTrue);
      expect(matchesQuery('   ', 'Ana', 'Casa'), isTrue);
    });
  });

  group('inboxOrder', () {
    test('emergency, needs you, then the newest message', () {
      final rows = inboxOrder([
        chat('1', last: '2026-12-20T10:00:00Z'),
        chat('2', needs: true, last: '2026-12-20T09:00:00Z'),
        chat('3', last: '2026-12-20T11:00:00Z'),
        chat('4',
            needs: true,
            reason: 'emergency_gas',
            last: '2026-12-19T09:00:00Z'),
        chat('5', needs: true, last: '2026-12-20T12:00:00Z'),
      ]);
      expect([for (final r in rows) r['id']], ['4', '5', '2', '3', '1']);
    });

    test('a chat with no message goes last, ties break the same way every time',
        () {
      final a = chat('a', last: null);
      final b = chat('b', last: '2026-12-20T10:00:00Z');
      final c = chat('c', last: null);
      expect([for (final r in inboxOrder([c, a, b])) r['id']], ['b', 'a', 'c']);
      expect([for (final r in inboxOrder([a, b, c])) r['id']], ['b', 'a', 'c']);
    });

    test('archived chats never show', () {
      final rows = inboxOrder([chat('1'), chat('2', archived: '2026-12-01')]);
      expect(rows.length, 1);
    });
  });

  group('filterChats', () {
    final all = [
      chat('1', guest: 'María López', home: 'p1', needs: true),
      chat('2', guest: 'Tomás', home: 'p2'),
      chat('3', guest: 'Emma', home: 'p2', needs: true, reason: 'emergency_x'),
    ];

    test('"Te necesitan" has exactly the chats the bell counts', () {
      final needs = filterChats(all,
          filter: ChatFilter.needs, homeName: name);
      final bell = all.where((c) => c['requires_attention'] == true).length;
      expect(needs.length, bell);
      expect(needs.first['id'], '3');
    });

    test('"Activos" has every active chat', () {
      expect(
          filterChats(all, filter: ChatFilter.active, homeName: name).length,
          3);
    });

    test('search applies inside the filter, on guest and home', () {
      expect(
          [
            for (final c in filterChats(all,
                filter: ChatFilter.active, homeName: name, query: 'maria'))
              c['id']
          ],
          ['1']);
      expect(
          [
            for (final c in filterChats(all,
                filter: ChatFilter.active, homeName: name, query: 'nandu'))
              c['id']
          ],
          ['3', '2']);
      expect(
          filterChats(all,
              filter: ChatFilter.needs, homeName: name, query: 'tomas'),
          isEmpty);
    });

    test('two guests with the same name stay two rows', () {
      final twins = [
        chat('1', guest: 'Ana', home: 'p1'),
        chat('2', guest: 'Ana', home: 'p2'),
      ];
      final rows =
          filterChats(twins, filter: ChatFilter.active, homeName: name, query: 'ana');
      expect(rows.length, 2);
      expect(rows.map(chatKey).toSet().length, 2);
    });

    test('200 chats', () {
      final many = [
        for (var i = 0; i < 200; i++)
          chat('$i',
              guest: 'Guest $i',
              needs: i % 10 == 0,
              last: DateTime(2026, 12, 20, 0, i).toIso8601String()),
      ];
      final rows = filterChats(many,
          filter: ChatFilter.active, homeName: name, query: 'guest 1');
      expect(rows.isNotEmpty, isTrue);
      expect(filterChats(many, filter: ChatFilter.needs, homeName: name).length,
          20);
    });
  });

  group('holdOrder', () {
    test('rows already shown keep their place, new ones go on top', () {
      final a = chat('a'), b = chat('b'), c = chat('c'), n = chat('n');
      // A new message put c first in the fresh order and n is new.
      final held = holdOrder(['a', 'b', 'c'], [c, n, a, b]);
      expect([for (final r in held) r['id']], ['n', 'a', 'b', 'c']);
    });

    test('rows that are gone drop out', () {
      final a = chat('a'), c = chat('c');
      final held = holdOrder(['a', 'b', 'c'], [c, a]);
      expect([for (final r in held) r['id']], ['a', 'c']);
    });

    test('with nothing held, the order is the new order', () {
      final a = chat('a'), b = chat('b');
      expect([for (final r in holdOrder([], [b, a])) r['id']], ['b', 'a']);
    });
  });

  group('filterPast', () {
    test('keeps the order it came in and narrows by guest or home', () {
      final rows = [
        {'id': '1', 'guestName': 'Carlos Vega', 'property_id': 'p1'},
        {'id': '2', 'guestName': 'Sofía', 'property_id': 'p2'},
        {'id': '3', 'guestName': '', 'property_id': 'p1'},
      ];
      expect([for (final r in filterPast(rows, homeName: name)) r['id']],
          ['1', '2', '3']);
      expect(
          [for (final r in filterPast(rows, homeName: name, query: 'jacaranda')) r['id']],
          ['1', '3']);
      expect(
          [for (final r in filterPast(rows, homeName: name, query: 'sofia')) r['id']],
          ['2']);
    });
  });

  group('chatsToQuote', () {
    test('the newest 50 in the inbox order, those that need the host first', () {
      final many = [
        for (var i = 0; i < 80; i++)
          chat('$i',
              needs: i == 79,
              last: DateTime(2026, 12, 20, 0, i).toIso8601String()),
      ];
      final ids = chatsToQuote(many);
      expect(ids.length, 50);
      expect(ids.first, '79');
    });
  });
}
