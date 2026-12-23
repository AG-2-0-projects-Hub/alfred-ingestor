import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:the_ingestor/services/locale_controller.dart';

/// host_profiles.ui_locale for a few hosts, with switches to make it fail.
class FakeProfiles {
  final Map<String, String?> saved = {};
  final writes = <String>[];
  bool readFails = false;
  bool writeFails = false;

  Future<String?> read(String uid) async {
    if (readFails) throw Exception('offline');
    return saved[uid];
  }

  Future<void> write(String uid, String code) async {
    if (writeFails) throw Exception('denied');
    writes.add('$uid=$code');
    saved[uid] = code;
  }
}

void main() {
  late FakeProfiles db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = FakeProfiles();
  });

  /// A fresh page load on the same browser (the mock storage persists).
  Future<LocaleController> open(String browser, {bool guest = false}) async {
    final c = LocaleController(
        read: db.read, write: db.write, browser: () => browser);
    await c.load(guest: guest);
    return c;
  }

  String code(LocaleController c) => c.locale.languageCode;

  test('shipped languages', () {
    expect(shippedLanguage('es-MX'), 'es');
    expect(shippedLanguage('Spanish'), 'es');
    expect(shippedLanguage('en_GB'), 'en');
    for (final other in ['fr', 'not_set', '', null]) {
      expect(shippedLanguage(other), isNull);
    }
    expect(pickerLocales.map((l) => l.languageCode), ['es', 'en']);
  });

  test('signed out follows the browser: es-* Spanish, anything else English',
      () async {
    expect(code(await open('es-MX')), 'es');
    expect(code(await open('en-US')), 'en');
    expect(code(await open('fr-FR')), 'en');
  });

  test('first sign-in with nothing saved writes the browser language', () async {
    final es = await open('es-MX');
    await es.syncHost('a');
    expect(code(es), 'es');

    SharedPreferences.setMockInitialValues({});
    final fr = await open('fr-FR');
    await fr.syncHost('b');
    expect(code(fr), 'en');
    expect(db.writes, ['a=es', 'b=en']);
  });

  test('the saved choice beats the browser, and is not rewritten', () async {
    db.saved['a'] = 'es';
    final c = await open('en-US');
    await c.syncHost('a');
    expect(code(c), 'es');
    expect(db.writes, isEmpty);
  });

  test('a saved language we do not ship: browser shown, row left alone',
      () async {
    db.saved['a'] = 'fr';
    final c = await open('es-MX');
    await c.syncHost('a');
    expect(code(c), 'es');
    expect(db.saved['a'], 'fr');
    expect(db.writes, isEmpty);
  });

  test('a failed read writes nothing and is retried on the next auth event',
      () async {
    db.saved['a'] = 'es';
    db.readFails = true;
    final c = await open('en-US');
    await c.syncHost('a');
    expect(code(c), 'en');
    expect(db.writes, isEmpty);

    db.readFails = false;
    await c.syncHost('a');
    expect(code(c), 'es');
  });

  test('a pick on the sign-in screen beats and replaces the saved choice',
      () async {
    db.saved['a'] = 'en';
    final c = await open('en-US');
    await c.choose('es');
    expect(db.writes, isEmpty);
    // the sign-in can also happen after a reload
    final reloaded = await open('en-US');
    await reloaded.syncHost('a');
    expect(code(reloaded), 'es');
    expect(db.saved['a'], 'es');
  });

  test('a failed save is retried for that host, never given to another',
      () async {
    db.saved['a'] = 'en';
    db.saved['b'] = 'en';
    final c = await open('en-US');
    await c.syncHost('a');
    db.writeFails = true;
    await c.choose('es');
    expect(code(c), 'es');
    expect(db.saved['a'], 'en');

    db.writeFails = false;
    c.signedOut();
    await c.syncHost('b');
    expect(code(c), 'en');
    expect(db.saved['b'], 'en');

    c.signedOut();
    // a's failed save survived b's session
    await c.syncHost('a');
    expect(db.saved['a'], 'es');
  });

  test('the next host does not inherit the last one\'s language', () async {
    db.saved['a'] = 'es';
    final c = await open('en-US');
    await c.syncHost('a');
    c.signedOut();
    expect(code(c), 'es'); // the sign-in screen keeps it
    await c.syncHost('b');
    expect(db.saved['b'], 'en');
    expect(code(c), 'en');
  });

  test('a slow profile read cannot undo a newer pick', () async {
    db.saved['a'] = 'en';
    final c = await open('en-US');
    final sync = c.syncHost('a');
    await c.choose('es');
    await sync;
    expect(code(c), 'es');
    expect(db.saved['a'], 'es');
  });

  test('guest: browser, then the language they write in; host data untouched',
      () async {
    SharedPreferences.setMockInitialValues({'alfred_ui_locale': 'en'});
    final c = await open('es-MX', guest: true);
    expect(code(c), 'es');
    c.setGuestLanguage('en');
    expect(code(c), 'en');
    c.setGuestLanguage('not_set');
    expect(code(c), 'es');
    await c.syncHost('a'); // the host testing their own link
    expect(db.writes, isEmpty);
    expect(code(c), 'es');
  });
}
