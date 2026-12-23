import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../../utils/chat_list.dart';
import '../../widgets/app_window.dart';
import '../../widgets/chat_row.dart';
import '../../widgets/chats/chat_filters.dart';
import '../../widgets/chats/chat_pane.dart';
import '../../widgets/chats/past_chat_row.dart';
import '../../widgets/chats/past_chats.dart';
import '../../widgets/dashboard_parts.dart';
import 'tab_title.dart';

/// Chats (restyle R2): every conversation of every home. Search, three filters
/// (active, need you, past), the ones that need the host first. From 1024 px the
/// chat opens beside the list, from 900 it fills the tab, below that a tap opens
/// it as a window.
class ChatsTab extends StatefulWidget {
  final DashboardData data;
  const ChatsTab({super.key, required this.data});

  @override
  State<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<ChatsTab> {
  DashboardData get data => widget.data;

  ChatFilter _filter = ChatFilter.active;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';

  // The chat open beside the list (booking), and the home it belongs to.
  String? _selected;
  String _selectedHome = '';
  bool _selectedPast = false;
  // It was in the active list at some point since it was opened.
  bool _selectedSeen = false;

  // The keys last shown while the host searches (see [holdOrder]).
  List<String>? _held;

  PastChats? _past;

  // Focus goes back to the row of the last chat, or to the chip, when the pane
  // closes, so a focused element never just disappears.
  final _rowFocus = FocusNode();
  String? _focusRow;
  final _chipFocus = {for (final f in ChatFilter.values) f: FocusNode()};

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(_onSearchFocus);
    _takeRequest();
    data.chatRequest.addListener(_onRequest);
  }

  /// A chat asked for from elsewhere (Home, the bell, Reply) on a wide screen.
  bool _takeRequest() {
    final asked = data.chatRequest.value;
    if (asked == null) return false;
    data.chatRequest.value = null;
    _select(asked.$1, asked.$2, past: false);
    return true;
  }

  void _onRequest() {
    if (data.chatRequest.value != null && mounted) setState(_takeRequest);
  }

  void _select(String bookingId, String propertyId, {required bool past}) {
    _selected = bookingId;
    _selectedHome = propertyId;
    _selectedPast = past;
    _selectedSeen = false;
    _focusRow = bookingId;
  }

  @override
  void dispose() {
    data.chatRequest.removeListener(_onRequest);
    _searchFocus.removeListener(_onSearchFocus);
    _search.dispose();
    _searchFocus.dispose();
    _rowFocus.dispose();
    for (final n in _chipFocus.values) {
      n.dispose();
    }
    _past?.removeListener(_onPast);
    _past?.dispose();
    super.dispose();
  }

  void _onSearchFocus() {
    if (!_searchFocus.hasFocus && _query.trim().isEmpty) {
      setState(() => _held = null);
    }
  }

  void _onPast() {
    if (mounted) setState(() {});
  }

  bool get _wide => MediaQuery.sizeOf(context).width >= AppWindow.sheetBelow;

  void _setQuery(String q) => setState(() {
        _query = q;
        if (q.trim().isEmpty && !_searchFocus.hasFocus) _held = null;
      });

  void _clearQuery() {
    _search.clear();
    _setQuery('');
  }

  void _setFilter(ChatFilter f) {
    setState(() {
      _filter = f;
      _held = null;
    });
    if (f == ChatFilter.past) _loadPast();
  }

  /// The past list of every home; asked for when "Pasados" is first chosen,
  /// again (quietly) each time it is chosen after that.
  void _loadPast() {
    final ids = [for (final p in data.properties) p['id'] as String];
    if (_past == null || !listEquals(_past!.propertyIds, ids)) {
      _past?.removeListener(_onPast);
      _past?.dispose();
      _past = PastChats(ids)..addListener(_onPast);
    }
    _past!.load();
  }

  Future<void> _refresh() async {
    setState(() => _held = null);
    await data.loadProperties();
    if (_filter == ChatFilter.past) _loadPast();
  }

  void _open(String bookingId, String propertyId, {required bool past}) {
    if (bookingId.isEmpty) return;
    if (!_wide) {
      data.openChatLive(bookingId, propertyId);
      return;
    }
    setState(() => _select(bookingId, propertyId, past: past));
  }

  void _close() {
    if (_selected == null) return;
    setState(() {
      _selected = null;
      _selectedPast = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_rowFocus.context != null) {
        _rowFocus.requestFocus();
      } else {
        _chipFocus[_filter]?.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pad = MediaQuery.paddingOf(context);
    final wide = _wide;
    final width = MediaQuery.sizeOf(context).width;
    final two = width >= DashboardData.twoPanesFrom;
    final side = wide ? 24.0 : 16.0;
    return LoadGate(
      data: data,
      builder: () {
        final noHomes = data.properties.isEmpty;
        final top = <Widget>[
          if (!noHomes) ...[
            ChatSearchField(
              controller: _search,
              focusNode: _searchFocus,
              onChanged: _setQuery,
              onClear: _clearQuery,
            ),
            const SizedBox(height: 12),
            ChatFilterChips(
              filter: _filter,
              needsCount: data.needsHostChats.length,
              onChanged: _setFilter,
              focusNodes: _chipFocus,
            ),
            const SizedBox(height: 8),
          ],
        ];
        final rows = _rows(l10n, noHomes, two);
        final bottom = pad.bottom < 24 ? 24.0 : pad.bottom;

        // Too narrow for two panes with a chat chosen: it fills the tab, the
        // same widget, so what was typed stays.
        if (!two && _selected != null) {
          return Padding(
            padding: EdgeInsets.fromLTRB(side, pad.top, side, bottom),
            child: _pane(onBack: _close),
          );
        }

        Widget list(EdgeInsets padding) => RefreshIndicator(
              color: context.palette.primary,
              onRefresh: _refresh,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: padding,
                    sliver: SliverMainAxisGroup(slivers: [
                      if (!two)
                        SliverToBoxAdapter(child: TabTitle(l10n.shellNavChats)),
                      SliverList(
                        delegate: SliverChildListDelegate([...top]),
                      ),
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (_, i) => rows[i],
                          childCount: rows.length,
                        ),
                      ),
                    ]),
                  ),
                ],
              ),
            );

        if (!two) {
          return list(EdgeInsets.fromLTRB(side, pad.top, side, bottom));
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(24, pad.top, 24, bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TabTitle(l10n.shellNavChats),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                        width: width >= 1200 ? 380 : 320,
                        child: list(EdgeInsets.zero)),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _selected == null
                          ? const ChatPaneEmpty()
                          : _pane(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _pane({VoidCallback? onBack}) {
    final l10n = AppLocalizations.of(context);
    final stillActive =
        data.allChats.any((c) => c['booking_id'] == _selected);
    if (stillActive) _selectedSeen = true;
    return ChatPane(
      data: data,
      bookingId: _selected!,
      propertyId: _selectedHome,
      onClose: _close,
      onBack: onBack,
      // Only a chat that was in the list and left it was archived elsewhere.
      note: !_selectedPast && _selectedSeen && !stillActive
          ? l10n.r2PaneArchived
          : null,
    );
  }

  /// The list under the search box and chips: rows, or the one message that
  /// says why there are none.
  List<Widget> _rows(AppLocalizations l10n, bool noHomes, bool wide) {
    if (noHomes) {
      return [ChatsEmpty(icon: Icons.home_work_outlined, text: l10n.r2NoHomes)];
    }
    final query = _query.trim();
    Widget noMatch() => ChatsEmpty(
        icon: Icons.search_off_rounded,
        text: l10n.r2NoMatch(query),
        actionLabel: l10n.r2ClearSearch,
        onAction: _clearQuery);

    if (_filter == ChatFilter.past) {
      final past = _past;
      if (past == null || past.state == PastState.idle ||
          past.state == PastState.loading) {
        return [
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          )
        ];
      }
      if (past.state == PastState.failed) {
        return [
          ChatsEmpty(
              icon: Icons.cloud_off_rounded,
              text: l10n.r2PastError,
              actionLabel: l10n.dashTryAgain,
              onAction: _loadPast)
        ];
      }
      final rows = filterPast(past.rows,
          homeName: data.propertyNameOf, query: query);
      if (past.rows.isEmpty) {
        return [ChatsEmpty(icon: Icons.history_rounded, text: l10n.r2NoPast)];
      }
      if (rows.isEmpty) return [noMatch()];
      return [
        for (final r in rows)
          PastChatRow(
            key: ValueKey('past-${r['id']}'),
            row: r,
            home: data.propertyNameOf(r['property_id'] as String? ?? ''),
            selected: wide && r['booking_id'] == _selected,
            focusNode: r['booking_id'] == _focusRow ? _rowFocus : null,
            onTap: () => _open(r['booking_id'] as String? ?? '',
                r['property_id'] as String? ?? '',
                past: true),
          ),
        if (past.capped)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.r2PastCapped,
                textAlign: TextAlign.center,
                style: GoogleFonts.manrope(
                    fontSize: 12, color: context.palette.textSecondary)),
          ),
      ];
    }

    var chats = filterChats(data.allChats,
        filter: _filter, homeName: data.propertyNameOf, query: query);
    // While the host searches, the rows already shown keep their place.
    if (query.isNotEmpty || _searchFocus.hasFocus) {
      if (_held != null) chats = holdOrder(_held!, chats);
      _held = [for (final c in chats) chatKey(c)];
    } else {
      _held = null;
    }
    if (chats.isEmpty) {
      if (query.isNotEmpty) return [noMatch()];
      if (_filter == ChatFilter.needs) {
        return [
          ChatsEmpty(
              icon: Icons.check_circle_outline_rounded,
              text: l10n.r2Nobody)
        ];
      }
      return [
        ChatsEmpty(icon: Icons.chat_bubble_outline_rounded, text: l10n.r2NoChats)
      ];
    }
    return [
      for (final c in chats)
        ChatRow(
          key: ValueKey(chatKey(c)),
          data: data,
          conv: c,
          selected: wide && c['booking_id'] == _selected,
          focusNode: c['booking_id'] == _focusRow ? _rowFocus : null,
          onOpen: () => _open(c['booking_id'] as String? ?? '',
              c['property_id'] as String? ?? '',
              past: false),
        ),
    ];
  }
}
