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

/// Phases that have a setup step waiting on the host (the card's action).
bool hasSetupStep(PropertyPhase ph) =>
    ph == PropertyPhase.stalled ||
    ph == PropertyPhase.conflict ||
    ph == PropertyPhase.error ||
    ph == PropertyPhase.stopped;

/// Why a not-ready property can't be picked in the "New guest link" menu.
String notReadyReason(PropertyPhase ph) => switch (ph) {
      PropertyPhase.conflict => 'Resolve conflicts first',
      PropertyPhase.error => 'Training failed',
      PropertyPhase.stopped => 'Training stopped',
      PropertyPhase.ready => '',
      _ => 'Still training',
    };

enum GoldKind { none, cardAction, newGuestLink, addProperty }

class GoldPick {
  final GoldKind kind;

  /// Set for [GoldKind.cardAction]: the property whose card action is gold.
  final String? propertyId;
  const GoldPick(this.kind, [this.propertyId]);

  @override
  bool operator ==(Object other) =>
      other is GoldPick && other.kind == kind && other.propertyId == propertyId;

  @override
  int get hashCode => Object.hash(kind, propertyId);

  @override
  String toString() => 'GoldPick($kind, $propertyId)';
}

/// The one gold button on the dashboard, in this order:
///  1. a guest needs the host → none (the guest's own alert is the signal)
///  2. a card has a setup step waiting → that card's action (first such card)
///  3. a ready property → "New guest link" on top
///  4. otherwise (only processing cards) → the Add Property tile
/// No properties at all: none here; the welcome screen's own button is gold.
/// [needsYou]: property id → a guest there needs the host.
GoldPick pickGold(
    List<Map<String, dynamic>> properties, Map<String, bool> needsYou) {
  if (properties.isEmpty) return const GoldPick(GoldKind.none);
  if (properties.any((p) => needsYou[p['id']] == true)) {
    return const GoldPick(GoldKind.none);
  }
  for (final p in properties) {
    if (hasSetupStep(propertyPhase(p))) {
      return GoldPick(GoldKind.cardAction, p['id'] as String?);
    }
  }
  if (properties.any(isPropertyReady)) return const GoldPick(GoldKind.newGuestLink);
  return const GoldPick(GoldKind.addProperty);
}
