import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Gives the page back when a phone's keyboard hides.
///
/// Flutter for the web keeps the screen height it measured before typing and
/// calls the difference "keyboard". If it measured while the keyboard was still
/// up (tap out of a text box and quickly back in), hiding the keyboard makes
/// that difference negative: the page stays squeezed at the top, and since
/// Flutter 3.50 the conversation has no room at all until a reload. Leaving the
/// text box and telling the engine to measure again puts it right.
class KeyboardGuard extends StatefulWidget {
  final Widget child;
  const KeyboardGuard({super.key, required this.child});

  @override
  State<KeyboardGuard> createState() => _KeyboardGuardState();
}

class _KeyboardGuardState extends State<KeyboardGuard>
    with WidgetsBindingObserver {
  Timer? _measure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _measure?.cancel();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    // A few pixels are only the address bar or a slightly smaller keyboard.
    if (view == null || view.viewInsets.bottom > -60 * view.devicePixelRatio) {
      return;
    }
    if (_measure?.isActive ?? false) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _measure = Timer(const Duration(milliseconds: 150),
        () => web.window.visualViewport?.dispatchEvent(web.Event('resize')));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
