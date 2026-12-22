import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../utils/property_phase.dart';
import '../../utils/property_summary.dart';
import '../glass_panel.dart';
import '../profile/profile_parts.dart';
import '../setup_status_banner.dart';
import 'link_fix.dart';
import 'property_actions.dart';
import 'property_controller.dart';

/// Resumen: what Sebastian knows about the home, read-only (restyle R4, D2).
/// "Lo básico" is 12 fixed fields with a meter; "Detalles de la casa" is the
/// rest of the freeform knowledge as short readable lines. A gap is filled by
/// telling Sebastian ([onTell] opens the Knowledge tab): a value edited here
/// would be overwritten by the next re-train.
class SummaryTab extends StatefulWidget {
  final PropertyController controller;
  final VoidCallback onTell;
  const SummaryTab({super.key, required this.controller, required this.onTell});

  @override
  State<SummaryTab> createState() => _SummaryTabState();
}

class _SummaryTabState extends State<SummaryTab> {
  final Set<String> _shown = {};
  bool _open = false; // "More about the home"
  bool _allDetails = false;
  bool _savingWelcome = false;

  static const _groupsShown = 3;
  static const _linesShown = 5;

  PropertyController get _c => widget.controller;

  String _label(AppLocalizations l, String id) => switch (id) {
        'address' => l.r4FAddress,
        'checkIn' => l.r4FCheckIn,
        'checkOut' => l.r4FCheckOut,
        'howIn' => l.r4FHowIn,
        'doorCode' => l.r4FDoorCode,
        'wifiName' => l.r4FWifiName,
        'wifiPassword' => l.r4FWifiPassword,
        'parking' => l.r4FParking,
        'maxGuests' => l.r4FMaxGuests,
        'quietHours' => l.r4FQuietHours,
        'pets' => l.r4FPets,
        _ => l.r4FEmergency,
      };

  Future<void> _toggleWelcome(bool value) async {
    final l = AppLocalizations.of(context);
    final previous = _c.property['welcome_also_english'] == true;
    _c.patch({'welcome_also_english': value});
    setState(() => _savingWelcome = true);
    try {
      await Supabase.instance.client.from('properties').update({
        'welcome_also_english': value,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', _c.id);
    } catch (e) {
      _c.patch({'welcome_also_english': previous});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(l.r4WelcomeFailed, style: context.onFillStyle),
            backgroundColor: context.palette.danger));
      }
    } finally {
      if (mounted) setState(() => _savingWelcome = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _c,
        builder: (context, _) => _body(context),
      );

  Widget _body(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final master = _c.masterJson;
    final link = linkState(_c.property);
    // A link that can't be opened replaces the "files didn't finish" step.
    final step = link == LinkState.blocked ? null : _c.setupStep(l);
    final guestName = (_c.property['guest_facing_name'] as String?)?.trim();
    final alsoEnglish = _c.property['welcome_also_english'] == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (step != null)
          SetupStatusBanner(
            step: step,
            compact: true,
            onAction: () => PropertyActions.openEdit(context, _c),
          ),
        if (step != null) const SizedBox(height: 12),
        if (link != LinkState.ok) ...[
          LinkBanner(home: _c.property, onSent: _c.refresh),
          const SizedBox(height: 12),
        ],
        ProfileCard(
          title: l.r4BasicsTitle,
          child: master == null ? _noKnowledge(l, p) : _basics(context, l, p, master),
        ),
        if (master != null) ...[
          const SizedBox(height: 12),
          _detailsCard(context, l, p, master),
        ],
        if (guestName != null && guestName.isNotEmpty) ...[
          const SizedBox(height: 12),
          ProfileCard(
            title: l.r4GuestName,
            child: Row(children: [
              Expanded(
                child: Text(guestName,
                    style: GoogleFonts.manrope(
                        fontSize: 15, color: p.textPrimary)),
              ),
              TextButton(
                onPressed: () => PropertyActions.openEdit(context, _c),
                style: TextButton.styleFrom(
                    foregroundColor: p.skins.chipInk,
                    minimumSize: const Size(44, 44),
                    visualDensity: VisualDensity.standard),
                child: Text(l.r4Change,
                    semanticsLabel: '${l.r4Change}: ${l.r4GuestName}'),
              ),
            ]),
          ),
        ],
        const SizedBox(height: 12),
        ProfileCard(
          title: l.r4WelcomeTitle,
          child: Row(children: [
            Expanded(
              child: Tooltip(
                message: l.r4WelcomeTip,
                waitDuration: const Duration(milliseconds: 300),
                child: Text(l.r4WelcomeEnglish,
                    style: GoogleFonts.manrope(
                        fontSize: 14, color: p.textPrimary)),
              ),
            ),
            const SizedBox(width: 12),
            _savingWelcome
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Switch(
                    value: alsoEnglish,
                    activeThumbColor: p.primary,
                    onChanged: _toggleWelcome,
                  ),
          ]),
        ),
      ],
    );
  }

  Widget _noKnowledge(AppLocalizations l, AppPalette p) => Text(
        l.r4NoKnowledge,
        style: GoogleFonts.manrope(fontSize: 14, color: p.textSecondary),
      );

  // ── Lo básico ────────────────────────────────────────────────────────────
  Widget _basics(BuildContext context, AppLocalizations l, AppPalette p,
      Map<String, dynamic> master) {
    final meter = basicsMeter(master);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: l.r4BasicsMeter(meter.filled, meter.total),
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.r4BasicsMeter(meter.filled, meter.total),
                  style: GoogleFonts.manrope(
                      fontSize: 13, color: p.textSecondary)),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: meter.total == 0 ? 0 : meter.filled / meter.total,
                  minHeight: 6,
                  backgroundColor: p.border,
                  color: p.success,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        for (final f in shownBasics(master))
          _basicRow(context, l, p, f, basicValue(master, f)),
      ],
    );
  }

  Widget _basicRow(BuildContext context, AppLocalizations l, AppPalette p,
      BasicField f, BasicValue? v) {
    final label = _label(l, f.id);
    final known = v != null;
    final shown = _shown.contains(f.id);
    String? text;
    if (v != null) {
      text = v.flag != null ? (v.flag! ? l.r4Yes : l.r4No) : v.text;
    }
    final secret = f.secret && v?.text != null;
    final display = text == null ? null : (secret && !shown ? masked(text) : text);

    final value = known
        ? Text(display!,
            textAlign: TextAlign.end,
            style: GoogleFonts.manrope(fontSize: 14, color: p.textPrimary))
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: p.warningContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(l.r4Missing,
                style: GoogleFonts.manrope(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.skins.warningInk)),
          );

    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        Expanded(
          flex: 5,
          child: Text(label,
              style: GoogleFonts.manrope(fontSize: 14, color: p.textSecondary)),
        ),
        const SizedBox(width: 12),
        Expanded(flex: 6, child: Align(alignment: Alignment.centerRight, child: value)),
        const SizedBox(width: 8),
        if (secret)
          IconButton(
            tooltip: '${shown ? l.r4Hide : l.r4Show}: $label',
            visualDensity: VisualDensity.standard,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            icon: Icon(
                shown ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                size: 18,
                color: p.textSecondary),
            onPressed: () => setState(
                () => shown ? _shown.remove(f.id) : _shown.add(f.id)),
          )
        else
          SizedBox(
            width: 24,
            child: known
                ? Icon(Icons.check_circle_outline_rounded,
                    size: 18, color: p.success)
                : const SizedBox.shrink(),
          ),
      ]),
    );

    return DecoratedBox(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
      child: known
          ? Semantics(
              container: true,
              label: secret && !shown ? '$label: ${l.r4Hidden}' : '$label: $display',
              excludeSemantics: !secret,
              child: row,
            )
          // A gap is a way to tell Sebastian.
          : Semantics(
              container: true,
              button: true,
              label: '$label: ${l.r4Missing}. ${l.r4TellSebastian}',
              excludeSemantics: true,
              onTap: widget.onTell,
              child: InkWell(onTap: widget.onTell, child: row),
            ),
    );
  }

  // ── Detalles de la casa ──────────────────────────────────────────────────
  // Closed until asked for: the whole header row opens it.
  Widget _detailsCard(BuildContext context, AppLocalizations l, AppPalette p,
          Map<String, dynamic> master) =>
      GlassPanel(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MergeSemantics(
              child: Semantics(
                button: true,
                expanded: _open,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => setState(() => _open = !_open),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(children: [
                        Expanded(
                          child: Text(l.r4DetailsTitle,
                              style: GoogleFonts.marcellus(
                                  fontSize: 17, color: p.textPrimary)),
                        ),
                        Icon(
                            _open
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            color: p.textSecondary),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
            if (_open)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: _details(context, l, p, master),
              ),
          ],
        ),
      );

  Widget _details(BuildContext context, AppLocalizations l, AppPalette p,
      Map<String, dynamic> master) {
    final groups = detailGroups(master, es: l.localeName.startsWith('es'));
    if (groups.isEmpty) {
      return Text(l.r4DetailsEmpty,
          style: GoogleFonts.manrope(fontSize: 14, color: p.textSecondary));
    }
    final visible = _allDetails ? groups : groups.take(_groupsShown).toList();
    final moreGroups = groups.length > _groupsShown;
    final anyLong = groups.any((g) => g.lines.length > _linesShown);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final g in visible) ...[
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Semantics(
              header: true,
              child: Text(g.title,
                  style: GoogleFonts.manrope(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary)),
            ),
          ),
          for (final line
              in _allDetails ? g.lines : g.lines.take(_linesShown))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: '${line.label}: ',
                      style: TextStyle(color: p.textSecondary)),
                  TextSpan(
                      text: line.value,
                      style: TextStyle(color: p.textPrimary)),
                ]),
                style: GoogleFonts.manrope(fontSize: 13, height: 1.4),
              ),
            ),
        ],
        if (moreGroups || anyLong)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _allDetails = !_allDetails),
              style: TextButton.styleFrom(
                  foregroundColor: p.skins.chipInk,
                  minimumSize: const Size(44, 44),
                  visualDensity: VisualDensity.standard),
              child: Text(_allDetails ? l.r4SeeLess : l.r4SeeMore),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onTell,
            style: TextButton.styleFrom(
                foregroundColor: p.skins.chipInk,
                minimumSize: const Size(44, 44),
                visualDensity: VisualDensity.standard),
            icon: const Icon(Icons.arrow_forward_rounded, size: 16),
            label: Text(l.r4TellSebastian),
          ),
        ),
      ],
    );
  }
}
