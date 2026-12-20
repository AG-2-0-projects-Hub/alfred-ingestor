import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/utils/escalation_reason.dart';

void main() {
  const generic = 'Sebastian needs you to look at this chat';

  test('every code the backend writes has plain words, never the code', () {
    for (final code in [
      'emergency_reported',
      'emergency_fire',
      'financial_request',
      'essential_amenity_broken_ac',
      'guest_hostility',
      'out_of_scope_request',
      'host_approval_required_early_checkin',
      'information_not_in_database',
      'unknown_question',
      'conflicting_information_in_database',
      'media_needs_host_review',
      'stay_ended',
    ]) {
      final words = escalationWords(code);
      expect(words.contains('_'), isFalse, reason: code);
      expect(words, isNot(code));
      expect(words, isNot(generic), reason: '$code should have its own words');
    }
  });

  test("the founder's example", () {
    expect(escalationWords('information_not_in_database'),
        "Sebastian didn't know the answer");
    expect(escalationWords('unknown_question'), "Sebastian didn't know the answer");
  });

  test('a real sentence is shown as it is', () {
    expect(escalationWords('Guest asked about early check-in'),
        'Guest asked about early check-in');
  });

  test('anything that looks like a code gets the generic line', () {
    for (final raw in [
      'brand_new_code', // unknown code
      'issue_unknown', // the founder's example of what must never show
      'a_code with spaces', // underscores, even with a space
      'singleword', // no spaces: not a sentence
      '', // nothing
      '   ',
      null,
    ]) {
      final words = escalationWords(raw);
      expect(words, generic, reason: '$raw');
      expect(words.contains('_'), isFalse);
    }
  });

  test('an unknown emergency code is still an emergency in words', () {
    expect(escalationWords('emergency_flood'), 'The guest reported an emergency');
  });

  test('only emergency_ codes are emergencies', () {
    expect(isEmergencyReason('emergency_fire'), isTrue);
    expect(isEmergencyReason('guest_hostility'), isFalse);
    expect(isEmergencyReason(null), isFalse);
  });
}
