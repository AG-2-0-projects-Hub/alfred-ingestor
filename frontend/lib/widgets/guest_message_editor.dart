import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../utils/guest_link_sheet.dart';

/// Picks how the message to guests is worded: two ready texts or the host's own.
class GuestMessageEditor extends StatefulWidget {
  final GuestMessage initial;
  final void Function(GuestMessage message) onSave;
  const GuestMessageEditor(
      {super.key, required this.initial, required this.onSave});

  @override
  State<GuestMessageEditor> createState() => _GuestMessageEditorState();
}

class _GuestMessageEditorState extends State<GuestMessageEditor> {
  late GuestMessageStyle _style = widget.initial.style;
  late final _own = TextEditingController(text: widget.initial.own);

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final ready = _style != GuestMessageStyle.own || _own.text.trim().isNotEmpty;
    Widget option(GuestMessageStyle style, String label, String? text) =>
        RadioListTile<GuestMessageStyle>(
          value: style,
          contentPadding: EdgeInsets.zero,
          title: Text(label,
              style: GoogleFonts.manrope(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary)),
          subtitle: text == null
              ? null
              : Text(text,
                  style: GoogleFonts.manrope(
                      fontSize: 13, height: 1.4, color: p.textSecondary)),
        );
    // Its own Material: the tiles paint their ripple on the nearest one.
    return Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RadioGroup<GuestMessageStyle>(
            groupValue: _style,
            onChanged: (s) => setState(() => _style = s ?? _style),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                option(GuestMessageStyle.warm, l10n.msgStyleWarm, l10n.msgWarm),
                option(
                    GuestMessageStyle.short, l10n.msgStyleShort, l10n.msgShort),
                option(GuestMessageStyle.own, l10n.msgStyleOwn, null),
              ],
            ),
          ),
          // Outside the group: inside it, a screen reader's text field covers the choices.
          if (_style == GuestMessageStyle.own)
            TextField(
              controller: _own,
              minLines: 3,
              maxLines: 6,
              maxLength: GuestMessage.maxLength,
              decoration: InputDecoration(
                hintText: l10n.msgOwnHint,
                hintMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48)),
            onPressed: ready
                ? () => widget.onSave(GuestMessage(_style, _own.text.trim()))
                : null,
            child: Text(l10n.msgSave),
          ),
        ],
      ),
    );
  }
}
