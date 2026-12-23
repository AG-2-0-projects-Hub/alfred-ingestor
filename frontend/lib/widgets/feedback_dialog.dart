import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../utils/hold_text.dart';

/// In-app beta feedback "chatbox". A host taps the feedback icon, picks an
/// optional type, types anything, and it lands in the `feedback` table (with
/// quiet context: which screen, who, when) for later triage.
///
/// Insert goes direct to Supabase under the `feedback_insert_own` RLS policy —
/// no backend endpoint needed. `host_id` is filled by the table's
/// `default auth.uid()`; we send `host_email` for easy reading.
class FeedbackDialog extends StatefulWidget {
  /// A label for the screen the host was on when they opened this (context for
  /// triage), e.g. 'dashboard'.
  final String? route;

  const FeedbackDialog({super.key, this.route});

  /// Convenience opener.
  static Future<void> show(BuildContext context, {String? route}) {
    return showDialog<void>(
      context: context,
      builder: (_) => FeedbackDialog(route: route),
    );
  }

  @override
  State<FeedbackDialog> createState() => _FeedbackDialogState();
}

/// The stored value, its emoji and its name.
List<(String, String, String)> _types(AppLocalizations l10n) => [
      ('bug', '🐛', l10n.feedbackBug),
      ('idea', '💡', l10n.feedbackIdea),
      ('confusing', '😕', l10n.feedbackConfusing),
      ('other', '💬', l10n.feedbackOther),
    ];

class _FeedbackDialogState extends State<FeedbackDialog> {
  final _messageController = TextEditingController();
  String _type = 'other';
  bool _loading = false;
  bool _sent = false;

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _messageController.text.trim();
    if (message.isEmpty) return;
    setState(() => _loading = true);
    try {
      final email = Supabase.instance.client.auth.currentUser?.email;
      await Supabase.instance.client.from('feedback').insert({
        'type': _type,
        'message': message,
        'route': widget.route,
        'host_email': email,
      });
      if (mounted) setState(() => _sent = true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).feedbackFailed,
                style: context.onFillStyle),
            backgroundColor: context.palette.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = AppLocalizations.of(context);
    final isMobile = MediaQuery.of(context).size.width < 600;

    if (_sent) {
      return AlertDialog(
        title: Text(l10n.feedbackThanks),
        content: Text(
          l10n.feedbackThanksBody,
          style: GoogleFonts.manrope(fontSize: 14, color: palette.textSecondary),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.r8WtDone),
          ),
        ],
      );
    }

    return AlertDialog(
      insetPadding: isMobile
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 24)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      title: Text(l10n.feedbackTitle),
      content: SizedBox(
        width: isMobile ? double.maxFinite : 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.feedbackIntro,
              style:
                  GoogleFonts.manrope(fontSize: 13, color: palette.textSecondary),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _types(l10n).map((t) {
                final (value, emoji, label) = t;
                final selected = value == _type;
                return ChoiceChip(
                  label: Text('$emoji  $label'),
                  selected: selected,
                  onSelected:
                      _loading ? null : (_) => setState(() => _type = value),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _messageController,
              autofocus: true,
              minLines: 3,
              maxLines: 6,
              inputFormatters: [if (_loading) holdText],
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: l10n.feedbackHint,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.r8Cancel),
        ),
        FilledButton(
          onPressed: (_loading || _messageController.text.trim().isEmpty)
              ? null
              : _send,
          child: _loading
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: context.palette.textMuted),
                )
              : Text(l10n.feedbackSend),
        ),
      ],
    );
  }
}
