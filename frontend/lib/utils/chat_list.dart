// The rules of the Chats tab (restyle R2), pure so they can be unit-tested:
// search that ignores accents and capitals, the three filters, the inbox order
// and the "hold still" rule for a list that is being searched.

import 'guest_state.dart';

enum ChatFilter { active, needs, past }

/// Lower case, accents out: "María" matches "maria", "Ñandú" matches "nandu".
String foldText(String s) {
  const from = 'áàäâãåāéèëêēíìïîīóòöôõōúùüûūñçý';
  const to = 'aaaaaaaeeeeeiiiiioooooouuuuuncy';
  final out = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    out.write(i < 0 ? ch : to[i]);
  }
  return out.toString();
}

/// True when [query] (folded) is part of the guest's or the home's name; an
/// empty query matches everything.
bool matchesQuery(String query, String guest, String home) {
  final q = foldText(query.trim());
  if (q.isEmpty) return true;
  return foldText(guest).contains(q) || foldText(home).contains(q);
}

/// The key a chat has in the list (and as its selection).
String chatKey(Map<String, dynamic> c) => '${c['id'] ?? c['booking_id']}';

int _lastMs(Map<String, dynamic> c) =>
    DateTime.tryParse('${c['last_message_at']}')?.millisecondsSinceEpoch ?? -1;

// Emergency, needs you, everything else; inside each the newest message first.
int _tier(Map<String, dynamic> c) => isEmergencyConv(c)
    ? 0
    : c['requires_attention'] == true
        ? 1
        : 2;

/// The inbox order: emergency, needs you, then the newest activity. Booking id
/// and conversation id are the last tie-breaks, so the order is the same on
/// every load (the stream and the poll hand rows over in different orders).
int inboxCompare(Map<String, dynamic> a, Map<String, dynamic> b) {
  final byTier = _tier(a).compareTo(_tier(b));
  if (byTier != 0) return byTier;
  final byNewest = _lastMs(b).compareTo(_lastMs(a));
  if (byNewest != 0) return byNewest;
  final byBooking =
      '${a['booking_id'] ?? ''}'.compareTo('${b['booking_id'] ?? ''}');
  if (byBooking != 0) return byBooking;
  return '${a['id'] ?? ''}'.compareTo('${b['id'] ?? ''}');
}

List<Map<String, dynamic>> inboxOrder(Iterable<Map<String, dynamic>> chats) =>
    [for (final c in chats) if (c['archived_at'] == null) c]
      ..sort(inboxCompare);

/// The active chats a filter shows: "Activos" = every active chat, "Te
/// necesitan" = the ones that need the host (the same rule as the bell and the
/// tab badge), both narrowed by [query]. [homeName] gives a home's name.
List<Map<String, dynamic>> filterChats(
  Iterable<Map<String, dynamic>> chats, {
  required ChatFilter filter,
  required String Function(String propertyId) homeName,
  String query = '',
}) =>
    [
      for (final c in inboxOrder(chats))
        if ((filter != ChatFilter.needs || c['requires_attention'] == true) &&
            matchesQuery(query, c['guestName'] as String? ?? '',
                homeName(c['property_id'] as String? ?? '')))
          c,
    ];

/// While the host searches, a list must not jump under their finger: the rows
/// already shown keep their place, rows that are new go on top, and rows that
/// are gone are dropped. [previous] is the keys last shown.
List<Map<String, dynamic>> holdOrder(
    List<String> previous, List<Map<String, dynamic>> rows) {
  final rank = {for (var i = 0; i < previous.length; i++) previous[i]: i};
  final fresh = [for (final r in rows) if (!rank.containsKey(chatKey(r))) r];
  final kept = [for (final r in rows) if (rank.containsKey(chatKey(r))) r]
    ..sort((a, b) => rank[chatKey(a)]!.compareTo(rank[chatKey(b)]!));
  return [...fresh, ...kept];
}

/// Past chats narrowed by [query], in the order they came (newest archived first).
List<Map<String, dynamic>> filterPast(
  Iterable<Map<String, dynamic>> rows, {
  required String Function(String propertyId) homeName,
  String query = '',
}) =>
    [
      for (final r in rows)
        if (matchesQuery(query, r['guestName'] as String? ?? '',
            homeName(r['property_id'] as String? ?? '')))
          r,
    ];

/// The ids of the chats whose newest guest message is wanted for the list: the
/// newest [limit] in the inbox order. (Those that need the host come first, so
/// they are always inside.)
List<String> chatsToQuote(Iterable<Map<String, dynamic>> chats,
        {int limit = 50}) =>
    [for (final c in inboxOrder(chats).take(limit)) c['id'] as String];
