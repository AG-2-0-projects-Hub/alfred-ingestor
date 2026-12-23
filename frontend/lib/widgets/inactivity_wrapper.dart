import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../screens/auth_screen.dart';

/// Signs the host out after [timeout] with no taps or keys. Lives above the
/// Navigator (MaterialApp.builder), hence the [navigatorKey].
class InactivityWrapper extends StatefulWidget {
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;
  final Duration timeout;
  const InactivityWrapper({
    super.key,
    required this.child,
    required this.navigatorKey,
    this.timeout = const Duration(hours: 12),
  });

  @override
  State<InactivityWrapper> createState() => _InactivityWrapperState();
}

class _InactivityWrapperState extends State<InactivityWrapper> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _resetTimer();
    // Was pointer-events only -- a host composing a long reply using only
    // the keyboard, mouse idle, could be silently signed out mid-reply with
    // the draft lost. A global handler (not tied to any one widget's focus)
    // catches keystrokes anywhere in the subtree without consuming them.
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
  }

  bool _onKeyEvent(KeyEvent event) {
    _resetTimer();
    return false;
  }

  void _resetTimer() {
    _timer?.cancel();
    _timer = Timer(widget.timeout, _logout);
  }

  Future<void> _logout() async {
    // Also runs on the sign-in screen, where there is nobody to sign out.
    if (!mounted || Supabase.instance.client.auth.currentSession == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final idle = AppLocalizations.of(context).signedOutIdle;
    // Phone alerts deliberately stay on (founder, 2026-12-07): the host didn't ask
    // to sign out, and an idle tab must not silently stop guest alerts.
    await Supabase.instance.client.auth.signOut();
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(content: Text(idle)),
    );
    widget.navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
      (_) => false,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _resetTimer(),
      onPointerMove: (_) => _resetTimer(),
      onPointerSignal: (_) => _resetTimer(),
      child: widget.child,
    );
  }
}
