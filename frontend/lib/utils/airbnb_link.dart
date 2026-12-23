// The one check of a pasted Airbnb link, before training and in "Fix link".
// Refuses only what is clearly wrong; anything unclear passes to the scraper.

enum LinkIssue { notAirbnb, notListing }

// airbnb.com, airbnb.mx, airbnb.com.co, airbnb.co.uk, airbnb.cat (with any
// subdomain) and the abnb.me share links. "airbnb.com-broken-link" is none.
final _airbnbHost = RegExp(
    r'^([a-z0-9-]+\.)*(airbnb\.(com|cat|[a-z]{2}|com\.[a-z]{2}|co\.[a-z]{2})|abnb\.me)$');

const _notListings = {
  '',
  's',
  'hosting',
  'users',
  'wishlists',
  'trips',
  'help',
  'login',
};

/// The link with `https://` added, or why it can't be used. Share text ("Look at
/// this place https://…") is reduced to its link. Empty input has neither.
({String? url, LinkIssue? issue}) checkAirbnbLink(String raw) {
  final words = raw.trim().split(RegExp(r'\s+'));
  var text = words.firstWhere(
      (w) => w.contains('airbnb.') || w.contains('abnb.me'),
      orElse: () => words.first);
  if (text.isEmpty) return (url: null, issue: null);
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      !_airbnbHost.hasMatch(uri.host.toLowerCase())) {
    return (url: null, issue: LinkIssue.notAirbnb);
  }
  final first = uri.pathSegments.isEmpty ? '' : uri.pathSegments.first;
  return _notListings.contains(first.toLowerCase())
      ? (url: null, issue: LinkIssue.notListing)
      : (url: text, issue: null);
}
