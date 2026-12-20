import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../utils/walkthrough_prefs.dart';
import '../app_window.dart';
import '../feedback_dialog.dart';
import 'profile_parts.dart';

/// The guide, feedback, and showing the tips again.
Future<void> showHelpView(BuildContext context) =>
    AppWindow.show(context, (ctx) {
      final l10n = AppLocalizations.of(ctx);
      return AppWindow(
        title: l10n.r6Help,
        quietLine: l10n.r6HelpLine,
        child: const _Body(),
      );
    });

class _Body extends StatefulWidget {
  const _Body();

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  bool? _replayPending;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settingsSeen = await WalkthroughPrefs.isPostTrainingSeen();
    final guestLinkSeen = await WalkthroughPrefs.isGuestLinkWalkthroughSeen();
    if (mounted) {
      setState(() => _replayPending = !(settingsSeen && guestLinkSeen));
    }
  }

  // Account-wide: the property tips and the guest link tips together.
  Future<void> _toggleReplay(bool value) async {
    if (!value) {
      await WalkthroughPrefs.markPostTrainingSeen();
      await WalkthroughPrefs.markGuestLinkWalkthroughSeen();
    } else {
      await WalkthroughPrefs.resetPostTrainingWalkthrough();
      await WalkthroughPrefs.resetGuestLinkWalkthrough();
    }
    if (mounted) setState(() => _replayPending = value);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionRow(
          icon: Icons.menu_book_outlined,
          label: l10n.profileRowGuide,
          onTap: () => launchUrl(Uri.base.resolve('guide.html'),
              mode: LaunchMode.externalApplication),
        ),
        SectionRow(
          icon: Icons.feedback_outlined,
          label: l10n.profileRowFeedback,
          onTap: () => FeedbackDialog.show(context, route: 'dashboard'),
        ),
        MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.r6ShowTips,
                          style: GoogleFonts.manrope(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: p.textPrimary)),
                      Text(l10n.r6ShowTipsLine,
                          style: GoogleFonts.manrope(
                              fontSize: 12, color: p.textSecondary)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _replayPending == null
                    ? const Busy()
                    : Switch(
                        value: _replayPending!,
                        onChanged: _toggleReplay,
                      ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
