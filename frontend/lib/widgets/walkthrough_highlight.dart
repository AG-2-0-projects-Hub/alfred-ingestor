import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// The gold highlight on whichever real UI element a walkthrough step is
/// pointing at: a steady 2px ring and a soft halo outside it that pulses once
/// every 2.2 s. Both stand still when the user asked for reduced motion.
class WalkthroughHighlight extends StatefulWidget {
  final bool active;
  final Widget child;
  final double borderRadius;
  final double padding;

  const WalkthroughHighlight({
    super.key,
    required this.active,
    required this.child,
    this.borderRadius = 14,
    this.padding = 6,
  });

  @override
  State<WalkthroughHighlight> createState() => _WalkthroughHighlightState();
}

class _WalkthroughHighlightState extends State<WalkthroughHighlight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      // Half of the 2.2 s cycle: it runs there and back.
      duration: const Duration(milliseconds: 1100),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _pulse.stop();
      _pulse.value = 0.5;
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
    final palette = context.palette;
    final ring = AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: EdgeInsets.all(widget.padding),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(
          color: widget.active ? palette.hand : Colors.transparent,
          width: 2,
        ),
      ),
      child: widget.child,
    );
    return AnimatedBuilder(
      animation: _pulse,
      builder: (_, child) {
        final t = Curves.easeInOut.transform(_pulse.value);
        // An outside border, not a shadow: a shadow would also tint the
        // inside and swallow a gold button.
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            border: widget.active
                ? Border.all(
                    color: palette.hand.withValues(alpha: 0.16 + t * 0.16),
                    width: 4 + t * 3,
                    strokeAlign: BorderSide.strokeAlignOutside,
                  )
                : null,
          ),
          child: child,
        );
      },
      child: ring,
    );
  }
}
