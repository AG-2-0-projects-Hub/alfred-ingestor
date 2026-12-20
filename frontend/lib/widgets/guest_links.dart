import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;
import '../theme/app_theme.dart';

/// Telegram deep link for a booking, built from the bot username env var.
/// Null when the app wasn't configured with one.
///
/// t.me and telegram.me are interchangeable official front-ends for the same
/// deep link. We use **t.me**, and TELEGRAM_LINK_DOMAIN is left unset.
///
/// The lever exists because on 2026-07-13 t.me stopped resolving and we
/// switched to telegram.me — but that turned out to be a global Telegram
/// outage, not anything on our side, and it resolved. Keep the escape hatch,
/// leave it unset.
String? telegramLinkFor(String bookingId) {
  final u = dotenv.env['TELEGRAM_BOT_USERNAME']?.trim();
  if (u == null || u.isEmpty) return null;
  final domain = (dotenv.env['TELEGRAM_LINK_DOMAIN']?.trim().isNotEmpty ?? false)
      ? dotenv.env['TELEGRAM_LINK_DOMAIN']!.trim()
      : 't.me';
  return 'https://$domain/${u.replaceFirst('@', '')}?start=$bookingId';
}

/// WhatsApp deep link for a booking, built from the shared Alfred number.
/// Null when the app wasn't configured with one.
///
/// Unlike Telegram's `?start=`, which carries the booking id invisibly,
/// wa.me can only carry it inside a PREFILLED MESSAGE the guest is free to
/// edit or delete before sending. The id therefore sits at the end of the
/// text, and routers/whatsapp.py parses it back out — with a spoken fallback
/// for when it never arrives. Keep this string in step with the backend's
/// version in messages.create_guest.
String? whatsappLinkFor(String bookingId) {
  final raw = dotenv.env['WHATSAPP_NUMBER']?.trim();
  if (raw == null || raw.isEmpty) return null;
  // wa.me wants E.164 digits only — no '+', spaces or punctuation.
  final number = raw.replaceAll(RegExp(r'\D'), '');
  if (number.isEmpty) return null;
  final text = Uri.encodeComponent('Hola Sebastián, mi reserva es $bookingId');
  return 'https://wa.me/$number?text=$text';
}

/// Copies [text]; false when the browser blocked it. Calls the browser's
/// clipboard directly so a refusal is something this code can see and answer
/// (by showing the link), instead of a silent "Copied!".
Future<bool> copyText(String text) async {
  try {
    await web.window.navigator.clipboard.writeText(text).toDart;
    return true;
  } catch (_) {
    return false;
  }
}

/// What the host sees when the clipboard is blocked: the link itself, selectable.
class ManualCopy extends StatelessWidget {
  final String url;
  const ManualCopy(this.url, {super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Couldn't copy automatically. Select the link and copy it:",
            style: GoogleFonts.manrope(fontSize: 11, color: p.textSecondary),
          ),
          const SizedBox(height: 4),
          SelectableText(
            url,
            style: GoogleFonts.manrope(fontSize: 11, color: p.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// The three ways a guest can reach Alfred, as one list of copy buttons: no raw
/// URLs on screen. A row whose channel is not configured is left out. Used by
/// both live-chat views and the "Links ready" dialog.
class GuestLinks extends StatefulWidget {
  final String? webUrl;
  final String? whatsappUrl;
  final String? telegramUrl;
  /// Gold Copy buttons: only where copying is the thing to do (Links ready).
  /// In a live chat the gold action belongs to Send / Mark as Resolved.
  final bool gold;
  const GuestLinks({
    super.key,
    this.webUrl,
    this.whatsappUrl,
    this.telegramUrl,
    this.gold = false,
  });

  static const line =
      'Send your guest one of these. Sebastian answers on whichever they use.';

  @override
  State<GuestLinks> createState() => _GuestLinksState();
}

class _GuestLinksState extends State<GuestLinks> {
  // Which row just copied / could not copy, by title.
  String? _copied;
  String? _failed;

  Future<void> _copy(String title, String url) async {
    final ok = await copyText(url);
    if (!mounted) return;
    setState(() {
      _copied = ok ? title : null;
      _failed = ok ? null : title;
    });
    if (ok) {
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted && _copied == title) setState(() => _copied = null);
      });
    }
  }

  Widget _row(String title, String? url) {
    if (url == null || url.isEmpty) return const SizedBox.shrink();
    final p = context.palette;
    final copied = _copied == title;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.manrope(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: p.textPrimary),
                ),
              ),
              // "Copy" alone repeats three times, so the screen-reader label
              // names the row.
              Semantics(
                button: true,
                label: copied ? 'Copied $title' : 'Copy $title',
                onTap: () => _copy(title, url),
                excludeSemantics: true,
                child: OutlinedButton.icon(
                  onPressed: () => _copy(title, url),
                  icon: Icon(
                    copied
                        ? Icons.check_circle_outline_rounded
                        : Icons.copy_rounded,
                    size: 15,
                  ),
                  label: Text(copied ? 'Copied!' : 'Copy'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: copied
                        ? p.success
                        : (widget.gold ? p.onHand : p.primary),
                    backgroundColor: widget.gold && !copied ? p.hand : null,
                    side: BorderSide(
                        color: copied
                            ? p.success
                            : (widget.gold ? p.hand : p.border)),
                    minimumSize: const Size(88, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    textStyle: GoogleFonts.manrope(
                        fontWeight: FontWeight.w600, fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
          if (_failed == title) ManualCopy(url),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final any = [w.webUrl, w.whatsappUrl, w.telegramUrl]
        .any((u) => u != null && u.isNotEmpty);
    if (!any) return const SizedBox.shrink();
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Guest Links',
          style: GoogleFonts.manrope(
              fontWeight: FontWeight.w700, fontSize: 13, color: p.textPrimary),
        ),
        const SizedBox(height: 4),
        Text(
          GuestLinks.line,
          style: GoogleFonts.manrope(
              fontSize: 11, height: 1.4, color: p.textSecondary),
        ),
        _row('Guest chat web link', w.webUrl),
        // WhatsApp before Telegram: it is the primary channel for the MX/LATAM
        // beta, so it is the link a host should reach for by default. The link
        // carries a prefilled message holding the booking id, so the guest must
        // send it as-is (routers/whatsapp.py parses it back out).
        _row('WhatsApp', w.whatsappUrl),
        _row('Telegram', w.telegramUrl),
      ],
    );
  }
}
