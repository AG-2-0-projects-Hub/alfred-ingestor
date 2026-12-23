// What state a guest, and the property card holding them, is in (B3b visual
// plan §3). Pure functions over the conversation maps the dashboard already
// builds; no schema change. The colours for each state live in
// `StateSkins` (theme/app_theme.dart).

/// Pill states, most urgent first. Purple ([alfred]) is the only one that
/// does not reorder the list: see [conversationPriority].
enum GuestState { emergency, needs, alfred, stay, messaged, quiet }

/// Card states. Never purple: a card is green while Alfred is writing in it.
enum CardState { neutral, messaged, green, amber, red }

/// True while the guest's confirmed stay is running. `stay_timezone` is only
/// set once the host has confirmed the dates ("Add later" leaves it null and
/// the dates provisional), so a provisional stay never reads as "staying now".
/// Compares stored instants; no local-date maths.
bool inStay(Map<String, dynamic> conv, DateTime now) {
  if (conv['stay_timezone'] == null) return false;
  final ci = DateTime.tryParse('${conv['stay_check_in']}');
  final co = DateTime.tryParse('${conv['stay_check_out']}');
  if (ci == null || co == null) return false;
  final t = now.toUtc();
  return !t.isBefore(ci.toUtc()) && t.isBefore(co.toUtc());
}

bool isEmergencyConv(Map<String, dynamic> conv) =>
    conv['requires_attention'] == true &&
    (conv['escalation_reason'] as String?)?.startsWith('emergency_') == true;

/// [alfredActive]: Alfred wrote or the guest wrote in the last 30 s
/// (`AlfredActivity.isActive`). `has_guest_message` stops a fresh link's
/// welcome from lighting the pill purple.
GuestState guestState(Map<String, dynamic> conv,
    {required bool alfredActive, required DateTime now}) {
  if (isEmergencyConv(conv)) return GuestState.emergency;
  if (conv['requires_attention'] == true) return GuestState.needs;
  final spoke = conv['has_guest_message'] == true;
  if (alfredActive && conv['mode'] != 'intervene' && spoke) {
    return GuestState.alfred;
  }
  if (inStay(conv, now)) return GuestState.stay;
  if (spoke) return GuestState.messaged;
  return GuestState.quiet;
}

/// The highest-priority guest decides the card: red > amber > green (Alfred
/// writing, or a guest in their stay) > messaged > neutral.
CardState cardState(Iterable<Map<String, dynamic>> convs,
    {required bool Function(String conversationId) alfredActive,
    required DateTime now}) {
  var best = CardState.neutral;
  for (final c in convs) {
    if (c['archived_at'] != null) continue;
    final s = guestState(c,
        alfredActive: alfredActive(c['id'] as String? ?? ''), now: now);
    final card = switch (s) {
      GuestState.emergency => CardState.red,
      GuestState.needs => CardState.amber,
      GuestState.alfred || GuestState.stay => CardState.green,
      GuestState.messaged => CardState.messaged,
      GuestState.quiet => CardState.neutral,
    };
    if (card == CardState.red) return card;
    if (card.index > best.index) best = card;
  }
  return best;
}

/// Sort key for a list of guests: emergency, needs you, host live (intervene),
/// in their stay, has written, quiet. Lower comes first. Purple does not move
/// anyone, so the list does not jump every time Alfred starts writing.
int conversationPriority(Map<String, dynamic> conv, DateTime now) {
  if (isEmergencyConv(conv)) return 0;
  if (conv['requires_attention'] == true) return 1;
  if (conv['mode'] == 'intervene') return 2;
  if (inStay(conv, now)) return 3;
  if (conv['has_guest_message'] == true) return 4;
  return 5;
}

/// The one order for a list of guests, so it never changes between loads:
/// priority bucket first ([conversationPriority]), then the chat with the
/// newest message on top (`last_message_at`; a chat with none goes last), then
/// booking id and conversation id as final tie-breaks. Dart's List.sort is not
/// stable, and the stream and the poll hand the rows over in different orders,
/// so without a total order, chats in one bucket swapped places at random.
int compareConversations(
    Map<String, dynamic> a, Map<String, dynamic> b, DateTime now) {
  final byPriority =
      conversationPriority(a, now).compareTo(conversationPriority(b, now));
  if (byPriority != 0) return byPriority;
  final byNewest = _lastMessageMs(b).compareTo(_lastMessageMs(a));
  if (byNewest != 0) return byNewest;
  final byBooking =
      '${a['booking_id'] ?? ''}'.compareTo('${b['booking_id'] ?? ''}');
  if (byBooking != 0) return byBooking;
  return '${a['id'] ?? ''}'.compareTo('${b['id'] ?? ''}');
}

int _lastMessageMs(Map<String, dynamic> conv) =>
    DateTime.tryParse('${conv['last_message_at']}')
        ?.millisecondsSinceEpoch ??
    -1;

/// Copies a guests-table row's stay columns onto a conversation map, under
/// names that cannot clash with the conversation's own columns.
Map<String, dynamic> withStay(
        Map<String, dynamic> conv, Map<String, dynamic>? guest) =>
    {
      ...conv,
      'stay_check_in': guest?['check_in'],
      'stay_check_out': guest?['check_out'],
      'stay_timezone': guest?['stay_timezone'],
    };

/// The active chats of every home in the one conversation order, optionally
/// only those that need the host ([requires_attention]). Archived chats never
/// count. The Chats tab lists all of them; the Reply button uses the other.
List<Map<String, dynamic>> activeChats(
    Iterable<Map<String, dynamic>> convs, DateTime now,
    {bool needsHostOnly = false}) {
  final rows = [
    for (final c in convs)
      if (c['archived_at'] == null &&
          (!needsHostOnly || c['requires_attention'] == true))
        c,
  ];
  rows.sort((a, b) => compareConversations(a, b, now));
  return rows;
}
