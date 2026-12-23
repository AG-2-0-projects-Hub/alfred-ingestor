import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:the_ingestor/l10n/app_localizations.dart';
import 'package:the_ingestor/theme/app_theme.dart';
import 'package:the_ingestor/widgets/app_window.dart';

/// The shared window frame: how it closes, and that it keeps typed text.
void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  /// Opens the window from a plain showDialog, as the older callers do.
  Future<void> open(WidgetTester t, Size size, AppWindow window) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.midnightTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () => showDialog<void>(context: c, builder: (_) => window),
          child: const Text('go'),
        ),
      ),
    ));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.byType(AppWindow), findsOneWidget);
  }

  AppWindow window({bool outside = false, bool locked = false, Widget? child}) =>
      AppWindow(
        title: 'Title',
        closeOnOutsideTap: outside,
        locked: locked,
        footer: const Text('Save'),
        child: child ?? const TextField(autofocus: true),
      );

  final shown = find.byType(AppWindow);
  const phone = Size(390, 844), desktop = Size(1440, 900);

  for (final size in [phone, desktop]) {
    testWidgets('${size.width}: the outside click and Esc follow the option',
        (t) async {
      await open(t, size, window());
      await t.tapAt(const Offset(5, 5));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(shown, findsOneWidget);
      await t.tap(find.byIcon(Icons.close_rounded));
      await t.pumpAndSettle();
      expect(shown, findsNothing);

      await open(t, size, window(outside: true));
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      expect(shown, findsNothing);

      await open(t, size, window(outside: true));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(shown, findsNothing);
    });

    testWidgets('${size.width}: locked, only Back closes it', (t) async {
      await open(t, size, window(outside: true, locked: true));
      await t.tapAt(const Offset(5, 5));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.tap(find.byIcon(Icons.close_rounded));
      await t.drag(find.text('Title'), const Offset(0, 300));
      await t.pumpAndSettle();
      expect(shown, findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(shown, findsNothing);
    });
  }

  testWidgets('phone: a long drag closes, a short one springs back', (t) async {
    await open(t, phone, window());
    final at = t.getTopLeft(find.text('Title'));
    await t.drag(find.text('Title'), const Offset(0, 60));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('Title')), at);
    await t.drag(find.text('Title'), const Offset(0, 200));
    await t.pumpAndSettle();
    expect(shown, findsNothing);
  });

  testWidgets('desktop: dragging the title does nothing', (t) async {
    await open(t, desktop, window());
    await t.drag(find.text('Title'), const Offset(0, 300),
        kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(shown, findsOneWidget);
  });

  testWidgets('typed text survives phone, desktop and landscape', (t) async {
    await open(t, phone, window());
    await t.enterText(find.byType(TextField), 'Sofía');
    for (final size in [desktop, const Size(932, 340), phone]) {
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      expect(find.text('Sofía'), findsOneWidget);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('short height: everything scrolls, footer included', (t) async {
    await open(t, const Size(932, 340),
        window(child: const SizedBox(height: 600, child: Text('body'))));
    final inScroll = find.descendant(
        of: find.byType(SingleChildScrollView), matching: find.text('Save'));
    expect(inScroll, findsOneWidget);
    t.view.physicalSize = desktop;
    await t.pumpAndSettle();
    expect(inScroll, findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('the keyboard never covers it', (t) async {
    await open(t, phone, window());
    t.view.viewInsets = const FakeViewPadding(bottom: 336);
    await t.pumpAndSettle();
    expect(t.getBottomLeft(find.text('Save')).dy, lessThan(844 - 336));
    expect(t.takeException(), isNull);
  });
}
