import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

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
    final blurSigma = isMobile ? 30.0 : 60.0;
    final blobIntensity = intensity * (isMobile ? 0.75 : 1.0);
    final p = context.palette;
    // Light theme (B3b "Lilac dawn"): bigger top-right and bottom-right blobs
    // and the lilac one moved to the bottom-left. Dark keeps its own layout.
    final light = Theme.of(context).brightness == Brightness.light;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: p.background),
        // Top-left dominant light. Colours per theme live in the palette.
        _Blob(
          color: p.auroraTeal,
          alignment: const Alignment(-0.9, -0.95),
          size: 720,
          intensity: blobIntensity,
        ),
        // Top-right (light theme only).
        _Blob(
          color: p.auroraSky,
          alignment: const Alignment(0.9, -0.85),
          size: light ? 820 : 640,
          intensity: blobIntensity,
        ),
        // Bottom-centre in dark, bottom-left in light.
        _Blob(
          color: p.auroraLavender,
          alignment:
              light ? const Alignment(-0.85, 0.95) : const Alignment(0, 1.25),
          size: light ? 760 : 720,
          intensity: blobIntensity,
        ),
        // Bottom-right anchor.
        _Blob(
          color: p.auroraPeach,
          alignment: const Alignment(0.95, 0.95),
          size: light ? 720 : 600,
          intensity: blobIntensity,
        ),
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
  }
}

class _Blob extends StatelessWidget {
  final Color color;
  final Alignment alignment;
  final double size;
  final double intensity;

  const _Blob({
    required this.color,
    required this.alignment,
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
    return Align(
      alignment: alignment,
      child: IgnorePointer(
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
      ),
    );
  }
}
