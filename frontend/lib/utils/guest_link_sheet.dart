// The rules of the new-guest-link sheet that need no browser, so they are tested
// on the VM.
import '../l10n/app_localizations.dart';
import 'property_phase.dart';

/// The home the sheet starts on: the one it was opened from, else the only ready
/// one. With several ready ones the host picks (founder, 2026-12-19).
Map<String, dynamic>? preselectedHome(
    Map<String, dynamic>? given, List<Map<String, dynamic>> homes) {
  if (given != null) return given;
  final ready = homes.where(isPropertyReady).toList();
  return ready.length == 1 ? ready.first : null;
}

enum GuestMessageStyle { warm, short, own }

/// How this host words the message to their guests. Kept in the account's
/// user_metadata: only the host reads it, and it decides nothing.
class GuestMessage {
  final GuestMessageStyle style;
  final String own;
  const GuestMessage([this.style = GuestMessageStyle.warm, this.own = '']);

  static const maxLength = 500;
  static const _style = 'guest_message_style', _own = 'guest_message_own';

  /// Null when the host never chose one.
  static GuestMessage? fromMetadata(Map<String, dynamic>? data) {
    final style = GuestMessageStyle.values
        .where((s) => s.name == data?[_style])
        .firstOrNull;
    final own = '${data?[_own] ?? ''}'.trim();
    if (style == null || (style == GuestMessageStyle.own && own.isEmpty)) {
      return null;
    }
    return GuestMessage(style, own);
  }

  Map<String, dynamic> toMetadata() => {_style: style.name, _own: own.trim()};

  String body(AppLocalizations l10n) => switch (style) {
        GuestMessageStyle.warm => l10n.msgWarm,
        GuestMessageStyle.short => l10n.msgShort,
        GuestMessageStyle.own => own.trim(),
      };
}

/// The message the host sends the guest: greeting, the host's words, the link.
/// The link is `[origin]/g/<booking>` (web/g.html), which opens WhatsApp when
/// there is a number and the web chat otherwise. Null when no link was made.
String? shareMessage(AppLocalizations l10n, Map<String, dynamic> links,
    String name, String origin, [GuestMessage message = const GuestMessage()]) {
  final booking = links['booking_id'] as String?;
  if (booking == null || booking.isEmpty) return null;
  final hi = name.isEmpty ? l10n.r7ShareHiNoName : l10n.r7ShareHi(name);
  final whatsapp = (links['whatsapp_link'] as String?)?.isNotEmpty ?? false;
  final hint = whatsapp ? '\n${l10n.msgHint}' : '';
  return '$hi ${message.body(l10n)} $origin/g/$booking$hint';
}

/// WhatsApp with [message] typed and no contact chosen.
String whatsappShareUrl(String message) =>
    'https://wa.me/?text=${Uri.encodeComponent(message)}';
