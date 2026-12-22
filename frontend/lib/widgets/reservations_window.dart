import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../utils/relative_time.dart';
import '../utils/stays.dart';
import '../utils/zone_day.dart';
import 'app_window.dart';

/// A home's stays: who is there now, who is coming, and links with no dates yet.
/// Past stays are History's.
class ReservationsWindow extends StatefulWidget {
  final DashboardData data;
  final Map<String, dynamic> home;
  const ReservationsWindow(
      {super.key, required this.data, required this.home});

  @override
  State<ReservationsWindow> createState() => _ReservationsWindowState();
}

class _ReservationsWindowState extends State<ReservationsWindow> {
  // Rows shown per section before "Show all": keeps a busy home quick.
  static const _shown = 30;

  ({List<Stay> now, List<Stay> upcoming, List<Stay> undated})? _stays;
  bool _failed = false;
  final Set<String> _all = {};

  String get _id => widget.home['id'] as String;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final db = Supabase.instance.client;
      final now = DateTime.now().toUtc();
      // Both or nothing: without the chats, removed guests would reappear.
      final answers = await Future.wait([
        db
            .from('guests')
            .select('booking_id, name, check_in, check_out, stay_timezone')
            .eq('property_id', _id)
            .or('stay_timezone.is.null,check_out.gt.${now.toIso8601String()}')
            .order('created_at', ascending: false),
        db
            .from('conversations')
            .select('booking_id, archived_at')
            .eq('property_id', _id),
      ]).timeout(const Duration(seconds: 20));
      if (mounted) {
        setState(() => _stays = groupStays(answers[0], answers[1], now));
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _add() async {
    await widget.data.openGuestLink(widget.home);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final quiet = GoogleFonts.manrope(fontSize: 14, color: p.textSecondary);
    final s = _stays;
    final empty = s != null &&
        s.now.isEmpty &&
        s.upcoming.isEmpty &&
        s.undated.isEmpty;

    return AppWindow(
      title: l.dashReservations,
      quietLine: widget.home['name'] as String? ?? l.dashProperty,
      closeOnOutsideTap: true,
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: _add,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(l.rfAddStay),
          ),
          const SizedBox(height: 8),
          Text(l.rfPlatformsSoon,
              textAlign: TextAlign.center,
              style:
                  GoogleFonts.manrope(fontSize: 12, color: p.textSecondary)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_failed) ...[
            Text(l.rfStaysFailed, style: quiet),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                  onPressed: _load, child: Text(l.r8Retry)),
            ),
          ] else if (s == null)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (empty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(l.rfStaysEmpty, style: quiet),
            )
          else ...[
            ..._section('now', l.rfStaysNow, s.now),
            ..._section('next', l.rfStaysNext, s.upcoming),
            ..._section('undated', l.rfStaysUndated, s.undated),
          ],
        ],
      ),
    );
  }

  List<Widget> _section(String key, String title, List<Stay> stays) {
    if (stays.isEmpty) return const [];
    final p = context.palette;
    final visible = _all.contains(key) ? stays : stays.take(_shown);
    return [
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: Semantics(
          header: true,
          child: Text(title,
              style: GoogleFonts.manrope(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary)),
        ),
      ),
      for (final g in visible) _row(g),
      if (stays.length > visible.length)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
              onPressed: () => setState(() => _all.add(key)),
              child: Text(AppLocalizations.of(context)
                  .rfShowAll(stays.length))),
        ),
    ];
  }

  Widget _row(Stay g) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final name = (g['name'] as String?)?.trim();
    final guest = name == null || name.isEmpty ? l.rfGuest : name;
    final zone = g['stay_timezone'] as String?;
    final from = DateTime.tryParse('${g['check_in']}');
    final to = DateTime.tryParse('${g['check_out']}');
    // Without a time zone the stored dates are placeholders: never shown.
    final dates = zone == null || from == null || to == null
        ? null
        : dayRange(
            dayInZone(from, zone), dayInZone(to, zone), l.localeName);
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
      child: Semantics(
        button: true,
        label: dates == null ? guest : '$guest, $dates',
        excludeSemantics: true,
        onTap: () => widget.data.openChatLive(g['booking_id'] as String, _id),
        child: InkWell(
          onTap: () =>
              widget.data.openChatLive(g['booking_id'] as String, _id),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(children: [
              Expanded(
                child: Text(guest,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.manrope(
                        fontSize: 14, color: p.textPrimary)),
              ),
              if (dates != null) ...[
                const SizedBox(width: 12),
                Text(dates,
                    style: GoogleFonts.manrope(
                        fontSize: 13, color: p.textSecondary)),
              ],
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: p.textSecondary),
            ]),
          ),
        ),
      ),
    );
  }
}
