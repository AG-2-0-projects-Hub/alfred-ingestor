import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import '../utils/home_summary.dart';
import '../utils/property_phase.dart';
import '../widgets/aurora_background.dart';
import '../widgets/chat_row.dart';
import '../widgets/larium_logo.dart';
import '../widgets/notification_panel.dart';
import '../widgets/shell_glass.dart';
import '../widgets/shell_nav.dart';
import 'tabs/chats_tab.dart';
import 'tabs/home_tab.dart';
import 'tabs/profile_tab.dart';
import 'tabs/properties_tab.dart';

enum _Sheet { none, reply, newLink, bell }

/// The host's frame (R0, 2026-12-18): four tabs (Home, Chats, Properties,
/// Profile), a floating bar with a raised gold button below 900 px, a left
/// sidebar from 900 px. It owns the one [DashboardData], so the realtime
/// streams, the 10 s poll, the escalation alerts and the training popups run
/// once whichever tab is open. Every route that used to open the dashboard
/// opens this. Never put a tab in the URL: `/chat` is the guest route.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _wide = 900.0;
  // Phone insets the tabs scroll under: the top pill (16 + 56 + 8) and the bar
  // (16 + 64, the raised button's 20 px and a 28 px breathing gap).
  static const _phoneTop = 80.0;
  static const _phoneBottom = 128.0;
  static const _fade = 44.0;

  late final DashboardData _data;
  final _stackKey = GlobalKey();
  int _tab = shellTabHome;
  // A tab is built the first time it is shown, then kept (state, scroll).
  final Set<int> _visited = {shellTabHome};
  _Sheet _sheet = _Sheet.none;
  LocalHistoryEntry? _sheetEntry;

  @override
  void initState() {
    super.initState();
    _data = DashboardData(() => context)..init();
  }

  @override
  void dispose() {
    _data.dispose();
    super.dispose();
  }

  // ── Back button: one local history entry per tab change, so the browser's
  // back goes to the previous tab; a dialog is a route above and pops first.
  LocalHistoryEntry? _addBackEntry(VoidCallback onBack) {
    final route = ModalRoute.of(context);
    if (route == null) return null;
    late final LocalHistoryEntry e;
    e = LocalHistoryEntry(onRemove: () {
      if (mounted) onBack();
    });
    route.addLocalHistoryEntry(e);
    return e;
  }

  void _selectTab(int t) {
    _closeSheet();
    if (t == _tab) return;
    final from = _tab;
    setState(() {
      _tab = t;
      _visited.add(t);
    });
    _addBackEntry(() => setState(() => _tab = from));
  }

  void _openSheet(_Sheet s) {
    if (_sheet == s) return;
    _closeSheet();
    setState(() => _sheet = s);
    late final LocalHistoryEntry? e;
    e = _addBackEntry(() {
      if (_sheetEntry == e) {
        _sheetEntry = null;
        setState(() => _sheet = _Sheet.none);
      }
    });
    _sheetEntry = e;
  }

  void _closeSheet() {
    if (_sheet == _Sheet.none) return;
    final e = _sheetEntry;
    _sheetEntry = null;
    setState(() => _sheet = _Sheet.none);
    if (e != null) ModalRoute.of(context)?.removeLocalHistoryEntry(e);
  }

  // ── The bell ─────────────────────────────────────────────────────────────
  Widget _bell() => BellButton(
        dot: bellDot(_data.needsHostChats.length,
            homeNeeds(_data.properties, _data.homesWithLink)),
        open: _sheet == _Sheet.bell,
        onTap: () => _sheet == _Sheet.bell
            ? _closeSheet()
            : _openSheet(_Sheet.bell),
      );

  Widget _bellPanel(double maxHeight) => NotificationPanel(
      data: _data, onClose: _closeSheet, maxHeight: maxHeight);

  // ── The gold button ──────────────────────────────────────────────────────
  List<Map<String, dynamic>> get _ready =>
      _data.properties.where(isPropertyReady).toList();

  /// Reply: one chat needs the host = open it; several = pick from the list;
  /// none (resolved since the label drew) = nothing.
  void _onReply() {
    final chats = _data.needsHostChats;
    if (chats.isEmpty) {
      _closeSheet();
    } else if (chats.length == 1) {
      _closeSheet();
      final c = chats.first;
      _data.openChatLive(
          c['booking_id'] as String? ?? '', c['property_id'] as String? ?? '');
    } else if (_sheet == _Sheet.reply) {
      _closeSheet();
    } else {
      _openSheet(_Sheet.reply);
    }
  }

  /// "+ New link", today's rule: one home = its form; several = a list of the
  /// ready ones first, the others greyed with the reason.
  void _onNewLink() {
    final ready = _ready;
    if (ready.isEmpty) return;
    if (_data.properties.length == 1) {
      _data.openGuestLink(ready.first);
    } else if (_sheet == _Sheet.newLink) {
      _closeSheet();
    } else {
      _openSheet(_Sheet.newLink);
    }
  }

  /// The one-line reason next to a disabled button; null when enabled or still
  /// loading.
  String? _reason(AppLocalizations l10n) {
    if (!_data.loadedOnce || _ready.isNotEmpty) return null;
    final props = _data.properties;
    if (props.isEmpty) return l10n.shellNoHome;
    if (props.length == 1)
      return notReadyReason(l10n, propertyPhase(props.first));
    return l10n.shellNoReadyHome;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_data, themeController]),
      builder: (context, _) => Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: AuroraBackground(
          child: LayoutBuilder(
            builder: (context, c) =>
                c.maxWidth >= _wide ? _desktop(c) : _phone(c),
          ),
        ),
      ),
    );
  }

  Widget _tabBody(int i) {
    if (!_visited.contains(i)) return const SizedBox.shrink();
    final Widget w = switch (i) {
      shellTabHome => HomeTab(data: _data),
      shellTabChats => ChatsTab(data: _data),
      shellTabProperties => PropertiesTab(data: _data),
      _ => ProfileTab(data: _data),
    };
    return TickerMode(
      enabled: i == _tab,
      child: KeyedSubtree(key: ValueKey('tab$i'), child: w),
    );
  }

  Widget _tabs(EdgeInsets inset) => MediaQuery(
        data: MediaQuery.of(context).copyWith(padding: inset),
        child: IndexedStack(
          key: _stackKey,
          index: _tab,
          children: [for (var i = 0; i < 4; i++) _tabBody(i)],
        ),
      );

  String get _initial {
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    return email.isEmpty ? '?' : email[0].toUpperCase();
  }

  // ── Phone and tablet ─────────────────────────────────────────────────────
  Widget _phone(BoxConstraints c) {
    final mq = MediaQuery.of(context);
    final l10n = AppLocalizations.of(context);
    final safeTop = mq.viewPadding.top;
    final safeBottom = mq.viewPadding.bottom;
    final keyboard = mq.viewInsets.bottom > 0;
    final needs = _data.needsHostChats;
    final gold = pickGold(_data.properties, needs.length);
    final reply = gold == GoldKind.reply;
    final enabled = gold != GoldKind.none;
    final barBottom = 16 + safeBottom;
    final reason = _reason(l10n);

    // A chat resolved while the list is open: it disappears, and the sheet
    // closes itself once nothing needs the host.
    if (_sheet == _Sheet.reply && needs.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _closeSheet();
      });
    }

    final centre = ShellCentre(
      gold: reply || gold == GoldKind.newLink,
      enabled: enabled,
      icon: reply ? Icons.chat_rounded : Icons.add_link_rounded,
      label: reply ? l10n.shellReply : l10n.shellNewLink,
      onTap: reply ? _onReply : _onNewLink,
    );

    final stripH = barBottom + ShellBar.height + _fade;
    return Stack(
      children: [
        Positioned.fill(
          child: _tabs(EdgeInsets.fromLTRB(
              0, safeTop + _phoneTop, 0, safeBottom + _phoneBottom)),
        ),
        if (!keyboard)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: stripH,
            child: AuroraFadeStrip(
              fullSize: Size(c.maxWidth, c.maxHeight),
              height: stripH,
              solidFrom: _fade + 8,
            ),
          ),
        Positioned(
          top: safeTop + 16,
          left: 16,
          right: 16,
          height: 56,
          child: ShellGlass(
            radius: BorderRadius.circular(28),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                  children: [const LariumLogo(), const Spacer(), _bell()]),
            ),
          ),
        ),
        if (_sheet != _Sheet.none) ...[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closeSheet,
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.28)),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: barBottom + ShellBar.height + 28,
            child: _sheet == _Sheet.bell
                // Above the bar and clear of the status bar.
                ? _bellPanel(min(c.maxHeight * 0.7,
                    c.maxHeight - barBottom - ShellBar.height - 44 - safeTop))
                : _sheetPanel(c, l10n, needs),
          ),
        ],
        if (!keyboard && !enabled && reason != null && _sheet == _Sheet.none)
          Positioned(
            left: 24,
            right: 24,
            bottom: barBottom + ShellBar.height + 28,
            child: Center(
              child: ShellGlass(
                solid: true,
                radius: BorderRadius.circular(16),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    reason,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.manrope(
                        fontSize: 12, color: context.palette.textSecondary),
                  ),
                ),
              ),
            ),
          ),
        if (!keyboard)
          Positioned(
            left: 8,
            right: 8,
            bottom: barBottom,
            height: ShellBar.height,
            child: ShellBar(
              tab: _tab,
              onTab: _selectTab,
              badge: needs.length,
              centre: centre,
              initial: _initial,
              avatarUrl: _data.hostAvatarUrl,
            ),
          ),
      ],
    );
  }

  /// The small list above the bar: the chats that need the host (Reply) or the
  /// homes to make a link for (+ New link).
  Widget _sheetPanel(BoxConstraints c, AppLocalizations l10n,
      List<Map<String, dynamic>> needs) {
    final p = context.palette;
    final reply = _sheet == _Sheet.reply;
    final title = reply ? l10n.shellReplyTitle : l10n.shellNewLinkTitle;
    final List<Widget> rows;
    if (reply) {
      rows = [
        for (final conv in needs)
          ChatRow(
              key: ValueKey(conv['id'] ?? conv['booking_id']),
              data: _data,
              conv: conv,
              onBeforeOpen: _closeSheet),
      ];
    } else {
      final ready = _ready;
      final rest = _data.properties.where((x) => !isPropertyReady(x));
      rows = [
        for (final prop in ready)
          _homeRow(prop['name'] as String? ?? l10n.dashProperty, null, () {
            _closeSheet();
            _data.openGuestLink(prop);
          }),
        for (final prop in rest)
          _homeRow(prop['name'] as String? ?? l10n.dashProperty,
              notReadyReason(l10n, propertyPhase(prop)), null),
      ];
    }
    return Semantics(
      container: true,
      label: title,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: min(c.maxHeight * 0.5, 380)),
        child: ShellGlass(
          solid: true,
          radius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          style: GoogleFonts.marcellus(
                              fontSize: 17, color: p.textPrimary)),
                    ),
                    IconButton(
                      tooltip: l10n.dashClose,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: _closeSheet,
                    ),
                  ],
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(right: 8),
                    children: rows,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _homeRow(String name, String? why, VoidCallback? onTap) {
    final p = context.palette;
    return ListTile(
      enabled: onTap != null,
      contentPadding: EdgeInsets.zero,
      minVerticalPadding: 4,
      // Explicit colours: a disabled tile's own grey is unreadable, and the
      // reason is something the host has to read.
      title: Text(name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: onTap == null ? p.textSecondary : p.textPrimary)),
      subtitle: why == null
          ? null
          : Text(why, style: TextStyle(color: p.textSecondary)),
      onTap: onTap,
    );
  }

  // ── Desktop ──────────────────────────────────────────────────────────────
  Widget _desktop(BoxConstraints c) {
    final mq = MediaQuery.of(context);
    final l10n = AppLocalizations.of(context);
    final needs = _data.needsHostChats;
    final ready = _ready;
    final enabled = ready.isNotEmpty;
    return Row(
      // Stretch: the sidebar fills the height even though its content scrolls.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ShellSidebar(
          tab: _tab,
          onTab: _selectTab,
          badge: needs.length,
          newLink: _desktopNewLink(l10n, ready),
          reason: enabled ? null : _reason(l10n),
          initial: _initial,
          avatarUrl: _data.hostAvatarUrl,
        ),
        Expanded(
          // The bell sits in the content's top-right corner; its panel is
          // anchored under it and closes on a click outside.
          child: Stack(
            children: [
              Positioned.fill(
                child: _tabs(EdgeInsets.fromLTRB(0, mq.viewPadding.top + 24, 0,
                    mq.viewPadding.bottom + 24)),
              ),
              if (_sheet == _Sheet.bell)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _closeSheet,
                    child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.28)),
                  ),
                ),
              Positioned(
                top: mq.viewPadding.top + 20,
                right: 24,
                child: ShellGlass(
                    radius: BorderRadius.circular(22), child: _bell()),
              ),
              if (_sheet == _Sheet.bell)
                Positioned(
                  top: mq.viewPadding.top + 72,
                  right: 24,
                  width: min(420, c.maxWidth - 240 - 48),
                  child: _bellPanel(c.maxHeight - mq.viewPadding.top - 96),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _desktopNewLink(
      AppLocalizations l10n, List<Map<String, dynamic>> ready) {
    final p = context.palette;
    const icon = Icon(Icons.add_link_rounded, size: 18);
    final label = Text(l10n.shellNewLink);
    Widget wide(Widget b) => SizedBox(width: double.infinity, child: b);
    if (ready.isEmpty) {
      return wide(
          OutlinedButton.icon(onPressed: null, icon: icon, label: label));
    }
    if (_data.properties.length == 1) {
      return wide(FilledButton.icon(
          onPressed: () => _data.openGuestLink(ready.first),
          icon: icon,
          label: label));
    }
    final rest = _data.properties.where((x) => !isPropertyReady(x));
    return wide(MenuAnchor(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(p.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      builder: (context, controller, _) => FilledButton.icon(
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: icon,
        label: Row(mainAxisSize: MainAxisSize.min, children: [
          label,
          const Icon(Icons.arrow_drop_down_rounded, size: 20),
        ]),
      ),
      menuChildren: [
        for (final prop in ready)
          MenuItemButton(
            onPressed: () => _data.openGuestLink(prop),
            child: Text(prop['name'] as String? ?? l10n.dashProperty),
          ),
        for (final prop in rest)
          MenuItemButton(
            onPressed: null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Explicit colours, same reason as _homeRow.
                Text(prop['name'] as String? ?? l10n.dashProperty,
                    style: TextStyle(color: p.textSecondary)),
                Text(notReadyReason(l10n, propertyPhase(prop)),
                    style: GoogleFonts.manrope(
                        fontSize: 11, color: p.textSecondary)),
              ],
            ),
          ),
      ],
    ));
  }
}
