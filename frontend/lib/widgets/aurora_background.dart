import 'dart:math';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Where the spots sit, as fractions of the screen. Each is drawn from its own
/// zone, once per app launch (top-level finals are lazy), so the page looks a
/// little different every time you open it but all screens of one launch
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

/// Dark (R0, 2026-12-18): Stitch's three glows (purple top-left, gold
/// bottom-right, deep amethyst bottom-centre) roam inside zones around the
/// anchors Stitch drew them at (14%/12%, 86%/84%, 50%/96%).
final _darkSpots = () {
  final r = Random();
  double u(double a, double b) => a + r.nextDouble() * (b - a);
  return (
    purple: Offset(u(0.05, 0.30), u(0.05, 0.30)),
    gold: Offset(u(0.70, 0.95), u(0.70, 0.95)),
    deep: Offset(u(0.30, 0.70), u(0.88, 1.00)),
  );
}();

/// One glow: an ellipse sized as a share of the screen (so a wide screen is
/// not darker than a phone), colour fading to nothing at [stop] of its radius.
class _Spot {
  final Color color;
  final Offset centre;
  final double rx, ry, stop;
  const _Spot(this.color, this.centre, this.rx, this.ry, this.stop);
}

List<_Spot> _spotsFor(AppPalette p, bool light) => light
    ? [
        // The gold spot stays top-left; the three purple ones roam.
        _Spot(p.auroraTeal, const Offset(0.14, 0.12), 0.50, 0.45, 0.70),
        _Spot(p.auroraSky, _lightSpots.sky, 0.45, 0.40, 0.70),
        _Spot(p.auroraLavender, _lightSpots.lavender, 0.55, 0.45, 0.75),
        _Spot(p.auroraPeach, _lightSpots.peach, 0.45, 0.40, 0.70),
      ]
    : [
        _Spot(p.auroraTeal, _darkSpots.purple, 0.50, 0.45, 0.70),
        _Spot(p.auroraPeach, _darkSpots.gold, 0.45, 0.40, 0.70),
        _Spot(p.auroraLavender, _darkSpots.deep, 0.55, 0.45, 0.75),
      ];

/// Paints the base colour and the glows. With [stripOf] set it paints only the
/// bottom strip of a bigger canvas (same glows, same coordinates) and fades
/// the strip in from nothing to solid over [solidFrom] px, so it can be laid
/// over scrolling content to make the page melt into the background.
class _AmbientPainter extends CustomPainter {
  final Color base;
  final List<_Spot> spots;
  final double intensity;
  final Size? stripOf;
  final double solidFrom;
  const _AmbientPainter(this.base, this.spots, this.intensity,
      {this.stripOf, this.solidFrom = 0});

  @override
  void paint(Canvas canvas, Size size) {
    final full = stripOf ?? size;
    final strip = stripOf != null;
    if (strip) {
      canvas.saveLayer(Offset.zero & size, Paint());
      canvas.translate(0, size.height - full.height);
    }
    canvas.drawRect(Offset.zero & full, Paint()..color = base);
    for (final s in spots) {
      final c = s.color.withValues(alpha: (s.color.a * intensity).clamp(0.0, 1.0));
      canvas.save();
      canvas.translate(s.centre.dx * full.width, s.centre.dy * full.height);
      canvas.scale(s.rx * full.width, s.ry * full.height);
      const unit = Rect.fromLTRB(-1, -1, 1, 1);
      canvas.drawRect(
        unit,
        Paint()
          ..shader = RadialGradient(
            radius: 0.5,
            colors: [c, c.withValues(alpha: 0)],
            stops: [0, s.stop],
          ).createShader(unit),
      );
      canvas.restore();
    }
    if (strip) {
      canvas.translate(0, -(size.height - full.height));
      final t = (solidFrom / size.height).clamp(0.0, 1.0);
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [Color(0x00FFFFFF), Color(0xFFFFFFFF)],
            stops: [0, t],
          ).createShader(Offset.zero & size),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_AmbientPainter old) =>
      old.base != base ||
      old.intensity != intensity ||
      old.stripOf != stripOf ||
      old.solidFrom != solidFrom ||
      old.spots.length != spots.length ||
      !_sameSpots(old.spots, spots);

  static bool _sameSpots(List<_Spot> a, List<_Spot> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].color != b[i].color) return false;
    }
    return true;
  }
}

/// The ambient backdrop behind every screen: a theme-aware base with soft
/// glows sized as a share of the screen. Drop this in as the body of any
/// Scaffold (with a transparent scaffoldBackgroundColor) to get the effect that
/// sits behind glassmorphic surfaces. [intensity] multiplies the palette's
/// baked-in glow alpha (1.0 = faithful; below 1.0 dims it on busy screens).
class AuroraBackground extends StatelessWidget {
  final Widget child;
  final double intensity;

  const AuroraBackground({
    super.key,
    required this.child,
    this.intensity = 1.0,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final light = Theme.of(context).brightness == Brightness.light;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _AmbientPainter(p.background, _spotsFor(p, light), intensity),
          ),
        ),
        child,
      ],
    );
  }
}

/// The same background painted again over the bottom [height] px of a box of
/// [fullSize] (same glows, same coordinates, so it lines up exactly), solid
/// from [solidFrom] px down and fading to nothing at the top. Put it between
/// the scrolling content and the floating bar so the page melts into the
/// background before the bottom edge. Not a mask over the content: cards keep
/// their own blur and grain untouched.
class AuroraFadeStrip extends StatelessWidget {
  final Size fullSize;
  final double height;
  final double solidFrom;
  final double intensity;
  const AuroraFadeStrip({
    super.key,
    required this.fullSize,
    required this.height,
    required this.solidFrom,
    this.intensity = 1.0,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final light = Theme.of(context).brightness == Brightness.light;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(fullSize.width, height),
          painter: _AmbientPainter(p.background, _spotsFor(p, light), intensity,
              stripOf: fullSize, solidFrom: solidFrom),
        ),
      ),
    );
  }
}
