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

/// The message the host sends the guest: the WhatsApp link when there is one,
/// else the web chat. Null when the backend returned neither.
String? shareMessage(
    AppLocalizations l10n, Map<String, dynamic> links, String name) {
  final wa = links['whatsapp_link'] as String?;
  final whatsapp = wa != null && wa.isNotEmpty;
  final link = whatsapp ? wa : links['guest_chat_url'] as String?;
  if (link == null || link.isEmpty) return null;
  final hi = name.isEmpty ? l10n.r7ShareHiNoName : l10n.r7ShareHi(name);
  final hint = whatsapp ? ' ${l10n.r7ShareWaHint}' : '';
  return '$hi ${l10n.r7ShareBody(link)}$hint';
}

/// WhatsApp with [message] typed and no contact chosen.
String whatsappShareUrl(String message) =>
    'https://wa.me/?text=${Uri.encodeComponent(message)}';
