import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../services/push_notification_service.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/profile/about_view.dart';
import '../../widgets/profile/account_view.dart';
import '../../widgets/profile/appearance_view.dart';
import '../../widgets/profile/help_view.dart';
import '../../widgets/profile/profile_header.dart';
import '../../widgets/profile/profile_model.dart';
import '../../widgets/profile/profile_parts.dart';
import '../../widgets/profile/settings_view.dart';
import '../../widgets/profile/stats_card.dart';
import 'tab_title.dart';

/// The host's own tab: who they are and Sebastian's numbers on top, then the
/// rows that open everything else. One column at every width.
class ProfileTab extends StatefulWidget {
  final DashboardData data;
  const ProfileTab({super.key, required this.data});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  late final _model = ProfileModel(
    onSaved: () {
      widget.data.loadHostAvatar(); // Home's greeting and the bar's photo
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context).r6Saved)));
      }
    },
    onPhoto: () => widget.data.loadHostAvatar(),
  );
  bool? _shown;

  @override
  void initState() {
    super.initState();
    _model.load();
    _model.loadStats();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The shell turns tickers off on hidden tabs: true again = shown again.
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown && _shown == false) {
      _model.load();
      _model.loadStats();
    }
    _shown = shown;
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  /// Opens a view and redraws after it: the blocked status may have changed.
  void _open(Future<void> view) => view.then((_) {
        if (mounted) setState(() {});
      });

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final pad = MediaQuery.paddingOf(context);
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    final blocked = PushNotificationService.permissionState == 'denied';
    final notice = blocked && data.showNotifChip;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          16, pad.top, 16, pad.bottom < 24 ? 24 : pad.bottom),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TabTitle(l10n.shellNavProfile),
              ProfileHeader(
                model: _model,
                email: email,
                onTap: () => _open(showAboutView(context, _model,
                    email: email,
                    homes: data.loadedOnce ? data.properties.length : null)),
              ),
              const SizedBox(height: 12),
              StatsCard(model: _model),
              const SizedBox(height: 12),
              if (notice) ...[
                _BlockedNotice(
                  onOpen: () => _open(showSettingsView(context)),
                  onDismiss: data.dismissNotifChip,
                ),
                const SizedBox(height: 12),
              ],
              GlassPanel(
                child: Column(
                  children: [
                    SectionRow(
                      icon: Icons.settings_outlined,
                      label: l10n.profileRowSettings,
                      status: blocked && !notice ? l10n.r6BlockedStatus : null,
                      statusColor: p.warning,
                      onTap: () => _open(showSettingsView(context)),
                    ),
                    SectionRow(
                      icon: themeController.isDark
                          ? Icons.dark_mode_outlined
                          : Icons.light_mode_outlined,
                      label: l10n.r6Appearance,
                      status:
                          themeController.isDark ? l10n.r6Dark : l10n.r6Light,
                      onTap: () => _open(showAppearanceView(context)),
                    ),
                    SectionRow(
                      icon: Icons.help_outline_rounded,
                      label: l10n.r6Help,
                      onTap: () => _open(showHelpView(context)
                          .then((_) => data.loadWalkthroughSeenIds())),
                    ),
                    SectionRow(
                      icon: Icons.manage_accounts_outlined,
                      label: l10n.r6Account,
                      last: true,
                      onTap: () => _open(showAccountView(context, data)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Notifications blocked", on the page so it is seen without opening a row.
class _BlockedNotice extends StatelessWidget {
  final VoidCallback onOpen;
  final VoidCallback onDismiss;
  const _BlockedNotice({required this.onOpen, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: p.warningContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.notifications_off_rounded, size: 18, color: p.warning),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(l10n.profileNotifBlocked,
                    style: GoogleFonts.manrope(
                        fontSize: 13, color: p.textPrimary)),
              ),
            ),
          ),
          TextButton(
              onPressed: onDismiss, child: Text(l10n.profileNotifDismiss)),
        ],
      ),
    );
  }
}
