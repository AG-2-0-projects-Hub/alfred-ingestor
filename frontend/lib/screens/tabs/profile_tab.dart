import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../l10n/app_localizations.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/feedback_dialog.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/host_settings_dialog.dart';
import 'tab_title.dart';

/// Profile, for now (R0): one row for everything the old top bar opened, so
/// nothing is lost until R6 builds the real screen. The device-alerts section
/// stays inside the profile dialog, untouched.
class ProfileTab extends StatelessWidget {
  final DashboardData data;
  const ProfileTab({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final palette = context.palette;
    final l10n = AppLocalizations.of(context);
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    return ListView(
      padding:
          EdgeInsets.fromLTRB(16, pad.top, 16, pad.bottom < 24 ? 24 : pad.bottom),
      children: [
        TabTitle(l10n.shellNavProfile),
        if (data.notifPermission == 'denied' && data.showNotifChip)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(
                color: palette.warningContainer,
                borderRadius: BorderRadius.circular(14),
                border:
                    Border.all(color: palette.warning.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  Icon(Icons.notifications_off_rounded,
                      size: 18, color: palette.warning),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.profileNotifBlocked,
                      style: GoogleFonts.manrope(
                          fontSize: 13, color: palette.textPrimary),
                    ),
                  ),
                  TextButton(
                    onPressed: data.dismissNotifChip,
                    child: Text(l10n.profileNotifDismiss),
                  ),
                ],
              ),
            ),
          ),
        if (email.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.profileEmailLabel,
                    style: GoogleFonts.manrope(
                        fontSize: 12, color: palette.textSecondary)),
                const SizedBox(height: 2),
                Text(email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.manrope(
                        fontSize: 15, color: palette.textPrimary)),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: GlassPanel(
            child: AnimatedBuilder(
              animation: themeController,
              builder: (context, _) => Column(
                children: [
                  _Row(
                    leading: ProfileGlyph(data: data, size: 22),
                    label: l10n.profileRowEdit,
                    onTap: data.openProfile,
                  ),
                  _Row(
                    icon: Icons.settings_outlined,
                    label: l10n.profileRowSettings,
                    onTap: () => HostSettingsDialog.show(context)
                        .then((_) => data.loadWalkthroughSeenIds()),
                  ),
                  _Row(
                    icon: Icons.help_outline_rounded,
                    label: l10n.profileRowGuide,
                    onTap: () => launchUrl(
                      Uri.base.resolve('guide.html'),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                  _Row(
                    icon: Icons.feedback_outlined,
                    label: l10n.profileRowFeedback,
                    onTap: () => FeedbackDialog.show(context, route: 'dashboard'),
                  ),
                  _Row(
                    icon: themeController.isDark
                        ? Icons.light_mode_rounded
                        : Icons.dark_mode_rounded,
                    label: themeController.isDark
                        ? l10n.profileRowToDaylight
                        : l10n.profileRowToMidnight,
                    onTap: themeController.toggle,
                  ),
                  _Row(
                    icon: Icons.logout_rounded,
                    label: l10n.profileRowLogout,
                    danger: true,
                    last: true,
                    onTap: data.logout,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The host's avatar, or a person glyph.
class ProfileGlyph extends StatelessWidget {
  final DashboardData data;
  final double size;
  const ProfileGlyph({super.key, required this.data, required this.size});

  @override
  Widget build(BuildContext context) {
    final url = data.hostAvatarUrl;
    if (url != null && url.isNotEmpty) {
      return CircleAvatar(
        radius: size / 2,
        backgroundColor: Colors.transparent,
        backgroundImage: NetworkImage(url),
      );
    }
    return Icon(Icons.person_outline_rounded,
        size: size, color: context.palette.textSecondary);
  }
}

class _Row extends StatelessWidget {
  final IconData? icon;
  final Widget? leading;
  final String label;
  final VoidCallback onTap;
  final bool danger;
  final bool last;
  const _Row({
    this.icon,
    this.leading,
    required this.label,
    required this.onTap,
    this.danger = false,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = danger ? palette.danger : palette.textPrimary;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            border: last
                ? null
                : Border(bottom: BorderSide(color: palette.border)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Center(
                  child: leading ??
                      Icon(icon, size: 20, color: danger ? ink : palette.textSecondary),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.manrope(
                      fontSize: 15, fontWeight: FontWeight.w500, color: ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
