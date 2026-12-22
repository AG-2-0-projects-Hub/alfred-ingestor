import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../utils/home_summary.dart';
import '../utils/property_phase.dart';
import '../utils/relative_time.dart';
import '../utils/row_rules.dart';
import 'alfred_writing.dart';
import 'home_card.dart';
import 'property/link_fix.dart';
import 'property_card.dart';

/// The home's one state line, with what it was built from. Shared by this row
/// and the property page's header (restyle R4), so both say the same words.
({
  String line,
  bool needsHost,
  bool emergency,
  bool retrying,
  Map<String, dynamic>? conv,
  String guestName,
}) propertyStateLine(
    AppLocalizations l10n, DashboardData data, Map<String, dynamic> home) {
  final id = home['id'] as String;
  final convs = data.conversationPreviews[id] ?? const [];
  final now = DateTime.now();
  bool active(String c) => AlfredActivity.instance.isActive(c, now);
  final guest = cardGuest(convs, alfredActive: active, now: now);
  final emergency = guest.line == CardLine.emergency;
  final needsHost = emergency || guest.line == CardLine.needs;
  final conv = guest.conv;
  final guestName = conv?['guestName'] as String? ?? 'Guest';
  final retrying = scrapeLinkRetrying(home);
  final stay = currentStay(convs, now);

  // A waiting guest speaks first, then the home's own state.
  final String line;
  if (needsHost) {
    line = needsHostLine(l10n, guestName,
        data.lastGuestMessage(conv!['id'] as String? ?? ''),
        emergency: emergency);
  } else if (retrying) {
    line = l10n.r3Rereading;
  } else {
    line = homeSetupLine(l10n, home) ??
        (stay == null
            ? l10n.r3Ready
            : stay.staying
                ? l10n.r3ReadyGuests(
                    dayRange(stay.from, stay.to, l10n.localeName))
                : l10n.r3ReadyNext(
                    dayRange(stay.from, stay.to, l10n.localeName)));
  }
  return (
    line: line,
    needsHost: needsHost,
    emergency: emergency,
    retrying: retrying,
    conv: conv,
    guestName: guestName,
  );
}

/// One home on the Properties tab (restyle R3): photo, name, one status line
/// and the action that moves it forward. State comes from the same rules as
/// Home's card.
class PropertyRow extends StatefulWidget {
  final DashboardData data;
  final Map<String, dynamic> property;
  const PropertyRow({super.key, required this.data, required this.property});

  @override
  State<PropertyRow> createState() => _PropertyRowState();
}

class _PropertyRowState extends State<PropertyRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final data = widget.data;
    final home = widget.property;
    final id = home['id'] as String;
    final name = home['name'] as String? ?? l10n.dashProperty;
    final convs = data.conversationPreviews[id] ?? const [];
    final now = DateTime.now();
    bool active(String c) => AlfredActivity.instance.isActive(c, now);
    final st = propertyStateLine(l10n, data, home);
    final emergency = st.emergency;
    final needsHost = st.needsHost;
    final conv = st.conv;
    final guestName = st.guestName;
    final line = st.line;
    final retrying = st.retrying;
    final actions = rowActions(home);
    final phase = propertyPhase(home);
    final stay = currentStay(convs, now);

    Widget icon(IconData i, Color ink) => Icon(i, size: 14, color: ink);
    Widget dot(Color ink) => Icon(Icons.circle, size: 8, color: ink);
    final Widget mark = needsHost
        ? icon(
            emergency
                ? Icons.warning_amber_rounded
                : Icons.notifications_active_rounded,
            emergency ? p.skins.dangerInk : p.skins.warningInk)
        : retrying || phase == PropertyPhase.processing
            ? SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: p.accent))
            : switch (actions.fix) {
                HomeNeed.failed =>
                  icon(Icons.error_outline_rounded, p.skins.dangerInk),
                HomeNeed.link =>
                  icon(Icons.warning_amber_rounded, p.skins.warningInk),
                HomeNeed.conflict ||
                HomeNeed.stopped =>
                  dot(p.skins.warningInk),
                _ => dot(phase == PropertyPhase.ready && stay?.staying == true
                    ? p.success
                    : p.textMuted),
              };

    final media = (home['master_json'] as Map?)?['media'] as Map?;
    final header = Row(children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 56,
          height: 56,
          child: HeroImage(
              propertyId: id,
              status: home['status'] as String? ?? '',
              fallbackUrl: media?['thumbnail_url'] as String?,
              iconSize: 24),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.marcellus(
                    fontSize: 18, height: 1.2, color: p.textPrimary)),
            const SizedBox(height: 4),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 14, height: 18, child: Center(child: mark)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(line,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.manrope(
                        fontSize: 13, height: 1.35, color: p.textPrimary)),
              ),
            ]),
          ],
        ),
      ),
    ]);

    void openDetails() => data.openDrawer(home);
    void openChat() => data.openChatLive(conv!['booking_id'] as String? ?? '', id);
    final fix = switch (actions.fix) {
      HomeNeed.stopped => (l10n.r3Continue, l10n.homeContinue, p.skins.warningInk),
      HomeNeed.failed => (l10n.homeRetry, l10n.homeRetry, p.skins.dangerInk),
      HomeNeed.conflict =>
        (l10n.homeReview, l10n.homeReview, p.skins.warningInk),
      HomeNeed.link => (l10n.rfFixLink, l10n.rfFixLink, p.skins.warningInk),
      _ => null,
    };
    final buttons = <Widget>[
      if (needsHost)
        OutlinedButton(
          onPressed: openChat,
          style: _outline(emergency ? p.skins.dangerInk : p.textPrimary),
          child: Text(emergency ? l10n.homeView : l10n.homeReply,
              semanticsLabel:
                  '${emergency ? l10n.homeViewNamed(guestName) : l10n.homeReplyNamed(guestName)}: $name'),
        ),
      if (actions.delete)
        TextButton(
          onPressed: () => data.deleteProcessingProperty(home),
          style: TextButton.styleFrom(
              foregroundColor: p.skins.chipInk,
              minimumSize: const Size(44, 44),
              visualDensity: VisualDensity.standard),
          child: Text(l10n.r3Delete, semanticsLabel: l10n.r3DeleteNamed(name)),
        ),
      if (fix != null)
        OutlinedButton(
          // A broken link is fixed right here; the row still opens the
          // details.
          onPressed: actions.fix == HomeNeed.link
              ? () => showLinkFix(context, home,
                  onSent: () => data.loadProperties(silent: true))
              : openDetails,
          style: _outline(fix.$3),
          child: Text(fix.$1, semanticsLabel: '${fix.$2}: $name'),
        ),
    ];

    final row = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: cardWash(
          p, homeCardState(convs, alfredActive: active, now: now),
          hovered: _hovered && actions.open),
      padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: actions.open
                    // Its own node, so the buttons under it are not inside it.
                    ? Semantics(
                        container: true,
                        button: true,
                        label: '${l10n.homeOpenNamed(name)}. $line',
                        excludeSemantics: true,
                        onTap: openDetails,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: openDetails,
                          child: header,
                        ),
                      )
                    : header,
              ),
              if (actions.menu) _menu(l10n, p, name),
              if (actions.open)
                ExcludeSemantics(
                  child: Icon(Icons.chevron_right_rounded,
                      size: 20, color: p.textSecondary),
                ),
              const SizedBox(width: 4),
            ]),
            if (buttons.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(68, 8, 8, 0),
                child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
              ),
          ],
        ),
      ),
    );

    // A tap anywhere on the row opens the details; keyboard and screen readers
    // use the header button.
    if (!actions.open) return row;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        excludeFromSemantics: true,
        onTap: openDetails,
        child: row,
      ),
    );
  }

  Widget _menu(AppLocalizations l10n, AppPalette p, String name) {
    final data = widget.data;
    final home = widget.property;
    return PopupMenuButton<VoidCallback>(
      tooltip: l10n.r3More(name),
      icon: Icon(Icons.more_vert_rounded, color: p.skins.chipInk),
      style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          visualDensity: VisualDensity.standard),
      // Rounded like the app's windows (this menu only, not the theme).
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        PopupMenuItem(
            value: () => data.openGuestLink(home),
            child: Text(l10n.homeGuestLink)),
        PopupMenuItem(
            value: () => data.openCalendar(home),
            child: Text(l10n.dashReservations)),
        PopupMenuItem(
            value: () => data.openArchivedChats(home),
            child: Text(l10n.r3ChatHistory)),
      ],
    );
  }

  ButtonStyle _outline(Color ink) => OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: ink.withValues(alpha: 0.5)),
        minimumSize: const Size(44, 44),
        // Desktop browsers default to compact, which would take 8 px off.
        visualDensity: VisualDensity.standard,
      );
}
