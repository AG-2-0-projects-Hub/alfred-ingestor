import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../utils/guest_state.dart';
import '../utils/home_summary.dart';
import '../utils/property_phase.dart';
import '../utils/relative_time.dart';
import 'alfred_writing.dart';
import 'attention_row.dart';
import 'conversation_pill.dart';
import 'property/link_fix.dart';
import 'property_card.dart';

/// The home's own state in one line, here and on the Properties row; null when
/// there is nothing to say about it.
String? homeSetupLine(AppLocalizations l10n, Map<String, dynamic> home) {
  final phase = propertyPhase(home);
  if (phase == PropertyPhase.processing) return l10n.homeLineTraining;
  if (linkState(home) == LinkState.reading) return l10n.r3Rereading;
  return switch (setupNeed(home)) {
    HomeNeed.conflict => l10n.homeLineConflict,
    HomeNeed.failed => l10n.homeLineError,
    HomeNeed.stopped => l10n.homeLineStalled,
    HomeNeed.link => linkReadPartly(home) && linkState(home) == LinkState.degraded
        ? l10n.rfLinkPartlyLine
        : l10n.rfLinkBlockedLine,
    _ => phase == PropertyPhase.other ? l10n.homeLineOther : null,
  };
}

/// The line for a guest who is waiting for the host, here and on the row.
String needsHostLine(
    AppLocalizations l10n, String guest, Map<String, dynamic>? message,
    {required bool emergency}) {
  if (!emergency) return l10n.homeLineWaiting(guest);
  final said = messagePreview(l10n, message);
  return switch (message?['message_type']) {
    'image' => l10n.homeLinePhoto(guest),
    'audio' => l10n.homeLineVoice(guest),
    _ => said == null
        ? l10n.homeLineUrgent(guest)
        : l10n.homeLineSaid(guest, said),
  };
}

/// A home on Home (restyle R1): photo, state tag, "N chats", name, the guest
/// who matters most, one quiet line and one way in. Every other action is on its
/// row in Properties. Phase and state come from the same rules as that row; which guest it speaks about is [cardGuest].
class HomeCard extends StatefulWidget {
  // Labels that sit on the photo are dark glass in both themes.
  static const _onPhoto = Color(0xBD160C24);
  static const _onPhotoInk = Color(0xFFF4EFF8);

  final DashboardData data;
  final Map<String, dynamic> property;
  const HomeCard({super.key, required this.data, required this.property});

  @override
  State<HomeCard> createState() => _HomeCardState();
}

class _HomeCardState extends State<HomeCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final data = widget.data;
    final home = widget.property;
    final id = home['id'] as String;
    final name = home['name'] as String? ?? l10n.dashProperty;
    final convs = data.conversationPreviews[id] ?? const [];
    final now = DateTime.now();
    bool active(String c) => AlfredActivity.instance.isActive(c, now);
    final guest = cardGuest(convs, alfredActive: active, now: now);
    final state = homeCardState(convs, alfredActive: active, now: now);
    final phase = propertyPhase(home);
    final need = setupNeed(home);
    final conv = guest.conv;
    final needsHost =
        guest.line == CardLine.emergency || guest.line == CardLine.needs;
    final training = phase == PropertyPhase.processing;
    final hint = data.showStep0Hint(home);

    // The home's own state speaks unless a guest is waiting for the host.
    final setupLine = homeSetupLine(l10n, home);
    final line = needsHost || setupLine == null
        ? _guestLine(l10n, convs, conv, guest.line, now)
        : setupLine;

    final Widget? tag = needsHost
        ? (guest.line == CardLine.emergency
            ? StateTag.urgent(p, l10n)
            : StateTag.needs(p, l10n))
        : need == HomeNeed.link && !training
            ? StateTag(
                label: l10n.homeTagLink,
                fill: Color.alphaBlend(p.warningContainer, p.surface),
                ink: p.warning)
            : setupLine != null
                ? null
                : _guestTag(p, l10n, conv, guest.line);

    final setupLabel = switch (need) {
      HomeNeed.stopped => (l10n.homeContinue, p.skins.warningInk),
      HomeNeed.failed => (l10n.homeRetry, p.skins.dangerInk),
      HomeNeed.conflict => (l10n.homeReview, p.skins.warningInk),
      HomeNeed.link => (l10n.rfFixLink, p.skins.warningInk),
      _ => null,
    };
    // Home is about guests: a ready home opens its chats and "New Guest Link"
    // (founder, 2026-12-20); the details are on Properties. A setup step and
    // the walkthrough's first tip ("Open" shows the training) need the details.
    void open() => phase == PropertyPhase.ready && setupLabel == null && !hint
        ? data.openExpandedView(home)
        : data.openDrawer(home);
    // The one way in: the setup step, else "Open"; nothing while training.
    final Widget? action = training
        ? null
        : setupLabel != null
            ? OutlinedButton(
                // A broken link is fixed right here; the card still opens
                // the details.
                onPressed: need == HomeNeed.link
                    ? () => showLinkFix(context, home,
                        onSent: () => data.loadProperties(silent: true))
                    : open,
                style: _outline(setupLabel.$2),
                child: Text(setupLabel.$1,
                    semanticsLabel: '${setupLabel.$1}: $name'),
              )
            : _hinted(
                p,
                hint,
                TextButton(
                  onPressed: open,
                  style: TextButton.styleFrom(
                      foregroundColor: p.skins.chipInk,
                      minimumSize: const Size(44, 44)),
                  child: Text(l10n.homeOpen,
                      semanticsLabel: l10n.homeOpenNamed(name)),
                ),
              );
    final showChip = conv != null && guest.line != CardLine.ended;
    final showLink = phase == PropertyPhase.ready && (!showChip || hint);
    final Widget? link = showLink
        ? _hinted(
            p,
            hint,
            OutlinedButton(
              onPressed: () => data.openGuestLink(home),
              style: _outline(p.skins.chipInk),
              child: Text(l10n.homeGuestLink,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          )
        : null;

    final skin = cardSkin(p.skins, state);
    final media = (home['master_json'] as Map?)?['media'] as Map?;
    final hover = _hovered && !training;

    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: cardWash(p, state, hovered: hover),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(fit: StackFit.expand, children: [
              HeroImage(
                  propertyId: id,
                  status: home['status'] as String? ?? '',
                  fallbackUrl: media?['thumbnail_url'] as String?),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 70,
                // The photo melts into the card's state colour.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        skin.fill.withValues(alpha: 0.95),
                        skin.fill.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
              if (convs.isNotEmpty)
                Positioned(
                  top: 10,
                  left: 12,
                  child: StateTag(
                      label: l10n.homeChatCount(convs.length),
                      fill: HomeCard._onPhoto,
                      ink: HomeCard._onPhotoInk),
                ),
              if (tag != null) Positioned(top: 10, right: 12, child: tag),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.marcellus(
                        fontSize: 21, height: 1.15, color: p.textPrimary)),
                if (showChip) ...[
                  const SizedBox(height: 4),
                  Row(children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _GuestChip(data: data, conv: conv),
                      ),
                    ),
                    if (action != null) ...[const SizedBox(width: 8), action],
                  ]),
                ],
                const SizedBox(height: 4),
                Text(line,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.manrope(
                        fontSize: 13, color: p.textPrimary)),
                if (link != null || (!showChip && action != null)) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: link ?? const SizedBox.shrink(),
                      ),
                    ),
                    if (!showChip && action != null) ...[
                      const SizedBox(width: 8),
                      action,
                    ],
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    // Tapping anywhere is a shortcut for the button; keyboard and screen
    // readers use the button itself. A first training has nowhere to go yet.
    if (training) return card;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        excludeFromSemantics: true,
        onTap: open,
        child: card,
      ),
    );
  }

  /// "Ayer" and "Ahora mismo" sit inside a sentence here.
  String _midSentence(AppLocalizations l10n, String when) =>
      when == l10n.timeYesterday || when == l10n.timeJustNow
          ? when.toLowerCase()
          : when;

  ButtonStyle _outline(Color ink) => OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: ink.withValues(alpha: 0.5)),
        minimumSize: const Size(44, 44),
      );

  /// The walkthrough's gold ring on the buttons its first tip names.
  Widget _hinted(AppPalette p, bool hint, Widget child) => hint
      ? DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: p.hand, width: 2),
            borderRadius: BorderRadius.circular(10),
            boxShadow: p.glowNeedsYou,
          ),
          child: child,
        )
      : child;

  Widget? _guestTag(AppPalette p, AppLocalizations l10n,
          Map<String, dynamic>? conv, CardLine line) =>
      switch (line) {
        CardLine.writing => Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(100),
            ),
            child: const AlfredDots(),
          ),
        CardLine.answering => StateTag(
            label: l10n.homeTagAnswering,
            fill: Color.alphaBlend(p.accentContainer, p.surface),
            ink: p.accent),
        CardLine.inStay => StateTag(
            label: l10n.homeTagAutopilot,
            fill: HomeCard._onPhoto,
            ink: HomeCard._onPhotoInk,
            dot: const Color(0xFF90CEA8)),
        _ => null,
      };

  String _guestLine(
      AppLocalizations l10n,
      List<Map<String, dynamic>> convs,
      Map<String, dynamic>? conv,
      CardLine line,
      DateTime now) {
    if (conv == null) return l10n.homeLineNoGuests;
    final name = conv['guestName'] as String? ?? 'Guest';
    final message =
        widget.data.lastGuestMessage(conv['id'] as String? ?? '');
    String dates() {
      final from = parseTime(conv['stay_check_in']);
      final to = parseTime(conv['stay_check_out']);
      return from == null || to == null
          ? ''
          : dayRange(from, to, l10n.localeName);
    }

    switch (line) {
      case CardLine.emergency:
      case CardLine.needs:
        return needsHostLine(l10n, name, message,
            emergency: line == CardLine.emergency);
      case CardLine.writing:
        return l10n.homeLineWriting(name);
      case CardLine.answering:
        return l10n.homeLineAnswering(name);
      case CardLine.inStay:
        final names = [
          for (final c in convs)
            if (inStay(c, now)) c['guestName'] as String? ?? 'Guest',
        ];
        final joined = names.length < 2
            ? names.join()
            : l10n.homeNamesAnd(
                names.sublist(0, names.length - 1).join(', '), names.last);
        return l10n.homeLineInStay(names.length, joined, dates());
      case CardLine.upcoming:
        return l10n.homeLineUpcoming(name, dates());
      case CardLine.wrote:
        final at = parseTime(message?['created_at']);
        return at == null
            ? l10n.homeLineWroteNoTime(name)
            : l10n.homeLineWroteAt(name, _midSentence(l10n, relativeTime(at, l10n)));
      case CardLine.unused:
        return l10n.homeLineUnused(name);
      case CardLine.ended:
        return l10n.homeLineEnded(name);
      case CardLine.none:
        return l10n.homeLineNoGuests;
    }
  }
}

/// The guest the card is about, in their state's colour; opens their chat.
class _GuestChip extends StatelessWidget {
  final DashboardData data;
  final Map<String, dynamic> conv;
  const _GuestChip({required this.data, required this.conv});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final name = conv['guestName'] as String? ?? 'Guest';
    final now = DateTime.now();
    final skin = pillSkin(
        p.skins,
        guestState(conv,
            alfredActive: AlfredActivity.instance
                .isActive(conv['id'] as String? ?? '', now),
            now: now));
    final radius = BorderRadius.circular(100);
    return Semantics(
      button: true,
      label: l10n.homeOpenChat(name),
      excludeSemantics: true,
      onTap: _open,
      child: Material(
        color: skin.fill,
        shape: RoundedRectangleBorder(
            borderRadius: radius, side: BorderSide(color: skin.line)),
        child: InkWell(
          borderRadius: radius,
          onTap: _open,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              CircleAvatar(
                radius: 9,
                backgroundColor: p.textPrimary.withValues(alpha: 0.14),
                child: Text(
                  name.characters.isEmpty
                      ? '?'
                      : name.characters.first.toUpperCase(),
                  style: GoogleFonts.manrope(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.manrope(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  void _open() => data.openChatLive(
      conv['booking_id'] as String? ?? '',
      conv['property_id'] as String? ?? '',
      here: true);
}
