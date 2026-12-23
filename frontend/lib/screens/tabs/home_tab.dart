import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../../utils/home_summary.dart';
import '../../widgets/alfred_writing.dart';
import '../../widgets/attention_row.dart';
import '../../widgets/dashboard_parts.dart';
import '../../widgets/home_card.dart';
import '../../widgets/property_card.dart';

/// Home (restyle R1), top to bottom: greeting, what needs the host, the host's
/// homes. The load gate, empty state and pull to refresh are as before.
class HomeTab extends StatelessWidget {
  final DashboardData data;
  const HomeTab({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    return LoadGate(
      data: data,
      builder: () => RefreshIndicator(
        color: context.palette.primary,
        onRefresh: data.loadProperties,
        child: data.properties.isEmpty
            ? DashboardEmpty(data: data)
            // Cards follow Alfred's writing (dots, green) as it starts and ends.
            : ValueListenableBuilder(
                valueListenable: AlfredActivity.instance,
                builder: (_, __, ___) => _HomeBody(data: data),
              ),
      ),
    );
  }
}

class _HomeBody extends StatelessWidget {
  final DashboardData data;
  const _HomeBody({required this.data});

  static const _gap = 16.0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pad = MediaQuery.paddingOf(context);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final side = wide ? 32.0 : 16.0;
    final needs = data.needsHostChats;
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth - side * 2;
      final cols = box.maxWidth < 560
          ? 1
          : max(2, ((width + _gap) / (300 + _gap)).floor());
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
            side, pad.top, side, pad.bottom < 32 ? 32 : pad.bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The desktop bell sits in the top-right corner.
            Padding(
              padding: EdgeInsets.only(right: wide ? 56 : 0),
              child: _Greeting(data: data),
            ),
            if (needs.isNotEmpty) ...[
              const SizedBox(height: 24),
              _heading(context, l10n.homeAttention),
              for (final c in needs)
                Padding(
                  key: ValueKey(c['id']),
                  padding: const EdgeInsets.only(top: 12),
                  child: AttentionRow(data: data, conv: c, here: true),
                ),
            ],
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                _heading(context, l10n.homeYourHomes),
                if (!wide)
                  TextButton(
                    onPressed: data.openAddProperty,
                    style: TextButton.styleFrom(
                        foregroundColor: context.palette.skins.chipInk,
                        minimumSize: const Size(44, 44)),
                    child: Text(l10n.homeAddPropertyPlus),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            ..._grid(context, cols, wide),
          ],
        ),
      );
    });
  }

  Widget _heading(BuildContext context, String text) => Semantics(
        header: true,
        child: Text(text,
            style: GoogleFonts.marcellus(
                fontSize: 19, color: context.palette.textPrimary)),
      );

  /// Rows of equal height. The walkthrough's first tip sits under the row of
  /// the card it points at.
  List<Widget> _grid(BuildContext context, int cols, bool wide) {
    final cells = <({Widget child, bool hint})>[
      for (final home in data.properties)
        (
          child: HomeCard(
              key: ValueKey(home['id']), data: data, property: home),
          hint: data.showStep0Hint(home),
        ),
      if (wide) (child: _AddTile(onTap: data.openAddProperty), hint: false),
    ];
    final out = <Widget>[];
    for (var i = 0; i < cells.length; i += cols) {
      final row = [
        for (var j = 0; j < cols; j++)
          i + j < cells.length ? cells[i + j] : null,
      ];
      if (i > 0) out.add(const SizedBox(height: _gap));
      out.add(IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var j = 0; j < cols; j++) ...[
              if (j > 0) const SizedBox(width: _gap),
              Expanded(child: row[j]?.child ?? const SizedBox.shrink()),
            ],
          ],
        ),
      ));
      final at = row.indexWhere((c) => c?.hint ?? false);
      if (at >= 0) out.add(_tip(context, cols, at));
    }
    return out;
  }

  Widget _tip(BuildContext context, int cols, int column) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(children: [
        for (var j = 0; j < cols; j++) ...[
          if (j > 0) const SizedBox(width: _gap),
          Expanded(
            child: j != column
                ? const SizedBox.shrink()
                : Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: Step0Tip(
                        title: l10n.homeTipTitle,
                        body: l10n.homeTipBody(
                            l10n.homeGuestLink, l10n.homeOpen),
                      ),
                    ),
                  ),
          ),
        ],
      ]),
    );
  }
}

class _Greeting extends StatelessWidget {
  final DashboardData data;
  const _Greeting({required this.data});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final now = DateTime.now();
    final hello = switch (greetingTime(now)) {
      GreetingTime.morning => l10n.homeGreetMorning,
      GreetingTime.afternoon => l10n.homeGreetAfternoon,
      GreetingTime.night => l10n.homeGreetNight,
    };
    final name = data.hostFirstName;
    final sum = homeSummary(data.allChats, now);
    final parts = [
      if (sum.urgent > 0) l10n.homeSumUrgent(sum.urgent),
      if (sum.needs > 0) l10n.homeSumNeeds(sum.needs),
      if (sum.homesWithGuests > 0) l10n.homeSumStays(sum.homesWithGuests),
    ];
    final stats = data.monthStats;
    final replies = (stats?['alfred_replies'] as num?)?.toInt() ?? 0;
    final quiet = GoogleFonts.manrope(
        fontSize: 14, height: 1.5, color: p.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            name == null ? hello : '$hello, $name',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.marcellus(
                fontSize: 28, height: 1.15, color: p.textPrimary),
          ),
        ),
        const SizedBox(height: 4),
        Text(parts.isEmpty ? l10n.homeSumCalm : parts.join(' · '),
            style: quiet),
        if (replies > 0) ...[
          const SizedBox(height: 8),
          Text(
              l10n.homeMonthValue(
                  replies, hoursNumber(stats?['hours_saved'])),
              style: quiet),
        ],
      ],
    );
  }
}

/// Desktop's last tile; the phone has the link next to the heading.
class _AddTile extends StatelessWidget {
  final VoidCallback onTap;
  const _AddTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final radius = BorderRadius.circular(14);
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
          borderRadius: radius, side: BorderSide(color: p.borderStrong)),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_rounded, size: 32, color: p.primary),
              const SizedBox(height: 12),
              Text(l10n.homeAddProperty,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.manrope(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: p.primary)),
              const SizedBox(height: 4),
              Text(l10n.homeAddPropertyHint,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.manrope(
                      fontSize: 13, color: p.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}
