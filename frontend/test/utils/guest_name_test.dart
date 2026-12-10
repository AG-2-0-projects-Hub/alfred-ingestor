import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/utils/guest_name.dart';

void main() {
  test('fallback follows the backend order, nickname last', () {
    Map<String, dynamic> row(Map<String, dynamic>? identity) => {
          'name': "Mama's flat",
          'master_json':
              identity == null ? null : {'property_identity': identity},
        };
    expect(guestNameFallback(row({'listing_name': 'A', 'property_name': 'B'})),
        'A');
    expect(guestNameFallback(row({'listing_name': ' ', 'property_name': 'B'})),
        'B');
    expect(guestNameFallback(row({'property_complex_name': 'C'})), 'C');
    expect(guestNameFallback(row(null)), "Mama's flat");
    expect(guestNameFallback(const {}), '');
  });

  test('a saved name wins; never set and emptied both fall back', () {
    expect(guestNameShown('Casa Azul', 'Long title'), 'Casa Azul');
    expect(guestNameShown(null, 'Long title'), 'Long title');
    expect(guestNameShown('', 'Long title'), 'Long title');
  });

  test('typed names are one line with single spaces', () {
    expect(cleanGuestName('  Casa \n  Azul '), 'Casa Azul');
    expect(cleanGuestName('   '), '');
  });
}
