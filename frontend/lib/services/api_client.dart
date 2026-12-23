import 'dart:async';
import 'dart:convert';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import '../l10n/app_localizations.dart';
import 'locale_controller.dart';

/// Typed exception hierarchy for HTTP failures. Each one can say what happened
/// in the app's language; the server's own words are never shown.
sealed class ApiException implements Exception {
  /// What the server said, for logs.
  final String detail;
  final bool retry;
  const ApiException(this.detail, {this.retry = false});

  String _say(AppLocalizations l10n);
  String get userMessage =>
      _say(lookupAppLocalizations(localeController.locale));

  @override
  String toString() => '$runtimeType: $detail';
}

class ConfigurationException extends ApiException {
  const ConfigurationException(super.detail);
  @override
  String _say(AppLocalizations l10n) => l10n.apiFailed;
}

class RequestTimeoutException extends ApiException {
  const RequestTimeoutException() : super('timeout', retry: true);
  @override
  String _say(AppLocalizations l10n) => l10n.apiSlow;
}

/// The reasons the backend gives that a host can act on (routers/ingest.py,
/// routers/messages.py, services/stay.py). Any other text stays generic.
final Map<String, String Function(AppLocalizations)> _reasons = {
  'link_taken': (l) => l.apiLinkTaken,
  'Ingestion already in progress': (l) => l.apiStillTraining,
  "This property hasn't finished training": (l) => l.apiNotTrained,
  'Enter times as HH:MM': (l) => l.apiStayTime,
  'Enter valid dates': (l) => l.apiStayDates,
  "Check-out can't be before": (l) => l.apiStayOrder,
  'Check-out is more than a year': (l) => l.apiStayFar,
};

class ServerException extends ApiException {
  final int statusCode;
  const ServerException(this.statusCode, super.detail, {super.retry});
  @override
  String _say(AppLocalizations l10n) {
    for (final MapEntry(key: start, value: say) in _reasons.entries) {
      if (detail.startsWith(start)) return say(l10n);
    }
    return switch (statusCode) {
      401 => l10n.r7ErrorSession,
      403 => l10n.apiNoAccess,
      429 => l10n.apiTooMany,
      >= 500 => l10n.apiTemporary,
      _ => l10n.apiFailed,
    };
  }
}

class NotFoundException extends ApiException {
  const NotFoundException(super.detail);
  @override
  String _say(AppLocalizations l10n) => l10n.apiNotFound;
}

class NetworkException extends ApiException {
  const NetworkException() : super('unreachable', retry: true);
  @override
  String _say(AppLocalizations l10n) => l10n.apiOffline;
}

/// 410 Gone — the booking's property has been removed by the host, so this
/// conversation is permanently closed. Screens render a terminal state rather
/// than offering a retry.
class ConversationClosedException extends ApiException {
  const ConversationClosedException(super.detail);
  @override
  String _say(AppLocalizations l10n) => l10n.apiClosed;
}

/// Thin wrapper around `http` that centralises [BACKEND_URL] resolution,
/// timeouts, a single retry on transient browser-level fetch failures, and
/// mapping of raw errors to [ApiException] subclasses.
class ApiClient {
  ApiClient._();

  static String get backendUrl {
    final url = dotenv.env['BACKEND_URL'];
    if (url == null || url.isEmpty) {
      throw const ConfigurationException(
          'BACKEND_URL is not configured. The app cannot reach the server.');
    }
    return url;
  }

  static Uri _uri(String path) =>
      Uri.parse('$backendUrl${path.startsWith('/') ? path : '/$path'}');

  /// POST JSON to [path]. Returns the parsed JSON body on 2xx; throws an
  /// [ApiException] otherwise.
  ///
  /// [retryOnDrop]: false for a call that must not run twice (a dropped
  /// connection can mean the server already saved it).
  static Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body, {
    String? bearer,
    Duration timeout = const Duration(seconds: 60),
    bool retryOnDrop = true,
  }) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (bearer != null) headers['Authorization'] = 'Bearer $bearer';
    final encoded = jsonEncode(body);

    Future<http.Response> doRequest() => http
        .post(_uri(path), headers: headers, body: encoded)
        .timeout(timeout);

    http.Response response;
    try {
      response = await doRequest();
    } on TimeoutException {
      throw const RequestTimeoutException();
    } on http.ClientException {
      if (!retryOnDrop) throw const NetworkException();
      // Browser-level fetch failure — could be a transient blip. Retry once.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      try {
        response = await doRequest();
      } on TimeoutException {
        throw const RequestTimeoutException();
      } on http.ClientException {
        throw const NetworkException();
      }
    }

    return _decode(response);
  }

  /// GET [path]. Same contract as [postJson] (parsed JSON on 2xx, an
  /// [ApiException] otherwise; one retry on a transient fetch failure).
  /// Takes a chat off the active lists. The messages are kept, and the chat
  /// returns if the guest writes again.
  static Future<void> archiveConversation(String conversationId,
          {String? bearer}) =>
      postJson('/api/conversations/archive',
          {'conversation_id': conversationId},
          bearer: bearer);

  static Future<Map<String, dynamic>> getJson(
    String path, {
    String? bearer,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final headers = <String, String>{};
    if (bearer != null) headers['Authorization'] = 'Bearer $bearer';

    Future<http.Response> doRequest() =>
        http.get(_uri(path), headers: headers).timeout(timeout);

    http.Response response;
    try {
      response = await doRequest();
    } on TimeoutException {
      throw const RequestTimeoutException();
    } on http.ClientException {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      try {
        response = await doRequest();
      } on TimeoutException {
        throw const RequestTimeoutException();
      } on http.ClientException {
        throw const NetworkException();
      }
    }
    return _decode(response);
  }

  static Map<String, dynamic> _decode(http.Response r) {
    final ct = (r.headers['content-type'] ?? '').toLowerCase();
    Map<String, dynamic> bodyJson = const {};
    if (ct.contains('application/json') && r.body.isNotEmpty) {
      try {
        final parsed = jsonDecode(r.body);
        if (parsed is Map<String, dynamic>) bodyJson = parsed;
      } catch (_) {
        // fall through — leave bodyJson empty
      }
    }

    if (r.statusCode >= 200 && r.statusCode < 300) return bodyJson;

    final detail = bodyJson['detail'];
    final said = detail is String ? detail : 'HTTP ${r.statusCode}';
    if (r.statusCode == 404) throw NotFoundException(said);
    // Property soft-deleted — the conversation is permanently closed.
    if (r.statusCode == 410) throw ConversationClosedException(said);
    // Our backend's structured gemini_timeout response.
    if (r.statusCode == 504) throw const RequestTimeoutException();
    // 5xx is treated as retryable by default; the backend can opt out by
    // returning detail.retry == false explicitly. 4xx is not.
    throw ServerException(
      r.statusCode,
      said,
      retry: r.statusCode >= 500 &&
          (detail is! Map || detail['retry'] != false),
    );
  }
}
