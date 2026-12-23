import 'package:flutter/services.dart';

/// Keeps a field's text as it is while something is being saved. Used instead of
/// `enabled:` / `readOnly:`: on the web, switching those on a field in use can
/// ask Flutter to update a page field that no longer exists, and it crashes.
final holdText = TextInputFormatter.withFunction((before, _) => before);
