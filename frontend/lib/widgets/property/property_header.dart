import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../../utils/property_summary.dart';
import '../property_row.dart';
import 'photo_gallery.dart';
import 'property_actions.dart';
import 'property_controller.dart';

/// The top of the property page (restyle R4): the photo gallery with the back
/// arrow, the ⋮ menu, the name and one quiet state line over it, then the three
/// things the host does most.
class PropertyHeader extends StatelessWidget {
  final DashboardData data;
  final PropertyController controller;
  final VoidCallback onBack;
  final VoidCallback onDelete;
  final bool settingMain;
  final void Function(GalleryPhoto photo) onSetMain;

  const PropertyHeader({
    super.key,
    required this.data,
    required this.controller,
    required this.onBack,
    required this.onDelete,
    required this.settingMain,
    required this.onSetMain,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final mq = MediaQuery.of(context);
    final home = controller.property;
    final name = home['name'] as String? ?? l.dashProperty;
    final state = propertyStateLine(l, data, home);
    final media = (home['master_json'] as Map?)?['media'] as Map?;
    final attention =
        controller.scrapeLinkNeedsAttention && !controller.scrapeLinkRetrying;
    // Gold only when nothing is waiting on the host (the setup banner's own
    // button is the gold one otherwise).
    final gold = controller.setupStep(l) == null;
    final height = min(mq.size.width >= 900 ? 340.0 : 280.0, mq.size.height * 0.5);

    Widget round(Widget child) => Material(
          color: Colors.black.withValues(alpha: 0.6),
          shape: const CircleBorder(),
          child: child,
        );

    final back = round(IconButton(
      tooltip: l.shellNavProperties,
      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
      style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          visualDensity: VisualDensity.standard),
      onPressed: onBack,
    ));

    final menu = Stack(clipBehavior: Clip.none, children: [
      round(PopupMenuButton<String>(
        tooltip: l.r3More(name),
        icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
        style: IconButton.styleFrom(
            minimumSize: const Size(44, 44),
            visualDensity: VisualDensity.standard),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        onSelected: (v) {
          switch (v) {
            case 'link':
              PropertyActions.fixLink(context, controller);
            case 'retrain':
              PropertyActions.openEdit(context, controller);
            case 'delete':
              onDelete();
          }
        },
        itemBuilder: (_) => [
          if ((home['airbnb_url'] as String? ?? '').isNotEmpty)
            PopupMenuItem(
              value: 'link',
              enabled: !controller.scrapeLinkRetrying,
              child: Row(children: [
                if (attention) ...[
                  Icon(Icons.warning_amber_rounded,
                      size: 18, color: p.skins.warningInk),
                  const SizedBox(width: 8),
                ],
                Flexible(child: Text(l.r4ChangeLink)),
              ]),
            ),
          PopupMenuItem(value: 'retrain', child: Text(l.r4Retrain)),
          PopupMenuItem(
            value: 'delete',
            child: Text(l.r4DeleteProperty,
                style: TextStyle(
                    color: p.skins.dangerInk, fontWeight: FontWeight.w600)),
          ),
        ],
      )),
      // Where the "needs attention" glow of the old link row went.
      if (attention)
        Positioned(
          top: 6,
          right: 6,
          child: IgnorePointer(
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: p.warning,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black, width: 1.5),
              ),
            ),
          ),
        ),
    ]);

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.marcellus(
                  fontSize: 28, height: 1.15, color: Colors.white)),
        ),
        const SizedBox(height: 4),
        Text(state.line,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.manrope(
                fontSize: 13, height: 1.35, color: Colors.white)),
      ],
    );

    ButtonStyle outline() => OutlinedButton.styleFrom(
          minimumSize: const Size(44, 44),
          visualDensity: VisualDensity.standard,
        );
    final link = gold
        ? FilledButton.icon(
            onPressed: () => data.openGuestLink(home),
            icon: const Icon(Icons.add_link_rounded, size: 18),
            label: Text(l.homeGuestLink),
            style: FilledButton.styleFrom(
                minimumSize: const Size(44, 44),
                visualDensity: VisualDensity.standard),
          )
        : OutlinedButton.icon(
            onPressed: () => data.openGuestLink(home),
            icon: const Icon(Icons.add_link_rounded, size: 18),
            label: Text(l.homeGuestLink),
            style: outline(),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: PhotoGallery(
            propertyId: controller.id,
            status: controller.status,
            fallbackUrl: media?['thumbnail_url'] as String?,
            photos: parsePhotos(home['curated_photos']),
            mainUrl: home['main_photo_url'] as String?,
            height: height,
            busy: settingMain,
            onSetMain: onSetMain,
            topLeft: back,
            topRight: menu,
            bottomLeft: title,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          link,
          OutlinedButton.icon(
            onPressed: () => data.openCalendar(home),
            icon: const Icon(Icons.calendar_month_rounded, size: 18),
            label: Text(l.dashReservations),
            style: outline(),
          ),
          OutlinedButton.icon(
            onPressed: () => data.openArchivedChats(home),
            icon: const Icon(Icons.history_rounded, size: 18),
            label: Text(l.r4History),
            style: outline(),
          ),
        ]),
      ],
    );
  }
}
