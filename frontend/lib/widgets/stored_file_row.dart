import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../utils/file_kind.dart';
import 'app_window.dart';
import 'chat_text.dart';
import 'file_thumbnail.dart';

/// One file on record: thumbnail, name, open or download. The same row in the
/// Files tab and in Update Sebastian.
class StoredFileRow extends StatefulWidget {
  final String propertyId;
  final String name;

  /// After the open button (Update Sebastian's delete).
  final Widget? trailing;
  const StoredFileRow(
      {super.key,
      required this.propertyId,
      required this.name,
      this.trailing});

  @override
  State<StoredFileRow> createState() => _StoredFileRowState();
}

class _StoredFileRowState extends State<StoredFileRow> {
  bool _busy = false;

  // The link is asked for at the tap, so it can't have expired.
  Future<void> _open() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    final name = widget.name;
    final kind = fileKind(name);
    final path = uploadPath(widget.propertyId, name);
    final files = Supabase.instance.client.storage.from('Property_assets');
    // Opened empty while still inside the tap: Safari blocks a tab opened after
    // the link has been fetched.
    web.Window? tab;
    if (kind == FileKind.tab) {
      tab = web.window.open('', '_blank');
      tab?.opener = null;
    }
    setState(() => _busy = true);
    Future<String> link() =>
        files.createSignedUrl(path, 300).timeout(const Duration(seconds: 20));
    try {
      switch (kind) {
        case FileKind.photo:
          final url = await link();
          if (mounted) _view(_Photo(url: url));
        case FileKind.text:
          final bytes =
              await files.download(path).timeout(const Duration(seconds: 20));
          final all = utf8.decode(bytes, allowMalformed: true);
          // ponytail: a long chat export is cut; a lazy list if hosts need it all.
          final shown =
              all.length > 100000 ? '${all.substring(0, 100000)}…' : all;
          if (mounted) {
            _view(MessageText(shown,
                style: GoogleFonts.manrope(fontSize: 13, height: 1.5)));
          }
        case FileKind.tab:
          final url = await link();
          if (tab != null) {
            tab.location.href = url;
          } else if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(l.rfFileBlocked),
              action: SnackBarAction(
                  label: l.rfOpen,
                  onPressed: () => web.window.open(url, '_blank')),
            ));
          }
        case FileKind.download:
          final url = await link();
          web.HTMLAnchorElement()
            ..href = '$url&download=${Uri.encodeQueryComponent(name)}'
            ..click();
      }
    } catch (e) {
      tab?.close();
      final gone = e is StorageException &&
          e.message.toLowerCase().contains('not found');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(gone ? l.rfFileGone : l.rfFileFailed,
                style: context.onFillStyle),
            backgroundColor: context.palette.danger));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _view(Widget child) => AppWindow.show<void>(
        context,
        (_) => AppWindow(
            title: widget.name,
            maxWidth: 760,
            closeOnOutsideTap: true,
            child: child),
      );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final download = fileKind(widget.name) == FileKind.download;
    return Row(children: [
      Expanded(
        child: InkWell(
          // The button beside it is the control with a name.
          excludeFromSemantics: true,
          onTap: _open,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(children: [
              FileThumbnail(
                  propertyId: widget.propertyId,
                  fileName: widget.name,
                  size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(widget.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.manrope(
                        fontSize: 14, color: p.textPrimary)),
              ),
            ]),
          ),
        ),
      ),
      if (_busy)
        const SizedBox(
            width: 44,
            height: 44,
            child: Center(
                child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))))
      else
        IconButton(
          tooltip: download
              ? l.rfFileDownload(widget.name)
              : l.rfFileOpen(widget.name),
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          visualDensity: VisualDensity.standard,
          icon: Icon(
              download ? Icons.download_rounded : Icons.open_in_new_rounded,
              size: 20,
              color: p.textSecondary),
          onPressed: _open,
        ),
      if (widget.trailing != null) widget.trailing!,
    ]);
  }
}

class _Photo extends StatelessWidget {
  final String url;
  const _Photo({required this.url});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: min(560, MediaQuery.sizeOf(context).height * 0.6),
        child: InteractiveViewer(
          child: Image.network(
            url,
            fit: BoxFit.contain,
            loadingBuilder: (_, child, progress) => progress == null
                ? child
                : const Center(child: CircularProgressIndicator()),
            errorBuilder: (ctx, __, ___) => Center(
                child: Text(AppLocalizations.of(ctx).rfFileFailed,
                    style: GoogleFonts.manrope(
                        fontSize: 14, color: ctx.palette.textSecondary))),
          ),
        ),
      );
}
