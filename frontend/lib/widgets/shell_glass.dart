import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'glass_panel.dart';

/// The frame's glass (R0, Final mix): the phone's bar and top pill, the
/// desktop sidebar. Dark is Stitch's plum glass (155deg: white 7%, plum 72%,
/// white 3%, a 1px pearl 15% edge), light is the app's own frosted white with
/// its rim light. Blur 24 in both.
class ShellGlass extends StatelessWidget {
  final BorderRadius radius;
  final Widget child;

  /// Only the sidebar: draw just this side of the edge (the others are flush
  /// with the screen).
  final Border? edge;

  /// For what floats over the content (bell panel, sheet, pill): an almost
  /// opaque theme fill, so photos behind it never decide whether words read.
  final bool solid;
  const ShellGlass({
    super.key,
    this.radius = BorderRadius.zero,
    this.edge,
    this.solid = false,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final border = edge ??
        (dark
            ? Border.all(color: const Color.fromRGBO(244, 239, 248, 0.15))
            : null);
    // Dark: two single-colour gradients on the same angle and stops, only the
    // alpha changing. One three-colour gradient goes grey in Flutter (it mixes
    // straight, not premultiplied, so pearl 7% -> plum 72% passes through a
    // washed-out middle); CSS, which the mix was drawn in, does not.
    final decorated = DecoratedBox(
      decoration: BoxDecoration(
        color: solid ? p.surface.withValues(alpha: 0.95) : null,
        gradient: solid
            ? null
            : dark
            ? const LinearGradient(
                begin: Alignment(-0.42, -0.91),
                end: Alignment(0.42, 0.91),
                stops: [0, 0.45, 1],
                colors: [
                  Color.fromRGBO(37, 21, 60, 0),
                  Color.fromRGBO(37, 21, 60, 0.72),
                  Color.fromRGBO(37, 21, 60, 0),
                ],
              )
            : p.glassFill(p.glassTint),
        border: border,
        borderRadius: radius,
      ),
      child: dark && !solid
          ? DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment(-0.42, -0.91),
                  end: Alignment(0.42, 0.91),
                  stops: [0, 0.45, 1],
                  colors: [
                    Color.fromRGBO(244, 239, 248, 0.07),
                    Color.fromRGBO(244, 239, 248, 0),
                    Color.fromRGBO(244, 239, 248, 0.03),
                  ],
                ),
              ),
              child: child,
            )
          : child,
    );
    final edged = !dark && edge == null
        ? GlassRim(radius: radius.topLeft.x, child: decorated)
        : decorated;
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
            sigmaX: AppTheme.glassBlurSigma, sigmaY: AppTheme.glassBlurSigma),
        child: edged,
      ),
    );
  }
}
