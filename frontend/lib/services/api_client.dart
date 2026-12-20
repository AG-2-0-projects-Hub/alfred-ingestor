import 'dart:async';
import 'dart:convert';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

/// Typed exception hierarchy for HTTP failures. Each variant carries a
/// user-facing message so screens can render specific guidance instead of a
/// generic "Failed to fetch" string.
sealed class ApiException implements Exception {
  final String userMessage;
  final bool retry;
  const ApiException(this.userMessage, {this.retry = false});
  @override
  String toString() => '$runtimeType: $userMessage';
}

class ConfigurationException extends ApiException {
  const ConfigurationException(super.msg);
}

class RequestTimeoutException extends ApiException {
  const RequestTimeoutException()
      : super('Larium took longer than usual to respond. Tap retry.',
            retry: true);
}

class ServerException extends ApiException {
  final int statusCode;
  const ServerException(this.statusCode, super.msg, {super.retry});
}

class NotFoundException extends ApiException {
  const NotFoundException(super.msg);
}

class NetworkException extends ApiException {
  const NetworkException()
      : super("Can't reach Larium. Check your connection and try again.",
            retry: true);
}

/// 410 Gone — the booking's property has been removed by the host, so this
/// conversation is permanently closed. Screens render a terminal state rather
/// than offering a retry.
class ConversationClosedException extends ApiException {
  const ConversationClosedException(super.msg);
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

    if (r.statusCode == 404) {
      throw NotFoundException(
        (bodyJson['detail'] is String)
            ? bodyJson['detail'] as String
            : 'Not found.',
      );
    }
    if (r.statusCode == 410) {
      // Property soft-deleted — the conversation is permanently closed.
      throw ConversationClosedException(
        (bodyJson['detail'] is String)
            ? bodyJson['detail'] as String
            : 'This conversation is no longer available.',
      );
    }
    if (r.statusCode == 504) {
      // Our backend's structured gemini_timeout response.
      throw const RequestTimeoutException();
    }
    if (r.statusCode >= 500) {
      // 5xx is treated as retryable by default; the backend can opt out by
      // returning detail.retry == false explicitly.
      final detail = bodyJson['detail'];
      final retry = detail is Map ? detail['retry'] != false : true;
      throw ServerException(
        r.statusCode,
        'Larium hit a temporary issue. Tap retry.',
        retry: retry,
      );
    }
    // Host-auth failures (backend routes that require the host's session):
    // say what to do instead of "Request failed (401)".
    if (r.statusCode == 401) {
      throw ServerException(
          401, 'Your session expired. Reload the page and sign in again.');
    }
    if (r.statusCode == 403) {
      throw ServerException(403, "You don't have access to this.");
    }
    // 422 with a plain-text reason from the backend (e.g. the stay-date checks):
    // show it as written.
    if (r.statusCode == 422 && bodyJson['detail'] is String) {
      throw ServerException(422, bodyJson['detail'] as String);
    }
    // 4xx other than 404 — usually a client bug, no retry.
    throw ServerException(r.statusCode, 'Request failed (${r.statusCode}).');
  }
}
