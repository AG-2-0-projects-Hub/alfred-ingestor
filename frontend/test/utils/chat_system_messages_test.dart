// QA scenario C6 (chat-sys-markers-01) — Layer 1 widget test
// See: _tests/scenarios.md C6
//
// Asserts that ChatSystemMessages.formatForGuest/formatForHost render the
// marker tokens correctly per viewer, and that legacy plain-text content
// passes through verbatim.

import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/utils/chat_system_messages.dart';

void main() {
  group('ChatSystemMessages.formatForGuest', () {
    test('intervene marker says the host was alerted, not that they joined', () {
      final result = ChatSystemMessages.formatForGuest(
        ChatSystemMessages.intervene,
        hostName: 'Maria',
      );
      expect(result,
          equals('Your host Maria has been alerted and will reply here.'));
    });

    test('"speaking with your host" is only the joined line', () {
      expect(
        ChatSystemMessages.formatForGuest(
          ChatSystemMessages.hostJoined,
          hostName: 'Maria',
        ),
        equals('You are now speaking with your host Maria.'),
      );
      expect(
        ChatSystemMessages.formatForGuest(
          ChatSystemMessages.hostJoined,
          hostName: '',
          language: 'es',
        ),
        equals('Ahora estás hablando con tu anfitrión.'),
      );
    });

    test('renders in Spanish when the guest is chatting in Spanish', () {
      expect(
        ChatSystemMessages.formatForGuest(
          ChatSystemMessages.intervene,
          hostName: 'Maria',
          language: 'es',
        ),
        equals('Avisamos a tu anfitrión Maria. Te responderá aquí.'),
      );
      expect(
        ChatSystemMessages.formatForGuest(
          ChatSystemMessages.resume,
          hostName: 'Maria',
          language: 'es-MX',
        ),
        equals('Sebastián ha retomado la conversación.'),
      );
    });

    test('unknown or missing language falls back to English', () {
      expect(
        ChatSystemMessages.formatForGuest(
          ChatSystemMessages.intervene,
          hostName: 'Maria',
          language: 'de',
        ),
        equals('Your host Maria has been alerted and will reply here.'),
      );
    });

    test('resume marker renders neutral message', () {
      expect(
        ChatSystemMessages.formatForGuest(
          ChatSystemMessages.resume,
          hostName: 'Maria',
        ),
        equals('Sebastian has resumed the conversation.'),
      );
    });

    test('resumeAfterResolve marker renders neutral message', () {
      expect(
        ChatSystemMessages.formatForGuest(
          ChatSystemMessages.resumeAfterResolve,
          hostName: 'Maria',
        ),
        equals('Sebastian has resumed the conversation.'),
      );
    });

    test('legacy plain-text content renders verbatim', () {
      const legacy = 'Some old plain-text system message';
      expect(
        ChatSystemMessages.formatForGuest(legacy, hostName: 'Maria'),
        equals(legacy),
      );
    });

    test('legacy resolved string strips host-only prefix for guest', () {
      expect(
        ChatSystemMessages.formatForGuest(
          'Issue resolved — Alfred has resumed the conversation.',
          hostName: 'Maria',
        ),
        equals('Sebastian has resumed the conversation.'),
      );
    });
  });

  group('ChatSystemMessages.formatForHost', () {
    test('intervene marker renders guest name', () {
      final result = ChatSystemMessages.formatForHost(
        ChatSystemMessages.intervene,
        guestName: 'Alex',
      );
      expect(result, equals('You are now speaking with Alex.'));
    });

    test('resume marker renders neutral message', () {
      expect(
        ChatSystemMessages.formatForHost(
          ChatSystemMessages.resume,
          guestName: 'Alex',
        ),
        equals('Sebastian has resumed the conversation.'),
      );
    });

    test('resumeAfterResolve marker keeps the "Issue resolved" prefix for host', () {
      expect(
        ChatSystemMessages.formatForHost(
          ChatSystemMessages.resumeAfterResolve,
          guestName: 'Alex',
        ),
        equals('Issue resolved — Sebastian has resumed the conversation.'),
      );
    });

    test('legacy plain-text content renders verbatim', () {
      const legacy = 'Some old plain-text system message';
      expect(
        ChatSystemMessages.formatForHost(legacy, guestName: 'Alex'),
        equals(legacy),
      );
    });
  });

  group('ChatSystemMessages.inferModeFromSystemMessage', () {
    test('intervene marker maps to intervene', () {
      expect(
        ChatSystemMessages.inferModeFromSystemMessage(
          ChatSystemMessages.intervene,
        ),
        equals('intervene'),
      );
    });

    test('resume marker maps to autopilot', () {
      expect(
        ChatSystemMessages.inferModeFromSystemMessage(
          ChatSystemMessages.resume,
        ),
        equals('autopilot'),
      );
    });

    test('resumeAfterResolve maps to autopilot', () {
      expect(
        ChatSystemMessages.inferModeFromSystemMessage(
          ChatSystemMessages.resumeAfterResolve,
        ),
        equals('autopilot'),
      );
    });

    test('legacy intervene prefix maps to intervene', () {
      expect(
        ChatSystemMessages.inferModeFromSystemMessage(
          'You are now speaking with Maria.',
        ),
        equals('intervene'),
      );
    });

    test('unknown content returns null', () {
      expect(
        ChatSystemMessages.inferModeFromSystemMessage('random text'),
        isNull,
      );
    });
  });

  group('what the guest sees of a hand-over', () {
    Map<String, dynamic> row(String sender, String content) =>
        {'sender_type': sender, 'content': content};
    final guest = row('guest', 'hola');
    final alfred = row('ai', 'hola');
    final host = row('host', 'aqui estoy');
    final called = row('system', ChatSystemMessages.intervene);
    final takeover = row('system', ChatSystemMessages.takeover);
    final back = row('system', ChatSystemMessages.resume);
    final resolved = row('system', ChatSystemMessages.resumeAfterResolve);
    String look(List<Map<String, dynamic>> rows) =>
        ChatSystemMessages.guestThread(rows)
            .map((m) => m['sender_type'] == 'system'
                ? m['content']
                : m['sender_type'])
            .join(' ');
    const joined = ChatSystemMessages.hostJoined;

    test('the host switching to Manual tells the guest nothing', () {
      expect(look([guest, alfred, takeover]), 'guest ai');
      expect(ChatSystemMessages.guestTold([guest, alfred, takeover]), isFalse);
      expect(
          ChatSystemMessages.inferModeFromSystemMessage(
              ChatSystemMessages.takeover),
          'intervene');
    });

    test('the first reply says who is talking, once', () {
      expect(look([guest, takeover, host, guest, host]),
          'guest $joined host guest host');
    });

    test('back to Automatic is told only if they knew', () {
      expect(look([guest, takeover, back, guest, alfred]), 'guest guest ai');
      expect(look([takeover, host, back, alfred]),
          '$joined host ${ChatSystemMessages.resume} ai');
      expect(ChatSystemMessages.guestTold([takeover, host]), isTrue);
      expect(ChatSystemMessages.guestTold([takeover, host, back]), isFalse);
    });

    test('Sebastian calling the host is still told, once', () {
      expect(look([guest, alfred, called, called, host, resolved]),
          'guest ai ${ChatSystemMessages.intervene} $joined host '
          '${ChatSystemMessages.resumeAfterResolve}');
      expect(look([called, takeover, host]),
          '${ChatSystemMessages.intervene} $joined host');
    });
  });
}
