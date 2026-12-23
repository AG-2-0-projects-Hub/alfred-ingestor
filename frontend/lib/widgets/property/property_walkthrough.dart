import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/walkthrough_prefs.dart';
import '../walkthrough_highlight.dart';
import '../walkthrough_tip_panel.dart';

/// Part B of the host's post-training walkthrough (5 steps), re-anchored for
/// the property page (restyle R4). Same steps and the same "seen" rules as the
/// old drawer: only in User mode, only for a trained home, only on a wide
/// screen (the tip needs room), never again once finished or closed.
///
/// The tip is a real Overlay entry (a ListenableBuilder inside it is the
/// documented-safe way to keep its text in step with the highlight). It sits
/// under the highlighted block: every block has its own [LayerLink] leader, so
/// the tree never changes when the step does (a changing tree would drop the
/// composer's typed text).
class PropertyWalkthrough extends ChangeNotifier {
  PropertyWalkthrough({required this.goToTab});

  /// Shows the tab a step lives on (page tab index).
  final void Function(int tab) goToTab;

  static const stepCount = 5;
  static const readyStatuses = {'Trained', 'Active', 'Resolved', 'Merged'};
  static const minWidth = 1000.0;

  int? step;
  bool _visible = true;
  String name = '';
  final _links = List.generate(stepCount, (_) => LayerLink());
  final _keys = List.generate(stepCount, (_) => GlobalKey());
  OverlayEntry? _entry;
  bool _disposed = false;

  /// The page tab each step lives on: 0 header (Overview), 1 files, 2-4 Knowledge.
  static int tabFor(int step) => switch (step) {
        0 => 0,
        1 => 2,
        _ => 1,
      };

  /// The page is on screen (its tab is the shown one); the tip hides otherwise.
  void setVisible(bool v) {
    if (_visible == v) return;
    _visible = v;
    notifyListeners();
  }

  Future<void> maybeStart(BuildContext context,
      {required String status, required bool isDev}) async {
    if (isDev || !readyStatuses.contains(status) || step != null) return;
    final seen = await WalkthroughPrefs.isPostTrainingSeen();
    if (seen || _disposed || !context.mounted) return;
    // The tip is hidden below this width: never start with a highlighted block
    // and no visible explanation or way to continue.
    if (MediaQuery.sizeOf(context).width < minWidth) return;
    _set(0);
  }

  void _set(int? s) {
    step = s;
    notifyListeners();
  }

  void goTo(int s) {
    _set(s);
    goToTab(tabFor(s));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[s].currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
            alignment: 0.1);
      }
    });
  }

  void next() {
    if (step == null) return;
    step! >= stepCount - 1 ? finish() : goTo(step! + 1);
  }

  void back() {
    if (step == null || step == 0) return;
    goTo(step! - 1);
  }

  void finish() {
    _set(null);
    WalkthroughPrefs.markPostTrainingSeen();
  }

  /// Wraps a block so the ring and the tip can find it. Same tree whatever the
  /// step.
  Widget highlight({required int step, required Widget child}) =>
      WalkthroughHighlight(
        key: _keys[step],
        active: this.step == step,
        child: CompositedTransformTarget(link: _links[step], child: child),
      );

  (String, String) _text(AppLocalizations l, int s) => switch (s) {
        0 => (l.r4Wt0Title(name), l.r4Wt0Body),
        1 => (l.r4Wt1Title, l.r4Wt1Body),
        2 => (l.r4Wt2Title, l.r4Wt2Body),
        3 => (l.r4Wt3Title, l.r4Wt3Body),
        _ => (l.r4Wt4Title, l.r4Wt4Body),
      };

  /// Inserted once and left in place; it hides itself.
  void ensureOverlay(BuildContext context) {
    if (_entry != null) return;
    final entry = OverlayEntry(builder: (overlayContext) {
      return ListenableBuilder(
        listenable: this,
        builder: (_, __) {
          final s = step;
          if (s == null ||
              !_visible ||
              MediaQuery.sizeOf(overlayContext).width < minWidth) {
            return const SizedBox.shrink();
          }
          final (title, body) = _text(AppLocalizations.of(overlayContext), s);
          return Positioned(
            width: 300,
            child: CompositedTransformFollower(
              link: _links[s],
              showWhenUnlinked: false,
              targetAnchor: Alignment.bottomLeft,
              followerAnchor: Alignment.topLeft,
              offset: const Offset(0, 6),
              child: WalkthroughTipPanel(
                stepIndex: s,
                stepCount: stepCount,
                title: title,
                body: TextSpan(text: body),
                onBack: s > 0 ? back : null,
                onNext: next,
                onClose: finish,
                isLast: s == stepCount - 1,
                pointerSide: WalkthroughPointerSide.top,
                pointerCenter: 40,
              ),
            ),
          );
        },
      );
    });
    _entry = entry;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && context.mounted) {
        Overlay.of(context, rootOverlay: true).insert(entry);
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _entry?.remove();
    _entry = null;
    super.dispose();
  }
}
