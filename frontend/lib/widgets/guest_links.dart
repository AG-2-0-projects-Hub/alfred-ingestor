import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:web/web.dart' as web;
import '../l10n/app_localizations.dart';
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
            AppLocalizations.of(context).r7ManualCopy,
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

/// The ways a guest can reach Sebastian, as one list of copy buttons: no raw
/// URLs on screen. A row whose channel is not configured is left out. In the
/// live chat's side panel and in its ⋮ "Guest links" window (the new-link sheet
/// draws its own rows).
class GuestLinks extends StatefulWidget {
  final String guestName;
  final String? webUrl;
  final String? whatsappUrl;
  final String? telegramUrl;
  const GuestLinks({
    super.key,
    required this.guestName,
    this.webUrl,
    this.whatsappUrl,
    this.telegramUrl,
  });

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

  Widget _row(String title, String url) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final copied = _copied == title;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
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
                      fontSize: 13.5,
                      color: p.textPrimary),
                ),
              ),
              // "Copy" alone repeats three times, so the screen-reader label
              // names the row.
              Semantics(
                button: true,
                label: copied
                    ? l10n.r7CopiedNamed(title)
                    : l10n.r7CopyNamed(title),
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
                  label: Text(copied ? l10n.r7Copied : l10n.r7Copy),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: copied ? p.success : p.primary,
                    side: BorderSide(color: copied ? p.success : p.border),
                    minimumSize: const Size(96, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    textStyle: GoogleFonts.manrope(
                        fontWeight: FontWeight.w700, fontSize: 12.5),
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
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    // WhatsApp first: the primary channel for the MX/LATAM beta. Its link
    // carries a prefilled message holding the booking id, so the guest must
    // send it as-is (routers/whatsapp.py parses it back out).
    final rows = [
      ('WhatsApp', widget.whatsappUrl),
      ('Telegram', widget.telegramUrl),
      (l10n.r7WebChat, widget.webUrl),
    ].where((r) => r.$2 != null && r.$2!.isNotEmpty).toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.guestName.isEmpty
              ? l10n.r5GuestLinks
              : l10n.r5LinksFor(widget.guestName),
          style: GoogleFonts.manrope(
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
              color: p.textSecondary),
        ),
        const SizedBox(height: 4),
        Text(
          widget.guestName.isEmpty
              ? l10n.r7AnswersNoName
              : l10n.r7Answers(widget.guestName),
          style: GoogleFonts.manrope(
              fontSize: 11.5, height: 1.4, color: p.textSecondary),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.border),
          ),
          child: Column(
            children: [
              for (final (i, r) in rows.indexed) ...[
                if (i > 0) const Divider(height: 1),
                _row(r.$1, r.$2!),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
