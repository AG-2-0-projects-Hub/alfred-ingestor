import 'package:flutter/foundation.dart';

/// What the host typed or sent that has not landed yet, for one chat.
class ChatDraft extends ChangeNotifier {
  String text = '';

  /// Replies the server has not confirmed: sending, or failed ("tap to retry").
  final List<Map<String, dynamic>> outbox = [];

  /// The "your guest did not get it" line of the last send, until dismissed.
  String? warning;

  /// A send finished; the chat showing this draft (maybe a new one) redraws.
  void changed() => notifyListeners();
}

/// Drafts for as long as the page lives: switching chats, closing the window or
/// crossing a width never loses words. A reload does.
class ChatDrafts {
  static final _all = <String, ChatDraft>{};

  static ChatDraft of(String userId, String bookingId) =>
      _all.putIfAbsent('$userId/$bookingId', ChatDraft.new);

  @visibleForTesting
  static void clear() => _all.clear();
}
