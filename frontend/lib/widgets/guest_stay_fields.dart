import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/relative_time.dart';

/// The browser's IANA time zone ("America/Mexico_City"), or null if it can't be
/// read. Only used as the LAST fallback when the listing's own zone is unknown
/// (the backend decides; see backend/services/stay.py `resolve_zone`).
String? browserTimeZone() {
  try {
    final intl = globalContext['Intl'] as JSObject?;
    final fmt = intl?.callMethod<JSObject>('DateTimeFormat'.toJS);
    final opts = fmt?.callMethod<JSObject>('resolvedOptions'.toJS);
    final tz = (opts?['timeZone'] as JSString?)?.toDart;
    return (tz == null || tz.isEmpty) ? null : tz;
  } catch (_) {
    return null;
  }
}

/// Host-token calls for the stay dates. The server does all time-zone math.
class GuestStayApi {
  GuestStayApi._();

  static String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  /// {timezone, timezone_source, check_in_time, check_out_time} of the listing;
  /// anything unknown is null.
  static Future<Map<String, dynamic>> defaults(String propertyId) {
    final tz = browserTimeZone();
    final q = tz == null ? '' : '?browser_tz=${Uri.encodeQueryComponent(tz)}';
    return ApiClient.getJson('/api/properties/$propertyId/stay-defaults$q',
        bearer: _token);
  }

  /// The guest's stay as the host reads it (see backend `stay.describe`).
  static Future<Map<String, dynamic>> stay(String bookingId) =>
      ApiClient.getJson('/api/guests/$bookingId/stay', bearer: _token);

  static Future<Map<String, dynamic>> save(
          String bookingId, Map<String, dynamic> body) =>
      ApiClient.postJson('/api/guests/$bookingId/stay', body, bearer: _token);
}

/// What the host typed: check-in/out dates (YYYY-MM-DD) and optional HH:MM times.
/// Dates start empty; times are pre-filled from the listing and editable.
class GuestStayController extends ChangeNotifier {
  final checkInDate = TextEditingController();
  final checkInTime = TextEditingController();
  final checkOutDate = TextEditingController();
  final checkOutTime = TextEditingController();

  List<TextEditingController> get _all =>
      [checkInDate, checkInTime, checkOutDate, checkOutTime];

  GuestStayController() {
    for (final c in _all) {
      c.addListener(notifyListeners);
    }
  }

  static final _timeRe = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

  /// A real calendar date typed as YYYY-MM-DD (2026-02-31 is not one).
  static DateTime? parseDate(String s) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) return null;
    final d = DateTime.tryParse(s);
    return (d != null && formatDate(d) == s) ? d : null;
  }

  static String formatDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static bool validTime(String s) => _timeRe.hasMatch(s);

  bool get _timesValid =>
      (checkInTime.text.isEmpty || validTime(checkInTime.text)) &&
      (checkOutTime.text.isEmpty || validTime(checkOutTime.text));

  /// Both dates are in and check-out does not come after check-in: the one thing
  /// there is to complain about.
  bool get outOfOrder {
    final din = parseDate(checkInDate.text);
    final dout = parseDate(checkOutDate.text);
    if (din == null || dout == null) return false;
    if (dout.isBefore(din)) return true;
    return dout == din &&
        validTime(checkInTime.text) &&
        validTime(checkOutTime.text) &&
        checkOutTime.text.compareTo(checkInTime.text) <= 0;
  }

  bool get complete =>
      parseDate(checkInDate.text) != null &&
      parseDate(checkOutDate.text) != null &&
      _timesValid &&
      !outOfOrder;

  /// Request body for POST /api/guests (spread) or /api/guests/{id}/stay.
  Map<String, dynamic> toBody(String timezone) => {
        'check_in_date': checkInDate.text,
        'check_out_date': checkOutDate.text,
        'stay_timezone': timezone,
        if (checkInTime.text.isNotEmpty) 'check_in_time': checkInTime.text,
        if (checkOutTime.text.isNotEmpty) 'check_out_time': checkOutTime.text,
      };

  void load({
    String? inDate,
    String? inTime,
    String? outDate,
    String? outTime,
  }) {
    checkInDate.text = inDate ?? '';
    checkInTime.text = inTime ?? '';
    checkOutDate.text = outDate ?? '';
    checkOutTime.text = outTime ?? '';
  }

  /// Fill the times from the listing's defaults, only where still empty.
  void fillTimes(Map<String, dynamic> defaults) {
    final i = defaults['check_in_time'] as String?;
    final o = defaults['check_out_time'] as String?;
    if (checkInTime.text.isEmpty && i != null) checkInTime.text = i;
    if (checkOutTime.text.isEmpty && o != null) checkOutTime.text = o;
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }
}

/// Check-in / Check-out: a date picked in the calendar and an optional time each.
/// Two rows of fields in the live-chat panels; two tiles side by side in the
/// new-link sheet ([tiles]). Explanations live in hover tooltips (long-press on
/// phones); only an error is ever shown as text.
class GuestStayFields extends StatelessWidget {
  final GuestStayController controller;
  final bool compact; // the 320 px live-chat panel
  final bool tiles; // the new-link sheet
  const GuestStayFields(
      {super.key,
      required this.controller,
      this.compact = false,
      this.tiles = false});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final wrong = controller.outOfOrder;
        // A year on either date ([dayLabel] shows it) doesn't fit beside the
        // time: both tiles then stack, so they stay the same height.
        final year = DateTime.now().year;
        final stacked = [controller.checkInDate, controller.checkOutDate].any(
            (c) =>
                (GuestStayController.parseDate(c.text)?.year ?? year) != year);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tiles)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                      child: _tile(context, l10n.r7CheckIn,
                          controller.checkInDate, controller.checkInTime,
                          tip: l10n.r7TimeTip,
                          invalid: false,
                          stacked: stacked)),
                  const SizedBox(width: 12),
                  Expanded(
                      child: _tile(context, l10n.r7CheckOut,
                          controller.checkOutDate, controller.checkOutTime,
                          tip: '${l10n.r7CheckOutTip} ${l10n.r7TimeTip}',
                          invalid: wrong,
                          stacked: stacked)),
                ],
              )
            else ...[
              _row(context, l10n.r7CheckIn, controller.checkInDate,
                  controller.checkInTime, null, false),
              SizedBox(height: compact ? 8 : 10),
              _row(context, l10n.r7CheckOut, controller.checkOutDate,
                  controller.checkOutTime, l10n.r7CheckOutTip, wrong),
            ],
            if (wrong) ...[
              const SizedBox(height: 4),
              Text(l10n.r7OutOfOrder,
                  style: GoogleFonts.manrope(
                      fontSize: tiles ? 13 : 11,
                      color: context.palette.danger)),
            ],
          ],
        );
      },
    );
  }

  Widget _tile(BuildContext context, String label, TextEditingController date,
      TextEditingController time,
      {required String tip, required bool invalid, required bool stacked}) {
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    final day = GuestStayController.parseDate(date.text);
    final dayText =
        day == null ? l10n.r7PickDate : dayLabel(day, l10n.localeName);
    final timeText = time.text.isEmpty ? '--:--' : time.text;
    final dateTap = _tap(
      l10n.r7DateOf(label, dayText),
      () => _pickRange(context),
      Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.calendar_today_outlined,
            size: 16, color: invalid ? p.danger : p.primary),
        const SizedBox(width: 6),
        Text(dayText,
            style: GoogleFonts.manrope(
                fontSize: 14,
                color: day == null ? p.textSecondary : p.textPrimary)),
      ]),
    );
    final timeTap = _tap(
      l10n.r7TimeOf(label, timeText),
      () => _pickTime(context, time),
      Text(timeText,
          style: GoogleFonts.manrope(
              fontSize: 14,
              color: time.text.isEmpty ? p.textSecondary : p.textPrimary)),
    );
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 500),
      verticalOffset: 64, // under the tile, never over its date or time
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 2),
        decoration: BoxDecoration(
          border: Border.all(color: invalid ? p.danger : p.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style:
                    GoogleFonts.manrope(fontSize: 12, color: p.textSecondary)),
            if (stacked) ...[
              dateTap,
              // Under the date's text, past its calendar icon.
              Padding(
                  padding: const EdgeInsetsDirectional.only(start: 22),
                  child: timeTap),
            ] else
              // Still wraps if a tile ever gets too narrow (large text).
              Wrap(spacing: 4, children: [dateTap, timeTap]),
          ],
        ),
      ),
    );
  }

  Widget _tap(String name, VoidCallback onTap, Widget child) => Semantics(
        button: true,
        label: name,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
            // At the start, so a stacked time lines up under its date.
            child: Align(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: 1,
                heightFactor: 1,
                child: child),
          ),
        ),
      );

  Widget _row(BuildContext context, String label, TextEditingController date,
      TextEditingController time, String? dateTip, bool dateInvalid) {
    final l10n = AppLocalizations.of(context);
    // Red only once the text is fully typed (a half-typed time isn't "wrong" yet).
    final timeInvalid =
        time.text.length == 5 && !GuestStayController.validTime(time.text);
    final dateField = _field(
      context,
      controller: date,
      label: label,
      icon: Icons.calendar_today_outlined,
      invalid: dateInvalid,
      pickOnly: true,
      onPick: () => _pickRange(context),
    );
    final timeField = Tooltip(
      message: l10n.r7TimeTip,
      waitDuration: const Duration(milliseconds: 500),
      child: _field(
        context,
        controller: time,
        label: l10n.r7Time,
        hint: 'HH:MM',
        icon: Icons.schedule_rounded,
        invalid: timeInvalid,
        formatter: RegExp(r'[0-9:]'),
        maxLen: 5,
        onPick: () => _pickTime(context, time),
      ),
    );
    return Row(
      children: [
        Expanded(
          child: dateTip == null
              ? dateField
              : Tooltip(
                  message: dateTip,
                  waitDuration: const Duration(milliseconds: 500),
                  child: dateField),
        ),
        const SizedBox(width: 10),
        SizedBox(width: compact ? 90 : 112, child: timeField),
      ],
    );
  }

  Widget _field(
    BuildContext context, {
    required TextEditingController controller,
    required String label,
    String? hint,
    required IconData icon,
    required bool invalid,
    RegExp? formatter,
    int? maxLen,
    bool pickOnly = false, // no typing: a tap anywhere on it runs [onPick]
    required VoidCallback onPick,
  }) {
    final p = context.palette;
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c, width: w));
    return TextField(
      controller: controller,
      readOnly: pickOnly,
      onTap: pickOnly ? onPick : null,
      selectAllOnFocus:
          pickOnly ? false : null, // no highlighted date after picking
      mouseCursor: pickOnly ? SystemMouseCursors.click : null,
      keyboardType: TextInputType.datetime,
      style: TextStyle(fontSize: compact ? 13 : 14),
      inputFormatters: [
        if (formatter != null) FilteringTextInputFormatter.allow(formatter),
        if (maxLen != null) LengthLimitingTextInputFormatter(maxLen),
      ],
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        contentPadding: const EdgeInsets.fromLTRB(12, 14, 4, 10),
        suffixIcon: IconButton(
          icon: Icon(icon, size: 16),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          color: invalid ? p.danger : p.textSecondary,
          onPressed: onPick,
        ),
        suffixIconConstraints:
            const BoxConstraints(minWidth: 36, minHeight: 32),
        enabledBorder: border(invalid ? p.danger : p.border),
        focusedBorder: border(invalid ? p.danger : p.primary, 1.5),
      ),
    );
  }

  /// One calendar for both dates, like a flight search: tap check-in, then
  /// check-out, the days between are highlighted. Opened from either date
  /// field, fills both. Closing it without a full range changes nothing.
  Future<void> _pickRange(BuildContext context) async {
    final now = DateTime.now();
    final first = DateTime(now.year - 1);
    final last = now.add(const Duration(days: 366));
    final din = GuestStayController.parseDate(controller.checkInDate.text);
    final dout = GuestStayController.parseDate(controller.checkOutDate.text);
    bool inRange(DateTime d) => !d.isBefore(first) && !d.isAfter(last);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: (din != null &&
              dout != null &&
              !dout.isBefore(din) &&
              inRange(din) &&
              inRange(dout))
          ? DateTimeRange(start: din, end: dout)
          : null,
      helpText: AppLocalizations.of(context).r7PickRange,
      saveText: AppLocalizations.of(context).r7Done,
      // Full screen on a phone; a dialog-sized window on a desktop.
      builder: (ctx, child) => MediaQuery.of(ctx).size.width < 600
          ? child!
          : Center(
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: 420, maxHeight: 600),
                child: child,
              ),
            ),
    );
    if (picked == null) return;
    controller.checkInDate.text = GuestStayController.formatDate(picked.start);
    controller.checkOutDate.text = GuestStayController.formatDate(picked.end);
  }

  Future<void> _pickTime(
      BuildContext context, TextEditingController ctrl) async {
    final m = RegExp(r'^(\d\d):(\d\d)$').firstMatch(ctrl.text);
    final picked = await showTimePicker(
      context: context,
      initialTime: m == null
          ? const TimeOfDay(hour: 12, minute: 0)
          : TimeOfDay(hour: int.parse(m[1]!), minute: int.parse(m[2]!)),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked != null) {
      ctrl.text =
          '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    }
  }
}
