import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../glass_panel.dart';
import 'training_steps.dart';

/// Why the training could not read a file, in the host's language. [error] is
/// the server's own text, which is for logs.
String fileFailure(AppLocalizations l10n, String? error) =>
    error == 'unsupported_file' ? l10n.fileUnsupported : l10n.r8FileFailed;

/// The files of a run as one card of rows: status icon, one-line name (the
/// full name on hover), size and status, and a remove ✕ while that is allowed
/// (restyle R8). Rows are the same maps both screens already keep:
/// `file`, `status`, `message` and, once known, `size` (bytes as text).
class QueuedFileList extends StatelessWidget {
  final List<Map<String, String>> files;
  final void Function(int index)? onRemove;

  /// Which rows get the ✕ (all of them when null).
  final bool Function(Map<String, String> file)? canRemove;
  const QueuedFileList(
      {super.key, required this.files, this.onRemove, this.canRemove});

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: 16,
      child: Column(
        children: [
          for (var i = 0; i < files.length; i++)
            _FileRow(
              file: files[i],
              last: i == files.length - 1,
              onRemove:
                  onRemove == null || !(canRemove?.call(files[i]) ?? true)
                      ? null
                      : () => onRemove!(i),
            ),
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  final Map<String, String> file;
  final bool last;
  final VoidCallback? onRemove;
  const _FileRow({required this.file, required this.last, this.onRemove});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = AppLocalizations.of(context);
    final name = file['file'] ?? '';
    final status = file['status'] ?? '';
    final message = file['message'] ?? '';
    final bytes = int.tryParse(file['size'] ?? '');
    final decimal =
        Localizations.localeOf(context).languageCode == 'es' ? ',' : '.';
    final (label, color) = switch (status) {
      'queued' => (l10n.r8FileQueued, p.textMuted),
      'processing' => (l10n.r8FileProcessing, p.brand),
      'done' => (l10n.r8FileDone, p.success),
      'already_in_db' => (l10n.r8FileKnown, p.textSecondary),
      'file_updated' => (l10n.r8FileUpdated, p.brand),
      'skipped' => (l10n.r8FileSkipped, p.warning),
      'error' => (l10n.r8FileError, p.danger),
      'timeout' => (l10n.r8FileTimeout, p.warning),
      _ => (status, p.textMuted),
    };
    final bad = status == 'error' || status == 'timeout';
    final sub = [
      if (bytes != null) formatBytes(bytes, decimal: decimal),
      if (label.isNotEmpty) label,
    ].join(' · ');
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          _icon(p, status),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: name,
                  child: Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.manrope(
                          fontSize: 14, color: p.textPrimary)),
                ),
                Text(sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.manrope(fontSize: 12, color: color)),
                if ((bad || status == 'processing') && message.isNotEmpty)
                  Text(message,
                      style: GoogleFonts.manrope(
                          fontSize: 12,
                          color: bad ? p.danger : p.textSecondary)),
              ],
            ),
          ),
          if (onRemove != null)
            IconButton(
              tooltip: l10n.r8RemoveFile(name),
              icon: Icon(Icons.close_rounded, size: 20, color: p.textSecondary),
              onPressed: onRemove,
            ),
        ],
      ),
    );
  }

  Widget _icon(AppPalette p, String status) => switch (status) {
        'processing' => SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: p.brand)),
        'done' || 'file_updated' =>
          Icon(Icons.check_circle_rounded, size: 20, color: p.success),
        'already_in_db' =>
          Icon(Icons.check_circle_outline_rounded, size: 20, color: p.textSecondary),
        'error' => Icon(Icons.error_rounded, size: 20, color: p.danger),
        'timeout' || 'skipped' =>
          Icon(Icons.warning_amber_rounded, size: 20, color: p.warning),
        _ => Icon(Icons.insert_drive_file_outlined,
            size: 20, color: p.textMuted),
      };
}
