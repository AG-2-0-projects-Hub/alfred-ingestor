/// How the host sees a chat row: part of an open escalation (amber / red), part
/// of a resolved one (green), or neither.
enum EscalationState { none, active, resolved }

/// Single source of truth for chat system messages.
///
/// What's stored in the DB is now a marker token (e.g. `__SYS_INTERVENE__`),
/// not the user-facing string. Each viewer (guest or host) renders the marker
/// with their own context — that's how the same DB row produces:
///   - guest: "Your host Eduardo has been alerted and will reply here."
///   - host:  "You are now speaking with Maria."
///
/// Legacy plain-text messages (from before this refactor) still render
/// verbatim through the fall-through in the formatters and are still
/// recognised by [inferModeFromSystemMessage].
class ChatSystemMessages {
  // ── Marker tokens (persisted to messages.content) ─────────────────────────
  static const String intervene = '__SYS_INTERVENE__';

  /// The host switched to Manual on their own: nobody called them, so the guest
  /// is told nothing until the host writes.
  static const String takeover = '__SYS_TAKEOVER__';
  static const String resume = '__SYS_RESUME__';
  static const String resumeAfterResolve = '__SYS_RESOLVED__';

  /// Never stored: the guest chat shows it above the host's first reply.
  static const String hostJoined = '__SYS_JOINED__';

  // ── Legacy strings (still present in older DB rows) ───────────────────────
  static const String _legacyIntervenePrefix = 'You are now speaking with';
  static const String _legacyResume = 'Alfred has resumed your conversation.';
  static const String _legacyResolvedFull =
      'Issue resolved — Alfred has resumed the conversation.';

  static bool isSpanish(String? language) {
    final l = language?.trim().toLowerCase() ?? '';
    return l.startsWith('es') || l.startsWith('spa');
  }

  /// What the guest sees for a given system message content, in the language
  /// they are chatting in — a Spanish conversation shouldn't be interrupted by
  /// a line of English. `language` comes from /api/guest-token. Mirrors
  /// guardrails.transition_notice on the backend (which sends the Telegram copy).
  static String formatForGuest(
    String content, {
    required String hostName,
    String? language,
  }) {
    final spanish = isSpanish(language);
    final name = hostName.isEmpty ? '' : ' $hostName';
    switch (content) {
      // The marker means Alfred handed over, not that anyone has joined.
      case intervene:
        return spanish
            ? 'Avisamos a tu anfitrión$name. Te responderá aquí.'
            : 'Your host$name has been alerted and will reply here.';
      case hostJoined:
        return spanish
            ? 'Ahora estás hablando con tu anfitrión$name.'
            : 'You are now speaking with your host$name.';
      case resume:
      case resumeAfterResolve:
        return spanish
            ? 'Sebastián ha retomado la conversación.'
            : 'Sebastian has resumed the conversation.';
    }
    // Legacy: strip the host-only "Issue resolved —" prefix so old messages
    // render the guest-appropriate text without a migration.
    if (content == _legacyResolvedFull) {
      return spanish
          ? 'Sebastián ha retomado la conversación.'
          : 'Sebastian has resumed the conversation.';
    }
    return content;
  }

  /// What the host sees for a given system message content.
  static String formatForHost(String content, {required String guestName}) {
    switch (content) {
      case intervene:
      case takeover:
        return 'You are now speaking with $guestName.';
      case resume:
        return 'Sebastian has resumed the conversation.';
      case resumeAfterResolve:
        return 'Issue resolved — Sebastian has resumed the conversation.';
    }
    return content;
  }

  /// The rows a guest sees: repeated markers once, the host's own take-over not
  /// at all, "You are now speaking with your host" above the host's first reply,
  /// and "Sebastian has resumed" only if they were told somebody else had the
  /// chat.
  static List<Map<String, dynamic>> guestThread(
          List<Map<String, dynamic>> messages) =>
      _guestView(messages).rows;

  /// Does the guest know the host has (or was called to) the chat right now?
  static bool guestTold(List<Map<String, dynamic>> messages) =>
      _guestView(messages).told;

  static ({List<Map<String, dynamic>> rows, bool told}) _guestView(
      List<Map<String, dynamic>> messages) {
    final out = <Map<String, dynamic>>[];
    var told = false;
    var hostHere = false;
    for (final m in messages) {
      if (m['sender_type'] == 'system') {
        final content = m['content'] as String? ?? '';
        final mode = inferModeFromSystemMessage(content);
        hostHere = false;
        if (content == takeover || (mode == 'autopilot' && !told)) continue;
        if (mode != null) told = mode == 'intervene';
        if (out.isNotEmpty &&
            out.last['sender_type'] == 'system' &&
            out.last['content'] == content) {
          continue;
        }
      } else if (m['sender_type'] == 'host' && !hostHere) {
        out.add({'sender_type': 'system', 'content': hostJoined});
        hostHere = told = true;
      }
      out.add(m);
    }
    return (rows: out, told: told);
  }

  /// Used by the guest-side piggyback to keep `_mode` in sync via the
  /// messages stream when the conversations stream silently drops.
  /// Returns the implied mode or null if [content] isn't a recognised marker.
  static String? inferModeFromSystemMessage(String content) {
    if (content == intervene || content == takeover) return 'intervene';
    if (content == resume || content == resumeAfterResolve) return 'autopilot';
    // Backward-compat for legacy plain-text rows.
    if (content.startsWith(_legacyIntervenePrefix)) return 'intervene';
    if (content == _legacyResume || content == _legacyResolvedFull) {
      return 'autopilot';
    }
    return null;
  }

  /// One state per row of a host-side chat (popup and /chat-live; each decides
  /// which senders it paints).
  ///
  /// An escalation starts at the guest message before Alfred's escalated reply.
  /// Handing back to Alfred only pauses it: it stays open until the resolve
  /// line, which turns every open one green. Taking over again continues the
  /// latest one. Alfred's ordinary replies are never part of it.
  static List<EscalationState> escalationStates(
      List<Map<String, dynamic>> messages) {
    final out = List.filled(messages.length, EscalationState.none);
    // The row indexes of each escalation still open.
    final open = <List<int>>[];
    var collecting = false;
    bool escalated(int i) => messages[i]['is_escalated_interaction'] == true;

    for (var i = 0; i < messages.length; i++) {
      final sender = messages[i]['sender_type'];
      if (sender == 'system') {
        final content = messages[i]['content'] as String? ?? '';
        if (content == resumeAfterResolve || content == _legacyResolvedFull) {
          for (final j in open.expand((rows) => rows)) {
            out[j] = EscalationState.resolved;
          }
          open.clear();
          collecting = false;
          continue;
        }
        final mode = inferModeFromSystemMessage(content);
        if (mode == 'autopilot') collecting = false;
        if (mode == 'intervene' && open.isNotEmpty) collecting = true;
        continue;
      }
      final starts = escalated(i) ||
          (sender == 'guest' && i + 1 < messages.length && escalated(i + 1));
      if (!collecting && starts) {
        open.add([]);
        collecting = true;
      }
      if (collecting && (sender != 'ai' || escalated(i))) open.last.add(i);
    }

    // No resolve line (it failed to save, or an old chat): the stored flags
    // decide. Where the issue ended is then unknown, so green stops at the last
    // escalated row and nothing after it stays amber.
    for (final rows in open) {
      final flagged = rows.where(escalated);
      final done = flagged.isNotEmpty &&
          flagged.every((j) => messages[j]['resolution_status'] == 'resolved');
      for (final j in rows) {
        if (!done) {
          out[j] = EscalationState.active;
        } else if (j <= flagged.last) {
          out[j] = EscalationState.resolved;
        }
      }
    }
    return out;
  }
}
