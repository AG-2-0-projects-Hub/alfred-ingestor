import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../services/push_notification_service.dart';
import '../../theme/app_theme.dart';
import 'alert_row.dart';
import 'profile_parts.dart';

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

/// Notifications on this device (web push). Saved as soon as it is tapped.
class PushRow extends StatefulWidget {
  const PushRow({super.key});

  @override
  State<PushRow> createState() => _PushRowState();
}

class _PushRowState extends State<PushRow> {
  _PushState? _push; // null while checking this device
  bool _pushBusy = false;
  bool _testingPush = false;
  bool? _testSent; // null = no test alert just now
  bool _braveCopied = false; // the Copy button reads "Copied" for a moment

  @override
  void initState() {
    super.initState();
    _loadPushState();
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

  Future<void> _copyBraveAddress() async {
    await Clipboard.setData(const ClipboardData(text: _braveSettingsAddress));
    if (!mounted) return;
    setState(() => _braveCopied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _braveCopied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = _push;
    final on = state == _PushState.on;
    final canToggle = !_pushBusy &&
        (on ||
            state == _PushState.off ||
            state == _PushState.failed ||
            state == _PushState.braveBlocked ||
            state == _PushState.browserBlocked);

    return AlertRow(
      title: l10n.r6DeviceTitle,
      line: l10n.pushOffHint,
      control: AlertSwitch(
        label: l10n.r6DeviceTitle,
        value: on,
        onChanged: canToggle ? _setPush : null,
      ),
      onHelp: () => showAlertHelp(
        context,
        (l) => l.pushHelpTitle,
        (l) => [
          [l.pushHelp1a, l.pushHelp1b, l.pushHelp1c],
          [l.pushHelp2],
          [l.pushHelp3],
          [l.pushHelp4],
        ],
      ),
      below: [
        if (state != null && state != _PushState.off)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _stateNote(context, l10n, state)),
        if (on)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: (_testingPush || _pushBusy) ? null : _sendTestPush,
              child: Text(
                  _testingPush ? l10n.pushTestSending : l10n.pushTestButton,
                  style: const TextStyle(fontSize: 12)),
            ),
          ),
      ],
    );
  }

  Widget _note(BuildContext context, Widget leading, String text) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          leading,
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: GoogleFonts.manrope(
                    fontSize: 12, color: context.palette.textSecondary)),
          ),
        ],
      );

  Widget _stateNote(
      BuildContext context, AppLocalizations l10n, _PushState state) {
    final p = context.palette;
    Widget icon(IconData data, Color color) =>
        Icon(data, size: 16, color: color);
    final warning = icon(Icons.warning_amber_rounded, p.warning);
    return switch (state) {
      _PushState.on => _note(
          context,
          icon(Icons.check_circle_rounded, p.success),
          switch (_testSent) {
            true => l10n.pushOnTestSent,
            false => l10n.pushOnTestFailed,
            null => l10n.pushOn,
          }),
      _PushState.asking => _note(context, const Busy(), l10n.pushAsking),
      _PushState.blocked => _note(context, warning, l10n.pushBlocked),
      _PushState.unsupported => _note(
          context, icon(Icons.info_rounded, p.textMuted), l10n.pushUnsupported),
      _PushState.failed => _note(context, warning, l10n.pushFailed),
      _PushState.browserBlocked =>
        _note(context, warning, l10n.pushBrowserBlocked),
      _PushState.braveBlocked => _braveNote(context, l10n, warning),
      _PushState.off => const SizedBox.shrink(),
    };
  }

  /// Brave blocks the browser's push sign-up until its "Use Google services for
  /// push messaging" setting is on. A web page can't open brave:// links, so
  /// the address is shown as text with a Copy button.
  Widget _braveNote(
      BuildContext context, AppLocalizations l10n, Widget warning) {
    Widget step(int n, String text) {
      final line = '$n. $text';
      return Padding(
        padding: const EdgeInsets.only(left: 24, top: 3),
        child: Text(line,
            style: GoogleFonts.manrope(
                fontSize: 12, color: context.palette.textSecondary)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _note(context, warning, l10n.pushBraveTitle),
        step(1, l10n.pushBraveStep1),
        Padding(
          padding: const EdgeInsets.only(left: 20),
          child: TextButton(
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
}
