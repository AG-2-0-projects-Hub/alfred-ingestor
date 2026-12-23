import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/l10n/app_localizations_en.dart';
import 'package:the_ingestor/utils/airbnb_link.dart';
import 'package:the_ingestor/utils/file_kind.dart';
import 'package:the_ingestor/utils/home_summary.dart';
import 'package:the_ingestor/utils/property_phase.dart';
import 'package:the_ingestor/utils/property_summary.dart';
import 'package:the_ingestor/utils/stays.dart';

void main() {
  group('checkAirbnbLink', () {
    String? url(String s) => checkAirbnbLink(s).url;
    LinkIssue? issue(String s) => checkAirbnbLink(s).issue;

    test('real listing and share shapes pass, https:// added', () {
      for (final s in [
        'https://www.airbnb.com/rooms/781332019922885278',
        'https://www.airbnb.mx/rooms/12345?check_in=2026-12-01&guests=2',
        'https://es-l.airbnb.com/rooms/12345',
        'https://www.airbnb.co.uk/rooms/plus/12345',
        'https://www.airbnb.com.co/h/casa-azul',
        'https://airbnb.com/rooms/qa-d8-stop-test',
        'https://abnb.me/AbCdEf12',
        'https://www.airbnb.com/slink/AbCdEf',
      ]) {
        expect(url(s), s, reason: s);
      }
      expect(url('www.airbnb.mx/rooms/1'), 'https://www.airbnb.mx/rooms/1');
      expect(url('  airbnb.com/rooms/1 '), 'https://airbnb.com/rooms/1');
      expect(url('Mira este lugar https://abnb.me/xy en Airbnb'),
          'https://abnb.me/xy');
    });

    test('not Airbnb', () {
      for (final s in [
        'www.airbnb.com-broken-link',
        'https://example.com/not-an-airbnb-listing',
        'https://airbnb.evil.com/rooms/1',
        'https://notairbnb.com/rooms/1',
        'hello',
        'javascript://airbnb.com/rooms/1',
      ]) {
        expect(issue(s), LinkIssue.notAirbnb, reason: s);
        expect(url(s), null, reason: s);
      }
    });

    test('an Airbnb page that is no listing', () {
      for (final s in [
        'https://www.airbnb.com',
        'https://www.airbnb.com/',
        'https://www.airbnb.com/s/Roma-Norte/homes',
        'airbnb.mx/hosting/listings',
        'https://www.airbnb.com/users/show/1',
      ]) {
        expect(issue(s), LinkIssue.notListing, reason: s);
      }
    });

    test('empty is neither', () {
      expect(checkAirbnbLink('   '), (url: null, issue: null));
    });
  });

  group('linkState', () {
    Map<String, dynamic> home(String status, Map<String, dynamic>? retry,
            {bool trained = false}) =>
        {
          'status': status,
          'scrape_retry': retry,
          'master_json': trained ? <String, dynamic>{} : null,
          'ingest_heartbeat_at': DateTime.now().toUtc().toIso8601String(),
        };
    Map<String, dynamic> gaveUp(String reason) =>
        {'attempts': 2, 'next_retry_at': null, 'reason': reason};

    test('a link that could not be opened blocks, and is its own need', () {
      final h = home('Ingest_Error', gaveUp('unreachable'));
      expect(linkState(h), LinkState.blocked);
      expect(setupNeed(h), HomeNeed.link);
    });

    test('the "New link" reason names the link, not training', () {
      final l = AppLocalizationsEn();
      expect(
          homeNotReadyReason(l, home('Ingest_Error', gaveUp('unreachable'))),
          'Check the link');
      expect(homeNotReadyReason(l, home('Ingest_Error', null)),
          'Training failed');
    });

    test('a file failure keeps its own message', () {
      for (final retry in [null, gaveUp('low_completeness')]) {
        final h = home('Ingest_Error', retry);
        expect(linkState(h), LinkState.ok);
        expect(setupNeed(h), HomeNeed.failed);
      }
    });

    test('a trained home with an unread listing is degraded', () {
      for (final reason in ['low_completeness', 'scrape_error']) {
        final h = home('Trained', gaveUp(reason), trained: true);
        expect(linkState(h), LinkState.degraded);
        expect(setupNeed(h), HomeNeed.link);
      }
      expect(linkReadPartly(home('Trained', gaveUp('low_completeness'))), true);
      expect(linkReadPartly(home('Trained', gaveUp('scrape_error'))), false);
    });

    test('no error while the new link is being read', () {
      final trained = home(
          'Trained', {...gaveUp('low_completeness'), 'retrying': true},
          trained: true);
      expect(linkState(trained), LinkState.reading);
      expect(setupNeed(trained), null);
      // Not trained yet: the run keeps the old flag until it has scraped.
      final first = home('Ingesting', gaveUp('unreachable'));
      expect(linkState(first), LinkState.ok);
      expect(setupNeed(first), null);
    });

    test('an automatic retry still pending says nothing', () {
      final h = home('Trained',
          {'attempts': 1, 'next_retry_at': '2030-01-01', 'reason': 'x'},
          trained: true);
      expect(linkState(h), LinkState.ok);
    });

    test('conflicts come first', () {
      final h =
          home('Conflict_Pending', gaveUp('low_completeness'), trained: true);
      expect(setupNeed(h), HomeNeed.conflict);
    });
  });

  group('door code', () {
    test('a home without one has 11 basics and none missing for it', () {
      expect(basicsMeter({}).total, basicFields.length - 1);
      expect(shownBasics({}).map((f) => f.id), isNot(contains('doorCode')));
    });
    test('a home with one has 12', () {
      final master = {
        'check_in_out': {'access_code': '4821'}
      };
      expect(basicsMeter(master), (filled: 1, total: basicFields.length));
    });
  });

  group('groupStays', () {
    final now = DateTime.utc(2026, 12, 22, 12);
    Map<String, dynamic> g(String id, String from, String to,
            {String? zone = 'America/Mexico_City'}) =>
        {
          'booking_id': id,
          'check_in': from,
          'check_out': to,
          'stay_timezone': zone
        };

    test('now, coming up by date, no dates; past and removed left out', () {
      final s = groupStays([
        g('later', '2027-01-10T21:00:00Z', '2027-01-12T17:00:00Z'),
        g('here', '2026-12-20T21:00:00Z', '2026-12-24T17:00:00Z'),
        g('soon', '2026-12-28T21:00:00Z', '2026-12-30T17:00:00Z'),
        g('past', '2026-12-01T21:00:00Z', '2026-12-05T17:00:00Z'),
        g('link', '2026-12-01T21:00:00Z', '2026-12-05T17:00:00Z', zone: null),
        g('removed', '2026-12-28T21:00:00Z', '2026-12-30T17:00:00Z'),
        g('back', '2026-12-29T21:00:00Z', '2026-12-31T17:00:00Z'),
      ], [
        {'booking_id': 'removed', 'archived_at': '2026-12-21T00:00:00Z'},
        {'booking_id': 'back', 'archived_at': '2026-12-21T00:00:00Z'},
        {'booking_id': 'back', 'archived_at': null},
      ], now);
      List<Object?> ids(List<Map<String, dynamic>> l) =>
          [for (final x in l) x['booking_id']];
      expect(ids(s.now), ['here']);
      expect(ids(s.upcoming), ['soon', 'back', 'later']);
      // Placeholder dates in the past don't hide a link with no dates.
      expect(ids(s.undated), ['link']);
    });
  });

  test('fileKind', () {
    expect(fileKind('a.JPG'), FileKind.photo);
    expect(fileKind('notes.txt'), FileKind.text);
    expect(fileKind('manual.pdf'), FileKind.tab);
    expect(fileKind('voice.m4a'), FileKind.tab);
    for (final n in ['a.heic', 'a.docx', 'a.xlsx', 'a.csv', 'noextension']) {
      expect(fileKind(n), FileKind.download, reason: n);
    }
  });
}
