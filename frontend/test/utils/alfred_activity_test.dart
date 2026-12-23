// B3b visual: the 30-second "Alfred is active" window (plan §3). Both inputs,
// realtime and the poll's catch-up, feed one map with absolute expiry times.

import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/widgets/alfred_writing.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 9, 12, 0, 0);
  late AlfredActivity a;
  setUp(() => a = AlfredActivity.detached());
  tearDown(() => a.dispose());

  Map<String, dynamic> msg(String sender, DateTime at, [String conv = 'c1']) => {
        'conversation_id': conv,
        'sender_type': sender,
        'created_at': at.toIso8601String(),
      };

  test('a guest message opens a 30 s window, with the dots', () {
    a.onMessage(msg('guest', t0), now: t0);
    expect(a.isActive('c1', t0.add(const Duration(seconds: 29))), isTrue);
    expect(a.guestWaiting('c1', t0.add(const Duration(seconds: 29))), isTrue);
    expect(a.isActive('c1', t0.add(const Duration(seconds: 31))), isFalse);
  });

  test("Sebastian's reply keeps it purple but ends the dots", () {
    a.onMessage(msg('guest', t0), now: t0);
    final t1 = t0.add(const Duration(seconds: 8));
    a.onMessage(msg('ai', t1), now: t1);
    expect(a.isActive('c1', t1), isTrue);
    expect(a.guestWaiting('c1', t1), isFalse);
    // 30 s after the LAST activity, not the first.
    expect(a.isActive('c1', t0.add(const Duration(seconds: 37))), isTrue);
    expect(a.isActive('c1', t0.add(const Duration(seconds: 39))), isFalse);
  });

  test('host and system messages are not Sebastian activity', () {
    a.onMessage(msg('host', t0), now: t0);
    a.onMessage(msg('system', t0), now: t0);
    expect(a.isActive('c1', t0), isFalse);
  });

  group('catchUp (the 10 s poll)', () {
    test('a message 10 s old counts for the 20 s it has left', () {
      final now = t0.add(const Duration(seconds: 10));
      a.catchUp([msg('guest', t0)], now: now);
      expect(a.isActive('c1', now), isTrue);
      expect(a.isActive('c1', t0.add(const Duration(seconds: 29))), isTrue);
      expect(a.isActive('c1', t0.add(const Duration(seconds: 31))), isFalse);
    });
    test('a message already 30 s old adds nothing', () {
      final now = t0.add(const Duration(seconds: 30));
      a.catchUp([msg('guest', t0)], now: now);
      expect(a.isActive('c1', now), isFalse);
      expect(a.value, isEmpty);
    });
    test('takes the newest message per conversation', () {
      final now = t0.add(const Duration(seconds: 12));
      a.catchUp([
        msg('guest', t0),
        msg('ai', t0.add(const Duration(seconds: 6))),
      ], now: now);
      expect(a.guestWaiting('c1', now), isFalse);
      expect(a.isActive('c1', t0.add(const Duration(seconds: 35))), isTrue);
    });
    test('the same message seen again does not extend the window', () {
      a.onMessage(msg('guest', t0), now: t0); // realtime
      final now = t0.add(const Duration(seconds: 10));
      a.catchUp([msg('guest', t0)], now: now); // the poll sees it too
      expect(a.isActive('c1', t0.add(const Duration(seconds: 31))), isFalse);
    });
    test('a newer message extends it', () {
      a.onMessage(msg('guest', t0), now: t0);
      final t1 = t0.add(const Duration(seconds: 20));
      a.catchUp([msg('ai', t1)], now: t1);
      expect(a.isActive('c1', t0.add(const Duration(seconds: 45))), isTrue);
    });
    test('a wrong clock cannot hold purple for more than 30 s from now', () {
      // A message stamped far in the future (client clock behind the server).
      final future = t0.add(const Duration(minutes: 10));
      a.catchUp([msg('guest', future)], now: t0);
      expect(a.isActive('c1', t0.add(const Duration(seconds: 29))), isTrue);
      expect(a.isActive('c1', t0.add(const Duration(seconds: 31))), isFalse);
    });
    test('conversations are independent', () {
      a.catchUp([msg('guest', t0, 'x'), msg('ai', t0, 'y')],
          now: t0.add(const Duration(seconds: 1)));
      expect(a.isActive('x', t0.add(const Duration(seconds: 2))), isTrue);
      expect(a.guestWaiting('x', t0.add(const Duration(seconds: 2))), isTrue);
      expect(a.guestWaiting('y', t0.add(const Duration(seconds: 2))), isFalse);
      expect(a.isActive('z', t0), isFalse);
    });
  });
}
