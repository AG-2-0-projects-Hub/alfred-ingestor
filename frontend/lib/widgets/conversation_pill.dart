import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_theme.dart';
import 'alfred_writing.dart';

class ConversationPill extends StatefulWidget {
  final Map<String, dynamic> conv;
  final VoidCallback onTap;
  final bool compact;
  // Guest has a link + welcome but hasn't replied yet → faded/transparent style.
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

  bool get _emergency =>
      (conv['escalation_reason'] as String?)?.startsWith('emergency_') ?? false;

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

  @override
  Widget build(BuildContext context) {
    final c = widget.conv;
    final guestName = c['guestName'] as String? ?? 'Guest';
    final pending = widget.pending;
    final isIntervene = !pending && c['mode'] == 'intervene';
    final isUnread = !pending && c['requires_attention'] == true;
    final palette = context.palette;
    // One colour per meaning: red = emergency, gold = your turn, purple =
    // Alfred has it. Pending and host-live chats stay neutral and unlit.
    final emergency = !pending && widget._emergency;
    final alert = emergency || isUnread;
    final alfred = !pending && !alert && !isIntervene;
    final statusColor = emergency
        ? palette.danger
        : isUnread
            ? palette.warning
            : alfred
                ? palette.primary
                : palette.textMuted;

    final pad = widget.compact
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 12)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 12);

    return Opacity(
      opacity: pending ? 0.6 : 1.0,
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
              decoration: alert
                  ? palette.alert(
                      emergency: emergency, radius: AppTheme.pillRadius)
                  : BoxDecoration(
                      color: (alfred ? palette.brand : palette.textMuted)
                          .withValues(alpha: _hovered ? 0.20 : 0.12),
                      borderRadius:
                          BorderRadius.circular(AppTheme.pillRadius),
                      border: Border.all(
                        color: alfred
                            ? palette.brand.withValues(
                                alpha: _hovered ? 0.9 : 0.6)
                            : palette.border,
                      ),
                      boxShadow: alfred ? palette.glowAlfred : null,
                    ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: widget.compact ? 18 : 24,
                    height: widget.compact ? 18 : 24,
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.25),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        guestName.isNotEmpty ? guestName[0].toUpperCase() : '?',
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
                        color: context.palette.textPrimary,
                        fontWeight:
                            isUnread ? FontWeight.w600 : FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (pending && widget.showPendingLabel) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color:
                            context.palette.textMuted.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Awaiting reply',
                        style: GoogleFonts.manrope(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: context.palette.textMuted,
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
                  // Alfred is composing. Never in a chat the host has taken.
                  if (c['mode'] != 'intervene')
                    ValueListenableBuilder<Set<String>>(
                      valueListenable: AlfredWriting.instance,
                      builder: (_, writing, __) => writing.contains(c['id'])
                          ? const Padding(
                              padding: EdgeInsets.only(left: 8),
                              child: AlfredDots(),
                            )
                          : const SizedBox.shrink(),
                    ),
                  if (isUnread) ...[
                    const SizedBox(width: 6),
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, __) {
                        return Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: statusColor.withValues(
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
