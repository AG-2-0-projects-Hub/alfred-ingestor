import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

/// A conversation's scroll, the host's and the guest's. It opens at the newest
/// message and stays there (new rows, photos loading, the keyboard) until the
/// reader scrolls up; from then on nothing moves on its own.
class ChatMessageList extends StatefulWidget {
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  /// Turning true (Send was pressed) goes back to the newest.
  final bool sending;

  /// The button that appears when something arrives below. Null = no button.
  final String? newLabel;
  final EdgeInsets padding;
  final Widget empty;

  const ChatMessageList({
    super.key,
    required this.count,
    required this.itemBuilder,
    required this.sending,
    this.newLabel,
    this.padding = const EdgeInsets.fromLTRB(14, 8, 14, 12),
    required this.empty,
  });

  @override
  State<ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends State<ChatMessageList> {
  final _scroll = ScrollController();
  bool _stick = true;
  bool _unseen = false;

  /// The reader is scrolling towards older messages right now.
  bool _goingUp = false;

  @override
  void didUpdateWidget(ChatMessageList old) {
    super.didUpdateWidget(old);
    if (widget.sending && !old.sending) _stick = true;
    if (_stick) {
      _unseen = false;
      _later();
    } else if (widget.count > old.count) {
      _unseen = true;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _later() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_stick || !_scroll.hasClients) return;
        final at = _scroll.position;
        if (at.pixels < at.maxScrollExtent) _scroll.jumpTo(at.maxScrollExtent);
      });

  @override
  Widget build(BuildContext context) {
    if (widget.count == 0) return widget.empty;
    return Stack(
      children: [
        // A long list only knows its real length as it lays rows out, so
        // "at the end" is kept true each time that length changes.
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _later();
            return false;
          },
          child: NotificationListener<ScrollUpdateNotification>(
            onNotification: (n) {
              if (_goingUp) return false;
              final stick = n.metrics.extentAfter < 80;
              if (n.dragDetails != null || stick) {
                _stick = stick;
                if (stick && _unseen) setState(() => _unseen = false);
              }
              return false;
            },
            child: NotificationListener<UserScrollNotification>(
              // Going up lets go at the first pixel: a jump back to the end
              // while the finger is still near it cancels the drag, and the
              // chat feels stuck. A mouse wheel has no drag details, so this
              // is also where it is noticed.
              onNotification: (n) {
                _goingUp = n.direction == ScrollDirection.forward;
                _stick = !_goingUp && n.metrics.extentAfter < 80;
                return false;
              },
              child: ListView.builder(
                controller: _scroll,
                padding: widget.padding,
                itemCount: widget.count,
                itemBuilder: widget.itemBuilder,
              ),
            ),
          ),
        ),
        if (_unseen && widget.newLabel != null)
          Positioned(
            bottom: 8,
            left: 0,
            right: 0,
            child: Center(
              child: FilledButton.tonalIcon(
                onPressed: () {
                  setState(() {
                    _stick = true;
                    _unseen = false;
                  });
                  _later();
                },
                icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                label: Text(widget.newLabel!),
              ),
            ),
          ),
      ],
    );
  }
}
