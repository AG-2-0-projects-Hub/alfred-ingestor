import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';

String relativeTime(DateTime then, AppLocalizations l10n, {DateTime? now}) {
  now ??= DateTime.now();
  final diff = now.difference(then);
  if (diff.inSeconds < 45) return l10n.timeJustNow;
  if (diff.inMinutes < 1) return l10n.timeSecondsAgo(diff.inSeconds);
  if (diff.inMinutes < 60) return l10n.timeMinutesAgo(diff.inMinutes);
  if (diff.inHours < 24) return l10n.timeHoursAgo(diff.inHours);
  if (diff.inDays == 1) return l10n.timeYesterday;
  if (diff.inDays < 7) return l10n.timeDaysAgo(diff.inDays);
  if (now.year == then.year) {
    return DateFormat.MMMd(l10n.localeName).format(then);
  }
  return DateFormat.yMMMd(l10n.localeName).format(then);
}

/// 'Thu 12 Nov' / 'jue 12 nov' (no weekday unless asked; the year only when it
/// isn't the current one).
String dayLabel(DateTime d, String locale, {bool weekday = false, DateTime? now}) {
  final year = d.year == (now ?? DateTime.now()).year ? '' : ' y';
  return DateFormat('${weekday ? 'EEE ' : ''}d MMM$year', locale).format(d);
}

/// '10–12 Dec'; across months '30 Nov–2 Dec'.
String dayRange(DateTime a, DateTime b, String locale, {DateTime? now}) {
  final current = (now ?? DateTime.now()).year;
  final year = a.year == current && b.year == current ? '' : ' ${b.year}';
  final month = DateFormat.MMM(locale);
  if (a.month == b.month && a.year == b.year) {
    return '${a.day}–${b.day} ${month.format(b)}$year';
  }
  return '${a.day} ${month.format(a)}–${b.day} ${month.format(b)}$year';
}

DateTime? parseTime(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is String) return DateTime.tryParse(raw)?.toLocal();
  return null;
}
