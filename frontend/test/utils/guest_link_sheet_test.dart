import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_ingestor/l10n/app_localizations.dart';
import 'package:the_ingestor/utils/guest_link_sheet.dart';

Map<String, dynamic> _home(String id, {bool ready = true}) =>
    {'id': id, 'status': ready ? 'Trained' : 'Ingest_Error'};

void main() {
  test('preselected home: the given one, the only ready one, else none', () {
    final a = _home('a'), b = _home('b'), broken = _home('c', ready: false);
    expect(preselectedHome(b, [a, b]), b);
    expect(preselectedHome(null, [a, broken]), a);
    expect(preselectedHome(null, [a, b]), isNull);
    expect(preselectedHome(null, [broken]), isNull);
    expect(preselectedHome(null, []), isNull);
  });

  test('share message: greeting, the words, the short link, the hint',
      () async {
    final es = await AppLocalizations.delegate.load(const Locale('es'));
    final en = await AppLocalizations.delegate.load(const Locale('en'));
    const links = {'booking_id': 'ana-1', 'whatsapp_link': 'https://wa.me/1'};
    const site = 'https://site';
    expect(
        shareMessage(es, links, 'Sofía', site),
        '¡Hola, Sofía! Te presento a Sebastián, mi asistente. Está disponible '
        'a cualquier hora para lo que necesites durante tu estancia: llegada, '
        'wifi, recomendaciones… Escríbele aquí: https://site/g/ana-1\n'
        'Solo envía el mensaje que aparece al abrirlo.');
    // No WhatsApp: nothing is typed for the guest, so no hint.
    expect(
        shareMessage(en, {'booking_id': 'ana-1'}, '', site,
            const GuestMessage(GuestMessageStyle.short)),
        'Hi! For anything about your stay, message Sebastian, my assistant, '
        'here: https://site/g/ana-1');
    expect(
        shareMessage(en, {'booking_id': 'ana-1'}, 'Ana', site,
            const GuestMessage(GuestMessageStyle.own, ' Ask here: ')),
        'Hi Ana! Ask here: https://site/g/ana-1');
    expect(shareMessage(en, {}, 'Ana', site), isNull);
    // The whole message travels in the URL, links and accents included.
    final message = shareMessage(es, links, 'Sofía', site)!;
    expect(Uri.parse(whatsappShareUrl(message)).queryParameters['text'],
        message);
  });

  test('the host\'s choice survives the account and back', () {
    expect(GuestMessage.fromMetadata(null), isNull);
    expect(GuestMessage.fromMetadata({'guest_message_style': 'x'}), isNull);
    expect(GuestMessage.fromMetadata({'guest_message_style': 'own'}), isNull);
    final back = GuestMessage.fromMetadata(
        const GuestMessage(GuestMessageStyle.own, ' Hola ').toMetadata())!;
    expect((back.style, back.own), (GuestMessageStyle.own, 'Hola'));
  });
}
