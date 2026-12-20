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

  test('share message: WhatsApp link first, else web chat, name optional',
      () async {
    final es = await AppLocalizations.delegate.load(const Locale('es'));
    final en = await AppLocalizations.delegate.load(const Locale('en'));
    const links = {
      'whatsapp_link': 'https://wa.me/1?text=x',
      'guest_chat_url': 'https://app/chat?b=1',
    };
    expect(
        shareMessage(es, links, 'Sofía'),
        '¡Hola, Sofía! Para cualquier duda de tu estancia, escríbele a '
        'Sebastián, mi asistente, aquí: https://wa.me/1?text=x '
        '(al abrirlo, solo envía el mensaje que aparece)');
    expect(
        shareMessage(en, {'guest_chat_url': 'https://app/chat?b=1'}, ''),
        'Hi! For anything about your stay, message Sebastian, my assistant, '
        'here: https://app/chat?b=1');
    expect(shareMessage(en, {}, 'Ana'), isNull);
    // The whole message travels in the URL, links and accents included.
    final url = Uri.parse(whatsappShareUrl(shareMessage(es, links, 'Sofía')!));
    expect(url.queryParameters['text'], shareMessage(es, links, 'Sofía'));
  });
}
