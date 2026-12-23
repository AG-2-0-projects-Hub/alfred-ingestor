import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../app_window.dart';
import 'profile_logic.dart';

/// Typed confirmation for account deletion: states what is destroyed and asks
/// the host to type the word out. Pops true. What happens to past conversations
/// is covered by the terms they accepted at sign-up — repeating it here only
/// invites doubt at the worst moment, so it is deliberately not mentioned.
class DeleteAccountDialog extends StatefulWidget {
  const DeleteAccountDialog({super.key});

  static Future<bool?> show(BuildContext context) => AppWindow.show<bool>(
      context, (_) => const DeleteAccountDialog());

  @override
  State<DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<DeleteAccountDialog> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final body =
        GoogleFonts.manrope(fontSize: 13, height: 1.4, color: p.textPrimary);
    return AppWindow(
      title: l10n.r6DeleteAccount,
      quietLine: l10n.r6DeleteCannotUndo,
      maxWidth: 440,
      footer: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.r6Cancel),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: _typed,
              builder: (context, value, _) => FilledButton(
                onPressed: deleteWordMatches(value.text, l10n.r6DeleteWord)
                    ? () => Navigator.of(context).pop(true)
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: p.danger,
                  foregroundColor: p.onFill,
                  disabledBackgroundColor: p.border,
                ),
                child: Text(l10n.r6DeleteAccount),
              ),
            ),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line in [
            l10n.r6DeleteBullet1,
            l10n.r6DeleteBullet2,
            l10n.r6DeleteBullet3,
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(child: Text('•  ', style: body)),
                  Expanded(child: Text(line, style: body)),
                ],
              ),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: _typed,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
                labelText: l10n.r6DeleteType(l10n.r6DeleteWord)),
          ),
        ],
      ),
    );
  }
}
