import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../services/locale_controller.dart';
import '../screens/auth_screen.dart';
import '../services/api_client.dart';
import '../services/push_notification_service.dart';
import '../theme/app_theme.dart';

/// Device-alerts switch states. Unlike Telegram/email it is about THIS device.
/// braveBlocked / browserBlocked: the browser refused its push sign-up (the
/// switch stays usable to retry).
enum _PushState {
  off,
  asking,
  on,
  blocked,
  unsupported,
  failed,
  braveBlocked,
  browserBlocked,
}

/// Where the Brave note sends the host (a web page can't open brave:// links).
const _braveSettingsAddress = 'brave://settings/privacy';

/// Host profile menu. Shows and edits the host's display name, nickname, short
/// bio, and avatar (uploaded to the public `host_avatars` bucket). Contact email
/// and the number of registered properties are read-only context.
///
/// Backed by the owner-only `host_profiles` table (RLS: id = auth.uid()). The
/// row is upserted on save — the id defaults to auth.uid() so a first-time host
/// simply creates their row here.
class ProfileDialog extends StatefulWidget {
  /// Registered (non-deleted) property count, passed in from the dashboard so we
  /// don't re-query — it already has this list loaded.
  final int propertyCount;

  const ProfileDialog({super.key, required this.propertyCount});

  static Future<void> show(BuildContext context, {required int propertyCount}) {
    return showDialog<void>(
      context: context,
      // Was dismissible by tapping outside with no unsaved-changes guard — a
      // host who edited name/nickname/bio and tapped outside lost every edit
      // silently, with none of the affordance a labeled Cancel button gives.
      barrierDismissible: false,
      builder: (_) => ProfileDialog(propertyCount: propertyCount),
    );
  }

  @override
  State<ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<ProfileDialog> {
  final _nameController = TextEditingController();
  final _nicknameController = TextEditingController();
  final _bioController = TextEditingController();
  final _notificationEmailController = TextEditingController();
  String? _avatarUrl;
  bool _loading = true;
  bool _loadError = false;
  bool _saving = false;
  bool _uploading = false;
  bool _deleting = false;

  // Telegram "Connect" (host-escalation alerts + reply-from-Telegram).
  String? _telegramChatId; // non-null once linked
  String? _activeConversationBookingId; // non-null while a Telegram reply is locked to a guest
  String? _telegramLink; // set after generating a connect link this session
  bool _connectingTelegram = false;
  bool _disconnectingTelegram = false;
  Timer? _telegramPollTimer;
  final _tgHelpDockLink = LayerLink();
  final _telegramSectionKey = GlobalKey();

  // Email alerts (double opt-in): connected = confirmed and on; pending = a
  // confirmation link was e-mailed and is neither used nor expired. Alerts only
  // ever go to a confirmed address — the backend enforces it, this just mirrors
  // the row so the section can show the right state.
  bool _emailConnected = false;
  DateTime? _emailPendingUntil;
  bool _requestingEmail = false;
  bool _droppingEmail = false;
  Timer? _emailPollTimer;
  final _emailHelpDockLink = LayerLink();
  final _emailSectionKey = GlobalKey();

  // Phone alerts (web push). Null while checking this device.
  _PushState? _push;
  bool _pushBusy = false;
  bool _testingPush = false;
  bool? _testSent; // null = no test alert just now
  final _pushHelpDockLink = LayerLink();

  // One docked "How to use" panel at a time, shared by the Phone, Telegram and
  // Email sections; _helpOpenFor says which one it currently belongs to.
  OverlayEntry? _helpOverlay;
  String? _helpOpenFor;

  SupabaseClient get _db => Supabase.instance.client;
  String? get _uid => _db.auth.currentUser?.id;
  String get _email => _db.auth.currentUser?.email ?? '';

  @override
  void initState() {
    super.initState();
    _load();
    _loadPushState();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nicknameController.dispose();
    _bioController.dispose();
    _notificationEmailController.dispose();
    _telegramPollTimer?.cancel();
    _emailPollTimer?.cancel();
    _helpOverlay?.remove();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loadError = false);
    try {
      final row = await _db
          .from('host_profiles')
          .select('display_name, nickname, bio, avatar_url, telegram_chat_id, '
              'active_conversation_booking_id, notification_email, '
              'escalation_email_enabled, escalation_email_confirm_expires_at')
          .eq('id', _uid ?? '')
          .maybeSingle();
      // row == null here is a clean "no profile row yet" — expected for a
      // first-time host, not an error. Start blank.
      if (row != null) {
        _nameController.text = row['display_name'] as String? ?? '';
        _nicknameController.text = row['nickname'] as String? ?? '';
        _bioController.text = row['bio'] as String? ?? '';
        _avatarUrl = row['avatar_url'] as String?;
        _telegramChatId = row['telegram_chat_id'] as String?;
        _activeConversationBookingId =
            row['active_conversation_booking_id'] as String?;
        _applyEmailRow(row);
        _startEmailPoll(); // no-op unless a confirmation is pending
      }
    } catch (_) {
      // A real failure (network, RLS) is NOT the same as "no row yet" — that
      // distinction matters because this used to render the same blank form
      // either way, and Save would then upsert blanks over any real existing
      // profile data. Surface a retry state instead.
      if (mounted) setState(() => _loadError = true);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _pickAvatar() async {
    final uid = _uid;
    if (uid == null) return;
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null) return;
    final ext = file.extension?.toLowerCase() ?? 'jpg';
    setState(() => _uploading = true);
    try {
      // Brokered through the backend (service role): the Flutter web client
      // can't satisfy the host_avatars storage RLS write policy directly, so the
      // backend validates the host token and writes under the host's uid folder.
      final backendUrl = ApiClient.backendUrl;
      final token = _db.auth.currentSession?.accessToken;
      final req = http.MultipartRequest(
        'POST', Uri.parse('$backendUrl/api/host/avatar'),
      );
      if (token != null) req.headers['Authorization'] = 'Bearer $token';
      req.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: 'avatar.$ext'),
      );
      final resp = await http.Response.fromStream(await req.send());
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        if (mounted) setState(() => _avatarUrl = data['url'] as String?);
      } else {
        throw Exception('${resp.statusCode}: ${resp.body}');
      }
    } on ConfigurationException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.userMessage)),
        );
      }
    } catch (e) {
      // Matches _confirmDeleteAccount's friendly-message pattern below,
      // instead of interpolating the raw exception into the SnackBar.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to upload photo. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    final uid = _uid;
    if (uid == null) return;
    setState(() => _saving = true);
    try {
      // Email alerts are NOT saved here: like Telegram they act on their own
      // button (request -> confirm by e-mail), so Save never touches them.
      await _db.from('host_profiles').upsert({
        'id': uid,
        'display_name': _nameController.text.trim(),
        'nickname': _nicknameController.text.trim(),
        'bio': _bioController.text.trim(),
        'avatar_url': _avatarUrl,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile saved.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to save profile. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied!'), duration: Duration(seconds: 1)),
    );
  }

  Future<void> _connectTelegram() async {
    setState(() => _connectingTelegram = true);
    try {
      final token = _db.auth.currentSession?.accessToken;
      final data = await ApiClient.postJson(
        '/api/host/telegram/link-code', const {}, bearer: token,
      );
      if (mounted) {
        setState(() => _telegramLink = data['telegram_link'] as String?);
        // The QR/link section pushes the dialog's content past its visible
        // height -- without this, the host has no obvious affordance telling
        // them to scroll, and the new content (link text, copy button, even
        // Delete account below it) silently sits below the fold.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = _telegramSectionKey.currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(ctx,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOut,
                alignment: 1.0);
          }
        });
      }
      // The host taps the link/QR on their phone and it links server-side —
      // this dialog has no other way to know that happened, so poll the
      // owner-scoped RLS row every few seconds and flip to "Connected" the
      // moment it lands. Capped at 10 minutes, matching the code's own expiry.
      _telegramPollTimer?.cancel();
      var elapsed = Duration.zero;
      const interval = Duration(seconds: 3);
      const cap = Duration(minutes: 10);
      _telegramPollTimer = Timer.periodic(interval, (timer) async {
        elapsed += interval;
        if (elapsed >= cap) {
          timer.cancel();
          return;
        }
        final row = await _db
            .from('host_profiles')
            .select('telegram_chat_id')
            .eq('id', _uid ?? '')
            .maybeSingle();
        final chatId = row?['telegram_chat_id'] as String?;
        if (chatId != null && mounted) {
          timer.cancel();
          setState(() {
            _telegramChatId = chatId;
            _telegramLink = null;
          });
        }
      });
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.userMessage, style: context.onFillStyle), backgroundColor: context.palette.danger),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Could not generate a connection link. Please try again.', style: context.onFillStyle),
              backgroundColor: context.palette.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _connectingTelegram = false);
    }
  }

  Future<void> _confirmDisconnectTelegram() async {
    final hasActive = _activeConversationBookingId != null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Disconnect Telegram?'),
        content: Text(
          hasActive
              ? "You'll stop getting guest alerts here. You currently have "
                'an active Telegram conversation — reply from the dashboard '
                'instead after disconnecting.'
              : "You'll stop getting guest alerts here. You can reconnect "
                'anytime.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _disconnectTelegram();
  }

  Future<void> _disconnectTelegram() async {
    final uid = _uid;
    if (uid == null) return;
    setState(() => _disconnectingTelegram = true);
    try {
      // Same RLS-scoped direct-write pattern as _save() -- host_profiles'
      // update policy is row-level only (id = auth.uid()), no column
      // restriction, so this needs no backend endpoint (unlike Connect,
      // which mints a server-only secret code).
      await _db.from('host_profiles').update({
        'telegram_chat_id': null,
        'active_conversation_booking_id': null,
      }).eq('id', uid);
      if (mounted) {
        setState(() {
          _telegramChatId = null;
          _activeConversationBookingId = null;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not disconnect Telegram. Please try again.', style: context.onFillStyle),
            backgroundColor: context.palette.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _disconnectingTelegram = false);
    }
  }

  /// Mirrors the host_profiles row into the Email alerts section's state.
  /// Pending only counts while its expiry is still in the future.
  void _applyEmailRow(Map<String, dynamic>? row) {
    final until = DateTime.tryParse(
        row?['escalation_email_confirm_expires_at'] as String? ?? '');
    _emailConnected = row?['escalation_email_enabled'] as bool? ?? false;
    _emailPendingUntil =
        (until != null && until.isAfter(DateTime.now())) ? until : null;
    final address = row?['notification_email'] as String?;
    if (address != null) _notificationEmailController.text = address;
  }

  Future<void> _refreshEmailState() async {
    final row = await _db
        .from('host_profiles')
        .select('notification_email, escalation_email_enabled, '
            'escalation_email_confirm_expires_at')
        .eq('id', _uid ?? '')
        .maybeSingle();
    if (mounted) setState(() => _applyEmailRow(row));
  }

  /// The address's owner confirms from their inbox, so this dialog has no other
  /// way to know — poll the owner-scoped row (same pattern as Telegram, capped
  /// at 10 minutes) and flip to "connected" the moment it lands.
  void _startEmailPoll() {
    _emailPollTimer?.cancel();
    if (_emailPendingUntil == null) return;
    _emailPollTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (timer.tick >= 200) {
        timer.cancel();
        return;
      }
      try {
        await _refreshEmailState();
      } catch (_) {
        // transient — the next tick retries
      }
      if (!mounted || _emailPendingUntil == null) timer.cancel();
    });
  }

  void _emailError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message, style: context.onFillStyle), backgroundColor: context.palette.danger),
    );
  }

  /// Asks the backend to e-mail a confirmation link to the typed address. Also
  /// serves as "Resend". Nothing is switched on until the owner confirms.
  Future<void> _requestEmailAlerts() async {
    final address = _notificationEmailController.text.trim();
    if (!address.contains('@')) {
      _emailError('Enter a valid email address.');
      return;
    }
    setState(() => _requestingEmail = true);
    try {
      final token = _db.auth.currentSession?.accessToken;
      await ApiClient.postJson('/api/host/escalation-email',
          {'email': address, 'enabled': true}, bearer: token);
      await _refreshEmailState();
      _startEmailPoll();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _emailSectionKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
              alignment: 1.0);
        }
      });
    } on ServerException catch (e) {
      // Kept short on purpose: SnackBars sit under the dialog, so a long
      // message is partly hidden behind it.
      _emailError(switch (e.statusCode) {
        400 => 'Enter a valid email address.',
        429 => 'Too many requests — please wait a few minutes.',
        502 => "Couldn't send the email — please try again.",
        _ => e.userMessage,
      });
    } on ApiException catch (e) {
      _emailError(e.userMessage);
    } catch (_) {
      _emailError('Could not request email alerts. Please try again.');
    } finally {
      if (mounted) setState(() => _requestingEmail = false);
    }
  }

  /// Disconnect (connected) and Cancel (pending) are the same call: the backend
  /// clears the address, the flag and any pending confirmation.
  Future<void> _dropEmailAlerts() async {
    setState(() => _droppingEmail = true);
    try {
      final token = _db.auth.currentSession?.accessToken;
      await ApiClient.postJson('/api/host/escalation-email',
          {'email': '', 'enabled': false}, bearer: token);
      _emailPollTimer?.cancel();
      if (mounted) {
        setState(() {
          _emailConnected = false;
          _emailPendingUntil = null;
        });
      }
    } on ApiException catch (e) {
      _emailError(e.userMessage);
    } catch (_) {
      _emailError('Could not update email alerts. Please try again.');
    } finally {
      if (mounted) setState(() => _droppingEmail = false);
    }
  }

  Future<void> _loadPushState() async {
    final state = !PushNotificationService.isPushSupported
        ? _PushState.unsupported
        : PushNotificationService.permissionState == 'denied'
            ? _PushState.blocked
            : await PushNotificationService.isPushOn()
                ? _PushState.on
                : _PushState.off;
    if (mounted) setState(() => _push = state);
  }

  Future<void> _setPush(bool wanted) async {
    setState(() {
      _pushBusy = true;
      _testSent = null;
    });
    if (wanted) {
      setState(() => _push =
          PushNotificationService.permissionState == 'default'
              ? _PushState.asking
              : _PushState.off);
      // Nothing may be awaited before this: browsers only ask from a tap.
      await PushNotificationService.requestPermission();
      var state = switch (PushNotificationService.permissionState) {
        'granted' => _PushState.on,
        'denied' => _PushState.blocked,
        _ => _PushState.off,
      };
      if (state == _PushState.on) {
        try {
          // ON only once the server stored it and sent the test alert.
          await PushNotificationService.enablePush();
          _testSent = true;
        } on PushSubscribeBlocked catch (e) {
          state = e.isBrave
              ? _PushState.braveBlocked
              : _PushState.browserBlocked;
        } catch (_) {
          state = _PushState.failed;
        }
      }
      if (mounted) setState(() => _push = state);
    } else {
      await PushNotificationService.disablePush();
      await _loadPushState();
    }
    if (mounted) setState(() => _pushBusy = false);
  }

  Future<void> _sendTestPush() async {
    setState(() {
      _testingPush = true;
      _testSent = null;
    });
    try {
      final sent = await PushNotificationService.sendTestAlert();
      if (mounted) {
        setState(() {
          _testSent = sent;
          if (!sent) _push = _PushState.failed;
        });
      }
    } catch (_) {
      // No answer at all (offline): the device stays on.
      if (mounted) setState(() => _testSent = false);
    } finally {
      if (mounted) setState(() => _testingPush = false);
    }
  }

  List<List<String>> _pushHelpLines(AppLocalizations l10n) => [
        [l10n.pushHelp1a, l10n.pushHelp1b, l10n.pushHelp1c],
        [l10n.pushHelp2],
        [l10n.pushHelp3],
        [l10n.pushHelp4],
      ];

  // The Brave note's Copy button reads "Copied" for a moment after a tap.
  bool _braveCopied = false;

  Future<void> _copyBraveAddress() async {
    await Clipboard.setData(const ClipboardData(text: _braveSettingsAddress));
    if (!mounted) return;
    setState(() => _braveCopied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _braveCopied = false);
    });
  }

  static const List<List<String>> _telegramHelpLines = [
    ['When a guest needs you, you\'ll get an alert here with their message, '
        'Sebastian\'s draft, and a ', 'Mark Resolved', ' button.'],
    ['Just ', 'type to reply', ' — it goes straight to that guest, no need '
        'to tap anything first.'],
    ['Multiple guests waiting at once? You\'ll see a ', 'list', ' to pick '
        'from. Or you can also ', 'reply directly', ' to a specific guest\'s ',
        'alert message', ' to jump straight to them.'],
    ['Send ', '/switch', ' anytime to bring that list back up.'],
    ['Tap ', 'Mark Resolved', ' when you\'re done — Sebastian takes back over '
        'and the guest is notified.'],
  ];

  static const List<List<String>> _emailHelpLines = [
    ['Enter your address and tap ', 'Send escalation alerts via email', ' — '
        'we send a confirmation link to it.'],
    ['Open that email and tap ', 'Confirm', '. Alerts only start once you do, '
        'so nobody gets emails they didn\'t ask for.'],
    ['The confirmation email may land in ', 'Spam', ' — open it and mark it ',
        'Not spam', ' so your alerts always reach your inbox.'],
    ['Every alert includes a ', 'Stop these email alerts', ' link, and you '
        'can ', 'Disconnect', ' here anytime.'],
  ];

  /// Odd-indexed entries in each row are the bold spans (the pattern reads
  /// as plain/bold/plain/bold/... starting with plain).
  List<InlineSpan> _helpSpans(List<String> parts, AppPalette palette) {
    return [
      for (var i = 0; i < parts.length; i++)
        TextSpan(
          text: parts[i],
          style: i.isOdd
              ? TextStyle(fontWeight: FontWeight.w700, color: palette.textPrimary)
              : null,
        ),
    ];
  }

  /// Docked "How to use" panel shared by the Phone, Telegram and Email sections
  /// ([key] says which one). Tapping another section's button swaps it.
  void _toggleHelp(
      String key, LayerLink link, String title, List<List<String>> lines,
      {bool growUp = false}) {
    if (_helpOverlay != null) {
      final wasOpenFor = _helpOpenFor;
      _helpOverlay?.remove();
      _helpOverlay = null;
      _helpOpenFor = null;
      if (wasOpenFor == key) return;
    }
    final screenW = MediaQuery.sizeOf(context).width;
    if (screenW < 900) {
      // Not enough room to dock a side panel without it overflowing the
      // viewport — a plain centered dialog reads fine on a narrow screen.
      showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 360,
            child: _buildHelpBody(lines, context.palette),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Got it'),
            ),
          ],
        ),
      );
      return;
    }

    final entry = OverlayEntry(
      builder: (overlayContext) => Positioned(
        width: 340,
        child: CompositedTransformFollower(
          link: link,
          showWhenUnlinked: false,
          // growUp: the Telegram and Email sections sit low in the dialog, so
          // their panels are anchored by the bottom edge and grow upward
          // instead of running off the bottom of a short viewport.
          targetAnchor: growUp ? Alignment.bottomRight : Alignment.topRight,
          followerAnchor: growUp ? Alignment.bottomLeft : Alignment.topLeft,
          offset: growUp ? const Offset(12, 12) : const Offset(12, -12),
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: context.palette.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: context.palette.border),
                boxShadow: const [
                  BoxShadow(color: Colors.black26, blurRadius: 24, offset: Offset(0, 8)),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: GoogleFonts.manrope(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                            color: context.palette.textPrimary,
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () =>
                            _toggleHelp(key, link, title, lines, growUp: growUp),
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(Icons.close_rounded,
                              size: 16, color: context.palette.textMuted),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _buildHelpBody(lines, context.palette),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    _helpOverlay = entry;
    _helpOpenFor = key;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  Widget _buildHelpBody(List<List<String>> lines, AppPalette palette) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('•  ',
                  style: GoogleFonts.manrope(fontSize: 12, color: palette.textSecondary)),
              Expanded(
                child: Text.rich(
                  TextSpan(children: _helpSpans(line, palette)),
                  style: GoogleFonts.manrope(
                      fontSize: 12, height: 1.5, color: palette.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  /// The switch, then one line saying where this device stands.
  /// Saved as soon as it is tapped (not by Save), like the alert switches.
  // ponytail: segments fit three languages; use the sign-in menu at four.
  Widget _buildLanguageSection(AppPalette palette) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            for (final locale in pickerLocales)
              ButtonSegment(
                value: locale.languageCode,
                label: Text(lookupAppLocalizations(locale).languageName),
              ),
          ],
          selected: {l10n.localeName},
          onSelectionChanged: (picked) =>
              localeController.choose(picked.first),
        ),
        const SizedBox(height: 6),
        Text(l10n.languageAlertsNote,
            style: TextStyle(fontSize: 11, color: palette.textMuted)),
      ],
    );
  }

  Widget _buildPushSection(AppPalette palette) {
    final state = _push;
    final l10n = AppLocalizations.of(context);
    final on = state == _PushState.on;
    final canToggle = !_pushBusy &&
        (on ||
            state == _PushState.off ||
            state == _PushState.failed ||
            state == _PushState.braveBlocked ||
            state == _PushState.browserBlocked);

    // The theme's outline colour is so pale that an OFF switch read as greyed
    // out (and a greyed one as live): solid muted when tappable, faded when not.
    final offColor = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.selected)) return null;
      return states.contains(WidgetState.disabled)
          ? palette.textMuted.withValues(alpha: 0.35)
          : palette.textMuted;
    });

    Widget icon(IconData data, Color color) =>
        Icon(data, size: 16, color: color);
    Widget note(Widget leading, String text) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            leading,
            const SizedBox(width: 8),
            Expanded(
              child: Text(text,
                  style: GoogleFonts.manrope(
                      fontSize: 12, color: palette.textSecondary)),
            ),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.pushSwitchLabel,
                  style: GoogleFonts.manrope(
                      fontSize: 13, color: palette.textPrimary),
                ),
              ),
              const SizedBox(width: 12),
              Switch(
                value: on,
                onChanged: canToggle ? _setPush : null,
                thumbColor: offColor,
                trackOutlineColor: offColor,
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        switch (state) {
          _PushState.on => note(
              icon(Icons.check_circle_rounded, palette.success),
              switch (_testSent) {
                true => l10n.pushOnTestSent,
                false => l10n.pushOnTestFailed,
                null => l10n.pushOn,
              },
            ),
          _PushState.asking => note(
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              l10n.pushAsking,
            ),
          _PushState.blocked => note(
              icon(Icons.warning_amber_rounded, palette.warning),
              l10n.pushBlocked,
            ),
          _PushState.unsupported => note(
              icon(Icons.info_rounded, palette.textMuted),
              l10n.pushUnsupported,
            ),
          _PushState.failed => note(
              icon(Icons.warning_amber_rounded, palette.warning),
              l10n.pushFailed,
            ),
          _PushState.browserBlocked => note(
              icon(Icons.warning_amber_rounded, palette.warning),
              l10n.pushBrowserBlocked,
            ),
          _PushState.braveBlocked => _buildBraveNote(palette, l10n, icon),
          _PushState.off || null => Text(
              l10n.pushOffHint,
              style: TextStyle(fontSize: 11, color: palette.textMuted),
            ),
        },
        if (on)
          Padding(
            padding: const EdgeInsets.only(left: 20, top: 6),
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: const Size(0, 0),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: (_testingPush || _pushBusy) ? null : _sendTestPush,
              child: Text(
                  _testingPush ? l10n.pushTestSending : l10n.pushTestButton,
                  style: const TextStyle(fontSize: 12)),
            ),
          ),
      ],
    );
  }

  /// Brave blocks the browser's push sign-up until its "Use Google services for
  /// push messaging" setting is on. A web page can't open brave:// links, so
  /// the address is shown as text with a Copy button.
  Widget _buildBraveNote(AppPalette palette, AppLocalizations l10n,
      Widget Function(IconData, Color) icon) {
    final small = GoogleFonts.manrope(fontSize: 12, color: palette.textSecondary);
    Widget step(int n, String text) {
      final line = '$n. $text';
      return Padding(
        padding: const EdgeInsets.only(left: 24, top: 3),
        child: Text(line, style: small),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            icon(Icons.warning_amber_rounded, palette.warning),
            const SizedBox(width: 8),
            Expanded(child: Text(l10n.pushBraveTitle, style: small)),
          ],
        ),
        step(1, l10n.pushBraveStep1),
        Padding(
          padding: const EdgeInsets.only(left: 20),
          child: TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 0),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: _copyBraveAddress,
            child: Text(_braveCopied ? l10n.pushCopied : l10n.pushCopyAddress,
                style: const TextStyle(fontSize: 12)),
          ),
        ),
        step(2, l10n.pushBraveStep2),
        step(3, l10n.pushBraveStep3),
      ],
    );
  }

  Widget _buildTelegramSection(AppPalette palette) {
    if (_telegramChatId != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 16, color: palette.success),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Telegram connected — you'll get an alert there when a guest "
                  'needs you.',
                  style: GoogleFonts.manrope(fontSize: 12, color: palette.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: const Size(0, 0),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _disconnectingTelegram ? null : _confirmDisconnectTelegram,
              child: Text(
                _disconnectingTelegram ? 'Disconnecting…' : 'Disconnect',
                style: TextStyle(fontSize: 12, color: palette.danger),
              ),
            ),
          ),
        ],
      );
    }

    if (_telegramLink != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Open this link on your phone, or scan the QR code, then tap '
            'Start in Telegram.',
            style: GoogleFonts.manrope(fontSize: 12, color: palette.textSecondary),
          ),
          const SizedBox(height: 10),
          Center(
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: QrImageView(data: _telegramLink!, size: 140),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  _telegramLink!,
                  style: GoogleFonts.robotoMono(
                    fontSize: 12,
                    color: palette.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.copy_rounded, size: 18),
                tooltip: 'Copy',
                onPressed: () => _copy(_telegramLink!),
              ),
            ],
          ),
        ],
      );
    }

    return OutlinedButton.icon(
      onPressed: _connectingTelegram ? null : _connectTelegram,
      icon: const Icon(Icons.send_rounded, size: 16),
      label: Text(_connectingTelegram ? 'Generating…' : 'Connect Telegram'),
    );
  }

  /// Three states, same shape as the Telegram section: nothing set up yet
  /// (field + button), waiting for the address's owner to confirm, connected.
  Widget _buildEmailSection(AppPalette palette) {
    final address = _notificationEmailController.text.trim();
    final linkStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(0, 0),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    if (_emailConnected) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 16, color: palette.success),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Email connected — you'll get an alert at $address when a "
                  'guest needs you.',
                  style: GoogleFonts.manrope(fontSize: 12, color: palette.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextButton(
            style: linkStyle,
            onPressed: _droppingEmail ? null : _dropEmailAlerts,
            child: Text(
              _droppingEmail ? 'Disconnecting…' : 'Disconnect',
              style: TextStyle(fontSize: 12, color: palette.danger),
            ),
          ),
        ],
      );
    }

    if (_emailPendingUntil != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hourglass_top_rounded, size: 16, color: palette.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Waiting for confirmation — check the inbox of $address '
                  '(it may land in spam).',
                  style: GoogleFonts.manrope(fontSize: 12, color: palette.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              TextButton(
                style: linkStyle,
                onPressed: _requestingEmail ? null : _requestEmailAlerts,
                child: Text(_requestingEmail ? 'Sending…' : 'Resend',
                    style: const TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 12),
              TextButton(
                style: linkStyle,
                onPressed: _droppingEmail ? null : _dropEmailAlerts,
                child: Text(_droppingEmail ? 'Cancelling…' : 'Cancel',
                    style: TextStyle(fontSize: 12, color: palette.danger)),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: 'Notification email',
          child: TextField(
            controller: _notificationEmailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              hintText: 'Email for guest-escalation alerts',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _requestingEmail ? null : _requestEmailAlerts,
          icon: const Icon(Icons.email_outlined, size: 16),
          label: Text(_requestingEmail
              ? 'Sending…'
              : 'Send escalation alerts via email'),
        ),
        const SizedBox(height: 6),
        Text(
          "We'll email a confirmation link first — alerts only start once "
          'it is confirmed.',
          style: TextStyle(fontSize: 11, color: palette.textMuted),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isMobile = MediaQuery.of(context).size.width < 600;

    return AlertDialog(
      backgroundColor: palette.surface,
      insetPadding: isMobile
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 24)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      title: const Text('Your profile'),
      content: SizedBox(
        width: isMobile ? double.maxFinite : 400,
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            : _loadError
                ? _buildLoadError(palette)
                : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: _buildAvatar(palette)),
                    const SizedBox(height: 20),
                    _label('Name', palette),
                    // Semantics wraps here associate the visible label above
                    // with the field for a screen reader -- previously only
                    // the (non-semantic) hintText and a separate Text widget
                    // existed, with no programmatic link between them.
                    Semantics(
                      label: 'Name',
                      child: TextField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          hintText: 'Your name',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _label('Nickname', palette),
                    Semantics(
                      label: 'Nickname',
                      child: TextField(
                        controller: _nicknameController,
                        decoration: const InputDecoration(
                          hintText: 'What guests should call you',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _label('Short bio', palette),
                    Semantics(
                      label: 'Short bio',
                      child: TextField(
                        controller: _bioController,
                        minLines: 2,
                        maxLines: 4,
                        textInputAction: TextInputAction.newline,
                        decoration: const InputDecoration(
                          hintText: 'A sentence or two about you',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    _readOnlyRow(Icons.email_outlined, 'Email',
                        _email.isEmpty ? '—' : _email, palette),
                    const SizedBox(height: 8),
                    _readOnlyRow(Icons.home_work_outlined, 'Registered properties',
                        '${widget.propertyCount}', palette),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                            child: _label(
                                AppLocalizations.of(context).pushSectionTitle,
                                palette)),
                        CompositedTransformTarget(
                          link: _pushHelpDockLink,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              minimumSize: const Size(0, 0),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () {
                              final l10n = AppLocalizations.of(context);
                              _toggleHelp('push', _pushHelpDockLink,
                                  l10n.pushHelpTitle, _pushHelpLines(l10n));
                            },
                            child: Text(
                                AppLocalizations.of(context).pushHowToUse,
                                style: const TextStyle(fontSize: 12)),
                          ),
                        ),
                      ],
                    ),
                    _buildPushSection(palette),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(child: _label('Telegram alerts', palette)),
                        CompositedTransformTarget(
                          link: _tgHelpDockLink,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              minimumSize: const Size(0, 0),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => _toggleHelp('telegram', _tgHelpDockLink,
                                'How Telegram replies work', _telegramHelpLines,
                                growUp: true),
                            child: const Text('How to use', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      key: _telegramSectionKey,
                      child: _buildTelegramSection(palette),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(child: _label('Email alerts', palette)),
                        CompositedTransformTarget(
                          link: _emailHelpDockLink,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              minimumSize: const Size(0, 0),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => _toggleHelp('email', _emailHelpDockLink,
                                'How email alerts work', _emailHelpLines,
                                growUp: true),
                            child: const Text('How to use', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      key: _emailSectionKey,
                      child: _buildEmailSection(palette),
                    ),
                    const SizedBox(height: 20),
                    _label(AppLocalizations.of(context).languageSectionTitle,
                        palette),
                    _buildLanguageSection(palette),
                    const SizedBox(height: 8),
                    const Divider(),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _deleting ? null : _confirmDeleteAccount,
                      icon: Icon(Icons.delete_forever_outlined,
                          size: 16, color: palette.danger),
                      label: Text(
                        _deleting ? 'Deleting…' : 'Delete account',
                        style: TextStyle(color: palette.danger),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.danger,
                        side: BorderSide(
                            color: palette.danger.withValues(alpha: 0.5)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Permanently deletes your account and all your property '
                      'data.',
                      style: TextStyle(
                          fontSize: 11, color: palette.textMuted),
                    ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: (_saving || _deleting) ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          // _uploading added: without it, Save could commit while an avatar
          // upload was still in flight, persisting a profile that doesn't
          // reflect the photo the host just picked. _loadError added: don't
          // let a failed load's blank fields overwrite real existing data.
          onPressed: (_saving || _loading || _deleting || _uploading || _loadError)
              ? null
              : _save,
          child: _saving
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: context.palette.textMuted),
                )
              : const Text('Save'),
        ),
      ],
    );
  }

  /// Irreversible and it takes the guest conversations' owner with it, so a
  /// two-tap red button (the pattern used for deleting a single property) is not
  /// enough here — the host types the word out. This is the only typed
  /// confirmation in the app, and deliberately so.
  Future<void> _confirmDeleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _DeleteAccountConfirmDialog(),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    try {
      final token = _db.auth.currentSession?.accessToken;
      await ApiClient.postJson('/api/host/delete-account', const {}, bearer: token);

      // The account is gone — the session is now a token for a user who doesn't
      // exist. Tear it down and go back to sign-in, past every dashboard route.
      // (The server rows went with the account; this drops the browser's side.)
      await PushNotificationService.disablePushForSignOut();
      await _db.auth.signOut();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthScreen()),
        (_) => false,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      final msg = e is ApiException ? e.userMessage : '$e';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: context.palette.danger,
          content: Text('Could not delete your account: $msg', style: context.onFillStyle),
        ),
      );
    }
  }

  Widget _buildLoadError(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline_rounded, size: 32, color: palette.danger),
          const SizedBox(height: 12),
          Text(
            "Couldn't load your profile.",
            style: GoogleFonts.manrope(
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Check your connection and try again.',
            style: GoogleFonts.manrope(fontSize: 12, color: palette.textMuted),
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () {
              setState(() => _loading = true);
              _load();
            },
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatar(AppPalette palette) {
    return Stack(
      alignment: Alignment.bottomRight,
      children: [
        CircleAvatar(
          radius: 44,
          backgroundColor: palette.primaryContainer,
          backgroundImage:
              (_avatarUrl != null && _avatarUrl!.isNotEmpty)
                  ? NetworkImage(_avatarUrl!)
                  : null,
          child: (_avatarUrl == null || _avatarUrl!.isEmpty)
              ? Icon(Icons.person_rounded, size: 44, color: palette.primary)
              : null,
        ),
        // The visual badge stays small (~28px) — only the tap target grows,
        // to the ~44px minimum touch-target guidance. Previously they were
        // the same size, at the corner of a larger avatar where mis-taps
        // were easy.
        SizedBox(
          width: 40,
          height: 40,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _uploading ? null : _pickAvatar,
              child: Center(
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                      color: palette.brand, shape: BoxShape.circle),
                  child: Center(
                    child: _uploading
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: palette.onFill),
                          )
                        : Icon(Icons.camera_alt_rounded,
                            size: 16, color: palette.onFill),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _label(String text, AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: GoogleFonts.manrope(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: palette.textSecondary,
        ),
      ),
    );
  }

  Widget _readOnlyRow(
      IconData icon, String label, String value, AppPalette palette) {
    return Row(
      children: [
        Icon(icon, size: 16, color: palette.textMuted),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: GoogleFonts.manrope(fontSize: 12, color: palette.textMuted),
        ),
        Expanded(
          child: Text(
            value,
            style: GoogleFonts.manrope(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.textSecondary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// Typed confirmation for account deletion. States what is destroyed, and asks
/// the host to type the word out. What happens to past conversations is covered
/// by the ToS they accepted at sign-up — repeating it here only invites doubt at
/// the worst moment, so it is deliberately not mentioned.
class _DeleteAccountConfirmDialog extends StatefulWidget {
  const _DeleteAccountConfirmDialog();

  @override
  State<_DeleteAccountConfirmDialog> createState() =>
      _DeleteAccountConfirmDialogState();
}

class _DeleteAccountConfirmDialogState
    extends State<_DeleteAccountConfirmDialog> {
  static const _phrase = 'DELETE';
  final _controller = TextEditingController();
  bool _matches = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final ok = _controller.text.trim().toUpperCase() == _phrase;
      if (ok != _matches) setState(() => _matches = ok);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      backgroundColor: palette.surface,
      title: Row(children: [
        Icon(Icons.warning_amber_rounded, color: palette.danger),
        const SizedBox(width: 8),
        const Flexible(child: Text('Delete account')),
      ]),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'This cannot be undone.',
            style: GoogleFonts.manrope(
                fontSize: 14, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          _bullet('Your account and login are permanently removed.'),
          _bullet('All your properties and their training data are deleted.'),
          _bullet('Your profile and avatar are deleted.'),
          const SizedBox(height: 18),
          Text(
            'Type $_phrase to confirm',
            style: GoogleFonts.manrope(
                fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              isDense: true,
              hintText: _phrase,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed:
              _matches ? () => Navigator.of(context).pop(true) : null,
          style: FilledButton.styleFrom(
            backgroundColor: palette.danger,
            foregroundColor: palette.onFill,
            disabledBackgroundColor: palette.border,
          ),
          child: const Text('Delete my account'),
        ),
      ],
    );
  }

  Widget _bullet(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('•  '),
            Expanded(
              child: Text(
                text,
                style: GoogleFonts.manrope(fontSize: 13, height: 1.4),
              ),
            ),
          ],
        ),
      );
}
