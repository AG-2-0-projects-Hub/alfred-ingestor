import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../utils/chat_list.dart';

/// The Chats tab's search box: guest or home, accents and capitals ignored.
class ChatSearchField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  const ChatSearchField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: c, width: w));
    return TextField(
      controller: controller,
      focusNode: focusNode,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: GoogleFonts.manrope(fontSize: 14, color: p.textPrimary),
      decoration: InputDecoration(
        hintText: l10n.r2SearchHint,
        hintStyle: GoogleFonts.manrope(fontSize: 14, color: p.textSecondary),
        prefixIcon: Icon(Icons.search_rounded, color: p.textSecondary),
        suffixIcon: ListenableBuilder(
          listenable: controller,
          builder: (_, __) => controller.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: l10n.r2ClearSearch,
                  icon: Icon(Icons.close_rounded, color: p.textSecondary),
                  onPressed: onClear,
                ),
        ),
        filled: true,
        fillColor: p.surface.withValues(alpha: 0.6),
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: border(p.border),
        enabledBorder: border(p.border),
        focusedBorder: border(p.primary, 1.5),
      ),
    );
  }
}

/// "Activos", "Te necesitan (n)", "Pasados". Each says whether it is the one
/// chosen (the chip's own selected state).
class ChatFilterChips extends StatelessWidget {
  final ChatFilter filter;

  /// The chats that need the host: the number the bell and the tab badge show.
  final int needsCount;
  final ValueChanged<ChatFilter> onChanged;

  /// Where focus goes back to when the open chat closes and its row is gone.
  final Map<ChatFilter, FocusNode> focusNodes;
  const ChatFilterChips({
    super.key,
    required this.filter,
    required this.needsCount,
    required this.onChanged,
    required this.focusNodes,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    Widget chip(ChatFilter f, String label, {Color? edge}) {
      final on = filter == f;
      return ChoiceChip(
        focusNode: focusNodes[f],
        selected: on,
        showCheckmark: false,
        label: Text(label),
        labelStyle: GoogleFonts.manrope(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: on ? p.onFill : p.textPrimary),
        selectedColor: p.primary,
        backgroundColor: p.surface.withValues(alpha: 0.5),
        side: BorderSide(color: on ? p.primary : (edge ?? p.border)),
        shape: const StadiumBorder(),
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onChanged(f),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        chip(ChatFilter.active, l10n.r2FilterActive),
        chip(ChatFilter.needs, l10n.r2FilterNeeds(needsCount),
            edge: needsCount > 0 ? p.skins.warningInk : null),
        chip(ChatFilter.past, l10n.r2FilterPast),
      ],
    );
  }
}

/// A quiet message for an empty list, with an optional way out.
class ChatsEmpty extends StatelessWidget {
  final IconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;
  const ChatsEmpty({
    super.key,
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: p.textSecondary),
            const SizedBox(height: 12),
            Text(text,
                textAlign: TextAlign.center,
                style: GoogleFonts.manrope(
                    fontSize: 14, height: 1.45, color: p.textPrimary)),
            if (actionLabel != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: onAction,
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    visualDensity: VisualDensity.standard),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
