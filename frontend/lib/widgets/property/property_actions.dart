import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../screens/edit_property_screen.dart';
import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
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
        final msg = e is ApiException ? e.userMessage : l10n.apiFailed;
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
