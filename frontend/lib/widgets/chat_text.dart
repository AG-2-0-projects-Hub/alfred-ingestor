// What the three chat views share: the guest chat and the two host chats.
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Message text that can be selected AND read by screen readers. Flutter web
/// leaves SelectableText out of the browser's accessibility tree, so the words
/// are given as a label here.
class MessageText extends StatelessWidget {
  const MessageText(this.text, {super.key, this.style, this.textAlign});

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => Semantics(
        label: text,
        child: ExcludeSemantics(
          child: SelectableText(text, style: style, textAlign: textAlign),
        ),
      );
}

/// The red line under a message that did not go out.
class RetryLine extends StatelessWidget {
  const RetryLine({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: onPressed,
        style: TextButton.styleFrom(foregroundColor: context.palette.danger),
        icon: const Icon(Icons.error_outline_rounded, size: 16),
        label: Text(label),
      );
}

/// Drops a not-yet-saved bubble once ITS row arrives on the messages stream:
/// each new row takes one bubble (a pending one before a failed one). A bubble
/// carries `_before`, the row ids that existed when it was written, so an
/// earlier identical "yes" cannot stand in for it.
void pruneSent(List<Map<String, dynamic>> outbox,
    List<Map<String, dynamic>> rows, String sender) {
  for (final row in rows) {
    if (outbox.isEmpty) return;
    if (row['sender_type'] != sender) continue;
    bool takes(Map<String, dynamic> o) =>
        o['content'] == row['content'] &&
        !(o['_before'] as Set).contains(row['id']);
    var i = outbox.indexWhere((o) => o['_error'] == null && takes(o));
    if (i < 0) i = outbox.indexWhere(takes);
    if (i < 0) continue;
    outbox.removeAt(i);
    for (final o in outbox) {
      (o['_before'] as Set).add(row['id']);
    }
  }
}
