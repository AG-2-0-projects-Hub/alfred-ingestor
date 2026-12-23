import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_theme.dart';
import '../../utils/guest_state.dart';
import '../property_card.dart';

/// The one look of a chat in a list (restyle R2): guest, home, the time, one
/// line (the last message or the state) and a status chip. The whole row is one
/// button. Used by the Chats tab (active and past), the Reply list and a
/// home's chat history.
class ChatRowCard extends StatefulWidget {
  final String guest;
  final String home;

  /// One quiet line: the guest's last message, or what is going on.
  final String line;
  final String? time;

  /// The status chip on the right of the line, when there is one.
  final Widget? chip;

  /// Colours the wash and rim like the home cards; neutral for a past chat.
  final CardState state;
  final bool selected;

  /// What a screen reader says for the whole row.
  final String semanticsLabel;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  const ChatRowCard({
    super.key,
    required this.guest,
    required this.home,
    required this.line,
    required this.semanticsLabel,
    required this.onTap,
    this.time,
    this.chip,
    this.state = CardState.neutral,
    this.selected = false,
    this.focusNode,
  });

  @override
  State<ChatRowCard> createState() => _ChatRowCardState();
}

class _ChatRowCardState extends State<ChatRowCard> {
  bool _hovered = false;
  // The row's own focus, told to the screen reader (the label wrapper below hides the button's own).
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasTime = (widget.time ?? '').isNotEmpty;
    final decoration = cardWash(p, widget.state, hovered: _hovered);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Semantics(
          container: true,
          button: true,
          selected: widget.selected,
          focusable: true,
          focused: _focused,
          label: widget.semanticsLabel,
          excludeSemantics: true,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            decoration: decoration,
            foregroundDecoration: widget.selected
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.primary, width: 2),
                  )
                : null,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                focusNode: widget.focusNode,
                onFocusChange: (f) => setState(() => _focused = f),
                borderRadius: BorderRadius.circular(14),
                onTap: widget.onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // The guest keeps up to 62 % of the line, the home gets
                      // the rest, the time sits at the far right.
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, inner) => Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                        maxWidth: inner.maxWidth * 0.62),
                                    child: Text(widget.guest,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.marcellus(
                                            fontSize: 17,
                                            height: 1.2,
                                            color: p.textPrimary)),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(widget.home,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.manrope(
                                            fontSize: 12,
                                            color: p.textSecondary)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (hasTime) ...[
                            const SizedBox(width: 8),
                            Text(widget.time!,
                                maxLines: 1,
                                style: GoogleFonts.manrope(
                                    fontSize: 12, color: p.textSecondary)),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(widget.line,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.manrope(
                                    fontSize: 13, color: p.textPrimary)),
                          ),
                          if (widget.chip != null) ...[
                            const SizedBox(width: 8),
                            widget.chip!,
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
