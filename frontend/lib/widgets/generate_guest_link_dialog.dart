import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;
import 'app_window.dart';
import 'chat_live_dialog.dart';
import 'guest_links.dart';
import 'guest_message_editor.dart';
import 'guest_stay_fields.dart';
import 'walkthrough_highlight.dart';
import 'walkthrough_tip_panel.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../utils/guest_link_sheet.dart';
import '../utils/property_phase.dart';
import '../utils/relative_time.dart';
import '../utils/walkthrough_prefs.dart';

/// The new-guest-link sheet: the form, then the links.
class GenerateGuestLinkDialog extends StatefulWidget {
  /// The home the host came from; null when opened from the shell's button.
  final Map<String, dynamic>? property;

  /// The host's homes, live, so the home can be picked or changed. Without it
  /// the sheet stays on [property].
  final DashboardData? data;
  final VoidCallback? onCreated;
  final bool isDev;

  const GenerateGuestLinkDialog({
    super.key,
    this.property,
    this.data,
    this.onCreated,
    this.isDev = false,
  }) : assert(property != null || data != null);

  @override
  State<GenerateGuestLinkDialog> createState() =>
      _GenerateGuestLinkDialogState();
}

class _GenerateGuestLinkDialogState extends State<GenerateGuestLinkDialog> {
  final _nameController = TextEditingController();
  // Check-in/out dates (start empty) + times (pre-filled from the listing).
  final _stay = GuestStayController();
  String? _homeId;
  // The picked listing's time zone + check-in/out times; null until loaded
  // (Create fetches it itself if the early load failed).
  Map<String, dynamic>? _defaults;
  bool _loading = false;
  String? _error;
  // Set once the link exists. The home, name and dates are kept as they were
  // then: the home can be renamed or deleted while the links are on screen.
  Map<String, dynamic>? _result; // {booking_id, guest_chat_url, *_link}
  Map<String, dynamic> _madeHome = const {};
  String _madeFor = '';
  String _madeDates = '';
  // The row that just copied / could not copy.
  String? _copied;
  static const _wholeMessage = 'message';
  String? _failed;
  // How the message is worded; null until the host has seen it once.
  GuestMessage? _message = GuestMessage.fromMetadata(
      Supabase.instance.client.auth.currentUser?.userMetadata);
  bool _editingMessage = false;
  bool _messageNotKept = false;
  // The links take the focus Create had: with a screen reader on, the button
  // leaving would drop the focus and Esc with it.
  final _shareFocus = FocusNode();

  // Part C steps 1-2 of the post-training walkthrough (steps 3-9 continue in
  // ChatLiveDialog once "Open the chat" is used — see walkthrough.md).
  // Fires once ever, across all properties, on the first-ever guest link
  // generated. Docked via a real Overlay entry for the same reason as Part B
  // (property_detail_drawer.dart's _wtOverlay) — never nest the tip panel
  // inside this dialog's own showDialog route.
  bool _wtActive = false;
  bool _wtStarted = false;
  final _wtDockLink = LayerLink();
  OverlayEntry? _wtOverlay;
  final _wtStepNotifier = ValueNotifier<int?>(null);

  List<Map<String, dynamic>> get _homes =>
      widget.data?.properties ?? [widget.property!];

  Map<String, dynamic>? get _home =>
      _homes.where((h) => h['id'] == _homeId).firstOrNull;

  // Only the live list can tell that a home stopped being ready.
  bool _blocked(Map<String, dynamic> home) =>
      widget.data != null && !isPropertyReady(home);

  // During the walkthrough only the next step is clickable. Below 1000 px its
  // tip is hidden, and nothing may stay locked without a visible reason.
  bool get _wtLocks => _wtActive && MediaQuery.sizeOf(context).width >= 1000;

  String _homeName(AppLocalizations l10n, Map<String, dynamic> home) =>
      home['name'] as String? ?? l10n.dashProperty;

  @override
  void initState() {
    super.initState();
    _homeId = preselectedHome(widget.property, _homes)?['id'] as String?;
    _stay.addListener(() {
      if (mounted) setState(() {});
    });
    _loadDefaults();
    _maybeStartWalkthrough();
  }

  /// Pre-fill the check-in/out times from the listing. Best effort: dates still
  /// work without it, and Create asks again if this didn't land.
  Future<void> _loadDefaults() async {
    final id = _homeId;
    if (id == null) return;
    try {
      final d = await GuestStayApi.defaults(id);
      // Another home was picked meanwhile: these are not its times.
      if (!mounted || id != _homeId) return;
      _defaults = d;
      _stay.fillTimes(d);
    } catch (_) {/* retried by _generate */}
  }

  void _pickHome(String? id) {
    if (id == null || id == _homeId) return;
    setState(() {
      _homeId = id;
      _defaults = null;
      _error = null;
    });
    // The times belong to the listing; the name and dates to the guest.
    _stay.checkInTime.clear();
    _stay.checkOutTime.clear();
    _loadDefaults();
    _maybeStartWalkthrough();
  }

  Future<void> _maybeStartWalkthrough() async {
    if (widget.isDev) return;
    final seen = await WalkthroughPrefs.isGuestLinkWalkthroughSeen();
    // It needs a home to make the link for, so it waits for one to be picked.
    if (seen || !mounted || _wtStarted || _homeId == null || _result != null) {
      return;
    }
    // The tip panel explaining each step is hidden below this width (see the
    // ValueListenableBuilder's own screenW < 1000 check below) — never start
    // the walkthrough at all on a narrow viewport, rather than locking the
    // window with no visible explanation of why.
    if (MediaQuery.sizeOf(context).width < 1000) return;
    final today = DateTime.now();
    setState(() {
      _wtStarted = true;
      _wtActive = true;
      if (_nameController.text.trim().isEmpty) {
        _nameController.text = 'Test walkthrough';
      }
      // The walkthrough tip just says "hit Create link", so the dates it
      // would otherwise wait for are filled in too (today -> today + 2 days).
      if (_stay.checkInDate.text.isEmpty) {
        _stay.checkInDate.text = GuestStayController.formatDate(today);
      }
      if (_stay.checkOutDate.text.isEmpty) {
        _stay.checkOutDate.text =
            GuestStayController.formatDate(today.add(const Duration(days: 2)));
      }
    });
    _wtStepNotifier.value = 0;
  }

  void _wtClose() {
    setState(() => _wtActive = false);
    _wtStepNotifier.value = null;
  }

  void _wtNext() {
    if (_result == null) {
      _generate();
    } else {
      _openHostChat();
    }
  }

  void _ensureWtOverlayInserted() {
    if (_wtOverlay != null) return;
    final entry = OverlayEntry(builder: (overlayContext) {
      return ValueListenableBuilder<int?>(
        valueListenable: _wtStepNotifier,
        builder: (_, step, __) {
          final screenW = MediaQuery.of(overlayContext).size.width;
          if (step == null || screenW < 1000) return const SizedBox.shrink();
          final l10n = AppLocalizations.of(overlayContext);
          return Positioned(
            width: 300,
            child: CompositedTransformFollower(
              link: _wtDockLink,
              showWhenUnlinked: false,
              targetAnchor: Alignment.topRight,
              followerAnchor: Alignment.topLeft,
              // 26, not 20: step 2's WalkthroughHighlight wrap adds 6px of
              // its own padding around the target box, which had eaten into
              // the tail's clearance without anyone re-tuning this offset.
              offset: const Offset(26, 0),
              child: WalkthroughTipPanel(
                stepIndex: step,
                stepCount: 9,
                title: step == 0 ? l10n.r7TipTitle : null,
                body: step == 0
                    ? TextSpan(text: l10n.r7TipName)
                    : TextSpan(children: [
                        TextSpan(text: l10n.r7TipLinksStart),
                        TextSpan(
                            text: l10n.r7TipLinksMe,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        TextSpan(text: l10n.r7TipLinksEnd),
                      ]),
                onNext: _wtNext,
                onClose: _wtClose,
                isLast: false,
                pointerSide: WalkthroughPointerSide.left,
                pointerCenter: 28,
              ),
            ),
          );
        },
      );
    });
    _wtOverlay = entry;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Overlay.of(context, rootOverlay: true).insert(entry);
    });
  }

  @override
  void dispose() {
    _wtOverlay?.remove();
    _wtOverlay = null;
    _wtStepNotifier.dispose();
    _nameController.dispose();
    _shareFocus.dispose();
    _stay.dispose();
    super.dispose();
  }

  /// [addLater] = make the link without dates (the backend gives it a
  /// provisional end; the host sets the dates later from the live chat).
  Future<void> _generate({bool addLater = false}) async {
    final home = _home;
    if (_loading ||
        home == null ||
        _blocked(home) ||
        (!addLater && !_stay.complete)) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final id = home['id'] as String;
    final name = _nameController.text.trim();
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    setState(() {
      _loading = true;
      _error = null;
    });
    var sent = false; // once true, a lost answer can hide a created guest
    try {
      final body = <String, dynamic>{
        'property_id': id,
        'guest_name': name.isEmpty ? 'Guest' : name,
      };
      var dates = l10n.r7NoDates;
      if (!addLater) {
        if (_defaults == null) {
          _defaults = await GuestStayApi.defaults(id);
          if (mounted) _stay.fillTimes(_defaults!);
        }
        final tz = _defaults!['timezone'] as String?;
        if (tz == null) {
          if (mounted) setState(() => _error = l10n.r7ErrorNoTimezone);
          return;
        }
        body.addAll(_stay.toBody(tz));
        dates = dayRange(
            GuestStayController.parseDate(_stay.checkInDate.text)!,
            GuestStayController.parseDate(_stay.checkOutDate.text)!,
            l10n.localeName);
      }
      sent = true;
      final made = await ApiClient.postJson('/api/guests', body,
          bearer: token, retryOnDrop: false);
      widget.onCreated?.call();
      if (!mounted) return;
      setState(() {
        _result = made;
        _madeHome = home;
        _madeFor = name;
        _madeDates = dates;
      });
      if (_wtActive) _wtStepNotifier.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Only then: without one it would just draw a focus ring on the button.
        if (mounted && SemanticsBinding.instance.semanticsEnabled) {
          _shareFocus.requestFocus();
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = _errorText(l10n, e, sent));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _errorText(AppLocalizations l10n, Object e, bool sent) {
    if (e is ServerException && e.statusCode == 401) return l10n.r7ErrorSession;
    // The backend (or the app) answered with a reason: nothing was created.
    if (e is ServerException && e.statusCode < 500) return e.userMessage;
    if (e is NotFoundException) return e.userMessage;
    if (e is ConfigurationException) return e.userMessage;
    return sent ? l10n.r7ErrorMaybeMade : l10n.r7ErrorNotSent;
  }

  /// Used at once; kept in the account for the next guest.
  // Sent as it was: that is the answer to "do you like it?".
  void _keepAsIs() {
    if (_message == null && !_wtActive) _saveMessage(const GuestMessage());
  }

  Future<void> _saveMessage(GuestMessage message) async {
    // Shared as it was: if that isn't kept, the question comes back, no more.
    final edited = _editingMessage;
    setState(() {
      _message = message;
      _editingMessage = false;
      _messageNotKept = false;
    });
    try {
      await Supabase.instance.client.auth
          .updateUser(UserAttributes(data: message.toMetadata()))
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      // In the sheet: a snackbar would sit behind it.
      if (mounted && edited) setState(() => _messageNotKept = true);
    }
  }

  void _openHostChat() {
    final bookingId = _result!['booking_id'] as String;
    final propertyId = _madeHome['id'] as String;
    final propertyName = _madeHome['name'] as String? ?? '';
    final continueWalkthrough = _wtActive;
    Navigator.of(context).pop();
    ChatLiveDialog.show(
      context,
      bookingId: bookingId,
      propertyId: propertyId,
      propertyName: propertyName,
      continueWalkthrough: continueWalkthrough,
    );
  }

  Future<void> _copy(String channel, String url) async {
    final ok = await copyText(url);
    if (!mounted) return;
    setState(() {
      _copied = ok ? channel : null;
      _failed = ok ? null : channel;
    });
    if (ok) {
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted && _copied == channel) setState(() => _copied = null);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final made = _result != null;
    _ensureWtOverlayInserted();
    return ListenableBuilder(
      listenable: Listenable.merge([widget.data]),
      builder: (context, _) => AppWindow(
        title: !made
            ? l10n.r7Title
            : _madeFor.isEmpty
                ? l10n.r7ReadyTitleNoName
                : l10n.r7ReadyTitle(_madeFor),
        quietLine: made ? '${_homeName(l10n, _madeHome)} · $_madeDates' : null,
        closeOnOutsideTap: true,
        locked: _wtLocks,
        // 348 px of content: the 300 px tip still fits beside it at 1000.
        maxWidth: 396,
        // The LayerLink target wraps the content, a tightly sized box, so the
        // tip docks beside it and not beside the whole route.
        child: CompositedTransformTarget(
          link: _wtDockLink,
          child: made ? _wtRing(_links(l10n)) : _form(l10n),
        ),
      ),
    );
  }

  // The walkthrough's ring takes room on all four sides. Without a walkthrough
  // only its height is kept, so buttons and links are as wide as the fields.
  Widget _wtRing(Widget child) => _wtActive
      ? WalkthroughHighlight(active: true, child: child)
      : Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: child);

  Widget _form(AppLocalizations l10n) {
    final p = context.palette;
    final home = _home;
    final blocked = home != null && _blocked(home);
    final canCreate = !_loading && home != null && !blocked;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _picker(l10n, home),
        if (blocked) ...[
          const SizedBox(height: 4),
          Text(homeNotReadyReason(l10n, home),
              style: GoogleFonts.manrope(fontSize: 13, color: p.textSecondary)),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _nameController,
          decoration: InputDecoration(
            labelText: l10n.r7GuestName,
            hintText: l10n.r7GuestNameHint,
            border: const OutlineInputBorder(),
          ),
          // On a phone the keyboard would cover the home picker.
          autofocus: MediaQuery.sizeOf(context).width >= AppWindow.sheetBelow,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _generate(),
        ),
        const SizedBox(height: 12),
        GuestStayFields(controller: _stay, tiles: true),
        const SizedBox(height: 4),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Tooltip(
            message: l10n.r7AddLaterTip,
            waitDuration: const Duration(milliseconds: 500),
            child: TextButton(
              onPressed: (_wtLocks || !canCreate)
                  ? null
                  : () => _generate(addLater: true),
              child: Text(l10n.r7AddLater),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: Text(_error!,
                style: GoogleFonts.manrope(fontSize: 13, color: p.danger)),
          ),
        ],
        const SizedBox(height: 8),
        _wtRing(
          FilledButton(
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: (canCreate && _stay.complete) ? _generate : null,
            child: _loading
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: p.textMuted,
                        semanticsLabel: l10n.r7Create))
                : Text(l10n.r7Create),
          ),
        ),
      ],
    );
  }

  Widget _picker(AppLocalizations l10n, Map<String, dynamic>? home) {
    final p = context.palette;
    // Ready homes first, the others greyed with the reason.
    final homes = [
      ..._homes.where((h) => !_blocked(h)),
      ..._homes.where(_blocked),
    ];
    Widget name(Map<String, dynamic> h, Color color) => Text(
          _homeName(l10n, h),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.manrope(fontSize: 14, color: color),
        );
    // The whole field opens the list; merged so the button is named after its
    // label and the picked home.
    return MergeSemantics(
      child: DropdownButtonFormField<String>(
        initialValue: home?['id'] as String?,
        isExpanded: true,
        itemHeight: null,
        dropdownColor: p.surface,
        decoration: InputDecoration(
          labelText: l10n.dashProperty,
          border: const OutlineInputBorder(),
        ),
        disabledHint: home == null ? null : name(home, p.textPrimary),
        onChanged: (widget.data == null || _loading || homes.isEmpty)
            ? null
            : _pickHome,
        selectedItemBuilder: (_) =>
            [for (final h in homes) name(h, p.textPrimary)],
        items: [
          for (final h in homes)
            DropdownMenuItem(
              value: h['id'] as String,
              enabled: !_blocked(h),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Explicit colours: the reason has to be readable.
                    name(h, _blocked(h) ? p.textSecondary : p.textPrimary),
                    if (_blocked(h))
                      Text(homeNotReadyReason(l10n, h),
                          style: GoogleFonts.manrope(
                              fontSize: 11, color: p.textSecondary)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _links(AppLocalizations l10n) {
    final p = context.palette;
    final links = [
      (Icons.chat_outlined, 'WhatsApp', _result!['whatsapp_link'] as String?),
      (Icons.send_outlined, 'Telegram', _result!['telegram_link'] as String?),
      (
        Icons.language_rounded,
        l10n.r7WebChat,
        _result!['guest_chat_url'] as String?
      ),
    ].where((l) => l.$3 != null && l.$3!.isNotEmpty).toList();
    final message = shareMessage(l10n, _result!, _madeFor,
        web.window.location.origin, _message ?? const GuestMessage());
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Above the rows: it says what "Copy" copies.
        Text(
          l10n.r7Answers,
          style: GoogleFonts.manrope(fontSize: 13, color: p.textSecondary),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: p.border),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              for (final (i, (icon, channel, url)) in links.indexed) ...[
                if (i > 0) Divider(height: 1, color: p.border),
                _linkRow(l10n, icon, channel, url!),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        // What will be sent, always in view. Not in the walkthrough: its tip
        // talks about the links.
        if (message != null && _editingMessage)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: GuestMessageEditor(
                initial: _message ?? const GuestMessage(),
                onSave: _saveMessage),
          )
        else if (message != null && !_wtActive)
          _messageCard(l10n, message),
        if (message != null && !_editingMessage)
          FilledButton(
            focusNode: _shareFocus,
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            // Opened straight from the tap, so no pop-up blocker steps in.
            onPressed: () {
              web.window.open(whatsappShareUrl(message), '_blank', 'noopener');
              _keepAsIs();
            },
            child: Text(l10n.r7Share),
          ),
        // For Airbnb, e-mail or anywhere else.
        if (message != null && !_editingMessage && !_wtActive) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: _copied == _wholeMessage ? p.success : null,
            ),
            onPressed: () {
              _copy(_wholeMessage, message);
              _keepAsIs();
            },
            child: Text(
                _copied == _wholeMessage ? l10n.msgCopied : l10n.msgCopy),
          ),
          if (_failed == _wholeMessage) ManualCopy(message),
        ],
        const SizedBox(height: 4),
        Center(
          child: _wtRing(
            TextButton(
              onPressed: _openHostChat,
              child: Text(l10n.r7OpenChat),
            ),
          ),
        ),
      ],
    );
  }

  Widget _messageCard(AppLocalizations l10n, String message) {
    final p = context.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(_message == null ? l10n.msgAsk : l10n.msgYours,
                    style: GoogleFonts.manrope(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary)),
              ),
              TextButton(
                onPressed: () => setState(() => _editingMessage = true),
                child: Text(l10n.msgEdit),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(message,
                style: GoogleFonts.manrope(
                    fontSize: 13, height: 1.45, color: p.textSecondary)),
          ),
          if (_messageNotKept)
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(l10n.msgSaveFailed,
                    style: GoogleFonts.manrope(fontSize: 13, color: p.danger)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _linkRow(
      AppLocalizations l10n, IconData icon, String channel, String url) {
    final p = context.palette;
    final copied = _copied == channel;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: p.textSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(channel,
                    style: GoogleFonts.manrope(
                        fontSize: 14, color: p.textPrimary)),
              ),
              // "Copy" alone repeats three times, so the screen-reader label
              // names the row.
              Semantics(
                button: true,
                label: copied
                    ? l10n.r7CopiedNamed(channel)
                    : l10n.r7CopyNamed(channel),
                onTap: () => _copy(channel, url),
                excludeSemantics: true,
                child: OutlinedButton(
                  onPressed: () => _copy(channel, url),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: copied ? p.success : p.primary,
                    side: BorderSide(color: copied ? p.success : p.border),
                    minimumSize: const Size(88, 44),
                  ),
                  child: Text(copied ? l10n.r7Copied : l10n.r7Copy),
                ),
              ),
            ],
          ),
          if (_failed == channel) ManualCopy(url),
        ],
      ),
    );
  }
}
