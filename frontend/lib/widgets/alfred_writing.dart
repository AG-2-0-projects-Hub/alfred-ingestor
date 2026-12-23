import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

/// One conversation's recent activity.
class ConvActivity {
  /// The pill and card stay purple/green until this instant.
  final DateTime until;

  /// `created_at` of the newest guest/Alfred message seen (UTC). Only a newer
  /// one may extend [until].
  final DateTime lastAt;

  /// The newest message is the guest's: Alfred has not answered yet, so the
  /// pill shows the writing dots.
  final bool guestNewest;
  const ConvActivity(this.until, this.lastAt, this.guestNewest);
}

/// Which conversations Alfred is active in: a guest or Alfred message in the
/// last 30 s (B3b visual plan §3). Nothing in the database records "Alfred is
/// writing", so it is inferred from messages the host can already read.
///
/// Two inputs, both feeding the same map:
///  * realtime inserts on `messages` (this class subscribes on first listener);
///  * [catchUp], called from the dashboard's 10 s poll with the last two
///    minutes of messages, which covers opening the page mid-activity and a
///    dropped realtime event.
/// Expiry is an absolute time checked by one timer that only runs while
/// something is active, so purple can never stick.
class AlfredActivity extends ValueNotifier<Map<String, ConvActivity>> {
  static const window = Duration(seconds: 30);

  /// How far back the poll looks for messages that could still be inside the
  /// window; callers should query at least this far.
  static const catchUpAge = Duration(minutes: 2);

  final bool _live;
  AlfredActivity._(this._live) : super(const {});
  static final instance = AlfredActivity._(true);

  /// No realtime channel: for unit tests, which feed it by hand.
  @visibleForTesting
  AlfredActivity.detached()
      : _live = false,
        super(const {});

  RealtimeChannel? _channel;
  Timer? _tick;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    // One channel for the whole session; row-level security limits it to the
    // signed-in host's own conversations.
    if (_live) {
      _channel ??= Supabase.instance.client
          .channel('alfred-activity')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'messages',
            callback: (change) => onMessage(change.newRecord),
          )
          .subscribe();
    }
  }

  bool isActive(String conversationId, [DateTime? now]) {
    final a = value[conversationId];
    return a != null && a.until.isAfter(now ?? DateTime.now());
  }

  /// Dots: active, and the guest spoke last.
  bool guestWaiting(String conversationId, [DateTime? now]) =>
      isActive(conversationId, now) && value[conversationId]!.guestNewest;

  /// A realtime `messages` insert. Only guest and Alfred messages count.
  void onMessage(Map<String, dynamic> row, {DateTime? now}) {
    final id = row['conversation_id'] as String?;
    final sender = row['sender_type'];
    if (id == null || (sender != 'guest' && sender != 'ai')) return;
    final t = now ?? DateTime.now();
    final created =
        DateTime.tryParse('${row['created_at']}')?.toUtc() ?? t.toUtc();
    final old = value[id];
    if (old != null && created.isBefore(old.lastAt)) return;
    _put(id, ConvActivity(t.add(window), created, sender == 'guest'), t);
  }

  /// Rows of `messages` (conversation_id, sender_type, created_at) from the
  /// last [catchUpAge]. A message that is already 30 s old adds nothing; a
  /// fresh one counts for what is left of its 30 s. Clock skew is capped: it
  /// can never hold a conversation active for more than 30 s from now.
  void catchUp(Iterable<Map<String, dynamic>> rows, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final newest = <String, Map<String, dynamic>>{};
    for (final r in rows) {
      final id = r['conversation_id'] as String?;
      final sender = r['sender_type'];
      if (id == null || (sender != 'guest' && sender != 'ai')) continue;
      final at = DateTime.tryParse('${r['created_at']}');
      if (at == null) continue;
      final cur = newest[id];
      if (cur == null ||
          at.isAfter(DateTime.parse('${cur['created_at']}'))) {
        newest[id] = r;
      }
    }
    for (final e in newest.entries) {
      final created = DateTime.parse('${e.value['created_at']}').toUtc();
      var until = created.add(window);
      final cap = t.toUtc().add(window);
      if (until.isAfter(cap)) until = cap;
      if (!until.isAfter(t.toUtc())) continue;
      final old = value[e.key];
      if (old != null && !created.isAfter(old.lastAt)) continue;
      _put(e.key,
          ConvActivity(until, created, e.value['sender_type'] == 'guest'), t);
    }
  }

  void _put(String id, ConvActivity a, DateTime now) {
    value = {...value, id: a};
    _schedule(now);
  }

  void _schedule(DateTime now) {
    _tick?.cancel();
    if (value.isEmpty) return;
    final next = value.values.map((a) => a.until).reduce(
        (a, b) => a.isBefore(b) ? a : b);
    final wait = next.difference(now);
    _tick = Timer(
        (wait.isNegative ? Duration.zero : wait) +
            const Duration(milliseconds: 50),
        _expire);
  }

  void _expire() {
    final now = DateTime.now();
    final live = {
      for (final e in value.entries)
        if (e.value.until.isAfter(now)) e.key: e.value,
    };
    if (live.length != value.length) value = live;
    _schedule(now);
  }
}

/// Three dots in Alfred's colour with nothing behind them (the writing
/// indicator). They stand still under reduced motion.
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
      label: AppLocalizations.of(context).writingLabel,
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
                width: 5,
                height: 5,
                margin: EdgeInsets.only(left: i == 0 ? 0 : 3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  // Never fainter than .65, so the dots stay readable mid-wave.
                  color: palette.brand.withValues(
                      alpha: _wave.isAnimating ? 0.65 + 0.35 * up : 1.0),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
