import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mime/mime.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

const _supportedExtensions = [
  'pdf',
  'doc',
  'docx',
  'jpg',
  'jpeg',
  'png',
  'webp',
  'heic',
  'gif',
  'xlsx',
  'xls',
  'csv',
  'mp3',
  'wav',
  'ogg',
  'm4a',
  'aac',
  'webm',
  // Conversation history exports / automated-message templates — the
  // backend's file_processor.py already handles any unrecognized extension
  // as plain text (Prompt A), same path as DOCX, so no backend change was
  // needed to support these.
  'json',
  'txt',
];

class DropZoneWidget extends StatefulWidget {
  final String propertyId;

  /// Called immediately when a supported file is selected (before upload completes).
  /// Used by the parent screen (Add/Edit Property) to add the file to the unified file list.
  final void Function(String filename) onFileAdded;

  /// Optional: called just before [onFileAdded] with the size in bytes, so the
  /// parent's file list can show it (restyle R8).
  final void Function(String filename, int bytes)? onFileSize;

  /// Called after the upload attempt completes with success/failure.
  final void Function(String filename, bool success) onFileResult;

  /// Returns true if a file with this (sanitized) name is already in the
  /// ingest queue. When it does, the drop is rejected with an inline message
  /// instead of being uploaded again (which would otherwise leave a duplicate
  /// row stuck on "processing").
  final bool Function(String filename)? isDuplicate;

  const DropZoneWidget({
    super.key,
    required this.propertyId,
    required this.onFileAdded,
    required this.onFileResult,
    this.isDuplicate,
    this.onFileSize,
  });

  @override
  State<DropZoneWidget> createState() => _DropZoneWidgetState();
}

class _DropZoneWidgetState extends State<DropZoneWidget> {
  bool _isDragging = false;
  String? _inlineError;

  /// Gemini reads uploaded files from the request body, which caps out around
  /// 20 MB — so anything larger can never be analysed. Reject it here, with a
  /// clear reason, instead of letting the ingest fail further downstream.
  static const _maxFileBytes = 15 * 1024 * 1024;

  String _sanitizeFilename(String filename) =>
      filename.replaceAll(RegExp(r'[^\w.\- ]'), '_');

  Future<void> _uploadBytes(String filename, Uint8List bytes) async {
    final safeFilename = _sanitizeFilename(filename);

    if (bytes.length > _maxFileBytes) {
      final mb = (bytes.length / (1024 * 1024)).toStringAsFixed(1);
      setState(() => _inlineError =
          AppLocalizations.of(context).r8DropTooBig(safeFilename, mb));
      return;
    }

    // Reject a file already in the queue rather than re-uploading it (which
    // would add a second list entry that never leaves the "processing" state).
    if (widget.isDuplicate?.call(safeFilename) ?? false) {
      setState(() => _inlineError =
          AppLocalizations.of(context).r8DropDup(safeFilename));
      return;
    }

    widget.onFileSize?.call(safeFilename, bytes.length);
    widget.onFileAdded(safeFilename); // notify the parent screen immediately

    try {
      final mime = lookupMimeType(safeFilename) ?? 'application/octet-stream';
      final path = '${widget.propertyId}/user_uploads/$safeFilename';
      await Supabase.instance.client.storage
          .from('Property_assets')
          .uploadBinary(path, bytes,
              fileOptions: FileOptions(contentType: mime, upsert: true));
      widget.onFileResult(safeFilename, true);
    } catch (e) {
      widget.onFileResult(safeFilename, false);
    }
  }

  Future<void> _pickFiles() async {
    setState(() => _inlineError = null);
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
      type: FileType.custom,
      allowedExtensions: _supportedExtensions,
    );
    if (result == null) return;
    for (final file in result.files) {
      if (file.bytes != null && file.name.isNotEmpty) {
        await _uploadBytes(file.name, file.bytes!);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dragColor = palette.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropTarget(
          onDragEntered: (_) => setState(() {
            _isDragging = true;
            _inlineError = null;
          }),
          onDragExited: (_) => setState(() => _isDragging = false),
          onDragDone: (details) async {
            setState(() => _isDragging = false);
            for (final file in details.files) {
              final ext = file.name.split('.').last.toLowerCase();
              if (!_supportedExtensions.contains(ext)) {
                // REQ-09: reject unsupported types inline, do NOT upload
                setState(() => _inlineError =
                    AppLocalizations.of(context).r8DropType(file.name));
                continue;
              }
              final bytes = await file.readAsBytes();
              await _uploadBytes(file.name, Uint8List.fromList(bytes));
            }
          },
          // Was a bare GestureDetector — no screen-reader description and no
          // keyboard reach for what's otherwise a primary Add Property action.
          child: Semantics(
            label: AppLocalizations.of(context).r8DropSemantics,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _pickFiles,
                child: AnimatedScale(
                  duration: const Duration(milliseconds: 200),
                  curve: AppTheme.standardEasing,
                  scale: _isDragging ? 1.015 : 1.0,
                  child: CustomPaint(
                    painter: _DashedBorderPainter(
                      color: _isDragging ? dragColor : palette.borderStrong,
                      strokeWidth: _isDragging ? 2.0 : 1.5,
                      radius: 14,
                      dashLength: 8,
                      gap: 5,
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      height: 140,
                      decoration: BoxDecoration(
                        color: _isDragging
                            ? palette.primaryContainer
                            : palette.glassTint,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AnimatedScale(
                            duration: const Duration(milliseconds: 200),
                            scale: _isDragging ? 1.12 : 1.0,
                            child: Icon(
                              Icons.cloud_upload_outlined,
                              size: 36,
                              color: _isDragging
                                  ? dragColor
                                  : palette.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _isDragging
                                ? AppLocalizations.of(context).r8DropActive
                                : AppLocalizations.of(context).r8DropIdle,
                            style: GoogleFonts.manrope(
                              fontSize: 14,
                              fontWeight: _isDragging
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color:
                                  _isDragging ? dragColor : palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              AppLocalizations.of(context).r8DropTypes,
                              textAlign: TextAlign.center,
                              style: GoogleFonts.manrope(
                                fontSize: 12,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_inlineError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _inlineError!,
              style: GoogleFonts.manrope(
                fontSize: 13,
                color: palette.danger,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
      ],
    );
  }
}

/// Paints a dashed rounded rectangle. Flutter has no native dashed border.
class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;
  final double radius;
  final double dashLength;
  final double gap;

  _DashedBorderPainter({
    required this.color,
    required this.strokeWidth,
    required this.radius,
    required this.dashLength,
    required this.gap,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final rect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rect);
    final metrics = path.computeMetrics();
    for (final metric in metrics) {
      double distance = 0;
      while (distance < metric.length) {
        final next = (distance + dashLength).clamp(0, metric.length).toDouble();
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter old) =>
      old.color != color ||
      old.strokeWidth != strokeWidth ||
      old.radius != radius ||
      old.dashLength != dashLength ||
      old.gap != gap;
}
