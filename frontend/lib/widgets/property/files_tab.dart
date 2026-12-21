import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../profile/profile_parts.dart';
import 'property_actions.dart';
import 'property_controller.dart';
import 'property_walkthrough.dart';

/// Archivos: the files Sebastian learned this home from (restyle R4). Adding,
/// changing and re-training live in Edit Property, which this opens.
class FilesTab extends StatelessWidget {
  final PropertyController controller;
  final PropertyWalkthrough wt;
  const FilesTab({super.key, required this.controller, required this.wt});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => _body(context),
      );

  Widget _body(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final prints =
        controller.property['file_fingerprints'] as Map<String, dynamic>? ?? {};
    final names = prints.keys.toList();
    return ProfileCard(
      title: l.r4FilesTitle(names.length),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (names.isEmpty)
            Text(l.r4FilesNone,
                style: GoogleFonts.manrope(fontSize: 14, color: p.textSecondary))
          else
            for (final n in names)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: p.border))),
                child: Row(children: [
                  Icon(Icons.insert_drive_file_outlined,
                      size: 20, color: p.textSecondary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(n,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.manrope(
                            fontSize: 14, color: p.textPrimary)),
                  ),
                ]),
              ),
          const SizedBox(height: 12),
          wt.highlight(
            step: 1,
            child: OutlinedButton.icon(
              onPressed: () => PropertyActions.openEdit(context, controller),
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: Text(l.r4FilesManage),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  visualDensity: VisualDensity.standard),
            ),
          ),
          const SizedBox(height: 8),
          Text(l.r4FilesNote,
              style: GoogleFonts.manrope(fontSize: 12, color: p.textSecondary)),
        ],
      ),
    );
  }
}
