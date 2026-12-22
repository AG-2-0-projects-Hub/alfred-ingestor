import '../l10n/app_localizations.dart';
// Which step a property is at, and which one dashboard button is gold
// (B3b visual plan §2.6, §2.7). One place for the rules so the property card,
// the "New guest link" menu and the gold picker can never disagree.

// Matches ingest_worker.py's STALE_HEARTBEAT_S (Phase 2, 2026-09-16): the same
// threshold the backend watchdog uses to decide a run is genuinely stuck, not
// just slow, so the dashboard and the automatic recovery agree.
bool isHeartbeatStale(String? heartbeatIso) {
  if (heartbeatIso == null) return true;
  final ts = DateTime.tryParse(heartbeatIso);
  if (ts == null) return true;
  return DateTime.now().toUtc().difference(ts.toUtc()) >
      const Duration(seconds: 90);
}

enum PropertyPhase {
  /// Trained: a guest link can be made.
  ready,

  /// Alfred is still working and the run is alive.
  processing,

  /// Working, but the heartbeat went quiet: the host can resume.
  stalled,
  conflict,
  error,

  /// A first-run Stop left it empty: resume or delete.
  stopped,

  /// Anything else (e.g. just scraped, waiting for files).
  other,
}

PropertyPhase propertyPhase(Map<String, dynamic> p) {
  final status = p['status'] as String? ?? '';
  final wasTrained = p['master_json'] != null;
  if (status == 'Trained' ||
      status == 'Active' ||
      status == 'Resolved' ||
      status == 'Merged' ||
      (wasTrained && status == 'Ingested')) {
    return PropertyPhase.ready;
  }
  // A first-time 'Ingested' property (no master_json yet) is still mid-chain.
  if (status == 'Ingesting' ||
      status == 'Training' ||
      status == 'Merging' ||
      (status == 'Ingested' && !wasTrained)) {
    return isHeartbeatStale(p['ingest_heartbeat_at'] as String?)
        ? PropertyPhase.stalled
        : PropertyPhase.processing;
  }
  if (status.contains('Error')) return PropertyPhase.error;
  if (status == 'Conflict_Pending') return PropertyPhase.conflict;
  if (status.isEmpty && !wasTrained) return PropertyPhase.stopped;
  return PropertyPhase.other;
}

bool isPropertyReady(Map<String, dynamic> p) =>
    propertyPhase(p) == PropertyPhase.ready;

/// The automatic retries gave up on reading the Airbnb link.
bool scrapeLinkGaveUp(Map<String, dynamic> p) {
  final r = p['scrape_retry'];
  return r is Map && r['attempts'] != null && r['next_retry_at'] == null;
}

/// A link the host sent a fix for is being read again right now.
bool scrapeLinkRetrying(Map<String, dynamic> p) =>
    (p['scrape_retry'] as Map?)?['retrying'] == true;

/// What is wrong with a home's Airbnb link, one rule for every screen.
/// [reading]: a link the host sent is being read on a trained home (a home that
/// is not trained yet shows the normal training progress instead).
/// [blocked]: the link could not be opened, so the home never trained.
/// [degraded]: the home works, but its listing could not be read.
enum LinkState { ok, reading, blocked, degraded }

LinkState linkState(Map<String, dynamic> p) {
  if (scrapeLinkRetrying(p)) return LinkState.reading;
  if (!scrapeLinkGaveUp(p)) return LinkState.ok;
  if (p['status'] == 'Ingest_Error') {
    // Any other reason is a file failure and keeps its own message.
    return (p['scrape_retry'] as Map)['reason'] == 'unreachable'
        ? LinkState.blocked
        : LinkState.ok;
  }
  // A run in flight keeps the old give-up flag until the new link is read.
  return propertyPhase(p) == PropertyPhase.ready
      ? LinkState.degraded
      : LinkState.ok;
}

bool linkNeedsFix(Map<String, dynamic> p) {
  final s = linkState(p);
  return s == LinkState.blocked || s == LinkState.degraded;
}

/// The listing did open but not completely, as opposed to not opening at all.
bool linkReadPartly(Map<String, dynamic> p) =>
    (p['scrape_retry'] as Map?)?['reason'] == 'low_completeness';

/// Phases that have a setup step waiting on the host (the card's action).
bool hasSetupStep(PropertyPhase ph) =>
    ph == PropertyPhase.stalled ||
    ph == PropertyPhase.conflict ||
    ph == PropertyPhase.error ||
    ph == PropertyPhase.stopped;

/// The reason for one home: a link that would not open is said as that.
String homeNotReadyReason(AppLocalizations l10n, Map<String, dynamic> p) =>
    propertyPhase(p) == PropertyPhase.error && linkNeedsFix(p)
        ? l10n.homeTagLink
        : notReadyReason(l10n, propertyPhase(p));

/// Why a not-ready property can't be picked in the "New link" menu.
String notReadyReason(AppLocalizations l10n, PropertyPhase ph) => switch (ph) {
      PropertyPhase.conflict => l10n.shellReasonConflict,
      PropertyPhase.error => l10n.shellReasonError,
      PropertyPhase.stopped => l10n.shellReasonStopped,
      PropertyPhase.ready => '',
      _ => l10n.shellReasonTraining,
    };

/// Which job the shell's one gold button has (R0, 2026-12-18; it used to pick
/// among the cards' setup actions, the add tile and the old "New guest link"
/// row, which are all outline now):
///  * [reply]: at least one guest needs the host (phone only).
///  * [newLink]: nobody needs the host and a home is ready for a guest link.
///  * [none]: no homes, or none ready: the button stays visible but disabled
///    (an outline, never gold) with a one-line reason next to it.
enum GoldKind { none, reply, newLink }

/// [needsHostCount]: active chats with `requires_attention`.
GoldKind pickGold(List<Map<String, dynamic>> properties, int needsHostCount) {
  if (properties.isEmpty) return GoldKind.none;
  if (needsHostCount > 0) return GoldKind.reply;
  if (properties.any(isPropertyReady)) return GoldKind.newLink;
  return GoldKind.none;
}
