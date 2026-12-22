// Plain words for why a chat needs the host. The backend stores a short code
// in conversations.escalation_reason (gemini_messenger.py's reason list,
// guardrails.py, routers/messages.py); the host should never read the code.
// Emergencies (emergency_*) get the red alert style, everything else amber.

import '../l10n/app_localizations.dart';

bool isEmergencyReason(String? code) => code?.startsWith('emergency_') == true;

/// One short sentence for the Open issue box, always in plain words. A known
/// code -> its sentence; a real sentence (the walkthrough demo) -> as is;
/// anything else (an unknown code, a word with underscores, nothing) -> a
/// generic line. A raw code never reaches the host.
String escalationWords(String? code, AppLocalizations l10n) {
  final c = code?.trim() ?? '';
  final known = switch (c) {
    'emergency_reported' => l10n.r5IssueEmergency,
    'emergency_fire' => l10n.r5IssueFire,
    'financial_request' => l10n.r5IssueMoney,
    'essential_amenity_broken_ac' => l10n.r5IssueAc,
    'guest_hostility' => l10n.r5IssueUpset,
    'out_of_scope_request' => l10n.r5IssueOutOfScope,
    'host_approval_required_early_checkin' => l10n.r5IssueEarlyCheckin,
    'information_not_in_database' || 'unknown_question' => l10n.r5IssueUnknown,
    'conflicting_information_in_database' => l10n.r5IssueConflicting,
    'media_needs_host_review' => l10n.r5IssueMedia,
    'stay_ended' => l10n.r5IssueStayEnded,
    _ => null,
  };
  if (known != null) return known;
  if (c.startsWith('emergency')) return l10n.r5IssueEmergency;
  final sentence = c.contains(' ') && !c.contains('_');
  return sentence ? c : l10n.r5IssueGeneric;
}
