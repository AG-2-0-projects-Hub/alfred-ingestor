import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/app_theme.dart';

/// Which conversations Alfred is probably writing in right now. Nothing records
/// that, so it is inferred: a guest message arrived and no reply has yet.
class AlfredWriting extends ValueNotifier<Set<String>> {
  AlfredWriting._() : super(const {});
  static final instance = AlfredWriting._();

  // Longer than the backend's 45 s model timeout, so a lost or never-sent reply
  // cannot leave the dots on for good.
  static const _cap = Duration(seconds: 60);
  final _timers = <String, Timer>{};
  RealtimeChannel? _channel;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    // One channel for the whole session; row-level security limits it to the
    // signed-in host's own conversations.
    _channel ??= Supabase.instance.client
        .channel('alfred-writing')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (change) => _onMessage(change.newRecord),
        )
        .subscribe();
  }

  void _onMessage(Map<String, dynamic> row) {
    final id = row['conversation_id'] as String?;
    if (id == null) return;
    _timers.remove(id)?.cancel();
    if (row['sender_type'] == 'guest') {
      _timers[id] = Timer(_cap, () {
        _timers.remove(id);
        value = _timers.keys.toSet();
      });
    }
    value = _timers.keys.toSet();
  }
}

/// Three dots in a small bubble of Alfred's own colour, so they cannot be read
/// as the guest typing. They stand still under reduced motion.
class AlfredDots extends StatefulWidget {
  const AlfredDots({super.key});

  @override
  State<AlfredDots> createState() => _AlfredDotsState();
}

class _AlfredDotsState extends State<AlfredDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _wave.stop();
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: 'Alfred is writing',
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
        decoration: BoxDecoration(
          color: palette.brand,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(9),
            topRight: Radius.circular(9),
            bottomRight: Radius.circular(9),
            bottomLeft: Radius.circular(2),
          ),
        ),
        child: AnimatedBuilder(
          animation: _wave,
          builder: (_, __) => Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(3, (i) {
              final t = (_wave.value - i * 0.17) % 1.0;
              final up = _wave.isAnimating && t < 0.6
                  ? 1 - (t - 0.3).abs() / 0.3
                  : 0.0;
              return Transform.translate(
                offset: Offset(0, -2.5 * up),
                child: Container(
                  width: 4,
                  height: 4,
                  margin: EdgeInsets.only(left: i == 0 ? 0 : 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.onFill.withValues(
                        alpha: _wave.isAnimating ? 0.45 + 0.55 * up : 0.85),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
