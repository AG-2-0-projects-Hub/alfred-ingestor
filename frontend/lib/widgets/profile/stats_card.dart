import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../dashboard_parts.dart';
import 'profile_model.dart';
import 'profile_parts.dart';

/// "Sebastian in numbers": this month or all time. With only one of the two
/// there is no toggle, just its name.
class StatsCard extends StatefulWidget {
  final ProfileModel model;
  const StatsCard({super.key, required this.model});

  @override
  State<StatsCard> createState() => _StatsCardState();
}

class _StatsCardState extends State<StatsCard> {
  bool _month = true;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) => ProfileCard(
        title: l10n.r6StatsTitle,
        child: _body(context, l10n),
      ),
    );
  }

  Widget _body(BuildContext context, AppLocalizations l10n) {
    final p = context.palette;
    final month = widget.model.monthStats;
    final all = widget.model.allStats;
    if (widget.model.statsLoading) {
      return const SizedBox(height: 120, child: Center(child: Busy()));
    }
    if (month == null && all == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InlineNote(l10n.r6StatsError),
          const SizedBox(height: 8),
          OutlinedButton(
              onPressed: widget.model.loadStats, child: Text(l10n.r6Retry)),
        ],
      );
    }
    final both = month != null && all != null;
    final s = both ? (_month ? month : all) : (month ?? all)!;
    final rate = s['autopilot_rate'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (both)
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: true, label: Text(l10n.r6StatsMonth)),
              ButtonSegment(value: false, label: Text(l10n.r6StatsAll)),
            ],
            selected: {_month},
            onSelectionChanged: (v) => setState(() => _month = v.first),
          )
        else
          Text(month != null ? l10n.r6StatsMonth : l10n.r6StatsAll,
              style: GoogleFonts.manrope(
                  fontSize: 13, color: p.textSecondary)),
        const SizedBox(height: 12),
        _pair(
          _tile(p, '${s['alfred_replies'] ?? 0}', l10n.r6StatReplies),
          _tile(p, '${hoursNumber(s['hours_saved'])} h', l10n.r6StatHours),
        ),
        const SizedBox(height: 8),
        _pair(
          _tile(p, rate == null ? '—' : '${(rate as num).round()}%',
              l10n.r6StatAutopilot),
          _tile(p, '${s['guests_helped'] ?? 0}', l10n.r6StatGuests),
        ),
      ],
    );
  }

  Widget _pair(Widget a, Widget b) => IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: a),
            const SizedBox(width: 8),
            Expanded(child: b),
          ],
        ),
      );

  Widget _tile(AppPalette p, String value, String label) => MergeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value,
                  style: GoogleFonts.marcellus(
                      fontSize: 28, color: p.textPrimary)),
              Text(label,
                  style: GoogleFonts.manrope(
                      fontSize: 12, color: p.textSecondary)),
            ],
          ),
        ),
      );
}
