import 'package:flutter/material.dart';
import '../state/dashboard_data.dart';
import 'property_card.dart';

/// The property card grid: moved out of the old dashboard screen as it was
/// (R0, 2026-12-18) so that the Home and Properties tabs show the same cards
/// with every action. [topInset]/[bottomInset] come from the shell (the phone's
/// top pill and floating bar, or the desktop's plain margins).
class PropertyGrid extends StatelessWidget {
  final DashboardData data;
  final double topInset;
  final double bottomInset;
  const PropertyGrid({
    super.key,
    required this.data,
    required this.topInset,
    required this.bottomInset,
  });

  Widget _cardFor(Map<String, dynamic> item) {
    if (item.isEmpty) {
      return PropertyCard.add(onAddProperty: data.openAddProperty);
    }
    final id = item['id'] as String;
    return PropertyCard(
      property: item,
      activeChatCount: (data.conversationPreviews[id] ?? const []).length,
      hasEscalation: data.hasEscalation[id] ?? false,
      hasEmergency: data.hasEmergency[id] ?? false,
      conversationPreviews: data.conversationPreviews[id] ?? [],
      onOpenChat: (bookingId) => data.openChatLive(bookingId, id),
      onOpenExpanded: () => data.openExpandedView(item),
      onOpenSettings: () => data.openDrawer(item),
      onGuestLink: () => data.openGuestLink(item),
      onAddProperty: data.openAddProperty,
      onArchivedChats: () => data.openArchivedChats(item),
      onCalendar: () => data.openCalendar(item),
      onDeleteProcessing: () => data.deleteProcessingProperty(item),
      showStep0Hint: data.showStep0Hint(item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = [...data.properties, <String, dynamic>{}];
    final n = items.length;
    final topInsetDesktop = topInset;
    final topInsetMobile = topInset;
    return LayoutBuilder(builder: (context, constraints) {
      final viewportW = constraints.maxWidth;
      final viewportH = constraints.maxHeight;

      // Mobile: single column, banner-style cards, scrollable.
      // Height must clear the 160px hero + name + optional alert pill + the
      // action row (+ Guest / Settings / calendar / history), PLUS leave room
      // for at least one conversation pill and the "+N more active" line above
      // the actions (340 ≈ 160 hero + ~90 pill area + name/actions). 220 clipped
      // the actions; 300 left the pill area too short so the count line was cut.
      // Vertical scroll is expected — don't try to fit everything in viewport.
      if (viewportW < 500) {
        const mobilePadH = 16.0;
        final mobilePadTop = topInsetMobile;
        final mobilePadBottom = bottomInset;
        const mobileGap = 14.0;
        final mobileCardW = viewportW - mobilePadH * 2;
        const mobileCardH = 340.0;
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
              mobilePadH, mobilePadTop, mobilePadH, mobilePadBottom),
          physics: const AlwaysScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 1,
            crossAxisSpacing: mobileGap,
            mainAxisSpacing: mobileGap,
            childAspectRatio: mobileCardW / mobileCardH,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return _StaggeredEntry(
              delayMs: (index * 40).clamp(0, 240),
              child: _cardFor(item),
            );
          },
        );
      }

      const minCardW = 240.0;
      // Room for the hero, name, the "needs you" button and the action row.
      const minCardH = 320.0;
      const gap = 18.0;
      const padH = 28.0;
      final padTop = topInsetDesktop;
      final padBottom = bottomInset;

      // Pick the largest column count whose card width is >= minCardW.
      int bestCols = 1;
      for (int cols = 1; cols <= 6; cols++) {
        final cardW = (viewportW - padH * 2 - gap * (cols - 1)) / cols;
        if (cardW >= minCardW) bestCols = cols;
      }

      final rows = (n / bestCols).ceil();
      final cardW =
          (viewportW - padH * 2 - gap * (bestCols - 1)) / bestCols;
      final availH = viewportH - padTop - padBottom - gap * (rows - 1);
      final fillH = availH / rows;

      // If all rows fit at minCardH or taller, fill the viewport.
      // Otherwise, fall back to a scrollable grid with a sensible aspect.
      final fits = fillH >= minCardH;
      // Cap the fill height so a lone card on a tall viewport doesn't get
      // stretched into a ridiculous portrait.
      final maxCardH = cardW * 1.6;
      final cardH = fits
          ? (fillH > maxCardH ? maxCardH : fillH)
          : (cardW * 340 / 280).clamp(minCardH, double.infinity);
      final aspect = cardW / cardH;

      return GridView.builder(
        padding: EdgeInsets.fromLTRB(padH, padTop, padH, padBottom),
        physics: fits
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: bestCols,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
          childAspectRatio: aspect,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return _StaggeredEntry(
            delayMs: (index * 50).clamp(0, 400),
            child: _cardFor(item),
          );
        },
      );
    });
  }
}

/// Subtle fade + 12px upward slide for each grid item, staggered by index.
class _StaggeredEntry extends StatefulWidget {
  final Widget child;
  final int delayMs;
  const _StaggeredEntry({required this.child, required this.delayMs});

  @override
  State<_StaggeredEntry> createState() => _StaggeredEntryState();
}

class _StaggeredEntryState extends State<_StaggeredEntry> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(Duration(milliseconds: widget.delayMs), () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSlide(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      offset: _shown ? Offset.zero : const Offset(0, 0.06),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 280),
        opacity: _shown ? 1 : 0,
        child: widget.child,
      ),
    );
  }
}

