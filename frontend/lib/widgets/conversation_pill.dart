import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_theme.dart';
import '../utils/guest_state.dart';
import 'alfred_writing.dart';

/// One colour per guest state, shared with Home's guest chip.
StateSkin pillSkin(StateSkins k, GuestState s) => switch (s) {
      GuestState.emergency => k.pillEmergency,
      GuestState.needs => k.pillNeeds,
      GuestState.alfred => k.pillAlfred,
      GuestState.stay => k.pillStay,
      GuestState.messaged => k.pillMessaged,
      GuestState.quiet => k.pillQuiet,
    };

class ConversationPill extends StatefulWidget {
  final Map<String, dynamic> conv;
  final VoidCallback onTap;
  final bool compact;
  // Guest has a link + welcome but hasn't replied yet. Only decides whether the
  // "Awaiting reply" chip can show; the pill itself is coloured by its state.
  final bool pending;
  // Show the "Awaiting reply" chip (overview only; not on the property card).
  final bool showPendingLabel;
  const ConversationPill({
    super.key,
    required this.conv,
    required this.onTap,
    this.compact = true,
    this.pending = false,
    this.showPendingLabel = false,
  });

  @override
  State<ConversationPill> createState() => _ConversationPillState();
}

class _ConversationPillState extends State<ConversationPill>
    with SingleTickerProviderStateMixin {
  bool _hovered = false;
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _pulse.stop();
      _pulse.value = 1.0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  // One colour per meaning (B3b): red = emergency, gold = your turn, purple =
  // Alfred is active right now, green = in their stay / has written, muted =
  // nothing yet. Colour is never the only signal: see the semantics label.
  static String _stateLabel(GuestState s) => switch (s) {
        GuestState.emergency => 'Emergency',
        GuestState.needs => 'Needs you',
        GuestState.alfred => 'Sebastian is active',
        GuestState.stay => 'Staying now',
        GuestState.messaged => 'Has written',
        GuestState.quiet => 'No messages yet',
      };

  @override
  Widget build(BuildContext context) {
    final c = widget.conv;
    final guestName = c['guestName'] as String? ?? 'Guest';
    final id = c['id'] as String? ?? '';
    final palette = context.palette;
    final pad = widget.compact
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 12)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 12);

    // Rebuilds when Alfred's activity changes (a message arrives, 30 s pass).
    return ValueListenableBuilder<Map<String, ConvActivity>>(
      valueListenable: AlfredActivity.instance,
      builder: (context, _, __) {
        final now = DateTime.now();
        final active = AlfredActivity.instance.isActive(id, now);
        final state = guestState(c, alfredActive: active, now: now);
        final isIntervene = c['mode'] == 'intervene';
        final alert =
            state == GuestState.emergency || state == GuestState.needs;
        final skin = pillSkin(palette.skins, state);
        final fill = _hovered
            ? Color.alphaBlend(
                palette.textPrimary.withValues(alpha: 0.08), skin.fill)
            : skin.fill;
        // The writing dots: Alfred has not answered the guest yet.
        final dots = state == GuestState.alfred &&
            AlfredActivity.instance.guestWaiting(id, now);

        return Semantics(
          label: _stateLabel(state),
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            cursor: SystemMouseCursors.click,
            // Was a bare GestureDetector — opening a guest chat from here is a
            // primary dashboard action, so it needs real button semantics and
            // keyboard reach, not just a mouse/touch target.
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppTheme.pillRadius),
                onTap: widget.onTap,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: pad,
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(AppTheme.pillRadius),
                    border: Border.all(color: skin.line),
                    boxShadow: skin.glow,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: widget.compact ? 18 : 24,
                        height: widget.compact ? 18 : 24,
                        decoration: BoxDecoration(
                          color: skin.line.withValues(alpha: 0.25),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: Text(
                            guestName.isNotEmpty
                                ? guestName[0].toUpperCase()
                                : '?',
                            style: GoogleFonts.manrope(
                              fontSize: widget.compact ? 9 : 11,
                              fontWeight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          guestName,
                          style: GoogleFonts.manrope(
                            fontSize: widget.compact ? 11 : 13,
                            color: palette.textPrimary,
                            fontWeight:
                                alert ? FontWeight.w600 : FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.pending && widget.showPendingLabel) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: palette.textMuted.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'Awaiting reply',
                            style: GoogleFonts.manrope(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: palette.textMuted,
                            ),
                          ),
                        ),
                      ],
                      if (isIntervene) ...[
                        const SizedBox(width: 8),
                        Tooltip(
                          message: 'Host is replying live',
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: palette.brand.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'Live',
                              style: GoogleFonts.manrope(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (dots)
                        const Padding(
                          padding: EdgeInsets.only(left: 8),
                          child: AlfredDots(),
                        ),
                      if (alert) ...[
                        const SizedBox(width: 6),
                        AnimatedBuilder(
                          animation: _pulse,
                          builder: (_, __) {
                            return Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: skin.line.withValues(
                                    alpha: 0.5 + 0.5 * _pulse.value),
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Clip for a list of pills: tight enough to hide overflow, wide enough that a
/// pill's outer glow is not cut off at the sides.
class GlowRoom extends CustomClipper<Rect> {
  const GlowRoom();
  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-16, -8, size.width + 16, size.height + 4);
  @override
  bool shouldReclip(GlowRoom oldClipper) => false;
}
