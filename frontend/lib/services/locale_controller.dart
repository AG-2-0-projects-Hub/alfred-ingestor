import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/app_localizations.dart';

/// The shipped language for a code ('es-MX', 'spanish', 'en'), or null.
String? shippedLanguage(String? code) {
  var base = (code ?? '').trim().toLowerCase().split(RegExp('[-_]')).first;
  if (base.startsWith('spa')) base = 'es'; // the backend may store a name
  if (base.startsWith('eng')) base = 'en';
  return AppLocalizations.supportedLocales.any((l) => l.languageCode == base)
      ? base
      : null;
}

/// What the language menus list, Spanish first (the home market). A new ARB
/// file appears here by itself.
List<Locale> get pickerLocales => [
      const Locale('es'),
      ...AppLocalizations.supportedLocales
          .where((l) => l.languageCode != 'es'),
    ];

Future<String?> _readProfile(String uid) async {
  final row = await Supabase.instance.client
      .from('host_profiles')
      .select('ui_locale')
      .eq('id', uid)
      .maybeSingle();
  return row?['ui_locale'] as String?;
}

Future<void> _writeProfile(String uid, String code) => Supabase.instance.client
    .from('host_profiles')
    .upsert({'id': uid, 'ui_locale': code});

/// The app's language.
///
/// Host: a pick not yet saved -> `host_profiles.ui_locale` -> browser ->
/// English. Guest (/chat): the browser, then the language they write in; the
/// guest page never reads or writes the host's choice.
class LocaleController extends ChangeNotifier {
  LocaleController({
    Future<String?> Function(String uid)? read,
    Future<void> Function(String uid, String code)? write,
    String Function()? browser,
  })  : _read = read ?? _readProfile,
        _write = write ?? _writeProfile,
        _browser = browser ??
            (() => WidgetsBinding.instance.platformDispatcher.locale
                .toLanguageTag());

  final Future<String?> Function(String uid) _read;
  final Future<void> Function(String uid, String code) _write;
  final String Function() _browser;

  // Last language shown on this device. Display only: never written into a
  // profile, so the next host on this browser doesn't inherit it.
  static const _cacheKey = 'alfred_ui_locale';
  // A pick the profile doesn't have yet. With an owner it is a failed save for
  // that host; without one it was clicked on the sign-in screen.
  static const _pendingKey = 'alfred_ui_locale_pending';
  static const _ownerKey = 'alfred_ui_locale_pending_uid';
  static const _timeout = Duration(seconds: 15);

  bool _guest = false;
  String? _shown; // null -> follow the browser
  String? _uid; // signed-in host
  String? _syncedUid;
  int _picks = 0; // a late profile read must not undo a newer pick
  Future<void> _writes = Future.value();
  SharedPreferences? _prefs;

  Locale get locale => Locale(_shown ?? shippedLanguage(_browser()) ?? 'en');

  Future<void> load({required bool guest}) async {
    _guest = guest;
    if (guest) return;
    try {
      _prefs = await SharedPreferences.getInstance();
      _shown = shippedLanguage(_prefs!.getString(_cacheKey));
    } catch (_) {
      // Blocked storage must not stop the app from starting.
    }
    notifyListeners();
  }

  /// A click in either language menu. Applies at once; saving never blocks.
  Future<void> choose(String code) async {
    _picks++;
    _show(code);
    _prefs?.setString(_cacheKey, code);
    _prefs?.setString(_pendingKey, code);
    final uid = _uid;
    if (uid == null) {
      _prefs?.remove(_ownerKey);
    } else {
      _prefs?.setString(_ownerKey, uid);
      await _save(uid, code);
    }
  }

  /// Called for every auth event with a session; reads the profile once.
  Future<void> syncHost(String uid) async {
    if (_guest) return;
    _uid = uid;
    if (_syncedUid == uid) return;
    _syncedUid = uid;

    final pending = shippedLanguage(_prefs?.getString(_pendingKey));
    final owner = _prefs?.getString(_ownerKey);
    if (pending != null && (owner == null || owner == uid)) {
      _show(pending);
      _prefs?.setString(_cacheKey, pending);
      _prefs?.setString(_ownerKey, uid);
      return _save(uid, pending);
    }

    final picks = _picks;
    final String? saved;
    try {
      saved = await _read(uid).timeout(_timeout);
    } catch (_) {
      // Unknown is not empty: writing now could overwrite a saved choice.
      _syncedUid = null; // try again on the next auth event
      return;
    }
    if (picks != _picks || _uid != uid) return;

    if (saved == null) {
      final code = shippedLanguage(_browser()) ?? 'en';
      _show(code);
      _prefs?.setString(_cacheKey, code);
      return _save(uid, code);
    }
    // A saved code this version doesn't ship: follow the browser, keep the row.
    final code = shippedLanguage(saved);
    _show(code);
    code == null
        ? _prefs?.remove(_cacheKey)
        : _prefs?.setString(_cacheKey, code);
  }

  void signedOut() {
    _uid = null;
    _syncedUid = null;
  }

  void setGuestLanguage(String? language) {
    if (_guest) _show(shippedLanguage(language));
  }

  void _show(String? code) {
    if (code == _shown) return;
    _shown = code;
    notifyListeners();
  }

  // One write at a time, so quick clicks can't land out of order.
  Future<void> _save(String uid, String code) =>
      _writes = _writes.then((_) async {
        try {
          await _write(uid, code).timeout(_timeout);
          if (_prefs?.getString(_pendingKey) == code &&
              _prefs?.getString(_ownerKey) == uid) {
            _prefs?.remove(_pendingKey);
            _prefs?.remove(_ownerKey);
          }
        } catch (_) {
          // Stays pending: retried at this host's next sign-in.
        }
      });
}

final localeController = LocaleController();
