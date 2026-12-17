import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:the_ingestor/l10n/app_localizations.dart';
import 'package:the_ingestor/utils/relative_time.dart';

void main() {
  setUpAll(() => initializeDateFormatting());
  final es = lookupAppLocalizations(const Locale('es'));
  final en = lookupAppLocalizations(const Locale('en'));
  final now = DateTime(2026, 12, 17, 12);

  test('day labels', () {
    final d = DateTime(2026, 12, 9);
    expect(dayLabel(d, 'es', weekday: true, now: now), 'mié 9 dic');
    expect(dayLabel(d, 'en', weekday: true, now: now), 'Wed 9 Dec');
    expect(dayLabel(d, 'es', now: now), '9 dic');
    expect(dayLabel(DateTime(2027, 1, 4), 'es', now: now), '4 ene 2027');
    expect(dayLabel(DateTime(2027, 1, 4), 'en', now: now), '4 Jan 2027');
  });

  test('ranges', () {
    String r(DateTime a, DateTime b, String l) => dayRange(a, b, l, now: now);
    final a = DateTime(2026, 12, 10), b = DateTime(2026, 12, 12);
    expect(r(a, b, 'es'), '10–12 dic');
    expect(r(a, b, 'en'), '10–12 Dec');
    expect(r(DateTime(2026, 11, 30), DateTime(2026, 12, 2), 'es'),
        '30 nov–2 dic');
    expect(r(DateTime(2026, 12, 30), DateTime(2027, 1, 2), 'en'),
        '30 Dec–2 Jan 2027');
  });

  test('relative times', () {
    String at(Duration ago, AppLocalizations l) =>
        relativeTime(now.subtract(ago), l, now: now);
    expect(at(const Duration(seconds: 10), es), 'Ahora mismo');
    expect(at(const Duration(minutes: 2), es), 'hace 2 min');
    expect(at(const Duration(minutes: 2), en), '2m ago');
    expect(at(const Duration(hours: 3), es), 'hace 3 h');
    expect(at(const Duration(days: 1), es), 'Ayer');
    expect(at(const Duration(days: 3), es), 'hace 3 días');
    expect(at(const Duration(days: 3), en), '3d ago');
    expect(es.timeDaysAgo(1), 'hace 1 día');
    expect(relativeTime(DateTime(2026, 11, 12), es, now: now), '12 nov');
    expect(relativeTime(DateTime(2026, 11, 12), en, now: now), 'Nov 12');
    expect(relativeTime(DateTime(2025, 11, 12), en, now: now), 'Nov 12, 2025');
  });
}
