import 'dart:math';
import 'dart:ui';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// A reusable glassmorphic surface: clipped, backdrop-blurred, tinted with a
/// fading white gradient and edged with a rim light. Use [hoverable] to enable a subtle hover
/// lift + tint bump on web.
class GlassPanel extends StatefulWidget {
  final Widget child;
  final double radius;
  final double blurSigma;
  final Color? tint;
  final Color? border;
  final EdgeInsetsGeometry padding;
  final bool hoverable;
  final List<BoxShadow>? shadow;
  final VoidCallback? onTap;
  /// Opt-in custom clip shape (e.g. a rounded rect with a pointer tail cut
  /// into one edge). Null (the default, used everywhere else) keeps the
  /// plain ClipRRect path unchanged.
  final CustomClipper<Path>? clipper;

  const GlassPanel({
    super.key,
    required this.child,
    this.radius = 16,
    this.blurSigma = AppTheme.glassBlurSigma,
    this.tint,
    this.border,
    this.padding = EdgeInsets.zero,
    this.hoverable = false,
    this.shadow,
    this.onTap,
    this.clipper,
  });

  @override
  State<GlassPanel> createState() => _GlassPanelState();
}

class _GlassPanelState extends State<GlassPanel> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final tint = widget.tint ?? palette.glassTint;
    final hoverTint = widget.tint == null
        ? palette.glassTintStrong
        : Color.alphaBlend(Colors.white.withValues(alpha: 0.1), widget.tint!);
    // A caller's own border (or a custom clip shape) replaces the rim light.
    final rim = widget.border == null && widget.clipper == null;
    final borderColor = rim
        ? Colors.transparent
        : (_hovered ? palette.glassBorderStrong : widget.border ?? palette.glassBorder);

    final panel = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: AppTheme.standardEasing,
      padding: widget.padding,
      decoration: BoxDecoration(
        // Gradient only: Flutter ignores `color` when a gradient is set.
        gradient: palette
            .glassFill(_hovered && widget.hoverable ? hoverTint : tint),
        borderRadius: BorderRadius.circular(widget.radius),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: widget.child,
    );
    final edged = rim
        ? GlassRim(radius: widget.radius, child: panel)
        : panel;

    final backdropChild = BackdropFilter(
      filter: ImageFilter.blur(
          sigmaX: widget.blurSigma, sigmaY: widget.blurSigma),
      child: edged,
    );
    final blurred = widget.clipper != null
        ? ClipPath(clipper: widget.clipper, child: backdropChild)
        : ClipRRect(
            borderRadius: BorderRadius.circular(widget.radius),
            child: backdropChild,
          );

    // The drop shadow has to live OUTSIDE the ClipRRect above: a BoxShadow
    // painted by a clipped descendant gets cut off at the clip's own bounds
    // instead of spreading outward, which was silently killing every panel's
    // shadow — the one thing meant to visually separate these "glass" cards
    // from whatever sits behind them (a dialog, a dashboard, another card).
    final clipped = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: AppTheme.standardEasing,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius),
        boxShadow: widget.shadow ??
            (_hovered && widget.hoverable
                ? palette.cardShadowHover
                : palette.cardShadow),
      ),
      child: blurred,
    );

    if (!widget.hoverable && widget.onTap == null) return clipped;

    // Was a bare GestureDetector — mouse/touch-only, invisible to a keyboard
    // user (no focus, no Enter/Space activation) and to a screen reader (no
    // button semantics). This is a shared component, so wrapping it here
    // fixes every GlassPanel(onTap: ...) consumer app-wide at once. InkWell
    // gives real button semantics, keyboard focus + activation, and a splash
    // that shows correctly through the translucent glass surface.
    final tappable = widget.onTap == null
        ? clipped
        : Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(widget.radius),
              child: clipped,
            ),
          );

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      onEnter: widget.hoverable ? (_) => setState(() => _hovered = true) : null,
      onExit: widget.hoverable ? (_) => setState(() => _hovered = false) : null,
      child: tappable,
    );
  }
}

/// The 1px rim light: bright at the bottom-left and top-right corners, faint
/// along the edges between.
class GlassRim extends StatelessWidget {
  final double radius;
  final Widget child;
  // Off keeps the tree shape, so toggling it never rebuilds the child's state.
  final bool show;
  const GlassRim(
      {super.key, required this.radius, required this.child, this.show = true});

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: show
            ? _RimPainter(
                context.palette.rimLight, context.palette.rimEdge, radius)
            : null,
        child: CustomPaint(
          foregroundPainter: _GrainPainter(radius),
          child: child,
        ),
      );
}

/// Frosted grain: one tile of grey noise, made once, laid over the glass at 10%.
final ui.Image _grain = () {
  const side = 128;
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);
  final random = Random(7);
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      final v = random.nextInt(256);
      canvas.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1),
          Paint()..color = Color.fromARGB(255, v, v, v));
    }
  }
  return recorder.endRecording().toImageSync(side, side);
}();

class _GrainPainter extends CustomPainter {
  final double radius;
  const _GrainPainter(this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      Paint()
        ..blendMode = BlendMode.softLight
        ..color = const Color(0x1A000000)
        ..shader = ImageShader(_grain, TileMode.repeated, TileMode.repeated,
            Matrix4.identity().storage),
    );
  }

  @override
  bool shouldRepaint(_GrainPainter old) => old.radius != radius;
}

class _RimPainter extends CustomPainter {
  final Color light;
  final Color edge;
  final double radius;
  const _RimPainter(this.light, this.edge, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(radius)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [light, edge, edge, light],
          stops: const [0, 0.26, 0.74, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.light != light || old.edge != edge || old.radius != radius;
}
