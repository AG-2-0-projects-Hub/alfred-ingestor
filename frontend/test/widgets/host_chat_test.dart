import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/l10n/app_localizations.dart';
import 'package:the_ingestor/utils/chat_system_messages.dart';
import 'package:the_ingestor/widgets/chat/chat_drafts.dart';
import 'package:the_ingestor/widgets/chat/chat_message_list.dart';
import 'package:the_ingestor/widgets/chat/message_bubble.dart';

void main() {
  setUp(ChatDrafts.clear);

  test('a draft belongs to one host and one chat', () {
    ChatDrafts.of('host-a', 'booking-1').text = 'hola';
    expect(ChatDrafts.of('host-a', 'booking-1').text, 'hola');
    expect(ChatDrafts.of('host-a', 'booking-2').text, '');
    expect(ChatDrafts.of('host-b', 'booking-1').text, '');
  });

  test('system markers read as words in both languages', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final es = lookupAppLocalizations(const Locale('es'));
    expect(hostSystemLine(ChatSystemMessages.intervene, 'James', en),
        'You are now speaking with James.');
    expect(hostSystemLine(ChatSystemMessages.takeover, 'James', en),
        hostSystemLine(ChatSystemMessages.intervene, 'James', en));
    expect(hostSystemLine(ChatSystemMessages.intervene, '', es),
        'Ahora hablas con el huésped.');
    expect(hostSystemLine(ChatSystemMessages.resume, 'James', en),
        'Sebastian has resumed the conversation.');
    expect(hostSystemLine(ChatSystemMessages.resumeAfterResolve, 'James', es),
        'Asunto resuelto — Sebastián retomó la conversación.');
  });

  Widget list(int count, {bool sending = false}) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 400,
            child: ChatMessageList(
              count: count,
              sending: sending,
              newLabel: 'New messages',
              empty: const Text('No messages yet.'),
              itemBuilder: (_, i) => SizedBox(height: 60, child: Text('m$i')),
            ),
          ),
        ),
      );

  testWidgets('opens at the newest and follows it', (tester) async {
    await tester.pumpWidget(list(100));
    await tester.pumpAndSettle();
    expect(find.text('m99'), findsOneWidget);

    await tester.pumpWidget(list(101));
    await tester.pumpAndSettle();
    expect(find.text('m100'), findsOneWidget);
    expect(find.text('New messages'), findsNothing);
  });

  testWidgets('a host reading older messages is not moved', (tester) async {
    await tester.pumpWidget(list(100));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 1000));
    await tester.pumpAndSettle();
    expect(find.text('m99'), findsNothing);

    await tester.pumpWidget(list(101));
    await tester.pumpAndSettle();
    expect(find.text('m100'), findsNothing);
    expect(find.text('New messages'), findsOneWidget);

    await tester.tap(find.text('New messages'));
    await tester.pumpAndSettle();
    expect(find.text('m100'), findsOneWidget);
    expect(find.text('New messages'), findsNothing);
  });

  testWidgets('pressing Send goes back to the newest', (tester) async {
    await tester.pumpWidget(list(100));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 1000));
    await tester.pumpAndSettle();

    await tester.pumpWidget(list(101, sending: true));
    await tester.pumpAndSettle();
    expect(find.text('m100'), findsOneWidget);
  });

  testWidgets('an empty conversation says so', (tester) async {
    await tester.pumpWidget(list(0));
    expect(find.text('No messages yet.'), findsOneWidget);
  });
}
