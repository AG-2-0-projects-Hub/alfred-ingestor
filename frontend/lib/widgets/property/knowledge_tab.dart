import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import '../file_status_list.dart';
import '../glass_panel.dart';
import '../voice_recorder.dart';
import 'property_controller.dart';
import 'property_walkthrough.dart';

/// The Knowledge tab of the property page (restyle R4): what the host can tell
/// Sebastian, what he learned from chats, and a way to test him. Moved as it
/// was from the old drawer; only the look and the texts changed.
class KnowledgeTab extends StatefulWidget {
  final PropertyController controller;
  final PropertyWalkthrough wt;
  const KnowledgeTab({super.key, required this.controller, required this.wt});

  @override
  State<KnowledgeTab> createState() => _KnowledgeTabState();
}

class _KnowledgeTabState extends State<KnowledgeTab> {
  Map<String, dynamic> get _property => widget.controller.property;
  int? get _wtStep => widget.wt.step;
  AppLocalizations get _l => AppLocalizations.of(context);
  Widget _wtHighlight({required int step, required Widget child}) =>
      widget.wt.highlight(step: step, child: child);

  // Knowledge tab state
  final _knowledgeController = TextEditingController();
  bool _addingKnowledge = false;
  bool _knowledgeSuccess = false;
  String? _knowledgeError;
  // Knowledge tab rows: folded by default; the walkthrough opens them on its step.
  bool _learnedOpen = false;
  bool _askOpen = false;
  bool _devJsonOpen = false;

  // Knowledge base chat state
  final _kbChatController = TextEditingController();
  final List<Map<String, String>> _kbHistory = [];
  bool _kbQuerying = false;

  // Voice path state (reuses voice recorder + file status)
  final List<Map<String, String>> _voiceStatuses = [];


  // Automated Learning state
  List<Map<String, dynamic>> _learnedKnowledge = [];
  bool _loadingLearned = false;
  bool _learnedLoaded = false;
  int? _editingLearnedIndex;
  final _editProblemCtrl = TextEditingController();
  final _editSolutionCtrl = TextEditingController();
  // After Accept, a card lingers in the review queue for a few seconds showing
  // an Undo, then moves to the Vault. Keyed by the entry's resolved_at.
  final Set<String> _acceptGrace = {};
  final Map<String, Timer> _acceptTimers = {};
  // Vault delete gets the same brief Undo before the row is actually removed.
  final Set<String> _deleteGrace = {};
  final Map<String, Timer> _deleteTimers = {};
  static const _graceDuration = Duration(seconds: 3);

  @override
  void dispose() {
    _knowledgeController.dispose();
    _kbChatController.dispose();
    _editProblemCtrl.dispose();
    _editSolutionCtrl.dispose();
    for (final t in _acceptTimers.values) {
      t.cancel();
    }
    for (final t in _deleteTimers.values) {
      t.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([widget.controller, widget.wt]),
        builder: (context, _) => _buildKnowledgeTab(),
      );

  Future<void> _addKnowledge() async {
    final text = _knowledgeController.text.trim();
    if (text.isEmpty) return;

    setState(() {
      _addingKnowledge = true;
      _knowledgeError = null;
    });

    final session = Supabase.instance.client.auth.currentSession;
    final token = session?.accessToken;

    // Was a raw http.post with a dotenv.env['BACKEND_URL'] ?? 'http://localhost:8000'
    // fallback (bypassing ApiClient's fail-loud config guard) and no timeout —
    // ApiClient.postJson resolves BACKEND_URL itself and times out/retries.
    try {
      final data = await ApiClient.postJson(
        '/api/ingest/add-knowledge',
        {'property_id': _property['id'], 'text': text},
        bearer: token,
      );
      final updatedJson = data['master_json'];
      if (mounted) {
        setState(() {
          _knowledgeController.clear();
          _knowledgeSuccess = true;
          _knowledgeError = null;
          if (updatedJson != null) {
            widget.controller.patch({"master_json": updatedJson});
          }
        });
        Future.delayed(const Duration(seconds: 4), () {
          if (mounted) setState(() => _knowledgeSuccess = false);
        });
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _knowledgeError = e.userMessage);
    } catch (e) {
      if (!mounted) return;
      setState(() =>
          _knowledgeError = _l.r4Wrong);
    } finally {
      if (mounted) setState(() => _addingKnowledge = false);
    }
  }

  void _onVoiceFileAdded(String filename) {
    setState(() {
      _voiceStatuses.add({'file': filename, 'status': 'processing', 'message': ''});
    });
  }

  void _onVoiceFileResult(String filename, bool success) {
    setState(() {
      final idx = _voiceStatuses.indexWhere((e) => e['file'] == filename);
      if (idx >= 0) {
        _voiceStatuses[idx] = {
          'file': filename,
          'status': success ? 'queued' : 'error',
          'message': success ? '' : _l.r4UploadFailed,
        };
      }
    });
    if (success) _triggerVoiceIngest(filename);
  }

  Future<void> _triggerVoiceIngest(String filename) async {
    final session = Supabase.instance.client.auth.currentSession;
    final token = session?.accessToken;

    // Was a raw http.post with the same BACKEND_URL-fallback + no-timeout
    // pattern as _addKnowledge above — same ApiClient.postJson fix.
    try {
      final data = await ApiClient.postJson(
        '/api/ingest/add-knowledge',
        {
          'property_id': _property['id'],
          'storage_path': '${_property['id']}/user_uploads/$filename',
        },
        bearer: token,
      );
      final updatedJson = data['master_json'];
      if (mounted) {
        setState(() {
          final idx = _voiceStatuses.indexWhere((e) => e['file'] == filename);
          if (idx >= 0) {
            _voiceStatuses[idx] = {
              'file': filename,
              'status': 'done',
              'message': '',
            };
          }
          if (updatedJson != null) {
            widget.controller.patch({"master_json": updatedJson});
          }
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          final idx = _voiceStatuses.indexWhere((e) => e['file'] == filename);
          if (idx >= 0) {
            _voiceStatuses[idx] = {
              'file': filename,
              'status': 'error',
              'message': e.userMessage,
            };
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          final idx = _voiceStatuses.indexWhere((e) => e['file'] == filename);
          if (idx >= 0) {
            _voiceStatuses[idx] = {
              'file': filename,
              'status': 'error',
              'message': _l.r4Wrong,
            };
          }
        });
      }
    }
  }

  Future<void> _queryKnowledgeBase() async {
    final q = _kbChatController.text.trim();
    if (q.isEmpty || _kbQuerying || _property['master_json'] == null) return;

    final session = Supabase.instance.client.auth.currentSession;
    final token = session?.accessToken;

    setState(() {
      _kbQuerying = true;
      _kbHistory.add({'q': q, 'a': ''});
      _kbChatController.clear();
    });

    // Was a raw http.post with the same BACKEND_URL-fallback + no-timeout
    // pattern as _addKnowledge above — same ApiClient.postJson fix.
    try {
      final data = await ApiClient.postJson(
        '/api/ingest/query-knowledge',
        {'property_id': _property['id'], 'question': q},
        bearer: token,
      );
      if (mounted) {
        final answer = data['answer'] as String? ?? '';
        setState(() {
          _kbHistory[_kbHistory.length - 1] = {'q': q, 'a': answer};
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _kbHistory[_kbHistory.length - 1] = {'q': q, 'a': e.userMessage};
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _kbHistory[_kbHistory.length - 1] = {
            'q': q,
            'a': _l.r4Wrong,
          };
        });
      }
    } finally {
      if (mounted) setState(() => _kbQuerying = false);
    }
  }


  Future<void> _loadLearnedKnowledge() async {
    if (_loadingLearned) return;
    setState(() => _loadingLearned = true);
    try {
      final result = await Supabase.instance.client
          .from('properties')
          .select('learned_knowledge')
          .eq('id', _property['id'] as String)
          .single();
      if (mounted) {
        setState(() {
          _learnedKnowledge = List<Map<String, dynamic>>.from(
              result['learned_knowledge'] as List? ?? []);
          _learnedLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _learnedLoaded = true);
    } finally {
      if (mounted) setState(() => _loadingLearned = false);
    }
  }


  Future<void> _writeLearned(List<Map<String, dynamic>> updated) async {
    await Supabase.instance.client
        .from('properties')
        .update({
          'learned_knowledge': updated,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', _property['id'] as String);
    if (mounted) setState(() => _learnedKnowledge = updated);
  }

  // Stable-ish key for a learned entry (resolved_at is set once at creation).
  String _learnedKey(Map<String, dynamic> e, int index) =>
      (e['resolved_at'] as String?) ?? 'idx_$index';

  // Entries still awaiting review: not reviewed yet, or in the post-accept
  // grace window (briefly shown with Undo before moving to the Vault).
  List<MapEntry<int, Map<String, dynamic>>> get _pendingLearned {
    final out = <MapEntry<int, Map<String, dynamic>>>[];
    for (var i = 0; i < _learnedKnowledge.length; i++) {
      final e = _learnedKnowledge[i];
      if (e['reviewed'] != true || _acceptGrace.contains(_learnedKey(e, i))) {
        out.add(MapEntry(i, e));
      }
    }
    return out;
  }

  // Accepted entries that have settled into the Vault (not in the grace window).
  List<MapEntry<int, Map<String, dynamic>>> get _vaultLearned {
    final out = <MapEntry<int, Map<String, dynamic>>>[];
    for (var i = 0; i < _learnedKnowledge.length; i++) {
      final e = _learnedKnowledge[i];
      if (e['reviewed'] == true && !_acceptGrace.contains(_learnedKey(e, i))) {
        out.add(MapEntry(i, e));
      }
    }
    return out;
  }

  Future<void> _acceptLearned(int index) async {
    final key = _learnedKey(_learnedKnowledge[index], index);
    final updated = List<Map<String, dynamic>>.from(_learnedKnowledge);
    updated[index] = {...updated[index], 'reviewed': true};
    await _writeLearned(updated);
    // Keep the card in the review queue with an Undo for a few seconds, then
    // let it settle into the Vault.
    _acceptTimers[key]?.cancel();
    if (mounted) setState(() => _acceptGrace.add(key));
    _acceptTimers[key] = Timer(_graceDuration, () {
      _acceptTimers.remove(key);
      if (mounted) setState(() => _acceptGrace.remove(key));
    });
  }

  // Vault delete with a brief Undo: the row shows "Removing… Undo" for a few
  // seconds, then the entry is actually removed from learned_knowledge. onChange
  // refreshes the open Vault dialog (guarded — it's a no-op once closed).
  void _beginVaultDelete(String key, {VoidCallback? onChange}) {
    _deleteTimers[key]?.cancel();
    if (mounted) setState(() => _deleteGrace.add(key));
    onChange?.call();
    _deleteTimers[key] = Timer(_graceDuration, () async {
      _deleteTimers.remove(key);
      final updated = List<Map<String, dynamic>>.from(_learnedKnowledge)
        ..removeWhere((e) => (e['resolved_at'] as String?) == key);
      await _writeLearned(updated);
      if (mounted) setState(() => _deleteGrace.remove(key));
      onChange?.call();
    });
  }

  void _undoVaultDelete(String key, {VoidCallback? onChange}) {
    _deleteTimers.remove(key)?.cancel();
    if (mounted) setState(() => _deleteGrace.remove(key));
    onChange?.call();
  }

  Future<void> _undoAccept(int index) async {
    final key = _learnedKey(_learnedKnowledge[index], index);
    _acceptTimers.remove(key)?.cancel();
    final updated = List<Map<String, dynamic>>.from(_learnedKnowledge);
    updated[index] = {...updated[index], 'reviewed': false};
    await _writeLearned(updated);
    if (mounted) setState(() => _acceptGrace.remove(key));
  }

  Future<void> _saveLearned(int index) async {
    final updated = List<Map<String, dynamic>>.from(_learnedKnowledge);
    updated[index] = {
      ...updated[index],
      'problem_summary': _editProblemCtrl.text.trim(),
      'solution_summary': _editSolutionCtrl.text.trim(),
      'reviewed': true,
    };
    await _writeLearned(updated);
    if (mounted) setState(() => _editingLearnedIndex = null);
  }

  Future<void> _discardLearned(int index) async {
    // Previously had no confirmation at all — one accidental tap permanently
    // threw away a real, auto-detected suggestion with no undo (unlike
    // Accept, which gets a grace-period Undo). Now routed through the same
    // confirm dialog the Vault's own delete already uses, for consistency.
    final confirmed = await _confirmDelete(
      _l.r4KDiscardTitle,
      _l.r4KDiscardBody,
      confirmLabel: _l.r4KDiscard,
    );
    if (!confirmed) return;
    final updated = List<Map<String, dynamic>>.from(_learnedKnowledge)
      ..removeAt(index);
    await _writeLearned(updated);
  }

  Future<bool> _confirmDelete(String title, String body,
      {String? confirmLabel}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(_l.dashCancel),
          ),
          FilledButton(
            style:
                FilledButton.styleFrom(backgroundColor: context.palette.danger, foregroundColor: context.palette.onFill),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel ?? _l.r4KDelete),
          ),
        ],
      ),
    );
    return ok == true;
  }

  // The Vault: everything Alfred has learned (accepted entries), where the host
  // can review the full history and delete anything unwanted (with a brief Undo).
  void _showKnowledgeVault() {
    bool dialogOpen = true;
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            void safeRefresh() {
              if (dialogOpen) setDialogState(() {});
            }

            final entries = _vaultLearned;
            return AlertDialog(
              title: Row(
                children: [
                  Icon(Icons.inventory_2_outlined,
                      size: 18, color: context.palette.accent),
                  const SizedBox(width: 8),
                  Text(_l.r4KVaultTitle),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: entries.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          _l.r4KVaultEmpty,
                          style: GoogleFonts.manrope(
                              fontSize: 12, color: context.palette.textMuted),
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: entries.map((p) {
                          final index = p.key;
                          final entry = p.value;
                          final key = _learnedKey(entry, index);
                          final deleting = _deleteGrace.contains(key);
                          final category = entry['category'] as String? ?? 'other';
                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: context.palette.successContainer,
                              border: Border.all(color: context.palette.success.withValues(alpha: 0.5)),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: context.palette.successContainer,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        category,
                                        style: GoogleFonts.manrope(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: context.palette.success,
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    if (deleting) ...[
                                      Text(_l.r4KRemoving,
                                          style: GoogleFonts.manrope(
                                              fontSize: 12,
                                              color: context.palette.danger)),
                                      TextButton.icon(
                                        onPressed: () => _undoVaultDelete(key,
                                            onChange: safeRefresh),
                                        icon: const Icon(Icons.undo_rounded, size: 14),
                                        label: Text(_l.r4KUndo),
                                        style: TextButton.styleFrom(
                                          foregroundColor:
                                              context.palette.textSecondary,
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 2),
                                          textStyle:
                                              GoogleFonts.manrope(fontSize: 12),
                                        ),
                                      ),
                                    ] else
                                      IconButton(
                                        tooltip: _l.r4KDelete,
                                        visualDensity: VisualDensity.compact,
                                        icon: Icon(Icons.delete_outline_rounded,
                                            size: 18, color: context.palette.danger),
                                        onPressed: () async {
                                          if (await _confirmDelete(
                                            _l.r4KDelEntryTitle,
                                            _l.r4KDelEntryBody,
                                          )) {
                                            _beginVaultDelete(key,
                                                onChange: safeRefresh);
                                          }
                                        },
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Opacity(
                                  opacity: deleting ? 0.5 : 1.0,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(AppLocalizations.of(context).knowQ('${entry['problem_summary'] ?? ''}'),
                                          style: GoogleFonts.manrope(
                                              fontSize: 12,
                                              color: context.palette.textPrimary,
                                              height: 1.4)),
                                      const SizedBox(height: 4),
                                      Text(AppLocalizations.of(context).knowA('${entry['solution_summary'] ?? ''}'),
                                          style: GoogleFonts.manrope(
                                              fontSize: 12,
                                              color: context.palette.textSecondary,
                                              height: 1.4)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: Text(_l.dashClose),
                ),
              ],
            );
          },
        );
      },
    ).then((_) => dialogOpen = false);
  }

  // ── Knowledge tab ────────────────────────────────────────────────────────
  // One job up front (tell Alfred something); everything else folds into rows
  // that name themselves. Horizontal rhythm: the tab pads 12 and every block
  // pads 8 more (_kPad), because WalkthroughHighlight always insets its child
  // by 8 (6 + the 2px ring). Blocks inside and outside a ring then line up.
  Widget _kPad(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: child,
      );

  Widget _buildKnowledgeTab() {
    final masterJson = _property['master_json'] as Map<String, dynamic>?;
    final hasKnowledge = masterJson != null;
    final prettyJson = hasKnowledge
        ? const JsonEncoder.withIndent('  ').convert(masterJson)
        : null;

    // The page scrolls as a whole (and keeps room for the keyboard), so this is
    // a plain card.
    return GlassPanel(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _wtHighlight(
              step: 2, child: _buildComposer()),
          const SizedBox(height: 16),
          _buildLearnedSection(),
          _buildAskSection(hasKnowledge),
          if (widget.controller.isDev) _buildMasterJsonSection(prettyJson),
        ],
      ),
    );
  }

  // The writing box: type it or say it. Add stays grey until there is text, and
  // the box's hint is the reason.
  Widget _buildComposer() {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _knowledgeController,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(
            hintText: _l.r4KHint,
            hintMaxLines: 2,
            helperText: _l.r4KForget,
            helperMaxLines: 2,
          ),
        ),
        if (_knowledgeError != null) ...[
          const SizedBox(height: 6),
          Text(_knowledgeError!,
              style: TextStyle(color: palette.danger, fontSize: 12)),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: VoiceRecorderWidget(
                propertyId: _property['id'] as String,
                onFileAdded: _onVoiceFileAdded,
                onRecordingResult: _onVoiceFileResult,
              ),
            ),
            const SizedBox(width: 10),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _knowledgeController,
              builder: (_, value, __) => FilledButton(
                onPressed: _addingKnowledge || value.text.trim().isEmpty
                    ? null
                    : _addKnowledge,
                child: _addingKnowledge
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: palette.textMuted))
                    : Text(_l.r4KAdd),
              ),
            ),
          ],
        ),
        if (_knowledgeSuccess) ...[
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                Icon(Icons.check_circle_outline,
                    size: 16, color: palette.success),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _l.r4KAdded,
                    style: GoogleFonts.manrope(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.success),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_voiceStatuses.isNotEmpty) ...[
          const SizedBox(height: 12),
          FileStatusList(statuses: _voiceStatuses),
        ],
      ],
    );
  }

  // One folded row: a title (and an optional line under it), something on the
  // right, a chevron. [onTap] null = the row is switched off; it keeps its
  // place and says why in [subtitle].
  Widget _foldRow({
    required String title,
    String? subtitle,
    Widget? trailing,
    String? summary,
    required bool open,
    required VoidCallback? onTap,
  }) {
    final palette = context.palette;
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      expanded: enabled ? open : null,
      label: [title, if (summary != null) summary, if (subtitle != null) subtitle]
          .join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
              border: Border(top: BorderSide(color: palette.border))),
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.manrope(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: enabled
                              ? palette.textPrimary
                              : palette.textMuted),
                    ),
                    if (subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(subtitle,
                            style: GoogleFonts.manrope(
                                fontSize: 12, color: palette.textMuted)),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing,
              ],
              if (enabled) ...[
                const SizedBox(width: 6),
                Icon(
                    open
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    size: 20,
                    color: palette.textSecondary),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // What Alfred learned from real chats. Folded: the gold dot + count says
  // something waits for a yes or no. The walkthrough opens it on its step.
  Widget _buildLearnedSection() {
    final palette = context.palette;
    if (!_learnedLoaded && !_loadingLearned) {
      // After the frame: _loadLearnedKnowledge calls setState.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_learnedLoaded) _loadLearnedKnowledge();
      });
    }
    final pending = _pendingLearned;
    final open = _learnedOpen || _wtStep == 3;
    final summary =
        pending.isEmpty ? _l.r4KNothing : _l.r4KToReview(pending.length);
    final Widget trailing;
    if (!_learnedLoaded) {
      trailing = SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
              strokeWidth: 2, color: palette.textMuted));
    } else if (pending.isEmpty) {
      trailing = Text(summary,
          style:
              GoogleFonts.manrope(fontSize: 12, color: palette.textMuted));
    } else {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration:
                BoxDecoration(color: palette.hand, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(summary,
              style: GoogleFonts.manrope(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: palette.textPrimary)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _wtHighlight(
          step: 3,
          child: _foldRow(
            title: _l.r4KLearned,
            trailing: trailing,
            summary: _learnedLoaded ? summary : null,
            open: open,
            onTap: () => setState(() => _learnedOpen = !_learnedOpen),
          ),
        ),
        if (open)
          _kPad(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_learnedLoaded && pending.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _vaultLearned.isEmpty
                          ? _l.r4KNoLearned
                          : _l.r4KCaughtUp,
                      style: GoogleFonts.manrope(
                          fontSize: 12.5, color: palette.textMuted),
                    ),
                  ),
                ...pending.map((e) => _learnedCard(e.key, e.value)),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _showKnowledgeVault,
                    icon: const Icon(Icons.inventory_2_outlined, size: 15),
                    label: Text(_vaultLearned.isEmpty
                        ? _l.r4KOpenVault
                        : _l.r4KOpenVaultN(_vaultLearned.length)),
                    style: TextButton.styleFrom(
                      foregroundColor: palette.textSecondary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      textStyle: GoogleFonts.manrope(
                          fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
              ],
            ),
          ),
      ],
    );
  }

  // One waiting entry: question, answer, then Accept / Edit / Discard. Same
  // actions, grace Undo, edit fields and Discard confirm as before; only the
  // box, the grey category chip and the "Q:" / "A:" prefixes are gone.
  Widget _learnedCard(int index, Map<String, dynamic> entry) {
    final palette = context.palette;
    final inGrace = _acceptGrace.contains(_learnedKey(entry, index));
    final isEditing = _editingLearnedIndex == index;
    TextButton quiet(String label, IconData icon, Color color,
            VoidCallback onPressed) =>
        TextButton.icon(
          onPressed: onPressed,
          icon: Icon(icon, size: 14),
          label: Text(label),
          style: TextButton.styleFrom(
            foregroundColor: color,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            textStyle: GoogleFonts.manrope(
                fontSize: 12, fontWeight: FontWeight.w600),
          ),
        );
    return Container(
      decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.border))),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isEditing) ...[
            TextField(
              controller: _editProblemCtrl,
              decoration: InputDecoration(
                labelText: _l.r4KProblem,
                isDense: true,
              ),
              style: GoogleFonts.manrope(fontSize: 12),
              maxLines: 2,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _editSolutionCtrl,
              decoration: InputDecoration(
                labelText: _l.r4KSolution,
                isDense: true,
              ),
              style: GoogleFonts.manrope(fontSize: 12),
              maxLines: 2,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                FilledButton.tonal(
                  onPressed: () => _saveLearned(index),
                  child: Text(_l.r4KSave),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => setState(() => _editingLearnedIndex = null),
                  child: Text(_l.dashCancel),
                ),
              ],
            ),
          ] else ...[
            Text(
              '${entry['problem_summary'] ?? ''}',
              style: GoogleFonts.manrope(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: palette.textPrimary,
                  height: 1.4),
            ),
            const SizedBox(height: 4),
            Text(
              '${entry['solution_summary'] ?? ''}',
              style: GoogleFonts.manrope(
                  fontSize: 12.5, color: palette.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 8),
            if (inGrace)
              Row(
                children: [
                  Icon(Icons.check_circle_rounded,
                      size: 15, color: palette.success),
                  const SizedBox(width: 6),
                  Text(
                    _l.r4KSavedVault,
                    style: GoogleFonts.manrope(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: palette.success),
                  ),
                  const Spacer(),
                  quiet(_l.r4KUndo, Icons.undo_rounded, palette.textSecondary,
                      () => _undoAccept(index)),
                ],
              )
            else
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _acceptLearned(index),
                    icon: const Icon(Icons.check_rounded, size: 14),
                    label: Text(_l.r4KAccept),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.success,
                      side: BorderSide(
                          color: palette.success.withValues(alpha: 0.5)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      textStyle: GoogleFonts.manrope(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 4),
                  quiet(_l.r4KEdit, Icons.edit_outlined, palette.textSecondary,
                      () {
                    _editProblemCtrl.text =
                        entry['problem_summary'] as String? ?? '';
                    _editSolutionCtrl.text =
                        entry['solution_summary'] as String? ?? '';
                    setState(() => _editingLearnedIndex = index);
                  }),
                  quiet(_l.r4KDiscard, Icons.delete_outline_rounded,
                      palette.danger, () => _discardLearned(index)),
                ],
              ),
          ],
        ],
      ),
    );
  }

  // Ask Alfred what he would tell a guest. Folded; off (with the reason) while
  // the property has no knowledge yet, instead of posting a request the
  // backend answers with "Ingest and merge files first."
  Widget _buildAskSection(bool hasKnowledge) {
    final palette = context.palette;
    final open = hasKnowledge && (_askOpen || _wtStep == 4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _wtHighlight(
          step: 4,
          child: _foldRow(
            title: _l.r4KAsk,
            subtitle:
                hasKnowledge ? null : _l.r4KNotLearned,
            open: open,
            onTap: hasKnowledge
                ? () => setState(() => _askOpen = !_askOpen)
                : null,
          ),
        ),
        if (open)
          _kPad(
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_kbHistory.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: SingleChildScrollView(
                        reverse: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: _kbHistory.map(_kbExchange).toList(),
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _kbChatController,
                          decoration: InputDecoration(
                            hintText: _l.r4KAskHint,
                            hintStyle: GoogleFonts.manrope(
                                fontSize: 12, color: palette.textMuted),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            isDense: true,
                          ),
                          style: GoogleFonts.manrope(
                              fontSize: 13, color: palette.textPrimary),
                          onSubmitted: (_) => _queryKnowledgeBase(),
                          textInputAction: TextInputAction.send,
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: _l.r4KAskTip,
                        onPressed: _kbQuerying ? null : _queryKnowledgeBase,
                        icon: _kbQuerying
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: palette.primary))
                            : Icon(Icons.send_rounded,
                                size: 18, color: palette.primary),
                        style: IconButton.styleFrom(
                          backgroundColor: palette.primaryContainer,
                          disabledBackgroundColor: palette.surfaceAlt,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // One question and Alfred's answer (or "thinking").
  Widget _kbExchange(Map<String, String> entry) {
    final palette = context.palette;
    final q = entry['q'] ?? '';
    final a = entry['a'] ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: palette.primaryContainer,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  topRight: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                  bottomRight: Radius.circular(3),
                ),
              ),
              child: Text(q,
                  style: GoogleFonts.manrope(
                      fontSize: 12, color: palette.onPrimaryContainer)),
            ),
          ),
          const SizedBox(height: 6),
          if (a.isEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Row(children: [
                SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.5, color: palette.accent)),
                const SizedBox(width: 6),
                Text(_l.r4KThinking,
                    style: GoogleFonts.manrope(
                        fontSize: 11,
                        color: palette.textMuted,
                        fontStyle: FontStyle.italic)),
              ]),
            )
          else
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: palette.surfaceAlt,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(3),
                  topRight: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                  bottomRight: Radius.circular(12),
                ),
              ),
              child: Text(a,
                  style: GoogleFonts.manrope(
                      fontSize: 12, color: palette.textPrimary)),
            ),
        ],
      ),
    );
  }

  // Developer accounts only: the raw knowledge blob, folded.
  Widget _buildMasterJsonSection(String? prettyJson) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _kPad(_foldRow(
          title: 'Master JSON',
          subtitle: 'Developer view',
          open: _devJsonOpen,
          onTap: () => setState(() => _devJsonOpen = !_devJsonOpen),
        )),
        if (_devJsonOpen)
          _kPad(
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: prettyJson != null
                  ? Container(
                      constraints: const BoxConstraints(maxHeight: 300),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                          color: const Color(0xFF1E1E1E),
                          borderRadius: BorderRadius.circular(8)),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          prettyJson,
                          style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              height: 1.5,
                              color: Color(0xFFD4D4D4)),
                        ),
                      ),
                    )
                  : Text('No master JSON yet.',
                      style: TextStyle(
                          color: palette.textMuted, fontSize: 13)),
            ),
          ),
      ],
    );
  }
}
