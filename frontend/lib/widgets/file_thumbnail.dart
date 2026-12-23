import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/app_theme.dart';
import '../utils/file_kind.dart';

/// Where a home's uploaded file is stored.
String uploadPath(String propertyId, String fileName) =>
    '$propertyId/user_uploads/$fileName';

/// Deletes an uploaded file, so the next training no longer reads it. Throws
/// when it is still there afterwards.
Future<void> deleteUpload(String propertyId, String fileName) async {
  final files = Supabase.instance.client.storage.from('Property_assets');
  final removed = await files.remove([uploadPath(propertyId, fileName)]);
  // Nothing removed: either it was already gone, or we weren't allowed.
  if (removed.isEmpty &&
      (await files.list(
              path: '$propertyId/user_uploads',
              searchOptions: SearchOptions(search: fileName)))
          .any((f) => f.name == fileName)) {
    throw const StorageException('not removed');
  }
}

/// A small picture of a stored photo, an icon for anything else. The photo is
/// the full file (the storage plan has no resizing), so it is asked for only
/// once the row is near the screen, and decoded small. Decorative: the file's
/// name is next to it.
class FileThumbnail extends StatefulWidget {
  final String propertyId;
  final String fileName;
  final double size;
  const FileThumbnail({
    super.key,
    required this.propertyId,
    required this.fileName,
    this.size = 40,
  });

  @override
  State<FileThumbnail> createState() => _FileThumbnailState();
}

class _FileThumbnailState extends State<FileThumbnail> {
  String? _imageUrl;
  bool _asked = false;
  ScrollPosition? _scroll;

  bool get _wanted => !_asked && fileKind(widget.fileName) == FileKind.photo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_wanted) return;
    _scroll?.removeListener(_loadIfNear);
    _scroll = Scrollable.maybeOf(context)?.position;
    _scroll?.addListener(_loadIfNear);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_loadIfNear);
    super.dispose();
  }

  Future<void> _loadIfNear() async {
    if (_asked || !mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final y = box.localToGlobal(Offset.zero).dy;
    if (y > MediaQuery.sizeOf(context).height + 200 || y < -200) return;
    _asked = true;
    _scroll?.removeListener(_loadIfNear);
    try {
      final url = await Supabase.instance.client.storage
          .from('Property_assets')
          .createSignedUrl(uploadPath(widget.propertyId, widget.fileName), 3600);
      if (mounted) setState(() => _imageUrl = url);
    } catch (_) {
      // The icon stays.
    }
  }

  Widget _icon(BuildContext context) {
    final p = context.palette;
    final (icon, color) =
        switch (widget.fileName.toLowerCase().split('.').last) {
      'pdf' => (Icons.picture_as_pdf_rounded, p.danger),
      'doc' || 'docx' => (Icons.description_rounded, p.primary),
      'csv' || 'xlsx' || 'xls' => (Icons.table_chart_rounded, p.success),
      'm4a' || 'mp3' || 'wav' || 'ogg' || 'aac' || 'webm' => (
          Icons.audiotrack_rounded,
          p.brand
        ),
      'txt' || 'md' || 'json' => (Icons.notes_rounded, p.textSecondary),
      'jpg' || 'jpeg' || 'png' || 'webp' || 'gif' || 'heic' => (
          Icons.image_outlined,
          p.textSecondary
        ),
      _ => (Icons.insert_drive_file_rounded, p.textSecondary),
    };
    return Icon(icon, size: 20, color: color);
  }

  @override
  Widget build(BuildContext context) {
    // Checked after every build too: a row built inside a hidden tab is only
    // near the screen once the tab is opened, which rebuilds it.
    if (_wanted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadIfNear());
    }
    final px = (widget.size * MediaQuery.devicePixelRatioOf(context) * 1.5).round();
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: widget.size,
          height: widget.size,
          color: context.palette.surfaceAlt,
          child: _imageUrl == null
              ? _icon(context)
              : Image.network(
                  _imageUrl!,
                  fit: BoxFit.cover,
                  cacheWidth: px,
                  errorBuilder: (ctx, __, ___) => _icon(ctx),
                ),
        ),
      ),
    );
  }
}
