import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// One look for a state (a property card or a guest pill): fill, outline and
/// the glow around it. Card fills are opaque here; the card lays its own alpha
/// on top ([StateSkins.cardFillAlpha]). Pill fills carry their alpha.
class StateSkin {
  final Color fill;
  final Color line;
  final List<BoxShadow> glow;
  const StateSkin(this.fill, this.line, [this.glow = const []]);

  static StateSkin lerp(StateSkin a, StateSkin b, double t) => StateSkin(
        Color.lerp(a.fill, b.fill, t)!,
        Color.lerp(a.line, b.line, t)!,
        t < 0.5 ? a.glow : b.glow,
      );
}

/// The colours that say what state a property card or guest pill is in
/// (B3b visual plan §2.2, §2.3, §2.5). Kept as one object so the palette's
/// copyWith/lerp stay short. A card's green outline is [cardGreen].line at the
/// alpha the card gives it; see `property_card.dart`.
class StateSkins {
  final StateSkin cardNeutral;
  final StateSkin cardGreen;
  final StateSkin cardMessaged;
  final StateSkin cardAmber;
  final StateSkin cardRed;
  final double cardFillAlpha;
  // White sheen over a card, top-left → bottom-right.
  final double sheenStart;
  final double sheenEnd;
  final StateSkin pillEmergency;
  final StateSkin pillNeeds;
  final StateSkin pillAlfred;
  final StateSkin pillStay;
  final StateSkin pillMessaged;
  final StateSkin pillQuiet;
  // Inks that stay readable on the tinted cards (the theme's own primary /
  // warning / danger are tuned for the bare background).
  final Color chipInk;
  final Color warningInk;
  final Color dangerInk;

  const StateSkins({
    required this.cardNeutral,
    required this.cardGreen,
    required this.cardMessaged,
    required this.cardAmber,
    required this.cardRed,
    required this.cardFillAlpha,
    required this.sheenStart,
    required this.sheenEnd,
    required this.pillEmergency,
    required this.pillNeeds,
    required this.pillAlfred,
    required this.pillStay,
    required this.pillMessaged,
    required this.pillQuiet,
    required this.chipInk,
    required this.warningInk,
    required this.dangerInk,
  });

  static StateSkins lerp(StateSkins a, StateSkins b, double t) => StateSkins(
        cardNeutral: StateSkin.lerp(a.cardNeutral, b.cardNeutral, t),
        cardGreen: StateSkin.lerp(a.cardGreen, b.cardGreen, t),
        cardMessaged: StateSkin.lerp(a.cardMessaged, b.cardMessaged, t),
        cardAmber: StateSkin.lerp(a.cardAmber, b.cardAmber, t),
        cardRed: StateSkin.lerp(a.cardRed, b.cardRed, t),
        cardFillAlpha: a.cardFillAlpha + (b.cardFillAlpha - a.cardFillAlpha) * t,
        sheenStart: a.sheenStart + (b.sheenStart - a.sheenStart) * t,
        sheenEnd: a.sheenEnd + (b.sheenEnd - a.sheenEnd) * t,
        pillEmergency: StateSkin.lerp(a.pillEmergency, b.pillEmergency, t),
        pillNeeds: StateSkin.lerp(a.pillNeeds, b.pillNeeds, t),
        pillAlfred: StateSkin.lerp(a.pillAlfred, b.pillAlfred, t),
        pillStay: StateSkin.lerp(a.pillStay, b.pillStay, t),
        pillMessaged: StateSkin.lerp(a.pillMessaged, b.pillMessaged, t),
        pillQuiet: StateSkin.lerp(a.pillQuiet, b.pillQuiet, t),
        chipInk: Color.lerp(a.chipInk, b.chipInk, t)!,
        warningInk: Color.lerp(a.warningInk, b.warningInk, t)!,
        dangerInk: Color.lerp(a.dangerInk, b.dangerInk, t)!,
      );
}

/// Brand design system — Daylight + Midnight (brand-assets/DESIGN.md)
///
/// Theme-varying tokens live on [AppPalette] (ThemeExtension).
/// Access in widgets via `context.palette.xxx`.
/// Non-color constants (blur sigma, inner-highlight gradient) stay on [AppTheme].
class AppPalette extends ThemeExtension<AppPalette> {
  // ── Primary / Accent ────────────────────────────────────────────────────
  final Color primary;
  final Color primaryHover;
  final Color primaryDark;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color accent;
  final Color accentContainer;
  final Color onAccentContainer;

  // ── Neutrals ────────────────────────────────────────────────────────────
  final Color background;
  final Color surface;
  final Color surfaceAlt;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  // ── Status ──────────────────────────────────────────────────────────────
  final Color success;
  final Color successContainer;
  final Color warning;
  final Color warningContainer;
  final Color danger;
  final Color dangerContainer;

  // ── Glass ───────────────────────────────────────────────────────────────
  final Color glassTint;
  final Color glassTintStrong;
  final Color glassTintHeavy;
  final Color glassBorder;
  final Color glassBorderStrong;

  // ── Aurora blobs ────────────────────────────────────────────────────────
  final Color auroraTeal;
  final Color auroraSky;
  final Color auroraLavender;
  final Color auroraPeach;

  // ── Elevation ───────────────────────────────────────────────────────────
  final List<BoxShadow> cardShadow;
  final List<BoxShadow> cardShadowHover;
  final List<BoxShadow> drawerShadow;

  // ── Brand ───────────────────────────────────────────────────────────────
  /// Lantern Gold and the words on it: the one next step, or "a person is
  /// needed". Never decoration.
  final Color hand;
  final Color onHand;

  /// Alfred's own purple: their bubbles, writing dots and "I have this" glow.
  final Color brand;

  /// Words on anything filled with brand / success / danger / warning / accent.
  /// The theme's own text colours are only readable on its own surfaces.
  final Color onFill;
  final Color emergencyFill;
  final Color needsYouFill;

  /// The host's message bubble (their live chat and the guest's), its words, and its edge
  /// (transparent where the fill already stands out). Midnight: solid pearl.
  /// Daylight: a soft tint with a hairline, so "you" stays quiet next to
  /// Alfred's purple.
  final Color hostBubble;
  final Color onHostBubble;
  final Color hostBubbleEdge;

  // ── Glass edge + glow ───────────────────────────────────────────────────
  final Color rimLight;
  final Color rimEdge;

  /// How far down the glass tint has faded by the bottom-right corner.
  final double glassFall;

  /// Where things glow is decided here and nowhere else. Outer only: a normal
  /// shadow behind see-through glass floods the inside with flat colour.
  final List<BoxShadow> glowEmergency;
  final List<BoxShadow> glowNeedsYou;
  final List<BoxShadow> glowAlfred;

  /// Property-card and guest-pill states (B3b visual).
  final StateSkins skins;

  const AppPalette({
    required this.primary,
    required this.primaryHover,
    required this.primaryDark,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.accent,
    required this.accentContainer,
    required this.onAccentContainer,
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.success,
    required this.successContainer,
    required this.warning,
    required this.warningContainer,
    required this.danger,
    required this.dangerContainer,
    required this.glassTint,
    required this.glassTintStrong,
    required this.glassTintHeavy,
    required this.glassBorder,
    required this.glassBorderStrong,
    required this.auroraTeal,
    required this.auroraSky,
    required this.auroraLavender,
    required this.auroraPeach,
    required this.cardShadow,
    required this.cardShadowHover,
    required this.drawerShadow,
    required this.hand,
    required this.onHand,
    required this.brand,
    required this.onFill,
    required this.emergencyFill,
    required this.needsYouFill,
    required this.hostBubble,
    required this.onHostBubble,
    required this.hostBubbleEdge,
    required this.rimLight,
    required this.rimEdge,
    required this.glassFall,
    required this.glowEmergency,
    required this.glowNeedsYou,
    required this.glowAlfred,
    required this.skins,
  });

  LinearGradient glassFill(Color tint) => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [tint, tint.withValues(alpha: tint.a * glassFall)],
      );

  /// The one look for "someone is needed": soft tint, bright outline, a glow
  /// around the edge. Words on it stay [textPrimary].
  BoxDecoration alert({
    required bool emergency,
    double radius = 10,
    double width = 1,
  }) =>
      BoxDecoration(
        color: emergency ? emergencyFill : needsYouFill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: emergency ? danger : hand, width: width),
        boxShadow: emergency ? glowEmergency : glowNeedsYou,
      );

  @override
  AppPalette copyWith({
    Color? primary,
    Color? primaryHover,
    Color? primaryDark,
    Color? primaryContainer,
    Color? onPrimaryContainer,
    Color? accent,
    Color? accentContainer,
    Color? onAccentContainer,
    Color? background,
    Color? surface,
    Color? surfaceAlt,
    Color? border,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? success,
    Color? successContainer,
    Color? warning,
    Color? warningContainer,
    Color? danger,
    Color? dangerContainer,
    Color? glassTint,
    Color? glassTintStrong,
    Color? glassTintHeavy,
    Color? glassBorder,
    Color? glassBorderStrong,
    Color? auroraTeal,
    Color? auroraSky,
    Color? auroraLavender,
    Color? auroraPeach,
    List<BoxShadow>? cardShadow,
    List<BoxShadow>? cardShadowHover,
    List<BoxShadow>? drawerShadow,
    Color? hand,
    Color? onHand,
    Color? brand,
    Color? onFill,
    Color? emergencyFill,
    Color? needsYouFill,
    Color? hostBubble,
    Color? onHostBubble,
    Color? hostBubbleEdge,
    Color? rimLight,
    Color? rimEdge,
    double? glassFall,
    List<BoxShadow>? glowEmergency,
    List<BoxShadow>? glowNeedsYou,
    List<BoxShadow>? glowAlfred,
    StateSkins? skins,
  }) {
    return AppPalette(
      primary: primary ?? this.primary,
      primaryHover: primaryHover ?? this.primaryHover,
      primaryDark: primaryDark ?? this.primaryDark,
      primaryContainer: primaryContainer ?? this.primaryContainer,
      onPrimaryContainer: onPrimaryContainer ?? this.onPrimaryContainer,
      accent: accent ?? this.accent,
      accentContainer: accentContainer ?? this.accentContainer,
      onAccentContainer: onAccentContainer ?? this.onAccentContainer,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      success: success ?? this.success,
      successContainer: successContainer ?? this.successContainer,
      warning: warning ?? this.warning,
      warningContainer: warningContainer ?? this.warningContainer,
      danger: danger ?? this.danger,
      dangerContainer: dangerContainer ?? this.dangerContainer,
      glassTint: glassTint ?? this.glassTint,
      glassTintStrong: glassTintStrong ?? this.glassTintStrong,
      glassTintHeavy: glassTintHeavy ?? this.glassTintHeavy,
      glassBorder: glassBorder ?? this.glassBorder,
      glassBorderStrong: glassBorderStrong ?? this.glassBorderStrong,
      auroraTeal: auroraTeal ?? this.auroraTeal,
      auroraSky: auroraSky ?? this.auroraSky,
      auroraLavender: auroraLavender ?? this.auroraLavender,
      auroraPeach: auroraPeach ?? this.auroraPeach,
      cardShadow: cardShadow ?? this.cardShadow,
      cardShadowHover: cardShadowHover ?? this.cardShadowHover,
      drawerShadow: drawerShadow ?? this.drawerShadow,
      hand: hand ?? this.hand,
      onHand: onHand ?? this.onHand,
      brand: brand ?? this.brand,
      onFill: onFill ?? this.onFill,
      emergencyFill: emergencyFill ?? this.emergencyFill,
      needsYouFill: needsYouFill ?? this.needsYouFill,
      hostBubble: hostBubble ?? this.hostBubble,
      onHostBubble: onHostBubble ?? this.onHostBubble,
      hostBubbleEdge: hostBubbleEdge ?? this.hostBubbleEdge,
      rimLight: rimLight ?? this.rimLight,
      rimEdge: rimEdge ?? this.rimEdge,
      glassFall: glassFall ?? this.glassFall,
      glowEmergency: glowEmergency ?? this.glowEmergency,
      glowNeedsYou: glowNeedsYou ?? this.glowNeedsYou,
      glowAlfred: glowAlfred ?? this.glowAlfred,
      skins: skins ?? this.skins,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      primary: Color.lerp(primary, other.primary, t)!,
      primaryHover: Color.lerp(primaryHover, other.primaryHover, t)!,
      primaryDark: Color.lerp(primaryDark, other.primaryDark, t)!,
      primaryContainer: Color.lerp(primaryContainer, other.primaryContainer, t)!,
      onPrimaryContainer: Color.lerp(onPrimaryContainer, other.onPrimaryContainer, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentContainer: Color.lerp(accentContainer, other.accentContainer, t)!,
      onAccentContainer: Color.lerp(onAccentContainer, other.onAccentContainer, t)!,
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      success: Color.lerp(success, other.success, t)!,
      successContainer: Color.lerp(successContainer, other.successContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer: Color.lerp(warningContainer, other.warningContainer, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerContainer: Color.lerp(dangerContainer, other.dangerContainer, t)!,
      glassTint: Color.lerp(glassTint, other.glassTint, t)!,
      glassTintStrong: Color.lerp(glassTintStrong, other.glassTintStrong, t)!,
      glassTintHeavy: Color.lerp(glassTintHeavy, other.glassTintHeavy, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      glassBorderStrong: Color.lerp(glassBorderStrong, other.glassBorderStrong, t)!,
      auroraTeal: Color.lerp(auroraTeal, other.auroraTeal, t)!,
      auroraSky: Color.lerp(auroraSky, other.auroraSky, t)!,
      auroraLavender: Color.lerp(auroraLavender, other.auroraLavender, t)!,
      auroraPeach: Color.lerp(auroraPeach, other.auroraPeach, t)!,
      cardShadow: t < 0.5 ? cardShadow : other.cardShadow,
      cardShadowHover: t < 0.5 ? cardShadowHover : other.cardShadowHover,
      drawerShadow: t < 0.5 ? drawerShadow : other.drawerShadow,
      hand: Color.lerp(hand, other.hand, t)!,
      onHand: Color.lerp(onHand, other.onHand, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      onFill: Color.lerp(onFill, other.onFill, t)!,
      emergencyFill: Color.lerp(emergencyFill, other.emergencyFill, t)!,
      needsYouFill: Color.lerp(needsYouFill, other.needsYouFill, t)!,
      hostBubble: Color.lerp(hostBubble, other.hostBubble, t)!,
      onHostBubble: Color.lerp(onHostBubble, other.onHostBubble, t)!,
      hostBubbleEdge: Color.lerp(hostBubbleEdge, other.hostBubbleEdge, t)!,
      rimLight: Color.lerp(rimLight, other.rimLight, t)!,
      rimEdge: Color.lerp(rimEdge, other.rimEdge, t)!,
      glassFall: glassFall + (other.glassFall - glassFall) * t,
      glowEmergency: t < 0.5 ? glowEmergency : other.glowEmergency,
      glowNeedsYou: t < 0.5 ? glowNeedsYou : other.glowNeedsYou,
      glowAlfred: t < 0.5 ? glowAlfred : other.glowAlfred,
      skins: StateSkins.lerp(skins, other.skins, t),
    );
  }
}

extension PaletteX on BuildContext {
  AppPalette get palette => Theme.of(this).extension<AppPalette>()!;

  /// For the words in a message bar or button that picks its own solid fill.
  TextStyle get onFillStyle => TextStyle(color: palette.onFill);
}

// Hexes are all from brand-assets/palette.md; tints are alpha on those (white
// for glass).
const _gold = Color(0xFFF4B64C);
const _aubergine = Color(0xFF160C24);
const _ink = Color(0xFF1B102C);
const _pearl = Color(0xFFF4EFF8);
const _lilacMist = Color(0xFFBCA9D5);
const _duskViolet = Color(0xFF5E4D75);
// One step stronger than _lilacMist / _duskViolet: muted text (B3b).
const _lilacInk = Color(0xFFD4C8E8);
const _duskInk = Color(0xFF46345F);
const _amethyst = Color(0xFFAB81F2);
const _deepAmethyst = Color(0xFF6235AF);
const _lilac = Color(0xFFBA96F6);
const _oxide = Color(0xFFDB6D63);
const _oxideDeep = Color(0xFFA6382E);

Color _a(Color c, double alpha) => c.withValues(alpha: alpha);

List<BoxShadow> _glow(Color c, double alpha, {double blur = 18}) => [
      BoxShadow(
          color: _a(c, alpha), blurRadius: blur, blurStyle: BlurStyle.outer),
    ];

// ── State skins (property cards + guest pills) ─────────────────────────────
// Fills, outlines and inks from the B3b visual plan §2.2, §2.3, §2.5. Both
// palettes below read these; nothing else hard-codes a state colour.
const _dkGreen = Color(0xFF90CEA8);
const _dkRed = Color(0xFFFF8A7F);
const _ltGreen = Color(0xFF24754E);
const _ltAmber = Color(0xFF835307);

final StateSkins _midnightSkins = StateSkins(
  cardNeutral: const StateSkin(Color(0xFF1C1A22), Color(0x29FFFFFF)),
  cardGreen: StateSkin(const Color(0xFF0E4A30), _a(_dkGreen, 0.6)),
  cardMessaged: StateSkin(const Color(0xFF1C1A22), _a(_dkGreen, 0.7)),
  cardAmber: StateSkin(
      const Color(0xFF654206), _gold, _glow(_gold, 0.45, blur: 24)),
  cardRed: StateSkin(
      const Color(0xFF6E1C1E), _dkRed, _glow(_dkRed, 0.45, blur: 24)),
  cardFillAlpha: 0.80,
  sheenStart: 0.07,
  sheenEnd: 0.01,
  pillEmergency: StateSkin(
      _a(const Color(0xFFD2483C), 0.22), _dkRed, _glow(_oxide, 0.55)),
  pillNeeds: StateSkin(
      _a(const Color(0xFFC4851C), 0.20), _gold, _glow(_gold, 0.50)),
  pillAlfred: StateSkin(_a(const Color(0xFF8B5CF6), 0.18),
      _a(const Color(0xFFC8AAFF), 0.95), _glow(_amethyst, 0.60, blur: 12)),
  pillStay:
      StateSkin(_a(const Color(0xFF2FA870), 0.18), _a(_dkGreen, 0.65)),
  pillMessaged: StateSkin(Colors.transparent, _a(_dkGreen, 0.80)),
  pillQuiet: StateSkin(_a(_lilacInk, 0.06), _a(_lilacInk, 0.28)),
  chipInk: const Color(0xFFE0D1FF),
  warningInk: const Color(0xFFFFCF7D),
  dangerInk: const Color(0xFFFFB6AE),
);

final StateSkins _daylightSkins = StateSkins(
  cardNeutral: StateSkin(const Color(0xFFFFFFFF), _a(_deepAmethyst, 0.26)),
  cardGreen: StateSkin(const Color(0xFFADE5C7), _a(_ltGreen, 0.6)),
  cardMessaged: StateSkin(const Color(0xFFFFFFFF), _a(_ltGreen, 0.7)),
  cardAmber: StateSkin(
      const Color(0xFFF9D483), _ltAmber, _glow(_gold, 0.55, blur: 24)),
  cardRed: StateSkin(
      const Color(0xFFF6B2A9), _oxideDeep, _glow(_oxideDeep, 0.35, blur: 24)),
  cardFillAlpha: 0.76,
  sheenStart: 0.40,
  sheenEnd: 0.0,
  pillEmergency: StateSkin(_a(const Color(0xFFF4958B), 0.30), _oxideDeep,
      _glow(_oxideDeep, 0.45, blur: 16)),
  pillNeeds:
      StateSkin(_a(_gold, 0.32), _ltAmber, _glow(_gold, 0.80, blur: 16)),
  pillAlfred: StateSkin(_a(_amethyst, 0.20), _a(const Color(0xFF55249F), 0.90),
      _glow(_deepAmethyst, 0.40, blur: 12)),
  pillStay:
      StateSkin(_a(const Color(0xFF6FD19E), 0.36), _a(_ltGreen, 0.75)),
  pillMessaged: StateSkin(Colors.transparent, _a(_ltGreen, 0.90)),
  pillQuiet: StateSkin(_a(_duskInk, 0.06), _a(_duskInk, 0.28)),
  chipInk: const Color(0xFF55249F),
  warningInk: const Color(0xFF673E00),
  dangerInk: const Color(0xFF871F17),
);

// ── Daylight palette ────────────────────────────────────────────────────────
// Bone and aubergine ink. Gold is a fill only; warning words and icons use the
// darker gold-brown, because gold on bone is unreadable.
final AppPalette _daylightPalette = AppPalette(
  primary: _deepAmethyst,
  primaryHover: _deepAmethyst,
  primaryDark: _deepAmethyst,
  primaryContainer: _a(_deepAmethyst, 0.08),
  onPrimaryContainer: _ink,
  accent: _deepAmethyst,
  accentContainer: _a(_deepAmethyst, 0.08),
  onAccentContainer: _ink,
  background: const Color(0xFFF4ECE0),
  surface: const Color(0xFFFCF8F1),
  surfaceAlt: const Color(0xFFF4ECE0),
  border: _a(_ink, 0.14),
  borderStrong: _a(_duskViolet, 0.72),
  textPrimary: _ink,
  textSecondary: _duskInk,
  textMuted: _duskInk,
  success: const Color(0xFF2E6A4C),
  successContainer: const Color(0x142E6A4C),
  warning: const Color(0xFF87570A),
  warningContainer: _a(_gold, 0.16),
  danger: _oxideDeep,
  dangerContainer: _a(_oxideDeep, 0.07),
  glassTint: const Color.fromRGBO(255, 255, 255, 0.60),
  glassTintStrong: const Color.fromRGBO(255, 255, 255, 0.86),
  glassTintHeavy: const Color.fromRGBO(255, 255, 255, 0.92),
  glassBorder: _a(_deepAmethyst, 0.30),
  glassBorderStrong: _a(_deepAmethyst, 0.32),
  // Slot names are historical: Teal = top-left, Sky = top-right,
  // Lavender = bottom-centre, Peach = bottom-right.
  auroraTeal: _a(_gold, 0.24),
  auroraSky: _a(_deepAmethyst, 0.26),
  auroraLavender: _a(_amethyst, 0.42),
  auroraPeach: _a(_deepAmethyst, 0.24),
  // Outer only: a normal shadow shows through the see-through glass. No offset:
  // an outer shadow is empty inside its own shape, so moving it down leaves a
  // bare strip under the card that looks like a second, shifted card.
  cardShadow: [
    BoxShadow(
      color: _a(_deepAmethyst, 0.18),
      blurRadius: 30,
      offset: Offset.zero,
      blurStyle: BlurStyle.outer,
    ),
  ],
  cardShadowHover: [
    BoxShadow(
      color: _a(_deepAmethyst, 0.30),
      blurRadius: 24,
      offset: Offset.zero,
      blurStyle: BlurStyle.outer,
    ),
  ],
  drawerShadow: [
    BoxShadow(
      color: _a(_deepAmethyst, 0.25),
      blurRadius: 40,
      offset: const Offset(-4, 0),
    ),
  ],
  hand: _gold,
  onHand: _ink,
  brand: _deepAmethyst,
  onFill: const Color(0xFFFCF8F1),
  emergencyFill: _a(_oxideDeep, 0.10),
  needsYouFill: _a(_gold, 0.20),
  // Soft tint with a hairline in the light outline colour (as on light cards).
  hostBubble: const Color(0xFFE1DBDC),
  onHostBubble: _ink,
  hostBubbleEdge: _a(_ink, 0.14),
  rimLight: const Color.fromRGBO(255, 255, 255, 0.95),
  rimEdge: _a(_deepAmethyst, 0.30),
  glassFall: 0.733,
  glowEmergency: _glow(_oxideDeep, 0.45, blur: 16),
  glowNeedsYou: _glow(_gold, 0.80, blur: 16),
  glowAlfred: _glow(_deepAmethyst, 0.40, blur: 12),
  skins: _daylightSkins,
);

// ── Midnight palette ────────────────────────────────────────────────────────
// Aubergine night with one warm light. This is the default theme.
final AppPalette _midnightPalette = AppPalette(
  primary: _lilac,
  primaryHover: _amethyst,
  primaryDark: _deepAmethyst,
  primaryContainer: _a(_amethyst, 0.16),
  onPrimaryContainer: _pearl,
  accent: _lilac,
  accentContainer: _a(_amethyst, 0.16),
  onAccentContainer: _pearl,
  background: _aubergine,
  surface: const Color(0xFF25153C),
  surfaceAlt: const Color(0xFF322348),
  border: _a(_lilacMist, 0.18),
  borderStrong: _a(_lilacMist, 0.55),
  textPrimary: _pearl,
  textSecondary: _lilacInk,
  textMuted: _lilacInk,
  success: const Color(0xFF90CEA8),
  successContainer: const Color(0x1F90CEA8),
  warning: _gold,
  warningContainer: _a(_gold, 0.13),
  danger: _oxide,
  dangerContainer: _a(_oxide, 0.09),
  // White .07 / .10 / .14 laid over the canvas at .25 (B3b: frosted panels), so
  // text on a panel keeps its contrast where the aurora is brightest.
  glassTint: const Color.fromRGBO(76, 68, 87, 0.3025),
  glassTintStrong: const Color.fromRGBO(94, 87, 103, 0.325),
  glassTintHeavy: const Color.fromRGBO(114, 108, 122, 0.355),
  glassBorder: const Color.fromRGBO(255, 255, 255, 0.08),
  glassBorderStrong: const Color.fromRGBO(255, 255, 255, 0.20),
  // Stitch's three dark glows (R0): purple, deep amethyst, gold.
  auroraTeal: _a(_amethyst, 0.24),
  auroraSky: _a(_amethyst, 0.0),
  auroraLavender: _a(_deepAmethyst, 0.20),
  auroraPeach: _a(_gold, 0.14),
  // Outer only, no offset: see the light palette.
  cardShadow: [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.40),
      blurRadius: 30,
      offset: Offset.zero,
      blurStyle: BlurStyle.outer,
    ),
  ],
  cardShadowHover: [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.45),
      blurRadius: 24,
      offset: Offset.zero,
      blurStyle: BlurStyle.outer,
    ),
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.30),
      blurRadius: 8,
      offset: Offset.zero,
      blurStyle: BlurStyle.outer,
    ),
  ],
  drawerShadow: [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.50),
      blurRadius: 40,
      offset: const Offset(-4, 0),
    ),
  ],
  hand: _gold,
  onHand: _aubergine,
  brand: _amethyst,
  onFill: _aubergine,
  emergencyFill: _a(_oxide, 0.20),
  needsYouFill: _a(_gold, 0.18),
  hostBubble: _pearl,
  onHostBubble: _aubergine,
  hostBubbleEdge: Colors.transparent,
  rimLight: const Color.fromRGBO(255, 255, 255, 0.55),
  rimEdge: const Color.fromRGBO(255, 255, 255, 0.08),
  glassFall: 0.90,
  glowEmergency: _glow(_oxide, 0.55),
  glowNeedsYou: _glow(_gold, 0.50),
  glowAlfred: _glow(_amethyst, 0.60, blur: 12),
  skins: _midnightSkins,
);

class AppTheme {
  AppTheme._();

  // ── Non-color constants ───────────────────────────────────────────────────
  static const double glassBlurSigma = 24.0;

  // Conversation chips and the card's "Emergency / Needs you" button share it.
  static const double pillRadius = 20.0;

  // The placeholder art behind a property with no photo: dark in both themes.
  static const Color heroArtEnd = Color(0xFF25153C);
  static const Color onHeroArt = Color(0xFFF4EFF8);
  // Aubergine night lifting to amethyst: the sign-in panel.
  static const List<Color> nightArt = [
    Color(0xFF160C24),
    Color(0xFF25153C),
    Color(0xFF6235AF),
  ];
  static const double glassBlurSigmaHeavy = 24.0;

  // Scrim behind the Train Now/ingest/conflict/trained dialog sequence —
  // was 0.65 copy-pasted at each call site (too heavy per founder feedback
  // 2026-09-15); one shared, lighter constant now.
  static const Color trainingBarrierColor = Color(0x59000000); // black @ 0.35

  // Design-token easing: cubic-bezier(0.16, 1, 0.3, 1) — the intended
  // standard for new UI animations (see glass_panel.dart, main.dart's
  // AnimatedTheme). Older call sites elsewhere still use raw Curves.easeOut/
  // easeInOut directly and haven't been migrated — this does not yet
  // "replace" them app-wide, despite what an earlier version of this comment
  // claimed.
  static const Cubic standardEasing = Cubic(0.16, 1.0, 0.3, 1.0);

  // Press feedback: shrink to 0.98 within 100 ms.
  static const double pressScale = 0.98;

  /// Scale a desktop-tuned heading down for narrow viewports.
  ///
  /// Below 600px → 0.85×, below 400px → 0.78×. Use for h1 / large section
  /// titles only; body text is already mobile-friendly at 13–14pt.
  static double responsiveFontSize(BuildContext context, double base) {
    final w = MediaQuery.of(context).size.width;
    if (w < 400) return base * 0.78;
    if (w < 600) return base * 0.85;
    return base;
  }

  // ── Themes ────────────────────────────────────────────────────────────────
  static ThemeData get daylightTheme => _buildTheme(_daylightPalette, Brightness.light);
  static ThemeData get midnightTheme => _buildTheme(_midnightPalette, Brightness.dark);

  static ThemeData _buildTheme(AppPalette p, Brightness brightness) {
    // The 2px lilac keyboard-focus ring, drawn outside the button's own edge.
    final focusRing = BorderSide(
        color: p.primary, width: 2, strokeAlign: BorderSide.strokeAlignOutside);
    ButtonStyle ringOnFocus([BorderSide? rest]) => ButtonStyle(
          side: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.focused) ? focusRing : rest),
        );
    final buttonShape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    final buttonText =
        GoogleFonts.manrope(fontWeight: FontWeight.w700, fontSize: 14);
    // The gold main button: the one next step on a view. Everything else is
    // outlined or a text button.
    final primaryButton = FilledButton.styleFrom(
      backgroundColor: p.hand,
      foregroundColor: p.onHand,
      disabledBackgroundColor: p.border,
      disabledForegroundColor: p.textMuted,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      shape: buttonShape,
      textStyle: buttonText,
      elevation: 0,
    ).merge(ringOnFocus());
    OutlineInputBorder field(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: color, width: width),
        );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: p.primary,
        onPrimary: p.onFill,
        primaryContainer: p.primaryContainer,
        onPrimaryContainer: p.onPrimaryContainer,
        secondary: p.accent,
        onSecondary: p.onFill,
        secondaryContainer: p.accentContainer,
        onSecondaryContainer: p.onAccentContainer,
        // Solid on purpose: default Material widgets render this role.
        tertiary: p.primaryDark,
        onTertiary: _pearl,
        tertiaryContainer: p.primaryContainer,
        onTertiaryContainer: p.textPrimary,
        surface: p.surface,
        onSurface: p.textPrimary,
        surfaceContainerHighest: p.surfaceAlt,
        onSurfaceVariant: p.textSecondary,
        error: p.danger,
        onError: p.onFill,
        errorContainer: p.dangerContainer,
        onErrorContainer: p.textPrimary,
        outline: p.border,
        outlineVariant: p.borderStrong,
        shadow: const Color(0xFF000000),
        scrim: const Color(0xFF000000),
        inverseSurface: p.textPrimary,
        onInverseSurface: p.background,
        inversePrimary: p.primaryContainer,
      ),
      scaffoldBackgroundColor: p.background,
      extensions: [p],
      textTheme: _buildTextTheme(p),
      appBarTheme: AppBarTheme(
        backgroundColor: p.surface,
        foregroundColor: p.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 1,
        shadowColor: const Color(0x30000000),
        titleTextStyle:
            GoogleFonts.marcellus(fontSize: 21, color: p.textPrimary),
        iconTheme: IconThemeData(color: p.textSecondary),
        actionsIconTheme: IconThemeData(color: p.textSecondary),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.border, width: 1),
        ),
        color: p.surface,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
      ),
      filledButtonTheme: FilledButtonThemeData(style: primaryButton),
      elevatedButtonTheme: ElevatedButtonThemeData(style: primaryButton),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.primary,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: buttonShape,
          textStyle: buttonText,
        ).merge(ringOnFocus(BorderSide(color: p.borderStrong))),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.primary,
          shape: buttonShape,
          textStyle:
              GoogleFonts.manrope(fontWeight: FontWeight.w600, fontSize: 14),
        ).merge(ringOnFocus()),
      ),
      iconButtonTheme: IconButtonThemeData(style: ringOnFocus()),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceAlt,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        border: field(p.borderStrong),
        enabledBorder: field(p.borderStrong),
        focusedBorder: field(p.primary, 2),
        errorBorder: field(p.danger),
        focusedErrorBorder: field(p.danger, 2),
        labelStyle: GoogleFonts.manrope(color: p.textSecondary, fontSize: 14),
        hintStyle: GoogleFonts.manrope(color: p.textMuted, fontSize: 14),
        prefixIconColor: p.textMuted,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: p.primary,
        unselectedLabelColor: p.textMuted,
        indicatorColor: p.primary,
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: p.border,
        labelStyle: GoogleFonts.manrope(fontWeight: FontWeight.w700, fontSize: 13),
        unselectedLabelStyle: GoogleFonts.manrope(fontWeight: FontWeight.w500, fontSize: 13),
      ),
      dividerTheme: DividerThemeData(
        color: p.border,
        space: 1,
        thickness: 1,
      ),
      dialogTheme: DialogThemeData(
        elevation: 8,
        shadowColor: const Color(0x40000000),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: p.surface,
        titleTextStyle:
            GoogleFonts.marcellus(fontSize: 19, color: p.textPrimary),
      ),
      // The calendar has its own shape slots and is square by default: give it
      // the same corners as every other pop-up.
      datePickerTheme: DatePickerThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        rangePickerShape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.surfaceAlt,
        contentTextStyle: GoogleFonts.manrope(color: p.textPrimary, fontSize: 14),
        // The default (inversePrimary) is a see-through purple here: "Undo" was
        // nearly invisible on the bar.
        actionTextColor: p.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      // Unstyled chips vanished into the dialog behind them (audit P1-15).
      chipTheme: ChipThemeData(
        backgroundColor: p.surfaceAlt,
        selectedColor: _a(p.brand, 0.28),
        checkmarkColor: p.textPrimary,
        side: BorderSide(color: p.borderStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        labelStyle: GoogleFonts.manrope(
            fontWeight: FontWeight.w600, fontSize: 12, color: p.textPrimary),
      ),
      listTileTheme: ListTileThemeData(
        titleTextStyle: GoogleFonts.manrope(
            fontWeight: FontWeight.w500, fontSize: 14, color: p.textPrimary),
        subtitleTextStyle: GoogleFonts.manrope(fontSize: 12, color: p.textSecondary),
      ),
      splashColor: p.primary.withValues(alpha: 0.10),
      highlightColor: p.primary.withValues(alpha: 0.08),
      focusColor: p.primary.withValues(alpha: 0.20),
    );
  }

  static TextTheme _buildTextTheme(AppPalette p) {
    final body = GoogleFonts.manropeTextTheme();
    // Marcellus ships in one weight only; asking for another fakes a bold.
    TextStyle? display(TextStyle? base) => GoogleFonts.marcellus(
        textStyle: base, fontWeight: FontWeight.w400, color: p.textPrimary);
    TextStyle? title(TextStyle? base) =>
        base?.copyWith(fontWeight: FontWeight.w600, color: p.textPrimary);
    return TextTheme(
      displayLarge: display(body.displayLarge),
      displayMedium: display(body.displayMedium),
      displaySmall: display(body.displaySmall),
      headlineLarge: display(body.headlineLarge),
      headlineMedium: display(body.headlineMedium),
      headlineSmall: display(body.headlineSmall),
      titleLarge: title(body.titleLarge),
      titleMedium: title(body.titleMedium),
      titleSmall: title(body.titleSmall),
      bodyLarge:  body.bodyLarge?.copyWith(color: p.textPrimary, height: 1.6),
      bodyMedium: body.bodyMedium?.copyWith(color: p.textPrimary, height: 1.6),
      bodySmall:  body.bodySmall?.copyWith(color: p.textSecondary, height: 1.5),
      labelLarge:  body.labelLarge?.copyWith(fontWeight: FontWeight.w600, color: p.textPrimary),
      labelMedium: body.labelMedium?.copyWith(fontWeight: FontWeight.w500, color: p.textSecondary),
      labelSmall:  body.labelSmall?.copyWith(color: p.textMuted),
    );
  }
}
