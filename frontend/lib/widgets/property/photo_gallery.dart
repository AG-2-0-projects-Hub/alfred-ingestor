import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../utils/property_summary.dart';
import '../property_card.dart';

/// The header photo of the property page (restyle R4): the home's triaged
/// photos (`curated_photos`), one at a time. Arrows on a wide screen, swipe on
/// touch, ← / → on the keyboard. Only the host sees it. With no photos it
/// shows the stored cover alone. [topLeft], [topRight] and [bottomLeft] are the
/// page's own controls drawn over the photo.
class PhotoGallery extends StatefulWidget {
  final String propertyId;
  final String status;
  final String? fallbackUrl;
  final List<GalleryPhoto> photos;
  final String? mainUrl;
  final double height;
  final bool busy;

  /// Asked to make [photo] the main one; the page owns the request.
  final void Function(GalleryPhoto photo) onSetMain;
  final Widget topLeft;
  final Widget topRight;
  final Widget bottomLeft;

  const PhotoGallery({
    super.key,
    required this.propertyId,
    required this.status,
    required this.fallbackUrl,
    required this.photos,
    required this.mainUrl,
    required this.height,
    required this.busy,
    required this.onSetMain,
    required this.topLeft,
    required this.topRight,
    required this.bottomLeft,
  });

  @override
  State<PhotoGallery> createState() => _PhotoGalleryState();
}

class _PhotoGalleryState extends State<PhotoGallery> {
  late PageController _pages;
  int _index = 0;
  final _focus = FocusNode(debugLabel: 'photo gallery');

  @override
  void initState() {
    super.initState();
    _index = startIndex(widget.photos, widget.mainUrl);
    _pages = PageController(initialPage: _index);
  }

  @override
  void didUpdateWidget(PhotoGallery old) {
    super.didUpdateWidget(old);
    // The list can shrink (a re-train swapped the photos): keep the index valid.
    if (_index >= widget.photos.length && widget.photos.isNotEmpty) {
      _index = widget.photos.length - 1;
      _pages.jumpToPage(_index);
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _go(int i) {
    if (i < 0 || i >= widget.photos.length) return;
    final reduce = MediaQuery.of(context).disableAnimations;
    reduce
        ? _pages.jumpToPage(i)
        : _pages.animateToPage(i,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic);
  }

  // Only the shown photo and its two neighbours are ever loaded.
  void _changed(int i) {
    setState(() => _index = i);
    for (final n in [i - 1, i + 1]) {
      if (n < 0 || n >= widget.photos.length) continue;
      precacheImage(NetworkImage(widget.photos[n].url), context,
          onError: (_, __) {});
    }
  }

  /// "Use as main photo", or a quiet label on the photo that already is.
  Widget _mainControl(GalleryPhoto current, bool isMain) {
    final l10n = AppLocalizations.of(context);
    final glass = Colors.black.withValues(alpha: 0.6);
    final style = GoogleFonts.manrope(
        fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white);
    if (widget.busy) {
      return Material(
        color: glass,
        shape: const CircleBorder(),
        child: const Padding(
          padding: EdgeInsets.all(12),
          child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Colors.white)),
        ),
      );
    }
    if (isMain) {
      return Semantics(
        container: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
              color: glass, borderRadius: BorderRadius.circular(16)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.check_rounded, size: 16, color: Colors.white),
            const SizedBox(width: 6),
            Text(l10n.rfMainPhoto, style: style),
          ]),
        ),
      );
    }
    return TextButton(
      onPressed: () => widget.onSetMain(current),
      style: TextButton.styleFrom(
        backgroundColor: glass,
        foregroundColor: Colors.white,
        minimumSize: const Size(44, 44),
        visualDensity: VisualDensity.standard,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: const StadiumBorder(),
      ),
      child: Text(l10n.rfUseAsMain, style: style),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final es = l10n.localeName.startsWith('es');
    final photos = widget.photos;
    final n = photos.length;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final current = n == 0 ? null : photos[_index.clamp(0, n - 1)];
    final isMain = current != null && current.url == widget.mainUrl;

    final Widget image = n == 0
        ? HeroImage(
            propertyId: widget.propertyId,
            status: widget.status,
            fallbackUrl: widget.fallbackUrl,
            iconSize: 56)
        : PageView.builder(
            controller: _pages,
            itemCount: n,
            onPageChanged: _changed,
            // Touch and trackpad swipe; a mouse uses the arrows.
            scrollBehavior: const MaterialScrollBehavior().copyWith(
                dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.trackpad}),
            itemBuilder: (_, i) => _Slide(photo: photos[i], palette: p),
          );

    Widget round(Widget child) => Material(
          color: Colors.black.withValues(alpha: 0.6),
          shape: const CircleBorder(),
          child: child,
        );

    Widget arrow(bool left) {
      final enabled = left ? _index > 0 : _index < n - 1;
      return Positioned(
        top: 0,
        bottom: 0,
        left: left ? 12 : null,
        right: left ? null : 12,
        child: Center(
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            opacity: enabled ? 1 : 0.35,
            child: round(IconButton(
              tooltip: left ? l10n.r4PhotoPrev : l10n.r4PhotoNext,
              icon: Icon(
                  left
                      ? Icons.chevron_left_rounded
                      : Icons.chevron_right_rounded,
                  color: Colors.white),
              style: IconButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  visualDensity: VisualDensity.standard),
              onPressed: enabled ? () => _go(_index + (left ? -1 : 1)) : null,
            )),
          ),
        ),
      );
    }

    final room = current == null ? '' : roomLabel(current.room, es: es);
    final caption = current == null
        ? null
        : room.isEmpty
            ? l10n.r4PhotoCaptionNoRoom(_index + 1, n)
            : l10n.r4PhotoCaption(room, _index + 1, n);

    return Focus(
      focusNode: _focus,
      includeSemantics: false,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent || n < 2) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _go(_index - 1);
          return KeyEventResult.handled;
        }
        if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
          _go(_index + 1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // Only takes the keyboard focus for ← / →; with its tap in the semantics
        // tree it swallowed the name, the state line and the caption.
        excludeFromSemantics: true,
        onTap: _focus.requestFocus,
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              image,
              // Scrim: white text and round buttons stay readable on any photo.
              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(0, -0.4),
                      end: Alignment.bottomCenter,
                      // Strong enough that white 28px text clears 4.5:1 even on
                      // an all-white photo (measured in the r4 scenario).
                      colors: [
                        Color(0x00000000),
                        Color(0x99000000),
                        Color(0xE6000000),
                      ],
                      stops: [0.0, 0.5, 1.0],
                    ),
                  ),
                ),
              ),
              if (n > 1 && wide) ...[arrow(true), arrow(false)],
              Positioned(top: 12, left: 12, child: widget.topLeft),
              Positioned(top: 12, right: 12, child: widget.topRight),
              // Between the back arrow and the ⋮ menu, words always visible.
              if (current != null)
                Positioned(
                  top: 12,
                  left: 64,
                  right: 64,
                  height: 44,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _mainControl(current, isMain),
                    ),
                  ),
                ),
              Positioned(
                left: 20,
                right: caption == null ? 20 : 76,
                bottom: 18,
                child: widget.bottomLeft,
              ),
              if (current != null)
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: Semantics(
                    container: true,
                    label: caption,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(caption!,
                          style: GoogleFonts.manrope(
                              fontSize: 12, color: Colors.white)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Slide extends StatelessWidget {
  final GalleryPhoto photo;
  final AppPalette palette;
  const _Slide({required this.photo, required this.palette});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Image.network(
      photo.url,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      semanticLabel: photo.description.isEmpty ? null : photo.description,
      loadingBuilder: (c, child, progress) => progress == null
          ? child
          : ColoredBox(color: palette.primaryContainer),
      // A link that no longer loads: a plain tile, the arrows keep working.
      errorBuilder: (_, __, ___) => ColoredBox(
        color: palette.surfaceAlt,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_outlined,
                  size: 36, color: palette.textSecondary),
              const SizedBox(height: 8),
              Text(l10n.r4PhotoBroken,
                  style: GoogleFonts.manrope(
                      fontSize: 13, color: palette.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}
