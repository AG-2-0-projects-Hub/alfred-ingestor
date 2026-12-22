import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'home_card.dart';
import 'property/link_fix.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../utils/home_summary.dart';
import 'attention_row.dart';
import 'shell_glass.dart';

/// The bell (restyle R1): 44 px, with a gold dot when a chat needs the host or
/// a home has a problem.
class BellButton extends StatelessWidget {
  final bool dot;
  final VoidCallback onTap;

  /// The panel is showing: no tooltip, it would cover the panel's header.
  final bool open;
  const BellButton(
      {super.key, required this.dot, required this.onTap, this.open = false});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final label = dot ? l10n.bellWithDot : l10n.bellTitle;
    return SizedBox(
      width: 44,
      height: 44,
      child: IconButton(
        tooltip: open ? null : label,
        onPressed: onTap,
        padding: EdgeInsets.zero,
        icon: Stack(
          clipBehavior: Clip.none,
          children: [
            // Without the tooltip the icon carries the button's name.
            Icon(Icons.notifications_none_rounded,
                size: 22,
                color: p.textPrimary,
                semanticLabel: open ? label : null),
            if (dot)
              Positioned(
                top: -1,
                right: -1,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: p.hand,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.background, width: 1.5),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What needs attention now, from the shell's shared data (no stream or poll of
/// its own, no history): chats that need the host, homes that need something,
/// stays that just ended, and the blocked-alerts notice.
class NotificationPanel extends StatelessWidget {
  final DashboardData data;
  final VoidCallback onClose;
  final double maxHeight;
  const NotificationPanel(
      {super.key,
      required this.data,
      required this.onClose,
      required this.maxHeight});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final chats = data.needsHostChats;
    final homes = homeNeeds(data.properties, data.homesWithLink);
    final ended = endedStays(data.guestRows, data.allChats,
        data.archivedBookings, DateTime.now());
    final blocked =
        data.notifPermission == 'denied' && data.showNotifChip;

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Semantics(
            header: true,
            child: Text(text,
                style: GoogleFonts.marcellus(
                    fontSize: 15, color: p.textPrimary)),
          ),
        );
    Widget quiet(String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(text,
              style: GoogleFonts.manrope(
                  fontSize: 13, color: p.textSecondary)),
        );

    final rows = <Widget>[
      if (!data.loadedOnce)
        data.loading
            ? const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            : quiet(l10n.dashLoadError)
      else ...[
        if (chats.isNotEmpty) heading(l10n.bellChats),
        for (final c in chats)
          Padding(
            key: ValueKey('chat-${c['id']}'),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: AttentionRow(data: data, conv: c, onBeforeOpen: onClose),
          ),
        if (homes.isNotEmpty) heading(l10n.bellHomes),
        for (final h in homes) _homeRow(context, h.home, h.need),
        if (ended.isNotEmpty && (chats.isNotEmpty || homes.isNotEmpty))
          Divider(height: 24, color: p.border),
        for (final e in ended) _endedRow(context, e),
        if (chats.isEmpty && homes.isEmpty && ended.isEmpty)
          quiet(l10n.bellEmpty),
        if (blocked) ...[
          Divider(height: 24, color: p.border),
          Row(children: [
            Icon(Icons.notifications_off_outlined,
                size: 16, color: p.textSecondary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(l10n.profileNotifBlocked,
                  style: GoogleFonts.manrope(
                      fontSize: 12, color: p.textSecondary)),
            ),
          ]),
          const SizedBox(height: 8),
        ],
      ],
    ];

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.bellTitle,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ShellGlass(
          solid: true,
          radius: BorderRadius.circular(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.bellTitle,
                            style: GoogleFonts.marcellus(
                                fontSize: 17, color: p.textPrimary)),
                        Text(l10n.bellSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.manrope(
                                fontSize: 12, color: p.textSecondary)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.dashClose,
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: onClose,
                  ),
                ]),
              ),
              Divider(height: 1, color: p.border),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  children: rows,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(
      {required AppPalette p,
      required String title,
      required String line,
      VoidCallback? onTap,
      Widget? button}) {
    final words = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.manrope(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary)),
          Text(line,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.manrope(
                  fontSize: 12, color: p.textSecondary)),
        ],
      ),
    );
    return Row(children: [
      Expanded(
        child: onTap == null
            ? words
            : InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: words),
      ),
      if (button != null) ...[const SizedBox(width: 8), button],
    ]);
  }

  Widget _homeRow(
      BuildContext context, Map<String, dynamic> home, HomeNeed need) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final name = home['name'] as String? ?? l10n.dashProperty;
    final (why, label) = switch (need) {
      HomeNeed.conflict => (l10n.homeLineConflict, l10n.homeReview),
      HomeNeed.failed => (l10n.homeLineError, l10n.homeRetry),
      HomeNeed.stopped => (l10n.homeLineStalled, l10n.homeContinue),
      HomeNeed.link => (homeSetupLine(l10n, home) ?? '', l10n.rfFixLink),
      HomeNeed.noGuestLink => (l10n.bellNoLink, l10n.homeGuestLink),
    };
    return Padding(
      key: ValueKey('home-${home['id']}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: _row(
        p: p,
        title: name,
        line: why,
        button: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: OutlinedButton(
            onPressed: () {
              onClose();
              switch (need) {
                case HomeNeed.noGuestLink:
                  data.openGuestLink(home);
                case HomeNeed.link:
                  // The panel is gone by now: the window opens on the app.
                  showLinkFix(data.context, home,
                      onSent: () => data.loadProperties(silent: true));
                default:
                  data.openDrawer(home);
              }
            },
            child: Text(label,
                textAlign: TextAlign.center,
                semanticsLabel: '$label: $name'),
          ),
        ),
      ),
    );
  }

  Widget _endedRow(
      BuildContext context,
      ({
        Map<String, dynamic> guest,
        Map<String, dynamic>? conv,
        EndedStay kind
      }) e) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final conv = e.conv;
    final guest = e.guest['name'] as String? ?? 'Guest';
    final pid = e.guest['property_id'] as String? ?? '';
    final id = conv?['id'] as String? ?? '';
    return Column(
      key: ValueKey('ended-${e.guest['booking_id']}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(
          p: p,
          title: e.kind == EndedStay.archived
              ? l10n.bellEndedArchived(guest)
              : l10n.homeLineEnded(guest),
          line: data.propertyNameOf(pid),
          onTap: conv == null
              ? null
              : () {
                  onClose();
                  data.openChatLive(e.guest['booking_id'] as String, pid);
                },
          button: e.kind != EndedStay.archivable
              ? null
              : OutlinedButton(
                  onPressed: data.isArchiving(id)
                      ? null
                      : () => data.archiveEnded(conv!),
                  child: Text(l10n.bellArchive,
                      semanticsLabel: '${l10n.bellArchive}: $guest'),
                ),
        ),
        if (data.archiveFailed(id))
          Semantics(
            liveRegion: true,
            child: Text(l10n.bellArchiveFailed,
                style: GoogleFonts.manrope(
                    fontSize: 12, color: p.skins.dangerInk)),
          ),
      ],
    );
  }
}
