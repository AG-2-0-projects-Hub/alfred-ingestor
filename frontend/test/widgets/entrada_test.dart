import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:the_ingestor/l10n/app_localizations.dart';
import 'package:the_ingestor/theme/app_theme.dart';
import 'package:the_ingestor/widgets/auth/auth_card.dart';
import 'package:the_ingestor/widgets/auth/first_run.dart';
import 'package:the_ingestor/widgets/guest/guest_parts.dart';

/// The first screens people see: the guest chat's pieces, the first run and the
/// sign-in error words. Any overflow fails a test by itself.
void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  const phone = Size(360, 740), side = Size(932, 340);
  const longName =
      'Casa Jacaranda de los Arcos con Alberca Privada, Terraza y Vista al Mar';

  Future<void> show(WidgetTester t, Widget child,
      {Size size = phone, double text = 1, String lang = 'es'}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.midnightTheme,
      locale: Locale(lang),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, app) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(text)),
        child: app!,
      ),
      home: Scaffold(body: child),
    ));
    await t.pump();
  }

  Widget guestPage({VoidCallback? onSend, bool busy = false}) => Column(
        children: [
          const GuestHeader(homeName: longName),
          const Expanded(child: SizedBox()),
          GuestComposer(
            controller: TextEditingController(),
            focusNode: FocusNode(),
            busy: busy,
            onSend: onSend ?? () {},
            onPhoto: () {},
            onMic: () {},
          ),
        ],
      );

  for (final size in [phone, side]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('guest header and composer fit ${size.width} at text $scale',
          (t) async {
        await show(t, guestPage(), size: size, text: scale);
        expect(find.text(longName), findsOneWidget);
        expect(find.text('Sebastián · tu asistente'), findsOneWidget);
        expect(find.textContaining('Concierge'), findsNothing);
      });

      testWidgets('first run fits ${size.width} at text $scale', (t) async {
        var added = false;
        await show(
            t,
            FirstRun(
                name: 'Maximiliano Alejandro', onAdd: () => added = true),
            size: size,
            text: scale);
        expect(find.text('Te damos la bienvenida, Maximiliano Alejandro'),
            findsOneWidget);
        await t.ensureVisible(find.text('Agrega tu primera propiedad'));
        await t.pumpAndSettle();
        await t.tap(find.text('Agrega tu primera propiedad'));
        expect(added, isTrue);
      });
    }
  }

  testWidgets('send works, and is off while an answer is coming', (t) async {
    var sent = 0;
    await show(t, guestPage(onSend: () => sent++), lang: 'en');
    await t.tap(find.byTooltip('Send'));
    await show(t, guestPage(onSend: () => sent++, busy: true), lang: 'en');
    await t.tap(find.byTooltip('Send'));
    expect(sent, 1);
  });

  testWidgets('a message keeps its sender and time; an older day has its date',
      (t) async {
    final old = DateTime.now().subtract(const Duration(days: 40));
    await show(
      t,
      Builder(
        builder: (context) => Column(children: [
          GuestRow(
            mine: false,
            sender: 'Sebastián',
            time: guestTime(context, DateTime.now().toIso8601String()),
            child: const GuestBubble(
                text: 'Hola', from: GuestSender.assistant),
          ),
          Text(guestTime(context, old.toIso8601String())!),
          Text(guestTime(context, null) ?? 'no time'),
        ]),
      ),
    );
    expect(find.text('Sebastián'), findsOneWidget);
    expect(find.textContaining(':'), findsNWidgets(2));
    expect(find.textContaining('·'), findsOneWidget);
    expect(find.text('no time'), findsOneWidget);
  });

  test('sign-in errors: same words as before, and no connection says so', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final es = lookupAppLocalizations(const Locale('es'));
    const wrong = AuthException('Invalid login credentials',
        statusCode: '400', code: 'invalid_credentials');
    expect(authErrorText(en, wrong), 'Invalid login credentials');
    expect(authErrorText(es, wrong), es.authErrorInvalidCredentials);
    for (final e in [
      AuthRetryableFetchException(message: 'ClientException: Failed to fetch'),
      TimeoutException('slow'),
    ]) {
      expect(authErrorText(en, e), 'Check your connection and try again.');
    }
    expect(authErrorText(en, StateError('x')), en.authGenericError);
    // A server error keeps Supabase's words, as before.
    expect(
        authErrorText(en,
            AuthRetryableFetchException(message: 'boom', statusCode: '503')),
        'boom');
  });
}
