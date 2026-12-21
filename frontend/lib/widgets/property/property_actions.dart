import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../screens/edit_property_screen.dart';
import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import '../training_wait_dialog.dart';
import 'property_controller.dart';

/// What the property page's buttons do besides showing things (moved from the
/// old drawer, restyle R4). The page stays on screen after each of them.
class PropertyActions {
  /// Edit Property: files, name, Train Now. Pushed (not replaced), so Back
  /// returns to the page.
  static Future<void> openEdit(
      BuildContext context, PropertyController c) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          EditPropertyScreen(property: c.property, isDev: c.isDev),
    ));
    c.refresh();
  }

  /// "Change Airbnb link": opens empty on purpose (a pre-filled broken link
  /// invites a blind Retry), shows the current link as a hint only, and
  /// enables Retry only for something that looks like an Airbnb link.
  static Future<void> fixLink(
      BuildContext context, PropertyController c) async {
    final l10n = AppLocalizations.of(context);
    final current = c.property['airbnb_url'] as String? ?? '';
    final reason = c.scrapeLinkUnreachable
        ? l10n.r4FixReasonUnreachable
        : l10n.r4FixReasonUnread;
    final controller = TextEditingController();
    final newUrl = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(l10n.r4FixTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (current.isNotEmpty)
                Text('$reason: $current',
                    style: TextStyle(
                        fontSize: 12, color: context.palette.textSecondary)),
              const SizedBox(height: 8),
              Text(l10n.r4FixVerify,
                  style: TextStyle(
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                      color: context.palette.textSecondary)),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                decoration: InputDecoration(
                  labelText: l10n.r4FixLabel,
                  border: const OutlineInputBorder(),
                ),
                keyboardType: TextInputType.url,
                onChanged: (_) => setDialogState(() {}),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.dashCancel),
            ),
            FilledButton(
              // Same format guard as the Add Property field: gibberish must not
              // burn a real re-scrape.
              onPressed: controller.text.trim().toLowerCase().contains('airbnb.')
                  ? () => Navigator.of(ctx).pop(controller.text.trim())
                  : null,
              child: Text(l10n.homeRetry),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (newUrl != null && newUrl.isNotEmpty && context.mounted) {
      await _retryScrape(context, c, newUrl);
    }
  }

  static Future<void> _retryScrape(
      BuildContext context, PropertyController c, String newUrl) async {
    final l10n = AppLocalizations.of(context);
    // The wait dialog spans only the dispatch call (a sub-second POST); the
    // state line ("re-reading") carries the signal after that.
    final route = pushTrainingWaitDialog(
      context,
      builder: (_) => TrainingWaitDialog(
        headline: l10n.r4FixWaitHead,
        subtext: l10n.r4FixWaitSub,
      ),
    );
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    String? error;
    try {
      await ApiClient.postJson(
        '/api/ingest/${c.id}/retry-scrape',
        {'airbnb_url': newUrl},
        bearer: token,
      );
    } on ApiException catch (e) {
      error = e.userMessage;
    } catch (_) {
      error = l10n.r4FixFailed;
    }
    // Awaited: the route stays on the stack for a short fade, and the message
    // must not land on it.
    if (context.mounted) await popTrainingWaitDialog(context, route);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error ?? l10n.r4FixRetrying)));
    c.refresh();
  }

  /// Delete property: asks first, then the backend soft-delete (blanks the
  /// data, drops storage, anonymises guests, keeps chats for training).
  /// True when it was deleted.
  static Future<bool> delete(BuildContext context, PropertyController c) async {
    final l10n = AppLocalizations.of(context);
    final name = c.property['name'] as String? ?? l10n.dashThisProperty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(children: [
          Icon(Icons.warning_amber_rounded, color: context.palette.danger),
          const SizedBox(width: 8),
          Flexible(child: Text(l10n.r4DelTitle)),
        ]),
        content: RichText(
          text: TextSpan(
            style: TextStyle(fontSize: 14, color: context.palette.textPrimary),
            children: [
              TextSpan(text: l10n.r4DelBodyA),
              TextSpan(
                  text: name,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              TextSpan(text: l10n.r4DelBodyB),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.dashCancel)),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
                backgroundColor: context.palette.danger,
                foregroundColor: context.palette.onFill),
            child: Text(l10n.dashDeleteForever),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;
    try {
      final token = Supabase.instance.client.auth.currentSession?.accessToken;
      await ApiClient.postJson('/api/property/${c.id}/soft-delete', const {},
          bearer: token);
      return true;
    } catch (e) {
      if (context.mounted) {
        final msg = e is ApiException ? e.userMessage : '$e';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(l10n.dashDeleteFailed(msg),
                style: context.onFillStyle),
            backgroundColor: context.palette.danger));
      }
      return false;
    }
  }

  /// "Use as main photo": the backend copies a photo that is already in this
  /// home's list. Null when it worked, else the message to show.
  static Future<String?> setMainPhoto(
      AppLocalizations l10n, String propertyId, String url) async {
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    try {
      await ApiClient.postJson(
        '/api/property/$propertyId/main-photo',
        {'url': url},
        bearer: token,
      );
      return null;
    } on ServerException catch (e) {
      // 422: the photo is no longer in the home's list; 502: its link is dead.
      return e.statusCode == 422 || e.statusCode == 502
          ? l10n.r4MainGone
          : l10n.r4MainFail;
    } catch (_) {
      return l10n.r4MainFail;
    }
  }
}
