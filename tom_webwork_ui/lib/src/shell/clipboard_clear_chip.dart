import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The D10 §5 countdown chip: "a countdown chip in the status line shows the
/// pending auto-clear" of a copied protected value (D3 §6).
///
/// Driven by [WebworkProtectedClipboard.states], so it is the service's fact
/// — armed, with the delay the copy was armed with — and not a second timer
/// that could disagree with the one that clears. The chip counts the seconds
/// down itself, from the delay the state carries, one tick per second: it
/// says what is pending, and says nothing of the value.
///
/// Absent while nothing is on the clipboard, like the other background
/// indicators beside it.
class WebworkClipboardClearChip extends StatefulWidget {
  const WebworkClipboardClearChip({super.key, required this.clipboard});

  final WebworkProtectedClipboard clipboard;

  @override
  State<WebworkClipboardClearChip> createState() =>
      _WebworkClipboardClearChipState();
}

class _WebworkClipboardClearChipState extends State<WebworkClipboardClearChip> {
  StreamSubscription<WebworkProtectedClipboardState>? _subscription;
  Timer? _ticker;
  int _remaining = 0;

  @override
  void initState() {
    super.initState();
    _follow(widget.clipboard);
  }

  @override
  void didUpdateWidget(WebworkClipboardClearChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.clipboard, widget.clipboard)) {
      _follow(widget.clipboard);
    }
  }

  void _follow(WebworkProtectedClipboard clipboard) {
    unawaited(_subscription?.cancel());
    _subscription = clipboard.states.listen(_apply);
    _apply(clipboard.state);
  }

  void _apply(WebworkProtectedClipboardState state) {
    _ticker?.cancel();
    _ticker = null;
    if (!state.armed) {
      if (_remaining != 0) setState(() => _remaining = 0);
      return;
    }
    setState(() => _remaining = state.clearAfter.inSeconds);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _remaining = _remaining > 0 ? _remaining - 1 : 0);
    });
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_remaining <= 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      key: const Key('webwork-status-clipboard-clear'),
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.content_paste_off,
            size: 12,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Clipboard clears in $_remaining s',
              key: const Key('webwork-status-clipboard-clear-text'),
              style: theme.textTheme.labelSmall,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }
}
