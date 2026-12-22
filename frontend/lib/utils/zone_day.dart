import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// The calendar day of [instant] in [timeZone] (the listing's), from the
/// browser's own time-zone data. The host's zone when that fails.
DateTime dayInZone(DateTime instant, String timeZone) {
  try {
    final format = globalContext
        .getProperty<JSObject>('Intl'.toJS)
        .callMethod<JSObject>('DateTimeFormat'.toJS, 'en-CA'.toJS,
            {'timeZone': timeZone}.jsify());
    final day = format.callMethod<JSString>(
        'format'.toJS, instant.millisecondsSinceEpoch.toJS);
    // en-CA writes YYYY-MM-DD.
    return DateTime.parse(day.toDart);
  } catch (_) {
    return instant.toLocal();
  }
}
