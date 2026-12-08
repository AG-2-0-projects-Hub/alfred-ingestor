import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

/// Flutter web does not pass the browser's "reduce motion" setting on to
/// MediaQuery (checked in 3.41), so widgets that ask never hear about it. This
/// puts it there, for everything below.
class ReducedMotion extends StatefulWidget {
  final Widget child;
  const ReducedMotion({super.key, required this.child});

  @override
  State<ReducedMotion> createState() => _ReducedMotionState();
}

class _ReducedMotionState extends State<ReducedMotion> {
  final _query = web.window.matchMedia('(prefers-reduced-motion: reduce)');
  late final JSFunction _onChange = ((web.Event _) => setState(() {})).toJS;

  @override
  void initState() {
    super.initState();
    _query.addEventListener('change', _onChange);
  }

  @override
  void dispose() {
    _query.removeEventListener('change', _onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
          disableAnimations: media.disableAnimations || _query.matches),
      child: widget.child,
    );
  }
}
