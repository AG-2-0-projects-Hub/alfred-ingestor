import 'package:flutter/material.dart';

/// The conversation's scroll. It opens at the newest message and stays there
/// (new rows, photos loading, the keyboard) until the host scrolls up; from
/// then on nothing moves on its own and a "New messages" button appears.
class ChatMessageList extends StatefulWidget {
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  /// Turning true (the host pressed Send) goes back to the newest.
  final bool sending;
  final String newLabel;
  final Widget empty;

  const ChatMessageList({
    super.key,
    required this.count,
    required this.itemBuilder,
    required this.sending,
    required this.newLabel,
    required this.empty,
  });

  @override
  State<ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends State<ChatMessageList> {
  final _scroll = ScrollController();
  bool _stick = true;
  bool _unseen = false;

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
              final stick = n.metrics.extentAfter < 80;
              if (n.dragDetails != null || stick) {
                _stick = stick;
                if (stick && _unseen) setState(() => _unseen = false);
              }
              return false;
            },
            child: NotificationListener<UserScrollNotification>(
              // A mouse wheel or trackpad has no drag details.
              onNotification: (n) {
                _stick = n.metrics.extentAfter < 80;
                return false;
              },
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                itemCount: widget.count,
                itemBuilder: widget.itemBuilder,
              ),
            ),
          ),
        ),
        if (_unseen)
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
                label: Text(widget.newLabel),
              ),
            ),
          ),
      ],
    );
  }
}
