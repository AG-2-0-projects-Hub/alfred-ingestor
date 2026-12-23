import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'l10n/app_localizations.dart';
import 'screens/auth_screen.dart';
import 'screens/app_shell.dart';
import 'screens/add_property_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/chat_live_screen.dart';
import 'screens/reset_password_screen.dart';
import 'services/locale_controller.dart';
import 'services/push_notification_service.dart';
import 'theme/app_theme.dart';
import 'widgets/keyboard_guard.dart';
import 'widgets/reduced_motion.dart';
import 'theme/theme_controller.dart';
import 'widgets/inactivity_wrapper.dart';

/// Everything in `.env` is compiled into the web bundle and served publicly at
/// /assets/.env — so the ONLY Supabase key that may ever appear there is the
/// anon key, which is designed to be public and constrained by RLS.
///
/// On 2026-07-13 the prod Vercel project had the **service_role** key pasted
/// into SUPABASE_ANON_KEY. That key bypasses RLS and can read, delete or
/// rewrite any table and reset any user's password — and the live site was
/// handing it to every visitor. This refuses to boot rather than ever ship that
/// again: a misconfigured deploy must fail loudly, not silently expose the DB.
void _assertNotAServiceRoleKey(String key) {
  // New-style keys announce themselves by prefix. `sb_secret_` is the
  // service-role successor and must never reach a browser. (Checked before the
  // JWT branch below: a secret key is not a JWT, so decoding alone misses it —
  // which is exactly how one briefly reached a public deploy on 2026-07-13.)
  if (key.startsWith('sb_secret_')) {
    throw StateError('SUPABASE_ANON_KEY is an sb_secret_ key. Refusing to start '
        '— the web bundle is public; use the sb_publishable_ key.');
  }
  if (key.startsWith('sb_publishable_')) return;

  try {
    final parts = key.split('.');
    if (parts.length != 3) return; // not a JWT and not a known prefix
    var payload = parts[1].replaceAll('-', '+').replaceAll('_', '/');
    payload = payload.padRight((payload.length + 3) ~/ 4 * 4, '=');
    final role = (jsonDecode(utf8.decode(base64.decode(payload)))
        as Map<String, dynamic>)['role'];
    if (role == 'anon') return;

    throw StateError('SUPABASE_ANON_KEY must be the anon/publishable key, '
        'got role="$role". Refusing to start.');
  } on FormatException {
    return; // unparseable: leave it to Supabase to reject
  }
}

/// True when the app was opened from the "confirm your email" link.
///
/// Supabase's confirmation link signs the visitor straight in. That means anyone
/// who gets hold of the email — a shared inbox, a forwarded message — lands in
/// the host's dashboard without ever knowing the password. So we detect it, drop
/// the session, and make them sign in properly.
///
/// There are TWO link shapes and we have to catch both:
///   • Implicit flow — tokens in the URL FRAGMENT: `#access_token=…&type=signup`.
///   • PKCE flow — a single-use code in the QUERY: `/?code=<uuid>`.
/// The first fix only handled the fragment; prod turned out to send the PKCE
/// shape, so the link still dropped you into the dashboard. This app has no
/// social OAuth, so a bare `?code=` can only be a confirmation link.
///
/// A password-reset link is deliberately EXCLUDED here (see
/// `_openedFromPasswordRecovery` below) — that flow must NOT be signed out,
/// it needs the session alive to let the user set a new password. The reset
/// email's link is a PKCE `?code=` too (same shape as confirmation), so it
/// carries an extra `flow=recovery` marker — added by this app itself via
/// `resetPasswordForEmail`'s `redirectTo` argument, not the email template
/// (Supabase's default, unconfigurable-without-custom-SMTP template still
/// works: `redirectTo`'s own query params ride along with whatever `code` it
/// appends, confirmed against GoTrue's `prepPKCERedirectURL`) — to tell the
/// two apart, since a bare `code=` alone is ambiguous between them.
///
/// Captured BEFORE Supabase.initialize, which consumes both.
bool _openedFromEmailConfirmation = false;

/// The sign-in page still has to say that the e-mail is confirmed.
bool _sayConfirmed = false;

/// True when the URL carries the `flow=recovery` marker this app adds to its
/// own password-reset links (see above). Checked in `_IngestorAppState.
/// initState()` once a session is confirmed to exist post-init, to route to
/// ResetPasswordScreen instead of tearing the session down.
bool _openedFromPasswordRecovery = false;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final launchUri = Uri.base;
  final q = launchUri.queryParameters;
  _openedFromPasswordRecovery = q['flow'] == 'recovery';

  _openedFromEmailConfirmation =
      launchUri.fragment.contains('type=signup') ||
          launchUri.fragment.contains('type=email_change') ||
          q.containsKey('confirmed') ||
          (q.containsKey('code') && !_openedFromPasswordRecovery) || // PKCE confirmation code
          q.containsKey('token_hash');   // older verify-OTP links
  _sayConfirmed = _openedFromEmailConfirmation;

  // Boot-time config is validated below and, on failure, this function
  // renders a legible error screen instead of letting an uncaught exception
  // (a bad/missing env var, or the deliberate StateError in
  // _assertNotAServiceRoleKey) propagate to a blank white tab. The fail-loud
  // *intent* is unchanged — a misconfigured deploy still never reaches
  // runApp(const IngestorApp()) — only the rendered behavior differs: hosts
  // and guests see "couldn't start" instead of nothing, while the real error
  // is still logged loudly to the console for debugging.
  try {
    await dotenv.load(fileName: '.env');

    final anonKey = dotenv.env['SUPABASE_ANON_KEY'];
    final supabaseUrl = dotenv.env['SUPABASE_URL'];
    if (anonKey == null || anonKey.isEmpty) {
      throw StateError('SUPABASE_ANON_KEY is missing or empty.');
    }
    if (supabaseUrl == null || supabaseUrl.isEmpty) {
      throw StateError('SUPABASE_URL is missing or empty.');
    }
    _assertNotAServiceRoleKey(anonKey);

    await Supabase.initialize(
      url: supabaseUrl,
      anonKey: anonKey,
    );

    await themeController.load();
    await localeController.load(guest: launchUri.path == '/chat');
  } catch (e, st) {
    // ignore: avoid_print
    print('Larium failed to start: $e\n$st');
    runApp(_BootFailureApp(error: e));
    return;
  }

  // Crash/error visibility. Empty SENTRY_DSN means Sentry is off (local dev
  // default) -- the Dart SDK no-ops safely on an empty dsn, same convention
  // as the backend/scraper's `if dsn:` gate.
  await SentryFlutter.init(
    (options) {
      options.dsn = dotenv.env['SENTRY_DSN'] ?? '';
      options.environment = dotenv.env['ENVIRONMENT'] ?? 'local';
      // A live-update channel that lost its connection reconnects by itself, and
      // the screens also poll: every dropped Wi-Fi would e-mail us otherwise.
      options.beforeSend = (event, hint) =>
          event.throwable is RealtimeSubscribeException ? null : event;
    },
    appRunner: () => runApp(const IngestorApp()),
  );
}

/// Rendered in place of the real app when boot-time config validation fails
/// (see the try/catch in `main()` above). Deliberately has no dependency on
/// Supabase/theme/anything else that might itself be broken.
class _BootFailureApp extends StatelessWidget {
  final Object error;
  const _BootFailureApp({required this.error});

  // By hand: the app's own texts may be what failed to load.
  static bool get _es =>
      WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'es';

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: AppTheme.nightArt.first,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('🤖', style: TextStyle(fontSize: 40)),
                const SizedBox(height: 16),
                Text(
                  _es ? 'Larium no pudo abrir' : "Larium couldn't start",
                  style: const TextStyle(
                      color: AppTheme.onHeroArt,
                      fontSize: 18,
                      fontWeight: FontWeight.w600),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  _es
                      ? 'Inténtalo de nuevo en un momento.'
                      : 'Please try again in a moment.',
                  style: const TextStyle(color: AppTheme.onHeroArt, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class IngestorApp extends StatefulWidget {
  const IngestorApp({super.key});

  @override
  State<IngestorApp> createState() => _IngestorAppState();
}

class _IngestorAppState extends State<IngestorApp> {
  StreamSubscription<AuthState>? _authSub;

  /// Set once we've torn down the session that the confirmation link created,
  /// so the sign-in screen can say "email confirmed" and we don't loop.
  bool _confirmedNeedsSignIn = false;

  /// True once a password-recovery link's PKCE code was already exchanged for
  /// a real session during Supabase.initialize — same timing as the
  /// confirmation-link check below, since it's the same underlying exchange
  /// mechanism, just with a `flow=recovery` marker riding alongside `code=`.
  /// Routes straight to ResetPasswordScreen instead of tearing the session down.
  bool _recoverySessionReady = false;

  /// True when a recovery link's code was present but no session resulted
  /// (expired or already used). Routes to sign-in with an explanatory banner.
  bool _recoveryLinkInvalid = false;

  @override
  void initState() {
    super.initState();

    if (_openedFromPasswordRecovery) {
      if (Supabase.instance.client.auth.currentSession != null) {
        _recoverySessionReady = true;
      } else {
        _recoveryLinkInvalid = true;
      }
    }

    // The PKCE code is exchanged DURING Supabase.initialize, so a session may
    // already exist right now — before any listener could fire. Catch that case
    // directly; the listener below catches the implicit flow, where the session
    // is restored a beat later.
    if (_openedFromEmailConfirmation &&
        Supabase.instance.client.auth.currentSession != null) {
      _tearDownConfirmationSession();
    }

    _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((data) async {
      if (data.session != null &&
          _openedFromEmailConfirmation &&
          !_confirmedNeedsSignIn) {
        await _tearDownConfirmationSession();
        return;
      }
      if (data.session != null) _sayConfirmed = false; // signed in for real
      // Covers app start (initialSession) and sign-in. Not awaited: signing in
      // never waits on it.
      if (data.session != null) {
        unawaited(PushNotificationService.dropOtherHostsPush());
        // The host's saved language (guest chat ignores this). Here, not on the
        // dashboard: the alert link opens a conversation without it.
        unawaited(localeController.syncHost(data.session!.user.id));
      } else {
        localeController.signedOut();
      }
      if (mounted) setState(() {});
      // An expired e-mail link or no connection: the screens already say so.
      // Without this it counts as a crash.
    }, onError: (Object _) {});
  }

  bool _tearingDown = false;

  /// Sign out the session the confirmation link created and flip to sign-in.
  /// Guarded so the two entry points (initState + the auth listener) don't both
  /// fire it.
  Future<void> _tearDownConfirmationSession() async {
    if (_tearingDown) return;
    _tearingDown = true;
    await PushNotificationService.disablePushForSignOut();
    await Supabase.instance.client.auth.signOut();
    if (mounted) setState(() => _confirmedNeedsSignIn = true);
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uri = Uri.base;
    final path = uri.path;
    final params = uri.queryParameters;

    // Public chat route — no auth required, no inactivity timer. A /chat link
    // with the booking cut off is a broken guest link, not the host sign-in.
    if (path == '/chat') {
      return _app(ChatScreen(bookingId: params['booking'] ?? ''),
          guest: true);
    }
    if (path == '/chat-live' && params.containsKey('booking')) {
      final live = ChatLiveScreen(
        bookingId: params['booking']!,
        propertyId: params['property'] ?? '',
      );
      // The escalation alert links here. Not signed in -> sign in first and come
      // straight back to this conversation (not the dashboard).
      if (Supabase.instance.client.auth.currentSession == null) {
        return _app(AuthScreen(returnTo: live));
      }
      return _app(live);
    }

    // Password-recovery link: a valid recovery session is already established
    // (see main()) — go straight to setting a new password, never through
    // sign-in.
    if (_recoverySessionReady) {
      return _app(const ResetPasswordScreen());
    }
    if (_recoveryLinkInvalid) {
      return _app(const AuthScreen(recoveryLinkExpired: true));
    }

    // Arriving from the confirmation link must never drop you straight into the
    // dashboard — sign in with the password like anyone else.
    if (_openedFromEmailConfirmation) {
      return _app(AuthScreen(justConfirmed: _confirmedNeedsSignIn));
    }

    final session = Supabase.instance.client.auth.currentSession;
    if (session != null) {
      return _app(const AppShell());
    }
    return _app(const AuthScreen());
  }

  final _navigatorKey = GlobalKey<NavigatorState>();

  Widget _app(Widget home, {bool guest = false}) {
    return AnimatedBuilder(
      animation: Listenable.merge([themeController, localeController]),
      builder: (context, _) {
        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'Larium',
          locale: localeController.locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.daylightTheme,
          darkTheme: AppTheme.midnightTheme,
          themeMode: themeController.mode,
          home: _AuthWatcher(child: home),
          routes: {
            '/auth': (_) => const AuthScreen(),
            '/dashboard': (_) => const AppShell(),
            '/add-property': (_) => const AddPropertyScreen(),
          },
          builder: (context, child) {
            // Was an abrupt full-screen color snap on toggle — MaterialApp
            // swaps theme/darkTheme instantly with no transition of its own.
            // AnimatedTheme cross-fades it (AppPalette.lerp already exists for
            // the custom tokens, so this covers those too, not just the base
            // ColorScheme).
            final themed = AnimatedTheme(
              duration: const Duration(milliseconds: 300),
              curve: AppTheme.standardEasing,
              data: Theme.of(context),
              child: child!,
            );
            // The idle sign-out sits above the Navigator so it covers every
            // page and dialog, however the host got there. Guests never time out.
            return ReducedMotion(
              child: KeyboardGuard(
                child: guest
                    ? themed
                    : InactivityWrapper(
                        navigatorKey: _navigatorKey, child: themed),
              ),
            );
          },
        );
      },
    );
  }
}

class _AuthWatcher extends StatefulWidget {
  final Widget child;
  const _AuthWatcher({required this.child});

  @override
  State<_AuthWatcher> createState() => _AuthWatcherState();
}

class _AuthWatcherState extends State<_AuthWatcher> {
  late final Stream<AuthState> _authStream;

  @override
  void initState() {
    super.initState();
    _authStream = Supabase.instance.client.auth.onAuthStateChange;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: _authStream,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          final event = snapshot.data!.event;
          if (event == AuthChangeEvent.signedOut) {
            // The first sign-out after a confirmation link is ours: this page
            // replaces the one that says the e-mail is confirmed.
            final confirmed = _sayConfirmed;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(
                    builder: (_) => AuthScreen(justConfirmed: confirmed)),
                (_) => false,
              );
            });
          }
        }
        return widget.child;
      },
    );
  }
}
