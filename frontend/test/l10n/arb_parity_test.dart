import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// gen-l10n only warns about a missing translation (the English shows instead),
// so this is what stops one from shipping.
void main() {
  Set<String> keys(File f) =>
      (jsonDecode(f.readAsStringSync()) as Map<String, dynamic>)
          .entries
          .where((e) => !e.key.startsWith('@') && (e.value as String).isNotEmpty)
          .map((e) => e.key)
          .toSet();

  test('every language has every text', () {
    final template = keys(File('lib/l10n/app_en.arb'));
    final others = Directory('lib/l10n')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.arb'));
    expect(others.length, greaterThan(1));
    for (final f in others) {
      expect(keys(f), template, reason: f.path);
    }
  });
}
