import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/relative_time.dart';
import 'guest_stay_fields.dart';

/// The guest's stay as a live-chat view needs it: loaded once, shown in the
/// header line and (on a wide chat) in the side panel. Everything comes from
/// GET /api/guests/{id}/stay (local dates and times in the listing's zone,
/// computed by the server).
class GuestStay extends ChangeNotifier {
  GuestStay(this.bookingId, this.propertyId);

  final String bookingId;
  final String propertyId;

  Map<String, dynamic>? data;
  bool loading = true;
  Map<String, dynamic>? _defaults; // only fetched when the stay has no zone yet
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() async {
    loading = true;
    _changed();
    try {
      data = await GuestStayApi.stay(bookingId);
    } catch (_) {
      // keeps the previous summary if there was one, else shows "unavailable"
    } finally {
      loading = false;
      _changed();
    }
  }

  /// The small dialog with the date and time fields.
  Future<void> edit(BuildContext context) async {
    final s = data;
    if (s == null) return;
    final l10n = AppLocalizations.of(context);
    final c = GuestStayController();
    String? error;
    if (s['provisional'] == true) {
      // No confirmed dates yet: empty dates, times + zone from the listing.
      try {
        _defaults ??= await GuestStayApi.defaults(propertyId);
        c.fillTimes(_defaults!);
      } on ApiException catch (e) {
        error = e.userMessage;
      } catch (_) {
        error = l10n.r5ListingTimesFailed;
      }
    } else {
      c.load(
        inDate: s['check_in_date'] as String?,
        inTime: s['check_in_time'] as String?,
        outDate: s['check_out_date'] as String?,
        outTime: s['check_out_time'] as String?,
      );
    }
    if (!context.mounted) {
      c.dispose();
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _StayEditDialog(
        controller: c,
        timezone: (s['timezone'] ?? _defaults?['timezone']) as String?,
        bookingId: bookingId,
        initialError: error,
      ),
    );
    c.dispose();
    if (saved == true) await load();
  }
}

/// What both places say about a loaded stay.
class _Words {
  final String dates;
  final String closes; // '' = unknown
  final bool provisional;
  final bool ended;
  final int? nights;

  _Words(this.dates, this.closes,
      {required this.provisional, required this.ended, this.nights});

  factory _Words.of(Map<String, dynamic> s, AppLocalizations l10n) {
    final locale = l10n.localeName;
    final provisional = s['provisional'] == true;
    final ended = s['ended'] == true;

    String day(String iso, {bool weekday = false}) {
      final d = DateTime.tryParse(iso);
      return d == null ? iso : dayLabel(d, locale, weekday: weekday);
    }

    String closes;
    if (provisional) {
      final at = DateTime.tryParse((s['closes_at'] as String?) ?? '')?.toLocal();
      final when =
          at == null ? null : day(GuestStayController.formatDate(at));
      closes = when == null
          ? ''
          : ended
              ? l10n.r5ChatClosed(when)
              : l10n.r5ChatCloses(when);
    } else if (s['closes_time'] != null) {
      final when =
          '${day(s['closes_date'] as String, weekday: true)} ${s['closes_time']}';
      closes = ended ? l10n.r5ChatClosed(when) : l10n.r5ChatCloses(when);
    } else {
      final when = day(s['closes_date'] as String);
      closes =
          ended ? l10n.r5ChatClosedEndOf(when) : l10n.r5ChatClosesEndOf(when);
    }

    var dates = '';
    int? nights;
    if (!provisional) {
      final a = DateTime.tryParse(s['check_in_date'] as String);
      final b = DateTime.tryParse(s['check_out_date'] as String);
      dates = a == null || b == null
          ? '${s['check_in_date']}–${s['check_out_date']}'
          : dayRange(a, b, locale);
      if (a != null && b != null) {
        nights = DateTime.utc(b.year, b.month, b.day)
            .difference(DateTime.utc(a.year, a.month, a.day))
            .inDays;
      }
    }
    return _Words(
      provisional
          ? l10n.r5DatesNotSet
          : ended
              ? l10n.r5StayEnded
              : dates,
      closes,
      provisional: provisional,
      ended: ended,
      nights: nights,
    );
  }
}

/// The stay as a few quiet words after the home's name in the header:
/// " · 10–12 Dec ✎". Amber "Dates not set", red "Stay ended". Tapping it edits;
/// hovering says when the chat closes. It brings its own " · ".
class GuestStayLine extends StatelessWidget {
  final GuestStay stay;
  const GuestStayLine(this.stay, {super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final quiet = GoogleFonts.manrope(fontSize: 12, color: p.textMuted);
    final dot = Text(' · ', style: quiet);
    return ListenableBuilder(
      listenable: stay,
      builder: (context, _) {
        final s = stay.data;
        if (s == null) {
          if (stay.loading) return const SizedBox.shrink();
          return Row(mainAxisSize: MainAxisSize.min, children: [
            dot,
            Flexible(
              child: Text(l10n.r5StayUnavailable,
                  style: quiet, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            TextButton(
              onPressed: stay.load,
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: GoogleFonts.manrope(
                      fontWeight: FontWeight.w600, fontSize: 12)),
              child: Text(l10n.r5Retry),
            ),
          ]);
        }
        final w = _Words.of(s, l10n);
        final needsEye = w.provisional || w.ended;
        final color = w.ended
            ? p.skins.dangerInk
            : w.provisional
                ? p.skins.warningInk
                : p.textMuted;
        // container: its own button for screen readers, never merged into the
        // header's names.
        Widget line = Semantics(
          button: true,
          container: true,
          child: InkWell(
            onTap: () => stay.edit(context),
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(w.dates,
                    style: quiet.copyWith(
                        fontWeight:
                            needsEye ? FontWeight.w600 : FontWeight.w400,
                        color: color)),
                const SizedBox(width: 4),
                Icon(Icons.edit_calendar_outlined, size: 14, color: color),
              ]),
            ),
          ),
        );
        if (w.closes.isNotEmpty) {
          line = Tooltip(
              message: w.ended ? l10n.r5StayEndedTip(w.closes) : w.closes,
              excludeFromSemantics: true,
              waitDuration: const Duration(milliseconds: 500),
              child: line);
        }
        return Row(mainAxisSize: MainAxisSize.min, children: [dot, line]);
      },
    );
  }
}

/// The side panel's stay box: home, dates and nights, "Edit".
class GuestStayBlock extends StatelessWidget {
  final GuestStay stay;
  final String home;
  const GuestStayBlock(this.stay, {super.key, required this.home});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: stay,
      builder: (context, _) {
        final s = stay.data;
        if (s == null && stay.loading) return const SizedBox.shrink();
        final w = s == null ? null : _Words.of(s, l10n);
        final line = w == null
            ? l10n.r5StayUnavailable
            : w.nights == null || w.ended
                ? w.dates
                : '${w.dates} · ${l10n.r5Nights(w.nights!)}';
        return Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.border),
          ),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(home,
                      style: GoogleFonts.manrope(
                          fontSize: 13.5, color: p.textPrimary),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(line,
                      style: GoogleFonts.manrope(
                          fontSize: 12, color: p.textSecondary)),
                ],
              ),
            ),
            w == null
                ? TextButton(onPressed: stay.load, child: Text(l10n.r5Retry))
                : TextButton.icon(
                    onPressed: () => stay.edit(context),
                    icon: const Icon(Icons.edit_calendar_outlined, size: 16),
                    label: Text(l10n.r5Edit,
                        semanticsLabel: l10n.r5EditStay),
                  ),
          ]),
        );
      },
    );
  }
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
    final l10n = AppLocalizations.of(context);
    final c = widget.controller;
    if (_saving || !c.complete) return;
    final tz = widget.timezone;
    if (tz == null) {
      setState(() => _error = l10n.r5NoTimezone);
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
      if (mounted) setState(() => _error = l10n.r5Wrong);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final c = widget.controller;
    return AlertDialog(
      backgroundColor: p.surface,
      title: Text(l10n.r5Stay,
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
          child: Text(l10n.dashCancel),
        ),
        ListenableBuilder(
          listenable: c,
          builder: (_, __) => Tooltip(
            message: l10n.r5SaveDatesTip,
            waitDuration: const Duration(milliseconds: 500),
            child: FilledButton(
              onPressed: (_saving || !c.complete) ? null : _save,
              child: _saving
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: context.palette.textMuted))
                  : Text(l10n.r5SaveDates),
            ),
          ),
        ),
      ],
    );
  }
}
