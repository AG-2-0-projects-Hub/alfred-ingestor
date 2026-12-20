// Plain words for why a chat needs the host. The backend stores a short code
// in conversations.escalation_reason (gemini_messenger.py's reason list,
// guardrails.py, routers/messages.py); the host should never read the code.
// Emergencies (emergency_*) get the red alert style, everything else amber.

const _words = <String, String>{
  'emergency_reported': 'The guest reported an emergency',
  'emergency_fire': 'The guest reported a fire',
  'financial_request': 'The guest asked about money',
  'essential_amenity_broken_ac': 'Something essential is broken (A/C)',
  'guest_hostility': 'The guest sounds upset',
  'out_of_scope_request': "Sebastian couldn't help with that request",
  'host_approval_required_early_checkin':
      'The guest asked for something that needs your OK (early check-in)',
  'information_not_in_database': "Sebastian didn't know the answer",
  'unknown_question': "Sebastian didn't know the answer",
  'conflicting_information_in_database':
      'Sebastian found conflicting information',
  'media_needs_host_review': 'The guest sent something for you to look at',
  'stay_ended': 'The guest wrote after their stay ended',
};

bool isEmergencyReason(String? code) => code?.startsWith('emergency_') == true;

const _generic = 'Sebastian needs you to look at this chat';

/// One short sentence for the Open issue box, always in plain words. A known
/// code -> its sentence; a real sentence (the walkthrough demo) -> as is;
/// anything else (an unknown code, a word with underscores, nothing) -> a
/// generic line. A raw code never reaches the host.
String escalationWords(String? code) {
  final c = code?.trim() ?? '';
  final known = _words[c];
  if (known != null) return known;
  if (c.startsWith('emergency')) return 'The guest reported an emergency';
  final sentence = c.contains(' ') && !c.contains('_');
  return sentence ? c : _generic;
}
