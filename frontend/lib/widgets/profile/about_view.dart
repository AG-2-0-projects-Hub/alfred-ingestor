import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../app_window.dart';
import 'profile_header.dart';
import 'profile_model.dart';
import 'profile_parts.dart';

/// "Your profile": photo, name, nickname. The text and the requests live in
/// [model], so closing this window loses nothing.
Future<void> showAboutView(BuildContext context, ProfileModel model,
        {required String email, required int? homes}) =>
    AppWindow.show(context, (ctx) {
      final l10n = AppLocalizations.of(ctx);
      return AppWindow(
        title: l10n.r6AboutTitle,
        quietLine: l10n.r6AboutLine,
        footer: _Save(model: model),
        child: _Body(model: model, email: email, homes: homes),
      );
    });

class _Body extends StatelessWidget {
  final ProfileModel model;
  final String email;
  final int? homes;
  const _Body({required this.model, required this.email, required this.homes});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final quiet = GoogleFonts.manrope(fontSize: 12, color: p.textSecondary);
    final value = GoogleFonts.manrope(fontSize: 14, color: p.textPrimary);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ProfileAvatar(
                url: model.avatarUrl,
                name: model.name.text.trim().isEmpty ? email : model.name.text,
                radius: 40),
          ),
          Center(
            child: TextButton.icon(
              onPressed: model.uploading ? null : model.pickPhoto,
              icon: model.uploading
                  ? const Busy()
                  : const Icon(Icons.camera_alt_rounded, size: 18),
              label: Text(l10n.r6ChangePhoto),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: model.name,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: l10n.r6NameField),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: model.nickname,
            decoration: InputDecoration(
              labelText: l10n.r6NicknameField,
              helperText: l10n.r6NicknameHelp,
              helperMaxLines: 3,
            ),
          ),
          const SizedBox(height: 16),
          Text(l10n.profileEmailLabel, style: quiet),
          Text(email, style: value),
          const SizedBox(height: 10),
          Text(l10n.r6Homes, style: quiet),
          Text(homes == null ? '—' : '$homes', style: value),
          if (model.error != null)
            InlineNote(model.errorDetail ??
                (model.error == ProfileError.save
                    ? l10n.r6SaveFailed
                    : l10n.r6PhotoFailed)),
          if (model.dirty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: model.saving ? null : model.discard,
                child: Text(l10n.r6Discard),
              ),
            ),
        ],
      ),
    );
  }
}

class _Save extends StatelessWidget {
  final ProfileModel model;
  const _Save({required this.model});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: model,
        builder: (context, _) => !model.dirty
            ? const SizedBox.shrink()
            : FilledButton(
                onPressed: model.saving || model.uploading
                    ? null
                    : () async {
                        final saved = await model.save();
                        // Only if this window is still the one on top.
                        if (saved &&
                            context.mounted &&
                            (ModalRoute.of(context)?.isCurrent ?? false)) {
                          Navigator.of(context).pop();
                        }
                      },
                child: model.saving
                    ? const Busy()
                    : Text(AppLocalizations.of(context).r6Save),
              ),
      );
}
