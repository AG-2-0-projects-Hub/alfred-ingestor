// The colouring rule shared by the host popup and the /chat-live page (QA C17 is
// its browser leg). Expected strings, one letter per row: A = amber (open),
// R = green (resolved), . = plain.

import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/utils/chat_system_messages.dart';

typedef Msg = Map<String, dynamic>;

Msg _row(String sender, [String content = 'x', bool escalated = false]) => {
      'sender_type': sender,
      'content': content,
      'is_escalated_interaction': escalated,
    };

Msg get guest => _row('guest');
Msg get alfred => _row('ai');
Msg get host => _row('host');
Msg get escalation => _row('ai', 'x', true);
Msg get escalationDone => {...escalation, 'resolution_status': 'resolved'};
Msg get takeOver => _row('system', ChatSystemMessages.intervene);
Msg get handBack => _row('system', ChatSystemMessages.resume);
Msg get resolveLine => _row('system', ChatSystemMessages.resumeAfterResolve);

String look(List<Msg> rows) => ChatSystemMessages.escalationStates(rows)
    .map((s) => switch (s) {
          EscalationState.active => 'A',
          EscalationState.resolved => 'R',
          EscalationState.none => '.',
        })
    .join();

void main() {
  // Welcome, trigger, escalated reply, hand-over, host, guest, hand-back, then
  // two ordinary Alfred turns.
  List<Msg> handedBack(Msg escalated) => [
        alfred, guest, escalated, takeOver, host, guest, handBack, //
        guest, alfred, guest, alfred,
      ];

  test('handed back without resolving: the escalation stays amber', () {
    expect(look(handedBack(escalation)), '.AA.AA.....');
  });

  test('resolve after handing back turns all of it green, chat after stays plain',
      () {
    expect(look([...handedBack(escalationDone), resolveLine]), '.RR.RR......');
  });

  test('resolve without handing back', () {
    expect(look([guest, escalation, takeOver, host, guest]), 'AA.AA');
    expect(look([guest, escalationDone, takeOver, host, guest, resolveLine]),
        'RR.RR.');
  });

  test('taking over again before resolving stays part of the open issue', () {
    final rows = [guest, escalation, takeOver, handBack, guest, alfred];
    expect(look([...rows, takeOver, host, guest]), 'AA.....AA');
    expect(look([...rows, takeOver, host, guest, resolveLine]), 'RR.....RR.');
  });

  test('two escalations, the first handed back: one resolve turns both green',
      () {
    final rows = [
      guest, escalation, takeOver, handBack, guest, alfred, //
      guest, escalation, takeOver, host,
    ];
    expect(look(rows), 'AA....AA.A');
    expect(look([...rows, resolveLine]), 'RR....RR.R.');
  });

  test('a second escalation does not repaint a resolved one', () {
    expect(
      look([
        guest, escalationDone, takeOver, resolveLine, //
        guest, alfred, guest, escalation, takeOver,
      ]),
      'RR....AA.',
    );
  });

  test('no resolve line (not saved, or an old chat): the stored flag decides',
      () {
    expect(look(handedBack(escalationDone)), '.RR........');
    expect(look([guest, escalationDone, guest, alfred]), 'RR..');
  });

  test('taking over with no escalation colours nothing', () {
    expect(look([guest, alfred, takeOver, host, guest, resolveLine]), '......');
  });

  test('only a system row can resolve; the old resolve wording still counts',
      () {
    final typed = _row('guest', ChatSystemMessages.resumeAfterResolve);
    expect(look([guest, escalation, typed]), 'AAA');
    final old = _row(
        'system', 'Issue resolved — Alfred has resumed the conversation.');
    expect(look([guest, escalation, old]), 'RR.');
  });
}
