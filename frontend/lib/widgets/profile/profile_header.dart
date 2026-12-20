import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../glass_panel.dart';
import 'profile_model.dart';
import 'profile_parts.dart';

/// The host's photo, or their initial.
class ProfileAvatar extends StatelessWidget {
  final String? url;
  final String name;
  final double radius;
  const ProfileAvatar(
      {super.key, required this.url, required this.name, required this.radius});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final has = url != null && url!.isNotEmpty;
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: radius,
        backgroundColor: p.primaryContainer,
        backgroundImage: has ? NetworkImage(url!) : null,
        child: has
            ? null
            : Text(initial,
                style: GoogleFonts.marcellus(
                    fontSize: radius * 0.8, color: p.onPrimaryContainer)),
      ),
    );
  }
}

/// The top of the tab: photo, name and email. Tapping it opens "Your profile".
class ProfileHeader extends StatelessWidget {
  final ProfileModel model;
  final String email;
  final VoidCallback onTap;
  const ProfileHeader(
      {super.key,
      required this.model,
      required this.email,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final quiet = GoogleFonts.manrope(fontSize: 13, color: p.textSecondary);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        if (!model.loaded) {
          return GlassPanel(
            padding: const EdgeInsets.all(16),
            child: model.loading
                ? const SizedBox(height: 56, child: Center(child: Busy()))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InlineNote(l10n.r6LoadError),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: model.load,
                        child: Text(l10n.r6Retry),
                      ),
                    ],
                  ),
          );
        }
        final name = model.name.text.trim();
        return GlassPanel(
          onTap: onTap,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              ProfileAvatar(
                  url: model.avatarUrl,
                  name: name.isEmpty ? email : name,
                  radius: 28),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name.isEmpty ? l10n.r6AddName : name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.marcellus(
                            fontSize: 19, color: p.textPrimary)),
                    Text(email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: quiet),
                    if (model.dirty)
                      Text(l10n.r6Unsaved,
                          style: quiet.copyWith(color: p.warning)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.edit_rounded,
                  size: 20,
                  color: p.textSecondary,
                  semanticLabel: l10n.profileRowEdit),
            ],
          ),
        );
      },
    );
  }
}
