import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/widgets/chat/chat_message_list.dart';

// A finger near the end of the chat: rows of many heights make the list correct
// its guessed length mid-drag, which used to jump back to the end and cancel
// the drag (founder, 2026-12-22: "it feels as if it were stuck").
void main() {
  Widget list(int count) => MaterialApp(
        home: Scaffold(
          body: ChatMessageList(
            count: count,
            sending: false,
            newLabel: 'New messages',
            empty: const SizedBox(),
            itemBuilder: (_, i) =>
                SizedBox(height: 40.0 + (i * 37) % 160, child: Text('m$i')),
          ),
        ),
      );
  double left(WidgetTester t) => t
      .state<ScrollableState>(find.byType(Scrollable))
      .position
      .extentAfter;

  testWidgets('a slow drag goes to older messages and stays there', (t) async {
    await t.pumpWidget(list(60));
    await t.pumpAndSettle();
    expect(left(t), lessThan(1));

    final finger = await t.startGesture(const Offset(200, 200));
    for (var i = 0; i < 60; i++) {
      await finger.moveBy(const Offset(0, 5));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pump(const Duration(milliseconds: 200));
    await finger.up();
    await t.pumpAndSettle();
    expect(left(t), greaterThan(200));

    // A new message does not pull the reader back to the end.
    final before = left(t);
    await t.pumpWidget(list(61));
    await t.pumpAndSettle();
    expect(left(t), greaterThanOrEqualTo(before));
    expect(find.text('New messages'), findsOneWidget);
  });

  testWidgets('back at the end, new messages are followed again', (t) async {
    await t.pumpWidget(list(60));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView), const Offset(0, 400));
    await t.pumpAndSettle();
    await t.fling(find.byType(ListView), const Offset(0, -900), 4000);
    await t.pumpAndSettle();
    await t.pumpWidget(list(61));
    await t.pumpAndSettle();
    expect(left(t), lessThan(1));
  });
}
