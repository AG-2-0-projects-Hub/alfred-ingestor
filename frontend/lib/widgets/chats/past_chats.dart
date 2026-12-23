import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum PastState { idle, loading, ready, failed }

/// The chats the Chats tab's "Pasados" and a home's chat-history window list
/// (restyle R2): the archived conversations of some homes, newest archived
/// first. Loaded when first asked for, never at start. Rows come out as plain
/// maps: id, property_id, booking_id, guestName, at (when it was archived),
/// stay_check_in / stay_check_out.
///
/// [archived] false is the old "Host Chat" list of one home: its active chats,
/// newest message first.
class PastChats extends ChangeNotifier {
  PastChats(this.propertyIds, {this.archived = true});

  final List<String> propertyIds;
  final bool archived;

  /// Most rows asked for; more than this and [capped] is set.
  static const limit = 200;
  static const _timeout = Duration(seconds: 20);

  PastState state = PastState.idle;
  List<Map<String, dynamic>> rows = const [];
  bool capped = false;
  int _generation = 0;
  bool _disposed = false;

  /// Loads the list. The first load shows a spinner; a later one keeps the old
  /// rows on screen until the new ones arrive (and keeps them if it fails). An
  /// older request that comes back late is ignored.
  Future<void> load() async {
    final mine = ++_generation;
    if (state == PastState.idle || state == PastState.failed) {
      state = PastState.loading;
      _notify();
    }
    if (propertyIds.isEmpty) {
      rows = const [];
      capped = false;
      state = PastState.ready;
      _notify();
      return;
    }
    try {
      final base = Supabase.instance.client
          .from('conversations')
          .select(
              'id, property_id, booking_id, archived_at, last_message_at, guests(name, check_in, check_out)')
          .inFilter('property_id', propertyIds);
      final data = await (archived
              ? base
                  .not('archived_at', 'is', null)
                  .order('archived_at', ascending: false)
              : base
                  .filter('archived_at', 'is', null)
                  .order('last_message_at', ascending: false))
          .limit(limit + 1)
          .timeout(_timeout);
      if (_disposed || mine != _generation) return;
      final list = List<Map<String, dynamic>>.from(data);
      capped = list.length > limit;
      rows = [
        for (final c in list.take(limit))
          {
            'id': c['id'],
            'property_id': c['property_id'],
            'booking_id': c['booking_id'],
            'guestName': ((c['guests'] as Map?)?['name'] as String?) ?? '',
            'at': archived ? c['archived_at'] : c['last_message_at'],
            'stay_check_in': (c['guests'] as Map?)?['check_in'],
            'stay_check_out': (c['guests'] as Map?)?['check_out'],
          }
      ];
      state = PastState.ready;
    } catch (_) {
      if (_disposed || mine != _generation) return;
      // Old rows stay if there are any; the first load shows the error.
      if (state != PastState.ready) state = PastState.failed;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
