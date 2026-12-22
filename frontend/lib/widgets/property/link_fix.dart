import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import '../../utils/airbnb_link.dart';
import '../../utils/property_phase.dart';
import '../app_window.dart';

/// Sends a link (or, empty, the saved one again) to be read. Null when it was
/// accepted, else what to tell the host.
typedef SendLink = Future<String?> Function(String url);

/// The words under the link field for a link that can't be used.
String? linkIssueText(AppLocalizations l, String typed) =>
    switch (checkAirbnbLink(typed).issue) {
      LinkIssue.notAirbnb => l.rfLinkNotAirbnb,
      LinkIssue.notListing => l.rfLinkNotListing,
      null => null,
    };

/// The name of another of the host's homes that already uses [url], if one does.
Future<String?> linkTakenBy(AppLocalizations l, String url,
    {required String exceptId}) async {
  final taken = await Supabase.instance.client
      .from('properties')
      .select('name')
      .eq('airbnb_url', url)
      .neq('id', exceptId)
      .isFilter('deleted_at', null)
      .limit(1)
      .timeout(const Duration(seconds: 10));
  return taken.isEmpty
      ? null
      : taken.first['name'] as String? ?? l.dashProperty;
}

/// The default [SendLink]: the backend re-reads the listing of [propertyId].
SendLink retryScrape(AppLocalizations l, String propertyId) => (url) async {
      try {
        await ApiClient.postJson(
          '/api/ingest/$propertyId/retry-scrape',
          {'airbnb_url': url},
          bearer: Supabase.instance.client.auth.currentSession?.accessToken,
        );
        return null;
      } catch (_) {
        // The answer can be lost after the request arrived: the home knows.
        try {
          final row = await Supabase.instance.client
              .from('properties')
              .select('status, scrape_retry')
              .eq('id', propertyId)
              .single()
              .timeout(const Duration(seconds: 10));
          if (scrapeLinkRetrying(row) || row['status'] == 'Ingesting') {
            return null;
          }
          // A link belongs to one home: the backend refuses a second one.
          if (url.isNotEmpty) {
            final other = await linkTakenBy(l, url, exceptId: propertyId);
            if (other != null) return l.rfLinkTaken(other);
          }
        } catch (_) {}
        return l.rfSendFailed;
      }
    };

/// "Fix link" / "Change link": the paste window, opened where the host is.
/// [onSent] runs once the link was accepted, to refresh that screen.
Future<void> showLinkFix(
  BuildContext context,
  Map<String, dynamic> home, {
  required VoidCallback onSent,
  SendLink? send,
}) async {
  final sender =
      send ?? retryScrape(AppLocalizations.of(context), home['id'] as String);
  final sent = await AppWindow.show<bool>(
      context, (_) => _LinkFixWindow(home: home, send: sender));
  if (sent == true) onSent();
}

class _LinkFixWindow extends StatefulWidget {
  final Map<String, dynamic> home;
  final SendLink send;
  const _LinkFixWindow({required this.home, required this.send});

  @override
  State<_LinkFixWindow> createState() => _LinkFixWindowState();
}

class _LinkFixWindowState extends State<_LinkFixWindow> {
  late final String _saved = widget.home['airbnb_url'] as String? ?? '';
  // The saved link, selected: a paste replaces it, a typo can be corrected.
  late final _link = TextEditingController.fromValue(TextEditingValue(
      text: _saved,
      selection: TextSelection(baseOffset: 0, extentOffset: _saved.length)));
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _send(String url) async {
    // Two taps can land before the button is redrawn as busy.
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.send(url);
    if (!mounted) return;
    if (error == null) {
      // Not if the host closed the window meanwhile: that would pop the screen.
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        Navigator.of(context).pop(true);
      }
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final needsFix = linkNeedsFix(widget.home);
    return AppWindow(
      title: needsFix ? l.rfFixTitle : l.rfChangeLink,
      quietLine: l.rfFixLine,
      footer: ListenableBuilder(
        listenable: _link,
        builder: (context, _) {
          final url = checkAirbnbLink(_link.text).url;
          // The same link again is "Try again", never "Send".
          final ready = url != null && _link.text.trim() != _saved.trim();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                onPressed: ready && !_busy ? () => _send(url) : null,
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(l.rfSendLink),
              ),
              // A saved link that is no listing can't be read by trying again.
              if (needsFix && checkAirbnbLink(_saved).issue == null)
                TextButton(
                  onPressed: _busy ? null : () => _send(''),
                  style: TextButton.styleFrom(
                      foregroundColor: p.skins.chipInk,
                      minimumSize: const Size(44, 44)),
                  child: Text(l.rfTryAgain),
                ),
            ],
          );
        },
      ),
      child: ListenableBuilder(
        listenable: _link,
        builder: (context, _) {
          final url = checkAirbnbLink(_link.text).url;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _link,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l.rfLinkField,
                  errorText: linkIssueText(l, _link.text),
                  errorMaxLines: 3,
                  border: const OutlineInputBorder(),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: url == null
                      ? null
                      : () => launchUrl(Uri.parse(url),
                          mode: LaunchMode.externalApplication),
                  style: TextButton.styleFrom(
                      foregroundColor: p.skins.chipInk,
                      minimumSize: const Size(44, 44),
                      visualDensity: VisualDensity.standard),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(l.rfOpenLink),
                ),
              ),
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(_error!,
                      style: GoogleFonts.manrope(
                          fontSize: 13, color: p.skins.dangerInk)),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// What the property page and Update Sebastian say about a link: what is wrong,
/// the link itself, "Fix link" and a quiet "Try again"; or that it is being
/// read. Nothing when the link is fine.
class LinkBanner extends StatefulWidget {
  final Map<String, dynamic> home;
  final VoidCallback onSent;
  const LinkBanner({super.key, required this.home, required this.onSent});

  @override
  State<LinkBanner> createState() => _LinkBannerState();
}

class _LinkBannerState extends State<LinkBanner> {
  bool _busy = false;

  Future<void> _again() async {
    if (_busy) return;
    setState(() => _busy = true);
    final l = AppLocalizations.of(context);
    final error = await retryScrape(l, widget.home['id'] as String)('');
    if (!mounted) return;
    setState(() => _busy = false);
    if (error == null) {
      widget.onSent();
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = linkState(widget.home);
    if (state == LinkState.ok) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final reading = state == LinkState.reading;
    final partly = state == LinkState.degraded && linkReadPartly(widget.home);
    final url = widget.home['airbnb_url'] as String? ?? '';
    // Not an Airbnb listing at all: said as it is, and "Try again" left out.
    final unusable = linkIssueText(l, url);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.warning.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.warning.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            if (reading)
              const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
            else
              Icon(Icons.link_off_rounded, size: 18, color: p.skins.warningInk),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                reading
                    ? l.r3Rereading
                    : (partly ? l.rfLinkPartlyHead : l.rfLinkBlockedHead),
                style: GoogleFonts.manrope(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary),
              ),
            ),
          ]),
          if (!reading) ...[
            const SizedBox(height: 4),
            Text(
              state == LinkState.blocked
                  ? unusable ?? l.rfLinkBlockedSub
                  : l.rfLinkWorksSub,
              style: GoogleFonts.manrope(fontSize: 12, color: p.textSecondary),
            ),
          ],
          if (url.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(url,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.manrope(fontSize: 12, color: p.textPrimary)),
          ],
          if (!reading) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              FilledButton(
                onPressed: () => showLinkFix(context, widget.home,
                    onSent: widget.onSent),
                style: FilledButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    visualDensity: VisualDensity.standard),
                child: Text(l.rfFixLink),
              ),
              if (unusable == null)
                TextButton(
                  onPressed: _busy ? null : _again,
                  style: TextButton.styleFrom(
                      foregroundColor: p.skins.chipInk,
                      minimumSize: const Size(44, 44),
                      visualDensity: VisualDensity.standard),
                  child: Text(l.rfTryAgain),
                ),
            ]),
          ],
        ],
      ),
    );
  }
}
