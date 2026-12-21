import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;
import 'api_client.dart';

/// The browser itself rejected `pushManager.subscribe` (nothing reached our
/// server). [isBrave]: the browser is Brave, whose fix is a setting.
class PushSubscribeBlocked implements Exception {
  final bool isBrave;
  const PushSubscribeBlocked({required this.isBrave});
}

/// Browser notifications, two kinds:
///  * the in-tab alert (dashboard open): click focuses the tab and runs the
///    caller's callback (typically opens ChatLiveDialog);
///  * web push ("phone alerts"): `web/push_sw.js` receives alerts from the server
///    even with the app and Chrome closed. It is registered at scope `/push/`
///    only, so it never takes over the app's pages or Flutter's own worker.
class PushNotificationService {
  static String _cachedState = 'default';
  static final Map<String, VoidCallback> _callbackRegistry = {};
  static int _idCounter = 0;

  static bool get isSupported {
    try {
      return globalContext.has('Notification');
    } catch (_) {
      return false;
    }
  }

  static String get permissionState {
    if (!isSupported) return 'denied';
    try {
      return web.Notification.permission;
    } catch (_) {
      return _cachedState;
    }
  }

  static Future<void> requestPermission() async {
    if (!isSupported) return;
    final current = permissionState;
    if (current == 'granted' || current == 'denied') {
      _cachedState = current;
      return;
    }
    try {
      final result = await web.Notification.requestPermission().toDart;
      _cachedState = result.toDart;
    } catch (_) {
      // ignore — leaves _cachedState unchanged
    }
  }

  static const _pushScope = '/push/';
  // localStorage: the host (user id) this browser's subscription belongs to.
  static const _ownerKey = 'push_owner';
  static bool _enabling = false;

  /// False on browsers without web push (e.g. iPhone Safari until the app is
  /// added to the Home Screen).
  static bool get isPushSupported {
    try {
      return isSupported &&
          web.window.navigator.has('serviceWorker') &&
          globalContext.has('PushManager');
    } catch (_) {
      return false;
    }
  }

  static String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  /// This browser's push subscription on our worker, or null.
  static Future<web.PushSubscription?> _subscription() async {
    if (!isPushSupported) return null;
    final reg = await web.window.navigator.serviceWorker
        .getRegistration(_pushScope)
        .toDart;
    // getRegistration answers with whatever covers /push/, a root worker too.
    if (reg == null || !reg.scope.endsWith(_pushScope)) return null;
    return reg.pushManager.getSubscription().toDart;
  }

  /// Phone alerts are on for this device.
  static Future<bool> isPushOn() async {
    if (permissionState != 'granted') return false;
    try {
      return await _subscription() != null;
    } catch (_) {
      return false;
    }
  }

  /// Subscribes this device and saves it on the server. Notification permission
  /// must already be granted. Returns only when the server sent its test alert;
  /// anything else leaves the device off and throws.
  static Future<void> enablePush() {
    // Until confirmed the new subscription has no owner: _enabling keeps
    // dropOtherHostsPush from removing it halfway.
    _enabling = true;
    return _subscribeAndSave().whenComplete(() => _enabling = false);
  }

  static Future<void> _subscribeAndSave() async {
    final owner = Supabase.instance.client.auth.currentUser?.id;
    final key = (await ApiClient.getJson('/api/push/public-key',
        timeout: const Duration(seconds: 15)))['public_key'] as String;
    final reg = await web.window.navigator.serviceWorker
        .register(
            '/push_sw.js'.toJS, web.RegistrationOptions(scope: _pushScope))
        .toDart;
    // navigator.serviceWorker.ready only covers the page's own scope, so wait
    // for this registration's worker ourselves. Up to 15 s: a phone can take
    // longer than 5 s, and subscribing without an active worker fails.
    for (var i = 0; i < 150 && reg.active == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    // Decoded before the try below: a bad key from our server is a plain
    // failure, not the browser refusing.
    final options = web.PushSubscriptionOptionsInit(
      userVisibleOnly: true,
      applicationServerKey: base64Url.decode(base64Url.normalize(key)).toJS,
    );
    final sub = await _browserSubscribe(reg, options);
    try {
      if (!await _save(sub)) throw StateError('The test alert was not sent.');
      if (owner != null) web.window.localStorage.setItem(_ownerKey, owner);
    } catch (_) {
      await disablePush();
      rethrow;
    }
  }

  /// The browser's own push sign-up. When it refuses, a sign-up this browser
  /// still holds (e.g. made with an earlier key) is dropped and it is asked once
  /// more. A second refusal is reported with the browser's own reason (Chrome
  /// on a phone refused with permission granted, cause unknown, 2026-12-21)
  /// and thrown as [PushSubscribeBlocked].
  static Future<web.PushSubscription> _browserSubscribe(
      web.ServiceWorkerRegistration reg,
      web.PushSubscriptionOptionsInit options) async {
    try {
      return await reg.pushManager.subscribe(options).toDart;
    } catch (first) {
      try {
        final old = await reg.pushManager.getSubscription().toDart;
        if (old != null) await old.unsubscribe().toDart;
        return await reg.pushManager.subscribe(options).toDart;
      } catch (second) {
        final agent = web.window.navigator.userAgent;
        unawaited(Sentry.captureMessage(
          'push subscribe refused: $first | retry: $second | '
          'worker active: ${reg.active != null} | '
          '${agent.length > 200 ? agent.substring(0, 200) : agent}',
          level: SentryLevel.warning,
        ).then((_) {}, onError: (_) {}));
        // Brave refuses while "Use Google services for push messaging" is
        // off. Its user agent looks like Chrome's, so ask for navigator.brave.
        throw PushSubscribeBlocked(isBrave: web.window.navigator.has('brave'));
      }
    }
  }

  /// Saves this device again, which makes the server send a test alert. A "not
  /// sent" answer turns the device off (not confirmed) and returns false; a
  /// request that got no answer throws and leaves the device as it was.
  static Future<bool> sendTestAlert() async {
    final sub = await _subscription();
    final sent = sub != null && await _save(sub);
    if (!sent) await disablePush();
    return sent;
  }

  /// True when the server stored the subscription AND its test alert went out.
  static Future<bool> _save(web.PushSubscription sub) async {
    final keys = sub.toJSON().keys;
    String? key(String name) => keys.getProperty<JSString?>(name.toJS)?.toDart;
    final agent = web.window.navigator.userAgent;
    final res = await ApiClient.postJson(
      '/api/push/subscribe',
      {
        'endpoint': sub.endpoint,
        'keys': {'p256dh': key('p256dh'), 'auth': key('auth')},
        'user_agent': agent.length > 300 ? agent.substring(0, 300) : agent,
      },
      bearer: _token,
      timeout: const Duration(seconds: 20),
    );
    return res['test_sent'] == true;
  }

  /// Turns phone alerts off for this device only. Never throws. The browser goes
  /// first, so the device stops even if the server can't be reached (the server
  /// drops dead subscriptions on its next send).
  static Future<void> disablePush() async {
    web.PushSubscription? sub;
    try {
      sub = await _subscription();
      web.window.localStorage.removeItem(_ownerKey);
    } catch (_) {}
    if (sub == null) return;
    final bearer = _token;
    try {
      await sub.unsubscribe().toDart;
    } catch (_) {}
    try {
      await ApiClient.postJson(
          '/api/push/unsubscribe', {'endpoint': sub.endpoint},
          bearer: bearer, timeout: const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Run whenever a host is signed in (app start, sign-in), never awaited. A
  /// subscription another host left on this browser (their session ended without
  /// a sign-out) is dropped: their alerts stop here and the switch reads Off.
  static Future<void> dropOtherHostsPush() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      if (await _subscription() == null) return;
      if (_enabling || web.window.localStorage.getItem(_ownerKey) == uid) {
        return;
      }
    } catch (_) {
      return;
    }
    await disablePush();
  }

  /// Call before signing out (not on the inactivity timeout): this device must
  /// stop getting guest alerts. Capped, so it can never block or break sign-out.
  static Future<void> disablePushForSignOut() =>
      disablePush().timeout(const Duration(seconds: 3), onTimeout: () {});

  static void showEscalationAlert({
    required String propertyName,
    required String bookingId,
    required String? reason,
    required bool isEmergency,
    required VoidCallback onTap,
  }) {
    if (!isSupported || permissionState != 'granted') return;

    final title = isEmergency
        ? '🚨 Larium Alert — $propertyName'
        : 'Larium Alert — $propertyName';
    final body = isEmergency
        ? 'Emergency: ${reason ?? bookingId}'
        : 'Guest needs attention: ${reason ?? bookingId}';

    try {
      final options = web.NotificationOptions(
        body: body,
        icon: '/icons/Icon-192.png',
      );
      final notification = web.Notification(title, options);

      final id = '${++_idCounter}-${DateTime.now().millisecondsSinceEpoch}';
      _callbackRegistry[id] = onTap;

      notification.onclick = ((web.Event _) {
        try {
          web.window.focus();
        } catch (_) {}
        final cb = _callbackRegistry.remove(id);
        try {
          notification.close();
        } catch (_) {}
        cb?.call();
      }).toJS;

      Timer(const Duration(seconds: 30), () {
        _callbackRegistry.remove(id);
      });
    } catch (_) {
      // ignore — never let a notification failure bubble into the dashboard
    }
  }
}
