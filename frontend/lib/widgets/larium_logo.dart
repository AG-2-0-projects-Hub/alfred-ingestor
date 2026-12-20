import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_theme.dart';

/// The Larium mark painted on a 64 x 64 grid, as in
/// `brand-assets/logo/mayordommo-mark-*.svg`: a pearl arch, the gold door lit
/// from inside, a ground line and its faded reflection. Painted rather than
/// loaded because the app has no SVG package. [ink] is the arch and ground
/// line (pearl on dark, ink on light).
class LariumMark extends StatelessWidget {
  final double size;
  const LariumMark({super.key, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _MarkPainter(
              dark ? const Color(0xFFF4EFF8) : const Color(0xFF1B102C)),
        ),
      ),
    );
  }
}

/// Mark + the word "Larium" in Marcellus: the phone's top pill and the
/// sidebar's head.
class LariumLogo extends StatelessWidget {
  static const wordmark = 'Larium';
  final double markSize;
  final double fontSize;
  const LariumLogo({super.key, this.markSize = 44, this.fontSize = 24});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: wordmark,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LariumMark(size: markSize),
          const SizedBox(width: 4),
          ExcludeSemantics(
            child: Text(
              wordmark,
              style: GoogleFonts.marcellus(
                fontSize: fontSize,
                height: 1,
                letterSpacing: 0.24,
                color: p.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  final Color ink;
  const _MarkPainter(this.ink);

  static const _gold = Color(0xFFF4B64C);

  Path get _arch => Path()
    ..moveTo(16, 42)
    ..lineTo(16, 24)
    ..arcToPoint(const Offset(48, 24),
        radius: const Radius.circular(16), clockwise: true)
    ..lineTo(48, 42);

  Path get _door => Path()
    ..moveTo(24, 42)
    ..lineTo(24, 26)
    ..arcToPoint(const Offset(40, 26),
        radius: const Radius.circular(8), clockwise: true)
    ..lineTo(40, 42)
    ..close();

  Paint _stroke(double w, {double blur = 0}) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = ink
    ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null;

  Paint _fill({double blur = 0, double alpha = 1}) => Paint()
    ..color = _gold.withValues(alpha: alpha)
    ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64, size.height / 64);
    // Glow behind the door.
    canvas.drawCircle(
        const Offset(32, 26), 21, _fill(blur: 7, alpha: 0.5));
    canvas.drawPath(_arch, _stroke(3.2));
    canvas.drawPath(_door, _fill(blur: 2));
    canvas.drawPath(_door, _fill());
    // Ground line.
    canvas.drawLine(
        const Offset(10, 42),
        const Offset(54, 42),
        _stroke(1.4)..color = ink.withValues(alpha: 0.4));
    // Reflection: the arch and door flipped under the line, fading out.
    const reflect = Rect.fromLTWH(0, 42, 64, 22);
    canvas.saveLayer(reflect, Paint());
    canvas.save();
    canvas.translate(0, 84);
    canvas.scale(1, -1);
    canvas.drawPath(_arch, _stroke(3.2, blur: 0.8));
    canvas.drawPath(_door, _fill(blur: 0.8));
    canvas.restore();
    canvas.drawRect(
      reflect,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xBFFFFFFF), Color(0x00FFFFFF)],
        ).createShader(reflect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.ink != ink;
}
