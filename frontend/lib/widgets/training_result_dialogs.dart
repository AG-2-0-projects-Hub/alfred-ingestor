import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_theme.dart';
import '../utils/guest_name.dart';
import 'glass_panel.dart';

// Shared "training finished" result popups -- extracted from
// add_property_screen.dart (2026-09-17) so any flow that can finish a
// training/merge cycle (not just first-time property creation) can show the
// same result, from whichever screen is on top. useRootNavigator: true so
// these always render above an open drawer or EditPropertyScreen, regardless
// of who calls them.

Future<void> showTrainedResultDialog(
  BuildContext context,
  String propertyName, {
  String? caveat,
  // Called after the dialog closes -- add_property_screen.dart uses this to
  // also pop itself back to the dashboard; callers already sitting on the
  // dashboard (dashboard_data.dart) can leave this null.
  VoidCallback? onDismiss,
  // The gold "Create guest link" button: closes this dialog, then runs this.
  // Null hides the button and "Back to Dashboard" stays the gold one.
  VoidCallback? onCreateGuestLink,
  // Shows "Guests will see your home as: <name> Change". Null hides it.
  String? propertyId,
}) async {
  // True while the name editor is open: the footer buttons wait for it, so a
  // typed name cannot be left behind by pressing "Create guest link".
  final editingName = ValueNotifier(false);
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.65),
    builder: (ctx) => Dialog(
      // Opaque surface backing for the dialog. GlassPanel paints a translucent
      // highlight gradient that overrides its own solid `tint`, so a fully
      // transparent dialog let the dimmed barrier bleed through and crushed
      // text contrast. Backing it with the solid surface keeps the soft glass
      // sheen on top while staying readable.
      backgroundColor: context.palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: GlassPanel(
          radius: 24,
          blurSigma: AppTheme.glassBlurSigmaHeavy,
          // Light sheen over the opaque dialog backing above (see Dialog).
          tint: context.palette.glassTintStrong,
          padding: const EdgeInsets.fromLTRB(28, 32, 28, 20),
          // Scrolls when the phone keyboard is up under the name editor.
          child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: context.palette.brand,
                ),
                child: Icon(Icons.check_rounded,
                    color: context.palette.onFill, size: 34),
              ),
              const SizedBox(height: 18),
              Text(
                propertyName.isNotEmpty ? propertyName : 'Property Ready',
                style: GoogleFonts.marcellus(
                    fontSize: 20,
                    fontWeight: FontWeight.w400,
                    color: context.palette.textPrimary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                'Sebastian is now trained and ready to take over conversations.',
                style: GoogleFonts.manrope(
                    fontSize: 15,
                    height: 1.5,
                    color: context.palette.textPrimary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                'He’ll respond on autopilot to incoming guest messages. You can review or intervene anytime from the Dashboard.',
                style: GoogleFonts.manrope(
                    fontSize: 13,
                    color: context.palette.textSecondary,
                    height: 1.5),
                textAlign: TextAlign.center,
              ),
              if (caveat != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.palette.warningContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    caveat,
                    style: GoogleFonts.manrope(
                        fontSize: 12,
                        color: context.palette.warning,
                        height: 1.5),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
              if (propertyId != null)
                _GuestNameBlock(propertyId: propertyId, editing: editingName),
              const SizedBox(height: 24),
              Center(
                child: ValueListenableBuilder<bool>(
                  valueListenable: editingName,
                  builder: (_, editing, __) {
                    final back = editing
                        ? null
                        : () {
                            Navigator.of(ctx).pop();
                            onDismiss?.call();
                          };
                    if (onCreateGuestLink == null) {
                      return FilledButton(
                        onPressed: back,
                        child: const Text('Back to Dashboard'),
                      );
                    }
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FilledButton(
                          onPressed: editing
                              ? null
                              : () {
                                  Navigator.of(ctx).pop();
                                  onCreateGuestLink();
                                },
                          child: const Text('Create guest link'),
                        ),
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: back,
                          child: const Text('Back to Dashboard'),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          )),
        ),
      ),
    ),
  );
}

/// The Trained popup's "Guests will see your home as" box. Shows nothing while
/// loading, or if the property cannot be read (the popup is then as before).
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
    final shown = guestNameShown(_saved, fallback);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 18),
      padding: widget.editing.value
          ? const EdgeInsets.all(14)
          : const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: context.palette.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: widget.editing.value
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _controller,
                  autofocus: true,
                  enabled: !_saving,
                  maxLength: kGuestNameMaxLength,
                  decoration: const InputDecoration(
                      labelText: 'Name guests see', counterText: ''),
                  onSubmitted: (_) => _save(),
                ),
                if (_failed)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      kGuestNameSaveError,
                      style: GoogleFonts.manrope(
                          fontSize: 12, color: context.palette.danger),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _saving ? null : () => _setEditing(false),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? 'Saving…' : 'Save'),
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
                        'Guests will see your home as:',
                        style: GoogleFonts.manrope(
                            fontSize: 12, color: context.palette.textSecondary),
                      ),
                      Text(
                        shown.isEmpty ? 'No name yet' : shown,
                        style: GoogleFonts.manrope(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: context.palette.textPrimary),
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
                  child: const Text('Change'),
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
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.65),
    builder: (ctx) => Dialog(
      // Opaque surface backing for the dialog. GlassPanel paints a translucent
      // highlight gradient that overrides its own solid `tint`, so a fully
      // transparent dialog let the dimmed barrier bleed through and crushed
      // text contrast. Backing it with the solid surface keeps the soft glass
      // sheen on top while staying readable.
      backgroundColor: context.palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: GlassPanel(
          radius: 24,
          blurSigma: AppTheme.glassBlurSigmaHeavy,
          // Light sheen over the opaque dialog backing above (see Dialog).
          tint: context.palette.glassTintStrong,
          padding: const EdgeInsets.fromLTRB(28, 32, 28, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: context.palette.warningContainer,
                  boxShadow: [
                    BoxShadow(
                      color: context.palette.warning.withValues(alpha: 0.25),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                      blurStyle: BlurStyle.outer,
                    ),
                  ],
                ),
                child: Icon(Icons.tune_rounded,
                    color: context.palette.warning, size: 32),
              ),
              const SizedBox(height: 18),
              Text(
                propertyName.isNotEmpty ? propertyName : 'Property Ready',
                style: GoogleFonts.marcellus(
                    fontSize: 20,
                    fontWeight: FontWeight.w400,
                    color: context.palette.textPrimary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              // Design approved via artifact (2026-09-19): title becomes the
              // property name, matching showTrainedResultDialog's format; the
              // conflict count moves into this pill instead of crowding the
              // title.
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                decoration: BoxDecoration(
                  color: context.palette.warningContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$conflictCount ${conflictCount == 1 ? 'conflict' : 'conflicts'} found',
                  style: GoogleFonts.manrope(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: context.palette.warning),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Sebastian learned from your information but found $conflictCount ${conflictCount == 1 ? 'point' : 'points'} where your listing and uploaded documents disagree. Review each one and choose the version Sebastian should use.',
                style: GoogleFonts.manrope(
                    fontSize: 13,
                    color: context.palette.textSecondary,
                    height: 1.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Center(
                child: FilledButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    onResolve?.call();
                  },
                  child: const Text('Resolve Conflicts'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
