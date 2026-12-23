import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/utils/home_summary.dart';
import 'package:the_ingestor/utils/row_rules.dart';

Map<String, dynamic> home(String status,
        {bool trained = false, bool fresh = false, Map? retry}) =>
    {
      'status': status,
      'master_json': trained ? <String, dynamic>{} : null,
      'ingest_heartbeat_at':
          fresh ? DateTime.now().toUtc().toIso8601String() : null,
      'scrape_retry': retry,
    };

void main() {
  const gaveUp = {'attempts': 3, 'next_retry_at': null};

  test('each state offers its own action', () {
    ({HomeNeed? fix, bool delete, bool menu, bool open}) of(
            Map<String, dynamic> h) =>
        rowActions(h);
    expect(of(home('Trained', trained: true)),
        (fix: null, delete: false, menu: true, open: true));
    expect(of(home('Training', fresh: true)),
        (fix: null, delete: true, menu: false, open: false));
    // Retraining with a broken link: still only "Delete".
    expect(of(home('Merging', trained: true, fresh: true, retry: gaveUp)),
        (fix: null, delete: true, menu: false, open: false));
    expect(of(home('Training')),
        (fix: HomeNeed.stopped, delete: true, menu: false, open: true));
    expect(of(home('')),
        (fix: HomeNeed.stopped, delete: true, menu: false, open: true));
    expect(of(home('Conflict_Pending', trained: true)),
        (fix: HomeNeed.conflict, delete: false, menu: false, open: true));
    expect(of(home('Merge_Error')),
        (fix: HomeNeed.failed, delete: false, menu: false, open: true));
    expect(of(home('Trained', trained: true, retry: gaveUp)),
        (fix: HomeNeed.link, delete: false, menu: true, open: true));
    expect(of(home('Scraped')),
        (fix: null, delete: false, menu: false, open: true));
  });

  group('currentStay', () {
    final now = DateTime.utc(2026, 12, 15, 12);
    Map<String, dynamic> stay(int from, int to,
            {bool confirmed = true, bool archived = false}) =>
        {
          'stay_check_in': now.add(Duration(days: from)).toIso8601String(),
          'stay_check_out': now.add(Duration(days: to)).toIso8601String(),
          'stay_timezone': confirmed ? 'UTC' : null,
          'archived_at': archived ? now.toIso8601String() : null,
        };
    int? dayFrom(Iterable<Map<String, dynamic>> convs) =>
        currentStay(convs, now)?.from.difference(now).inDays;

    test('the one in progress, else the next one', () {
      expect(currentStay([stay(5, 7), stay(-1, 2)], now)?.staying, true);
      expect(dayFrom([stay(5, 7), stay(-1, 2)]), -1);
      expect(currentStay([stay(9, 11), stay(5, 7)], now)?.staying, false);
      expect(dayFrom([stay(9, 11), stay(5, 7)]), 5);
    });

    test('ended, unconfirmed and archived stays do not count', () {
      expect(
          currentStay([
            stay(-5, -1),
            stay(1, 3, confirmed: false),
            stay(-1, 1, archived: true),
          ], now),
          null);
    });

    test('check-in counts as started, check-out as over', () {
      expect(currentStay([stay(0, 1)], now)?.staying, true);
      expect(currentStay([stay(-1, 0)], now), null);
    });
  });
}
