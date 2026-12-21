import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:the_ingestor/l10n/app_localizations.dart';
import 'package:the_ingestor/theme/app_theme.dart';
import 'package:the_ingestor/utils/chat_list.dart';
import 'package:the_ingestor/widgets/chats/chat_filters.dart';
import 'package:the_ingestor/widgets/chats/chat_row_card.dart';
import 'package:the_ingestor/widgets/chats/past_chat_row.dart';

/// The shared chat row and the filter chips: what a screen reader hears, long
/// names at 360 px, and the empty state's way out.
void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  Future<void> show(WidgetTester t, Widget child, {double width = 360}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 700);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.midnightTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
    ));
    await t.pump();
  }

  testWidgets('the row is one button that says guest, home, state, line',
      (t) async {
    final handle = t.ensureSemantics();
    var taps = 0;
    await show(
        t,
        ChatRowCard(
          guest: 'Marina López',
          home: 'Loft Roma Norte',
          line: '¿Podemos llegar a las 11?',
          time: 'hace 14 min',
          semanticsLabel: 'Marina López, Loft Roma Norte. Needs you.',
          selected: true,
          onTap: () => taps++,
        ));
    final node = t.getSemantics(find.bySemanticsLabel(RegExp('Marina López')));
    expect(node.label, contains('Loft Roma Norte'));
    // ignore: deprecated_member_use
    expect(node.hasFlag(SemanticsFlag.isSelected), isTrue);
    // ignore: deprecated_member_use
    expect(node.hasFlag(SemanticsFlag.isButton), isTrue);
    await t.tap(find.text('Marina López'));
    expect(taps, 1);
    handle.dispose();
  });

  testWidgets('very long names at 360 px do not overflow and keep the time',
      (t) async {
    await show(
        t,
        const ChatRowCard(
          guest: 'Maximiliano Alejandro de la Santísima Trinidad Fernández-Ruiz',
          home: 'Departamento con vista al mar en la zona hotelera de Cancún',
          line:
              'Hola, queríamos preguntar si es posible hacer el check-in más temprano de lo normal por favor',
          time: 'hace 14 min',
          semanticsLabel: 'x',
          onTap: _noop,
        ));
    expect(t.takeException(), isNull);
    expect(find.text('hace 14 min'), findsOneWidget);
  });

  testWidgets('a past row says it is past and its stay', (t) async {
    final handle = t.ensureSemantics();
    await show(
        t,
        PastChatRow(
          row: const {
            'guestName': 'Carlos Vega',
            'property_id': 'p1',
            'booking_id': 'b1',
            'at': '2026-12-09T10:00:00Z',
            'stay_check_in': '2026-12-05T15:00:00Z',
            'stay_check_out': '2026-12-08T11:00:00Z',
          },
          home: 'Casa del Lago',
          onTap: () {},
        ));
    expect(find.text('Past'), findsOneWidget);
    expect(find.textContaining('Stay '), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the chips say which one is chosen and count the chats that need you',
      (t) async {
    final handle = t.ensureSemantics();
    ChatFilter? picked;
    await show(
        t,
        ChatFilterChips(
          filter: ChatFilter.needs,
          needsCount: 2,
          onChanged: (f) => picked = f,
          focusNodes: {for (final f in ChatFilter.values) f: FocusNode()},
        ));
    expect(find.text('Need you (2)'), findsOneWidget);
    final on = t.getSemantics(find.text('Need you (2)'));
    // ignore: deprecated_member_use
    expect(on.hasFlag(SemanticsFlag.isSelected), isTrue);
    final off = t.getSemantics(find.text('Active'));
    // ignore: deprecated_member_use
    expect(off.hasFlag(SemanticsFlag.isSelected), isFalse);
    await t.tap(find.text('Past'));
    expect(picked, ChatFilter.past);
    handle.dispose();
  });

  testWidgets('an empty search offers to clear itself', (t) async {
    var cleared = false;
    await show(
        t,
        ChatsEmpty(
          icon: Icons.search_off_rounded,
          text: 'Nothing matches “zzz”.',
          actionLabel: 'Clear search',
          onAction: () => cleared = true,
        ));
    await t.tap(find.text('Clear search'));
    expect(cleared, isTrue);
  });
}

void _noop() {}
