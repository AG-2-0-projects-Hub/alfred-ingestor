import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../state/dashboard_data.dart';
import '../theme/app_theme.dart';
import '../utils/property_summary.dart';
import '../widgets/conflict_questionnaire.dart';
import '../widgets/property/files_tab.dart';
import '../widgets/property/knowledge_tab.dart';
import '../widgets/property/property_actions.dart';
import '../widgets/property/property_controller.dart';
import '../widgets/property/property_header.dart';
import '../widgets/property/property_walkthrough.dart';
import '../widgets/property/summary_tab.dart';
import '../widgets/property_card.dart';

/// One home's page (restyle R4; was the details drawer): photo, name, what the
/// host does most, and three tabs (Overview, Knowledge, Files, plus Resolve
/// exactly while the home has conflicts). It lives inside the Properties tab, so
/// the bar or the sidebar stays; the tab owns Back.
class PropertyPage extends StatefulWidget {
  final DashboardData data;
  final Map<String, dynamic> property;

  /// Back to the list (the ‹ arrow and the browser's Back both end here).
  final VoidCallback onBack;
  const PropertyPage({
    super.key,
    required this.data,
    required this.property,
    required this.onBack,
  });

  @override
  State<PropertyPage> createState() => _PropertyPageState();
}

class _PropertyPageState extends State<PropertyPage>
    with TickerProviderStateMixin {
  static const _tabSummary = 0;
  static const _tabKnowledge = 1;
  static const _tabFiles = 2;

  late final PropertyController _c;
  late final PropertyWalkthrough _wt;
  late TabController _tabs;
  bool _hadConflict = false;
  bool _settingMain = false;
  bool _deleting = false;
  bool _wasWalking = false;
  final _scroll = ScrollController();

  int _tabCount(bool conflict) => 3 + (conflict ? 1 : 0);

  @override
  void initState() {
    super.initState();
    _c = PropertyController(
      initial: widget.property,
      isDev: widget.data.isDev,
      onRefresh: () => widget.data.loadProperties(silent: true),
    );
    _hadConflict = _c.hasConflict;
    _tabs = TabController(length: _tabCount(_hadConflict), vsync: this);
    _wt = PropertyWalkthrough(goToTab: (i) => _tabs.animateTo(i));
    _wt.name = _c.property['name'] as String? ?? '';
    _wt.addListener(_onWalkthrough);
    _c.addListener(_onChanged);
    _c.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _wt.maybeStart(context, status: _c.status, isDev: widget.data.isDev);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The tab can be hidden behind another one while the page stays open.
    _wt.setVisible(TickerMode.valuesOf(context).enabled);
  }

  // The "seen" flag changes while the tips run: Home's first-tip hint reads it.
  void _onWalkthrough() {
    final walking = _wt.step != null;
    if (_wasWalking && !walking) widget.data.loadWalkthroughSeenIds();
    _wasWalking = walking;
  }

  void _onChanged() {
    if (!mounted) return;
    _wt.name = _c.property['name'] as String? ?? '';
    if (_c.gone && !_deleting) {
      // Deleted from another device (or the list): say so, back to the list.
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l.r4Gone)));
      widget.onBack();
      return;
    }
    // TabController.length cannot change, and the Resolve tab comes and goes
    // while the page is open (resolved here, or created/resolved elsewhere).
    if (_c.hasConflict != _hadConflict) {
      final len = _tabCount(_c.hasConflict);
      final old = _tabs;
      setState(() {
        _tabs = TabController(
            length: len, vsync: this, initialIndex: old.index.clamp(0, len - 1));
        _hadConflict = _c.hasConflict;
      });
      old.dispose();
    }
  }

  @override
  void dispose() {
    _wt.removeListener(_onWalkthrough);
    _wt.dispose();
    _c.removeListener(_onChanged);
    _c.dispose();
    _tabs.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final deleted = await PropertyActions.delete(context, _c);
    if (!deleted || !mounted) return;
    _deleting = true;
    widget.data.loadProperties(silent: true);
    widget.onBack();
  }

  Future<void> _setMain(GalleryPhoto photo) async {
    if (_settingMain) return; // a second tap while it is running
    final l = AppLocalizations.of(context);
    setState(() => _settingMain = true);
    final error = await PropertyActions.setMainPhoto(l, _c.id, photo.url);
    if (!mounted) return;
    setState(() => _settingMain = false);
    if (error == null) {
      _c.patch({'main_photo_url': photo.url});
      HeroImage.bust(_c.id);
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(error ?? l.r4MainSet)));
  }

  Widget _tabBar(AppLocalizations l, AppPalette p) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: p.border),
        ),
        child: TabBar(
          controller: _tabs,
          // Four tabs (with Resolve) do not fit a phone without clipping their
          // names, so that one case scrolls sideways.
          isScrollable: _hadConflict,
          tabAlignment: _hadConflict ? TabAlignment.start : null,
          dividerColor: Colors.transparent,
          indicatorSize: TabBarIndicatorSize.tab,
          indicator: BoxDecoration(
            color: p.primaryContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          labelColor: p.onPrimaryContainer,
          unselectedLabelColor: p.textSecondary,
          labelStyle:
              GoogleFonts.manrope(fontSize: 14, fontWeight: FontWeight.w700),
          unselectedLabelStyle:
              GoogleFonts.manrope(fontSize: 14, fontWeight: FontWeight.w500),
          tabs: [
            Tab(text: l.r4TabOverview),
            Tab(text: l.r4TabKnowledge),
            Tab(text: l.r4TabFiles),
            if (_hadConflict)
              Tab(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.warning_amber_rounded,
                      size: 14, color: p.skins.warningInk),
                  const SizedBox(width: 4),
                  Text(l.r4TabResolve),
                ]),
              ),
          ],
        ),
      );

  Widget _resolve(AppLocalizations l, AppPalette p) {
    final report = _c.masterJson?['conflict_report'] as List<dynamic>?;
    if (report == null || report.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
            child: Text(l.r4NoConflicts,
                style: TextStyle(color: p.textSecondary))),
      );
    }
    return ConflictQuestionnaireWidget(
      key: ValueKey(report.length),
      propertyId: _c.id,
      conflictReport: report,
      onResolved: (status, masterJson) {
        _c.patch({
          'status': status,
          'master_json': masterJson,
          'Conflict_status': null,
        });
        widget.data.loadProperties(silent: true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final pad = MediaQuery.paddingOf(context);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final side = wide ? 32.0 : 16.0;
    _wt.ensureOverlay(context);

    return ListenableBuilder(
      listenable: Listenable.merge([_c, _wt]),
      builder: (context, _) => SingleChildScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
            side,
            pad.top,
            side,
            (pad.bottom < 32 ? 32 : pad.bottom) +
                MediaQuery.viewInsetsOf(context).bottom +
                // While a tip is up the page can scroll its block high enough
                // for the tip (it sits under the block) to be fully on screen.
                (_wt.step != null ? 360 : 0)),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PropertyHeader(
                  data: widget.data,
                  controller: _c,
                  onBack: widget.onBack,
                  onDelete: _delete,
                  settingMain: _settingMain,
                  onSetMain: _setMain,
                ),
                const SizedBox(height: 16),
                _wt.highlight(step: 0, child: _tabBar(l, p)),
                const SizedBox(height: 12),
                // Every tab stays built (typed text, review state), only the
                // shown one takes room.
                AnimatedBuilder(
                  animation: _tabs,
                  builder: (context, _) {
                    Widget tab(int i, Widget child) => Offstage(
                        offstage: _tabs.index != i,
                        child: Semantics(
                            role: SemanticsRole.tabPanel,
                            container: true,
                            child: child));
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        tab(
                            _tabSummary,
                            SummaryTab(
                                controller: _c,
                                onTell: () => _tabs.animateTo(_tabKnowledge))),
                        tab(_tabKnowledge,
                            KnowledgeTab(controller: _c, wt: _wt)),
                        tab(_tabFiles, FilesTab(controller: _c, wt: _wt)),
                        if (_hadConflict) tab(3, _resolve(l, p)),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
