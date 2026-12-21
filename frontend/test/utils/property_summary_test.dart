// R4: the property page's "Lo básico" meter, the secret masking, the detail
// groups and the photo gallery's pure logic.

import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/utils/property_summary.dart';

BasicField f(String id) => basicFields.firstWhere((x) => x.id == id);

void main() {
  group('basics', () {
    test('twelve fields; none filled for an empty or missing master_json', () {
      expect(basicFields.length, 12);
      expect(basicsMeter(null), (filled: 0, total: 12));
      expect(basicsMeter({}), (filled: 0, total: 12));
    });

    test('canonical places', () {
      final m = {
        'location': {'address': 'Calle 5 #10, Tulum'},
        'check_in_out': {
          'check_in_time': '15:00',
          'check_out_time': '11:00',
          'method': 'Self check-in',
          'access_code': '4821',
        },
        'amenities': {
          'wifi': {'network_name': 'Casa', 'password': 'abc123'}
        },
        'parking': {'type': 'Street'},
        'capacity': {'max_guests': 6},
        'house_rules': {'quiet_hours': '22:00-08:00', 'pets_allowed': false},
        'emergency_contact': '911',
      };
      expect(basicsMeter(m), (filled: 12, total: 12));
      expect(basicValue(m, f('maxGuests'))!.text, '6');
    });

    test('false counts as filled (pets not allowed is an answer)', () {
      final m = {
        'house_rules': {'pets_allowed': false}
      };
      final v = basicValue(m, f('pets'))!;
      expect(v.flag, false);
      expect(basicsMeter(m).filled, 1);
    });

    test('blank strings and empty maps do not count', () {
      final m = {
        'location': {'address': '   '},
        'emergency_contact': <String, dynamic>{},
      };
      expect(basicsMeter(m).filled, 0);
    });

    // Every alias listed in the comment above basicFields: an older home that
    // keeps the value under that key counts as filled.
    test('aliases count as filled', () {
      final cases = <String, Map<String, dynamic>>{
        'address': {'location': {'full_address': 'x'}},
        'checkIn': {'check_in_check_out': {'check_in_time': '3pm'}},
        'checkOut': {'check_out': {'time': '11am'}},
        'howIn': {'check_in_check_out': {'check_in_method': 'keypad'}},
        'doorCode': {'check_in_check_out': {'lockbox_code': '1234'}},
        'wifiName': {'internet': {'network_name': 'Net'}},
        'wifiPassword': {'internet': {'password': 'pw'}},
        'parking': {'amenities': {'parking': 'Free on premises'}},
        'maxGuests': {'capacity_and_layout': {'max_guests': 4}},
        'quietHours': {'house_rules': {'quiet_hours': '10pm'}},
        'pets': {'house_rules': {'pets': {'allowed': true}}},
        'emergency': {'safety_and_emergency': {'general_emergency_number': '911'}},
      };
      for (final e in cases.entries) {
        expect(basicValue(e.value, f(e.key)), isNotNull, reason: e.key);
        expect(basicsMeter(e.value).filled, 1, reason: e.key);
      }
    });

    test('only door code and wifi password are secret', () {
      expect(basicFields.where((x) => x.secret).map((x) => x.id).toSet(),
          {'doorCode', 'wifiPassword'});
    });

    test('masked never shows the value and is 4-8 long', () {
      expect(masked('x'), '••••');
      expect(masked('abcdefghijkl'), '••••••••');
      expect(masked('abcdef').contains('a'), false);
    });
  });

  group('details', () {
    test('leaves shown in the basics are left out; internal keys hidden', () {
      final g = detailGroups({
        'location': {'address': 'Calle 5', 'neighborhood': 'Centro'},
        'conflict_report': [
          {'q': 'x'}
        ],
        'media': {'photos': 'a'},
        '_internal': 'z',
        'amenities': {'wifi': {'network_name': 'Casa'}, 'pool': true},
      });
      final titles = g.map((x) => x.title).toList();
      expect(titles, ['Location', 'Amenities']);
      expect(g[0].lines.map((l) => l.label), ['Neighborhood']);
      expect(g[1].lines.map((l) => '${l.label}=${l.value}'), ['Pool=Yes']);
    });

    test('Spanish titles for known top-level keys, Yes/Sí', () {
      final g = detailGroups({
        'amenities': {'pool': true}
      }, es: true);
      expect(g.single.title, 'Comodidades');
      expect(g.single.lines.single.value, 'Sí');
    });

    test('a {topic, verbatim} list uses the topic as the label', () {
      final g = detailGroups({
        'instructions': [
          {'topic': 'Shower', 'verbatim': 'Hold the handle'}
        ]
      });
      expect(g.single.lines.single.label, 'Shower');
      expect(g.single.lines.single.value, 'Hold the handle');
    });

    test('null master_json gives no groups; long text is clipped', () {
      expect(detailGroups(null), isEmpty);
      final g = detailGroups({
        'notes': {'a': 'x' * 400}
      });
      expect(g.single.lines.single.value.length, lessThanOrEqualTo(220));
    });
  });

  group('photos', () {
    final raw = [
      {'url': 'https://a/1.jpg', 'room': 'pool', 'description': 'd'},
      {'url': '', 'room': 'x'},
      {'room': 'no url'},
      'not a map',
      {'url': 'ftp://a/2.jpg'},
      {'url': ' https://a/3.jpg '},
    ];

    test('keeps only http(s) urls', () {
      final p = parsePhotos(raw);
      expect(p.map((x) => x.url), ['https://a/1.jpg', 'https://a/3.jpg']);
      expect(parsePhotos(null), isEmpty);
    });

    test('opens on the host\'s pick when it is in the list, else the first', () {
      final p = parsePhotos(raw);
      expect(startIndex(p, 'https://a/3.jpg'), 1);
      expect(startIndex(p, 'https://gone/x.jpg'), 0);
      expect(startIndex(p, null), 0);
      expect(startIndex(p, ''), 0);
      expect(startIndex(const [], 'https://a/3.jpg'), 0);
    });

    test('room labels', () {
      expect(roomLabel('bedroom_2'), 'Bedroom 2');
      expect(roomLabel('bedroom_2', es: true), 'Recámara 2');
      expect(roomLabel('outdoor_pool', es: true), 'Alberca');
      expect(roomLabel('mystery_room', es: true), 'Mystery room');
      expect(roomLabel(''), '');
    });
  });
}
