import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/relative_time.dart';
import 'guest_stay_fields.dart';

/// '2026-11-12' -> '12 Nov' ('Thu 12 Nov' with [weekday]).
String _day(String iso, String locale, {bool weekday = false}) {
  final d = DateTime.tryParse(iso);
  return d == null ? iso : dayLabel(d, locale, weekday: weekday);
}

String _dayTime(String date, String? time, String locale,
    {bool weekday = false}) {
  final d = _day(date, locale, weekday: weekday);
  return time == null ? d : '$d $time';
}

String _range(String a, String b, String locale) {
  final x = DateTime.tryParse(a), y = DateTime.tryParse(b);
  return x == null || y == null ? '$a–$b' : dayRange(x, y, locale);
}

/// The guest's stay as a few quiet words after the property name in the
/// live-chat header (both chat screens): " · 10–12 Dec". Amber "Dates not set"
/// when no dates are set yet, red "Stay ended" once the stay has ended. Tapping
/// it opens a small dialog with the date/time fields; hovering shows when the
/// chat closes. Everything shown comes from GET /api/guests/{id}/stay (local
/// dates and times in the listing's zone, computed by the server).
class GuestStayPanel extends StatefulWidget {
  final String bookingId;
  final String propertyId;
  const GuestStayPanel({
    super.key,
    required this.bookingId,
    required this.propertyId,
  });

  @override
  State<GuestStayPanel> createState() => _GuestStayPanelState();
}

class _GuestStayPanelState extends State<GuestStayPanel> {
  Map<String, dynamic>? _stay;
  Map<String, dynamic>? _defaults; // only fetched when the stay has no zone yet
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final s = await GuestStayApi.stay(widget.bookingId);
      if (mounted) setState(() => _stay = s);
    } catch (_) {
      // keeps the previous summary if there was one, else shows "unavailable"
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit() async {
    final s = _stay!;
    final c = GuestStayController();
    String? error;
    if (s['provisional'] == true) {
      // No confirmed dates yet: empty dates, times + zone from the listing.
      try {
        _defaults ??= await GuestStayApi.defaults(widget.propertyId);
        c.fillTimes(_defaults!);
      } on ApiException catch (e) {
        error = e.userMessage;
      } catch (_) {
        error = "Couldn't load the listing's times.";
      }
    } else {
      c.load(
        inDate: s['check_in_date'] as String?,
        inTime: s['check_in_time'] as String?,
        outDate: s['check_out_date'] as String?,
        outTime: s['check_out_time'] as String?,
      );
    }
    if (!mounted) {
      c.dispose();
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _StayEditDialog(
        controller: c,
        timezone: (s['timezone'] ?? _defaults?['timezone']) as String?,
        bookingId: widget.bookingId,
        initialError: error,
      ),
    );
    c.dispose();
    if (saved == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final small = GoogleFonts.manrope(fontSize: 11, color: p.textMuted);
    if (_loading && _stay == null) return const SizedBox.shrink();
    if (_stay == null) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        Text('Stay dates unavailable', style: small),
        _linkButton('Retry', _load),
      ]);
    }
    final s = _stay!;
    final provisional = s['provisional'] == true;
    final ended = s['ended'] == true;
    final verb = ended ? 'closed' : 'closes';
    final locale = AppLocalizations.of(context).localeName;

    String closes;
    if (provisional) {
      final at = DateTime.tryParse((s['closes_at'] as String?) ?? '')?.toLocal();
      closes = at == null
          ? ''
          : 'Chat $verb ${_day(GuestStayController.formatDate(at), locale)}';
    } else if (s['closes_time'] != null) {
      closes =
          'Chat $verb ${_dayTime(s['closes_date'] as String, s['closes_time'] as String?, locale, weekday: true)}';
    } else {
      closes = 'Chat $verb end of ${_day(s['closes_date'] as String, locale)}';
    }

    // Quiet words; colour only for the two states that need the host's eye.
    final needsEye = provisional || ended;
    final Color color =
        ended ? p.danger : (provisional ? p.warning : p.textMuted);
    final String text = provisional
        ? 'Dates not set'
        : ended
            ? 'Stay ended'
            : _range(s['check_in_date'] as String,
                s['check_out_date'] as String, locale);

    final tip = ended
        ? "$closes. Sebastian has stopped answering; you'll get an alert if the guest writes."
        : closes;

    // container: the dates stay their own button for screen readers even inside
    // the full page's app bar (which would otherwise merge them into its title).
    Widget line = Semantics(
      button: true,
      container: true,
      child: InkWell(
        onTap: _edit,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          child: Text(text,
              style: GoogleFonts.manrope(
                  fontSize: 12,
                  fontWeight: needsEye ? FontWeight.w600 : FontWeight.w400,
                  color: color)),
        ),
      ),
    );
    if (closes.isNotEmpty) {
      line = Tooltip(
          message: tip,
          excludeFromSemantics: true,
          waitDuration: const Duration(milliseconds: 500),
          child: line);
    }
    // Sits after the property name in the header, so it brings its own " · ".
    return Row(
        mainAxisSize: MainAxisSize.min,
        children: [Text('  ·  ', style: small), line]);
  }

  Widget _linkButton(String label, VoidCallback onTap) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
            minimumSize: const Size(0, 24),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle:
                GoogleFonts.manrope(fontWeight: FontWeight.w600, fontSize: 12)),
        child: Text(label),
      );
}

/// The small "Stay" editor dialog: check-in/out date + time fields, Cancel /
/// Save dates. A failed save is shown as a red line in the dialog. Pops true
/// once saved.
class _StayEditDialog extends StatefulWidget {
  final GuestStayController controller;
  final String? timezone;
  final String bookingId;
  final String? initialError;
  const _StayEditDialog({
    required this.controller,
    required this.timezone,
    required this.bookingId,
    this.initialError,
  });

  @override
  State<_StayEditDialog> createState() => _StayEditDialogState();
}

class _StayEditDialogState extends State<_StayEditDialog> {
  bool _saving = false;
  late String? _error = widget.initialError;

  Future<void> _save() async {
    final c = widget.controller;
    if (_saving || !c.complete) return;
    final tz = widget.timezone;
    if (tz == null) {
      setState(() => _error = "Couldn't work out the time zone for this listing.");
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await GuestStayApi.save(widget.bookingId, c.toBody(tz));
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    } catch (_) {
      if (mounted) setState(() => _error = 'Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = widget.controller;
    return AlertDialog(
      backgroundColor: p.surface,
      title: Text('Stay',
          style: GoogleFonts.manrope(
              fontWeight: FontWeight.w600, fontSize: 16, color: p.textPrimary)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380, minWidth: 280),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GuestStayFields(controller: c),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: GoogleFonts.manrope(fontSize: 12, color: p.danger)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ListenableBuilder(
          listenable: c,
          builder: (_, __) => Tooltip(
            message: "Applies from the guest's next message.",
            waitDuration: const Duration(milliseconds: 500),
            child: FilledButton(
              onPressed: (_saving || !c.complete) ? null : _save,
              child: _saving
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: context.palette.textMuted))
                  : const Text('Save dates'),
            ),
          ),
        ),
      ],
    );
  }
}
