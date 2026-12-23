import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'larium_logo.dart';
import 'shell_glass.dart';

/// The shell's four tabs, in bar order (the gold button sits between Chats and
/// Properties on a phone).
const shellTabHome = 0;
const shellTabChats = 1;
const shellTabProperties = 2;
const shellTabProfile = 3;

String shellTabLabel(AppLocalizations l10n, int tab) => switch (tab) {
      shellTabHome => l10n.shellNavHome,
      shellTabChats => l10n.shellNavChats,
      shellTabProperties => l10n.shellNavProperties,
      _ => l10n.shellNavProfile,
    };

IconData _icon(int tab, bool on) => switch (tab) {
      shellTabHome => on ? Icons.home_rounded : Icons.home_outlined,
      shellTabChats =>
        on ? Icons.chat_bubble_rounded : Icons.chat_bubble_outline_rounded,
      _ => on ? Icons.house_rounded : Icons.house_outlined,
    };

/// What the one gold button is and does. [enabled] false = disabled outline
/// (no homes yet, or none ready): the reason is shown next to it.
class ShellCentre {
  final bool gold;
  final bool enabled;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const ShellCentre({
    required this.gold,
    required this.enabled,
    required this.icon,
    required this.label,
    required this.onTap,
  });
}

Color _activeFill(AppPalette p, bool dark) =>
    p.brand.withValues(alpha: dark ? 0.25 : 0.12);

/// Gold-ish ink for the centre label: the Final mix's #F4B64C on dark, a
/// readable brown on light.
Color _handInk(bool dark) =>
    dark ? const Color(0xFFF4B64C) : const Color(0xFF673E00);

/// The host's initial in a small circle: the Profile tab's icon.
class _Initial extends StatelessWidget {
  final String initial;
  final Widget? avatar;
  const _Initial({required this.initial, this.avatar});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: dark ? const Color(0xFF25153C) : const Color(0xFFFCF8F1),
        border: Border.all(
            color: dark
                ? const Color.fromRGBO(244, 239, 248, 0.25)
                : const Color.fromRGBO(27, 16, 44, 0.25)),
      ),
      child: avatar ??
          Text(initial,
              style: GoogleFonts.manrope(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary)),
    );
  }
}

Widget _profileIcon(String initial, String? avatarUrl) => _Initial(
      initial: initial,
      avatar: (avatarUrl != null && avatarUrl.isNotEmpty)
          ? ClipOval(
              child: Image.network(avatarUrl,
                  width: 24,
                  height: 24,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Text(initial)))
          : null,
    );

class _Badge extends StatelessWidget {
  final int count;
  final double height;
  const _Badge({required this.count, this.height = 16});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Semantics(
      container: true,
      label: l10n.shellChatsBadge(count),
      child: ExcludeSemantics(
        child: Container(
          constraints: BoxConstraints(minWidth: height, minHeight: height),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: p.hand, borderRadius: BorderRadius.circular(99)),
          child: Text(
            '$count',
            style: GoogleFonts.manrope(
              fontSize: 12,
              height: 1,
              fontWeight: FontWeight.w700,
              color: p.onHand,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Phone / tablet: the floating bar ───────────────────────────────────────

class ShellBar extends StatelessWidget {
  static const height = 64.0;
  static const _pad = 8.0;
  static const _gap = 8.0;

  final int tab;
  final ValueChanged<int> onTab;
  final int badge;
  final ShellCentre centre;
  final String initial;
  final String? avatarUrl;
  const ShellBar({
    super.key,
    required this.tab,
    required this.onTab,
    required this.badge,
    required this.centre,
    required this.initial,
    required this.avatarUrl,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final l10n = AppLocalizations.of(context);
    return Semantics(
      container: true,
      label: l10n.shellNavLabel,
      child: SizedBox(
        height: height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: ShellGlass(
                radius: BorderRadius.circular(height / 2),
                child: LayoutBuilder(builder: (context, c) {
                  final colW = (c.maxWidth - 2 * _pad - 4 * _gap) / 5;
                  final labels = [
                    for (var t = 0; t < 4; t++) shellTabLabel(l10n, t),
                    centre.label,
                  ];
                  final fs = _fitFont(labels, colW);
                  Widget item(int t) => _BarItem(
                        label: shellTabLabel(l10n, t),
                        fontSize: fs,
                        active: tab == t,
                        fill: _activeFill(p, dark),
                        onTap: () => onTab(t),
                        icon: t == shellTabProfile
                            ? _profileIcon(initial, avatarUrl)
                            : Icon(_icon(t, tab == t),
                                size: 20,
                                color:
                                    tab == t ? p.textPrimary : p.textSecondary),
                        badge: t == shellTabChats && badge > 0 ? badge : 0,
                      );
                  return Padding(
                    padding: const EdgeInsets.all(_pad),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: item(shellTabHome)),
                        const SizedBox(width: _gap),
                        Expanded(child: item(shellTabChats)),
                        const SizedBox(width: _gap),
                        Expanded(
                            child: _Centre(
                                centre: centre, fontSize: fs, dark: dark)),
                        const SizedBox(width: _gap),
                        Expanded(child: item(shellTabProperties)),
                        const SizedBox(width: _gap),
                        Expanded(child: item(shellTabProfile)),
                      ],
                    ),
                  );
                }),
              ),
            ),
            // The raised button sits outside the glass, whose clip would cut it.
            Positioned(
              top: _pad - 28,
              left: 0,
              right: 0,
              child: Center(child: _CentreButton(centre: centre, dark: dark)),
            ),
          ],
        ),
      ),
    );
  }

  /// One font size for every label so none is wider than its column: the
  /// Final mix's 11.5 where it fits, smaller (never below 9) where it doesn't,
  /// so neighbouring labels keep their 8 px gap at 360 and 390.
  static double _fitFont(List<String> labels, double colW) {
    var widest = 0.0;
    for (final s in labels) {
      final tp = TextPainter(
        text: TextSpan(
            text: s,
            style: GoogleFonts.manrope(
                fontSize: 11.5, fontWeight: FontWeight.w600)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      if (tp.width > widest) widest = tp.width;
    }
    if (widest * 1.1 <= colW || widest == 0) return 11.5;
    return (11.5 * colW / (widest * 1.1)).clamp(9.0, 11.5);
  }
}

class _BarItem extends StatelessWidget {
  final String label;
  final double fontSize;
  final bool active;
  final Color fill;
  final VoidCallback onTap;
  final Widget icon;
  final int badge;
  const _BarItem({
    required this.label,
    required this.fontSize,
    required this.active,
    required this.fill,
    required this.onTap,
    required this.icon,
    required this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      onTap: onTap,
      excludeSemantics: badge == 0,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              color: active ? fill : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    icon,
                    if (badge > 0)
                      Positioned(
                          top: -6, right: -14, child: _Badge(count: badge)),
                  ],
                ),
                const SizedBox(height: 2),
                ExcludeSemantics(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: GoogleFonts.manrope(
                        fontSize: fontSize,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: active ? p.textPrimary : p.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The centre column inside the bar: just the label, under the raised circle.
class _Centre extends StatelessWidget {
  final ShellCentre centre;
  final double fontSize;
  final bool dark;
  const _Centre(
      {required this.centre, required this.fontSize, required this.dark});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final gold = centre.gold && centre.enabled;
    return ExcludeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: centre.enabled ? centre.onTap : null,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                centre.label,
                maxLines: 1,
                softWrap: false,
                style: GoogleFonts.manrope(
                  fontSize: fontSize,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: gold ? _handInk(dark) : p.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The raised 56 px circle that stands 20 px above the bar, ringed in the page
/// colour. It carries the button semantics (name = the label).
class _CentreButton extends StatelessWidget {
  final ShellCentre centre;
  final bool dark;
  const _CentreButton({required this.centre, required this.dark});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final gold = centre.gold && centre.enabled;
    return Semantics(
      button: true,
      enabled: centre.enabled,
      label: centre.label,
      onTap: centre.enabled ? centre.onTap : null,
      excludeSemantics: true,
      child: DecoratedBox(
        // The ring in the page colour sits behind the fill, so it cannot cover
        // the gold.
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: p.background, spreadRadius: 4)],
        ),
        child: Material(
          color: gold ? p.hand : p.background,
          shape: CircleBorder(
            side: gold
                ? BorderSide.none
                : BorderSide(color: p.borderStrong, width: 1.5),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: centre.enabled ? centre.onTap : null,
            child: SizedBox(
              width: 56,
              height: 56,
              child: Icon(centre.icon,
                  size: 26, color: gold ? p.onHand : p.textSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Desktop: the left sidebar ──────────────────────────────────────────────

class ShellSidebar extends StatelessWidget {
  static const width = 240.0;
  final int tab;
  final ValueChanged<int> onTab;
  final int badge;

  /// The gold "+ New link" button (a MenuAnchor when several homes) and the
  /// one-line reason under it when it is disabled.
  final Widget newLink;
  final String? reason;
  final String initial;
  final String? avatarUrl;
  const ShellSidebar({
    super.key,
    required this.tab,
    required this.onTab,
    required this.badge,
    required this.newLink,
    required this.reason,
    required this.initial,
    required this.avatarUrl,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final l10n = AppLocalizations.of(context);
    return SizedBox(
      width: width,
      child: ShellGlass(
        edge: Border(right: BorderSide(color: p.border)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          // Scrolls: a phone in landscape gets this sidebar and is only ~340 px high.
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Align(
                      alignment: Alignment.centerLeft, child: LariumLogo()),
                ),
                const SizedBox(height: 24),
                newLink,
                if (reason != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                    child: Text(reason!,
                        style: GoogleFonts.manrope(
                            fontSize: 12, height: 1.3, color: p.textSecondary)),
                  ),
                const SizedBox(height: 24),
                Semantics(
                  container: true,
                  label: l10n.shellNavLabel,
                  child: Column(
                    children: [
                      for (final t in const [
                        shellTabHome,
                        shellTabChats,
                        shellTabProperties,
                        shellTabProfile,
                      ])
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _SideItem(
                            label: shellTabLabel(l10n, t),
                            active: tab == t,
                            fill: _activeFill(p, dark),
                            onTap: () => onTab(t),
                            icon: t == shellTabProfile
                                ? _profileIcon(initial, avatarUrl)
                                : Icon(_icon(t, tab == t),
                                    size: 20,
                                    color: tab == t
                                        ? p.textPrimary
                                        : p.textSecondary),
                            badge: t == shellTabChats ? badge : 0,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SideItem extends StatelessWidget {
  final String label;
  final bool active;
  final Color fill;
  final VoidCallback onTap;
  final Widget icon;
  final int badge;
  const _SideItem({
    required this.label,
    required this.active,
    required this.fill,
    required this.onTap,
    required this.icon,
    required this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      onTap: onTap,
      excludeSemantics: badge == 0,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: active ? fill : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: [
                SizedBox(width: 24, child: Center(child: icon)),
                const SizedBox(width: 12),
                Expanded(
                  child: ExcludeSemantics(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.manrope(
                        fontSize: 14,
                        height: 1.5,
                        fontWeight: FontWeight.w500,
                        color: active ? p.textPrimary : p.textSecondary,
                      ),
                    ),
                  ),
                ),
                if (badge > 0) _Badge(count: badge, height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
