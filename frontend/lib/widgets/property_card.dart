import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/app_theme.dart';
import '../utils/guest_state.dart';
import 'glass_panel.dart';
import 'walkthrough_tip_panel.dart';

// The pieces a home is drawn with, shared by Home, the Properties rows and the
// attention rows.

// Only a card with someone waiting glows (amber/red skins carry the glow).
StateSkin cardSkin(StateSkins k, CardState s) => switch (s) {
      CardState.neutral => k.cardNeutral,
      CardState.messaged => k.cardMessaged,
      CardState.green => k.cardGreen,
      CardState.amber => k.cardAmber,
      CardState.red => k.cardRed,
    };

/// One fill colour per state, partly see-through, with a soft white sheen
/// top-left → bottom-right, the state's edge and its glow. No per-card blur:
/// the background behind is already smooth. Shared by Home's card, the
/// Properties row and the attention rows.
BoxDecoration cardWash(AppPalette palette, CardState state,
    {bool hovered = false}) {
  final skins = palette.skins;
  final skin = cardSkin(skins, state);
  final loud = state == CardState.amber || state == CardState.red;
  final base = skin.fill.withValues(alpha: skins.cardFillAlpha);
  final sheenBump = hovered ? 0.05 : 0.0;
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color.alphaBlend(
            Colors.white.withValues(alpha: skins.sheenStart + sheenBump), base),
        Color.alphaBlend(
            Colors.white.withValues(alpha: skins.sheenEnd + sheenBump), base),
      ],
    ),
    borderRadius: BorderRadius.circular(14),
    border: Border.all(color: skin.line, width: loud ? 1.5 : 1),
    // Outer shadows only, so nothing floods the glass.
    boxShadow: [
      ...skin.glow,
      ...(hovered ? palette.cardShadowHover : palette.cardShadow),
    ],
  );
}

// ── The walkthrough's first tip, under the home it points at (Home) ──────
class Step0Tip extends StatelessWidget {
  final String title;
  final String body;
  final double pointerCenter;
  const Step0Tip(
      {super.key,
      required this.title,
      required this.body,
      this.pointerCenter = 140});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: Colors.transparent,
      child: GlassPanel(
        radius: 14,
        blurSigma: AppTheme.glassBlurSigmaHeavy,
        tint: palette.glassTintHeavy,
        border: Colors.transparent,
        // The shadow is a box and would show as a strip beside the pointer.
        shadow: const [],
        clipper: WalkthroughPointerClipper(
          radius: 14,
          side: WalkthroughPointerSide.top,
          pointerCenter: pointerCenter,
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('🤖', style: TextStyle(fontSize: 13)),
                const SizedBox(width: 5),
                Text(
                  title,
                  style: GoogleFonts.manrope(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                    color: palette.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(body,
                style: GoogleFonts.manrope(
                    fontSize: 12.5,
                    height: 1.5,
                    color: palette.textSecondary)),
          ],
        ),
      ),
    );
  }
}

// ── Hero image with gradient placeholder (Home's card, the row) ───────────────
class HeroImage extends StatefulWidget {
  /// The host picked another main photo for [propertyId]: every HeroImage of
  /// that home loads its signed URL again (a new token, so no stale copy).
  static void bust(String propertyId) {
    _bustedId = propertyId;
    _bustTick.value++;
  }

  static String? _bustedId;
  static final ValueNotifier<int> _bustTick = ValueNotifier<int>(0);

  final String propertyId;
  final String status;
  final String? fallbackUrl;
  final double iconSize;
  const HeroImage({
    super.key,
    required this.propertyId,
    required this.status,
    this.fallbackUrl,
    this.iconSize = 48,
  });

  @override
  State<HeroImage> createState() => _HeroImageState();
}

class _HeroImageState extends State<HeroImage> {
  String? _url;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    HeroImage._bustTick.addListener(_onBust);
    _loadUrl();
  }

  @override
  void dispose() {
    HeroImage._bustTick.removeListener(_onBust);
    super.dispose();
  }

  void _onBust() {
    if (HeroImage._bustedId == widget.propertyId) _loadUrl();
  }

  Future<void> _loadUrl() async {
    try {
      final url = await Supabase.instance.client.storage
          .from('Property_assets')
          .createSignedUrl('${widget.propertyId}/hero_image/main.jpg', 3600);
      if (mounted) setState(() => _url = url);
    } catch (_) {}
    if (mounted) setState(() => _loaded = true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!_loaded) {
      return ColoredBox(color: palette.primaryContainer);
    }
    // Prefer the stored hero image; fall back to the Airbnb CDN thumbnail.
    final primary = _url ?? widget.fallbackUrl;
    if (primary == null) {
      return _placeholder(palette);
    }
    return Image.network(
      primary,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (_, __, ___) {
        // Stored hero failed to load — try the Airbnb thumbnail before the
        // gradient placeholder.
        if (primary != widget.fallbackUrl && widget.fallbackUrl != null) {
          return Image.network(
            widget.fallbackUrl!,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (_, __, ___) => _placeholder(palette),
          );
        }
        return _placeholder(palette);
      },
    );
  }

  Widget _placeholder(AppPalette palette) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            palette.primaryDark,
            AppTheme.heroArtEnd,
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.home_outlined,
          size: widget.iconSize,
          color: AppTheme.onHeroArt.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}
