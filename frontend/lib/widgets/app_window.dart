import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'shell_glass.dart';

/// The app's window: a bottom sheet under 900 px, a centred window from 900.
/// One widget tree at both sizes, so a resize or rotation keeps typed text.
/// Return it from any showDialog, or use [AppWindow.show] (edge to edge).
///
/// Back always closes it, [locked] or not. Messages belong inside [child]: a
/// SnackBar would sit behind the sheet.
class AppWindow extends StatefulWidget {
  final String title;
  final String? quietLine;
  final Widget child;

  /// Stays below the scrolling body; scrolls with it when the height is short.
  final Widget? footer;

  /// Width of the centred window, side padding (24) included.
  final double maxWidth;

  /// A click beside the window (and Esc) closes it.
  final bool closeOnOutsideTap;

  /// ✕, the outside click, Esc and dragging are off (a running walkthrough).
  final bool locked;

  const AppWindow({
    super.key,
    required this.title,
    this.quietLine,
    required this.child,
    this.footer,
    this.maxWidth = 520,
    this.closeOnOutsideTap = false,
    this.locked = false,
  });

  static const sheetBelow = 900.0;

  // The sheet's rounded bottom, pushed below the screen edge.
  static const _tuck = 24.0;

  static Future<T?> show<T>(BuildContext context, WidgetBuilder builder) =>
      showDialog<T>(context: context, useSafeArea: false, builder: builder);

  @override
  State<AppWindow> createState() => _AppWindowState();
}

class _AppWindowState extends State<AppWindow> {
  double _drag = 0;

  void _close() {
    if (!widget.locked) Navigator.of(context).pop();
  }

  void _outside() {
    if (widget.closeOnOutsideTap) _close();
  }

  void _dragEnd(DragEndDetails d) {
    if (_drag > 100 || (_drag > 0 && (d.primaryVelocity ?? 0) > 700)) {
      _close();
    } else {
      setState(() => _drag = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final mq = MediaQuery.of(context);
    final sheet = mq.size.width < AppWindow.sheetBelow;
    final keyboard = mq.viewInsets.bottom;
    final room = mq.size.height - keyboard - mq.viewPadding.top;
    final pinFooter = room >= 420;
    final canDrag = sheet && !widget.locked;
    final footer = widget.footer == null
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: widget.footer);

    final header = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: canDrag
          ? (d) => setState(() => _drag = max(0, _drag + d.delta.dy))
          : null,
      onVerticalDragEnd: canDrag ? _dragEnd : null,
      onVerticalDragCancel: canDrag ? () => setState(() => _drag = 0) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 20,
            child: sheet
                ? Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: p.textMuted
                            .withValues(alpha: widget.locked ? 0.25 : 0.6),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  )
                : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 12, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.marcellus(
                                fontSize: 21, color: p.textPrimary)),
                        if (widget.quietLine != null) ...[
                          const SizedBox(height: 4),
                          Text(widget.quietLine!,
                              style: TextStyle(
                                  fontSize: 13, color: p.textSecondary)),
                        ],
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: AppLocalizations.of(context).dashClose,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: widget.locked ? null : _close,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final panel = Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: widget.title,
      child: ShellGlass(
        solid: true,
        radius: BorderRadius.circular(24),
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: EdgeInsets.only(
                bottom: 20 +
                    (sheet ? AppWindow._tuck : 0) +
                    (keyboard > 0 ? 0 : mq.viewPadding.bottom)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          // 4 on top: room for a field's floating label.
                          padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                          child: widget.child,
                        ),
                        if (footer != null && !pinFooter) footer,
                      ],
                    ),
                  ),
                ),
                if (footer != null && pinFooter) footer,
              ],
            ),
          ),
        ),
      ),
    );

    return Actions(
      // Nearer than the route's own Esc handling, which would ignore our rules.
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(onInvoke: (_) {
          _outside();
          return null;
        }),
      },
      child: FocusScope(
        autofocus: true,
        child: Stack(
          children: [
            // Covers the route's barrier, so the outside click follows our rules
            // also under a plain showDialog.
            Positioned.fill(
              child: ExcludeSemantics(
                child: GestureDetector(
                    behavior: HitTestBehavior.opaque, onTap: _outside),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(bottom: keyboard),
              child: Align(
                alignment: sheet ? Alignment.bottomCenter : Alignment.center,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: sheet ? 1 : 0, end: 0),
                  duration: mq.disableAnimations
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  builder: (_, t, child) => FractionalTranslation(
                    translation: Offset(0, t),
                    child: Transform.translate(
                        offset: Offset(0, sheet ? _drag + AppWindow._tuck : 0),
                        child: child),
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: sheet ? 640 : widget.maxWidth,
                      // Sheet: 24 free above it, plus the tucked part.
                      maxHeight: max(0, sheet ? room : room - 48),
                    ),
                    child: panel,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
