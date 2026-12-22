import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../utils/hold_text.dart';
import '../utils/guest_name.dart';
import 'app_window.dart';

// Shared "training finished" result windows -- extracted from
// add_property_screen.dart (2026-09-17) so any flow that can finish a
// training/merge cycle (not just first-time property creation) can show the
// same result, from whichever screen is on top. useRootNavigator: true so
// these always render above an open drawer or EditPropertyScreen, regardless
// of who calls them. Restyle R8: both are AppWindow (a sheet under 900 px, a
// window from 900 px); signatures and behaviour are unchanged.

Future<void> showTrainedResultDialog(
  BuildContext context,
  String propertyName, {
  String? caveat,
  // Called after the dialog closes -- add_property_screen.dart uses this to
  // also pop itself back to the dashboard; callers already sitting on the
  // dashboard (dashboard_data.dart) can leave this null.
  VoidCallback? onDismiss,
  // The gold "Create guest link" button: closes this dialog, then runs this.
  // Null hides the button and "Go to home" stays the main one.
  VoidCallback? onCreateGuestLink,
  // Shows "Guests will see your home as: <name> Change". Null hides it.
  String? propertyId,
}) async {
  // True while the name editor is open: the buttons and the window's own
  // closing wait for it, so a typed name cannot be left behind.
  final editingName = ValueNotifier(false);
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: false,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.65),
    builder: (ctx) => ValueListenableBuilder<bool>(
      valueListenable: editingName,
      builder: (_, editing, __) {
        final l10n = AppLocalizations.of(ctx);
        final p = ctx.palette;
        final back = editing
            ? null
            : () {
                Navigator.of(ctx).pop();
                onDismiss?.call();
              };
        return AppWindow(
          title: propertyName.isNotEmpty
              ? l10n.r8DoneTitle(propertyName)
              : l10n.r8DoneTitleNoName,
          quietLine: l10n.r8DoneQuiet,
          locked: editing,
          maxWidth: 460,
          footer: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (onCreateGuestLink != null) ...[
                FilledButton(
                  onPressed: editing
                      ? null
                      : () {
                          Navigator.of(ctx).pop();
                          onCreateGuestLink();
                        },
                  child: Text(l10n.r8CreateLink),
                ),
                const SizedBox(height: 4),
                TextButton(onPressed: back, child: Text(l10n.r8GoHome)),
              ] else
                FilledButton(onPressed: back, child: Text(l10n.r8GoHome)),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.r8DoneBody1,
                  style: GoogleFonts.manrope(
                      fontSize: 15, height: 1.5, color: p.textPrimary)),
              const SizedBox(height: 8),
              Text(l10n.r8DoneBody2,
                  style: GoogleFonts.manrope(
                      fontSize: 13, height: 1.5, color: p.textSecondary)),
              if (caveat != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.warningContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    caveat,
                    style: GoogleFonts.manrope(
                        fontSize: 13, color: p.warning, height: 1.5),
                  ),
                ),
              ],
              if (propertyId != null)
                _GuestNameBlock(propertyId: propertyId, editing: editingName),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    ),
  );
}

/// The Trained window's "Guests will see your home as" box. Shows nothing while
/// loading, or if the property cannot be read (the window is then as before).
class _GuestNameBlock extends StatefulWidget {
  const _GuestNameBlock({required this.propertyId, required this.editing});
  final String propertyId;
  final ValueNotifier<bool> editing;

  @override
  State<_GuestNameBlock> createState() => _GuestNameBlockState();
}

class _GuestNameBlockState extends State<_GuestNameBlock> {
  final _controller = TextEditingController();
  String? _saved;
  String? _fallback; // null until loaded
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    loadGuestName(widget.propertyId).then((value) {
      if (!mounted || value == null) return;
      setState(() {
        _saved = value.saved;
        _fallback = value.fallback;
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setEditing(bool editing) => setState(() {
        _failed = false;
        widget.editing.value = editing;
      });

  Future<void> _save() async {
    final name = cleanGuestName(_controller.text);
    // Unchanged: just close. Writing '' over "never set" would stop a later
    // training from suggesting a name.
    if (name == (_saved ?? '')) return _setEditing(false);
    setState(() {
      _saving = true;
      _failed = false;
    });
    final ok = await saveGuestName(widget.propertyId, name);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _failed = !ok;
      if (ok) _saved = name;
    });
    if (ok) _setEditing(false);
  }

  @override
  Widget build(BuildContext context) {
    final fallback = _fallback;
    if (fallback == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final p = context.palette;
    final shown = guestNameShown(_saved, fallback);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 18),
      padding: widget.editing.value
          ? const EdgeInsets.all(14)
          : const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: p.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: widget.editing.value
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _controller,
                  autofocus: true,
                  inputFormatters: [if (_saving) holdText],
                  maxLength: kGuestNameMaxLength,
                  decoration: InputDecoration(
                      labelText: l10n.r8GuestNameLabel, counterText: ''),
                  onSubmitted: (_) => _save(),
                ),
                if (_failed)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    // Server-side wording: R10 translates it with the rest of
                    // guest_name.dart.
                    child: Text(
                      kGuestNameSaveError,
                      style:
                          GoogleFonts.manrope(fontSize: 13, color: p.danger),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _saving ? null : () => _setEditing(false),
                      child: Text(l10n.r8Cancel),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? l10n.r8Saving : l10n.r8Save),
                    ),
                  ],
                ),
              ],
            )
          : Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.r8GuestsSee,
                        style: GoogleFonts.manrope(
                            fontSize: 13, color: p.textSecondary),
                      ),
                      Text(
                        shown.isEmpty ? l10n.r8NoNameYet : shown,
                        style: GoogleFonts.manrope(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () {
                    _controller.text = _saved ?? '';
                    _setEditing(true);
                  },
                  child: Text(l10n.r8Change),
                ),
              ],
            ),
    );
  }
}

Future<void> showConflictResultDialog(
  BuildContext context,
  int conflictCount,
  String propertyName, {
  // Called after the dialog closes -- dashboard_data.dart uses this to open
  // the property's drawer so the host lands straight on the resolution flow;
  // add_property_screen.dart already renders the questionnaire inline on the
  // same screen, so it leaves this null.
  VoidCallback? onResolve,
}) async {
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: false,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.65),
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final p = ctx.palette;
      return AppWindow(
        title: l10n.r8ConflictTitle,
        quietLine: propertyName.isNotEmpty ? propertyName : null,
        maxWidth: 460,
        footer: FilledButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            onResolve?.call();
          },
          child: Text(l10n.r8ResolveCta),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: p.warningContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                l10n.r8ConflictPill(conflictCount),
                style: GoogleFonts.manrope(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.warning),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              l10n.r8ConflictBody(conflictCount),
              style: GoogleFonts.manrope(
                  fontSize: 14, color: p.textSecondary, height: 1.5),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}
