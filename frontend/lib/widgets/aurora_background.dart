import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Where the spots sit, as fractions of the screen. Each is drawn from its own
/// zone, once per app launch (top-level finals are lazy), so the page looks a
/// little different every time you open it but all four screens of one launch
/// agree. Light: the three purple spots (sky = top-right-ish, lavender =
/// bottom-left-ish, peach = bottom-right-ish); the gold one stays top-left.
/// Worst case over 200 draws keeps muted text at 4.8 : 1 or better.
final _lightSpots = () {
  final r = Random();
  double u(double a, double b) => a + r.nextDouble() * (b - a);
  return (
    sky: Offset(u(0.50, 0.95), u(0.05, 0.60)),
    lavender: Offset(u(0.05, 0.50), u(0.40, 0.95)),
    peach: Offset(u(0.35, 0.95), u(0.40, 0.95)),
  );
}();

/// Dark: the three visible spots (purple top-left, purple bottom-centre, gold
/// bottom-right) move inside zones around where they sit today, so the night
/// look the founder likes stays recognisable; size and blur are unchanged. (The
/// top-right "sky" spot has no colour in dark and stays where it is.)
final _darkSpots = () {
  final r = Random();
  double u(double a, double b) => a + r.nextDouble() * (b - a);
  return (
    teal: Offset(u(0.10, 0.45), u(0.15, 0.55)),
    lavender: Offset(u(0.25, 0.75), u(0.60, 1.00)),
    peach: Offset(u(0.60, 0.95), u(0.45, 0.90)),
  );
}();

/// A soft, bold gradient backdrop made of four blurred colour blobs over a
/// theme-aware base. Drop this in as the body of any Scaffold (with a transparent
/// scaffoldBackgroundColor) to get the "aurora" effect that sits behind
/// glassmorphic surfaces.
class AuroraBackground extends StatelessWidget {
  final Widget child;
  // Multiplier on the palette's baked-in blob alpha. 1.0 renders the palette
  // colors faithfully; <1.0 dims the aurora globally (useful on busy screens).
  final double intensity;

  const AuroraBackground({
    super.key,
    required this.child,
    this.intensity = 1.0,
  });

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    // Mobile: lighter blur + dimmer aurora so mid-tier devices stay smooth.
    final isMobile = screenW < 600;
    final p = context.palette;
    // Light theme (B3b "Lilac dawn", B3c): the gold spot stays top-left; the
    // three purple ones sit at random places (see [_lightSpots]), 10% smaller
    // and 10% less blurred. Dark moves its spots too ([_darkSpots]) at today's
    // size and blur.
    final light = Theme.of(context).brightness == Brightness.light;
    final blurSigma = (isMobile ? 30.0 : 60.0) * (light ? 0.9 : 1.0);
    final blobIntensity = intensity * (isMobile ? 0.75 : 1.0);
    return LayoutBuilder(
      builder: (context, box) {
        Widget spot(Color color, double size, {Alignment? at, Offset? centre}) {
          final blob =
              _Blob(color: color, size: size, intensity: blobIntensity);
          if (centre == null) return Align(alignment: at!, child: blob);
          return Positioned(
            left: centre.dx * box.maxWidth - size / 2,
            top: centre.dy * box.maxHeight - size / 2,
            child: blob,
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: p.background),
            // Top-left dominant light. Colours per theme live in the palette.
            if (light) ...[
              spot(p.auroraTeal, 720, at: const Alignment(-0.9, -0.95)),
              spot(p.auroraSky, 820 * 0.9, centre: _lightSpots.sky),
              spot(p.auroraLavender, 760 * 0.9, centre: _lightSpots.lavender),
              spot(p.auroraPeach, 720 * 0.9, centre: _lightSpots.peach),
            ] else ...[
              spot(p.auroraTeal, 720, centre: _darkSpots.teal),
              spot(p.auroraSky, 640, at: const Alignment(0.9, -0.85)),
              spot(p.auroraLavender, 720, centre: _darkSpots.lavender),
              spot(p.auroraPeach, 600, centre: _darkSpots.peach),
            ],
            // Was gated on MediaQuery.disableAnimations (prefers-reduced-motion)
            // — but blur is a static visual treatment, not motion, and this
            // widget has no blob animation to actually reduce. That conflated
            // "less motion" with "less blur", producing an unintended visual
            // change (hard-edged, unblurred blobs) for anyone who just wants
            // less motion. Blur now always renders.
            BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: const SizedBox.expand(),
            ),
            child,
          ],
        );
      },
    );
  }
}

class _Blob extends StatelessWidget {
  final Color color;
  final double size;
  final double intensity;

  const _Blob({
    required this.color,
    required this.size,
    required this.intensity,
  });

  @override
  Widget build(BuildContext context) {
    // Respect the baked-in alpha from the palette so each blob renders at
    // its theme-specified opacity. The intensity multiplier scales them
    // globally (e.g. to mute the aurora on busy screens).
    final baseAlpha = color.a;
    final alpha = (baseAlpha * intensity).clamp(0.0, 1.0);
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color.withValues(alpha: alpha),
              color.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 1.0],
          ),
        ),
      ),
    );
  }
}
