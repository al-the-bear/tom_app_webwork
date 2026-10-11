/// D36 §8.2: the rendered-view editor for a Markdown file that round-trips.
///
/// The same `appflowy_editor` the D6 text body uses, over the file's Markdown
/// instead of a section body. Every transaction is turned back into Markdown
/// and reported; the host writes it through the file's session, so the
/// file's history and save are the file's, not a document's. The host only
/// mounts this editor for a file whose round trip is byte-identical, which is
/// what makes "write the whole re-encoded file" an edit of the changed bytes
/// only.
library;

import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';

import 'markdown_codec.dart';

/// A Markdown file edited in place.
class WebworkMarkdownWysiwyg extends StatefulWidget {
  const WebworkMarkdownWysiwyg({
    super.key,
    required this.markdown,
    required this.onChanged,
  });

  /// The file's text. A different value from outside — an undo, a reload,
  /// an edit made in the source view — replaces the editor's document.
  final String markdown;

  /// Called with the file's new text after every edit.
  final ValueChanged<String> onChanged;

  @override
  State<WebworkMarkdownWysiwyg> createState() => WebworkMarkdownWysiwygState();
}

/// The editor's state: what the D36 outline reaches to jump to a heading.
class WebworkMarkdownWysiwygState extends State<WebworkMarkdownWysiwyg> {
  late EditorState _state;
  StreamSubscription<EditorTransactionValue>? _transactions;

  /// The text the editor last produced or was given.
  late String _text;

  @override
  void initState() {
    super.initState();
    _load(widget.markdown);
  }

  void _load(String markdown) {
    unawaited(_transactions?.cancel());
    _text = markdown;
    _state = EditorState(document: webworkDocumentFromMarkdown(markdown));
    _transactions = _state.transactionStream.listen((event) {
      if (event.$1 != TransactionTime.after) return;
      final next = webworkMarkdownFromDocument(_state.document);
      if (next == _text) return;
      _text = next;
      widget.onChanged(next);
    });
  }

  /// Puts the caret at the start of the [index]-th heading (0-based), which
  /// the editor scrolls into view.
  void jumpToHeading(int index) {
    var seen = 0;
    for (final node in _state.document.root.children) {
      if (node.type != HeadingBlockKeys.type) continue;
      if (seen++ == index) {
        _state.selection = Selection.collapsed(Position(path: node.path));
        return;
      }
    }
  }

  @override
  void didUpdateWidget(WebworkMarkdownWysiwyg oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.markdown != _text) setState(() => _load(widget.markdown));
  }

  @override
  void dispose() {
    unawaited(_transactions?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurface,
        ) ??
        TextStyle(color: theme.colorScheme.onSurface);
    return AppFlowyEditor(
      key: ObjectKey(_state),
      editorState: _state,
      editorStyle: EditorStyle.desktop(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        cursorColor: theme.colorScheme.primary,
        selectionColor: theme.colorScheme.primary.withValues(alpha: 0.25),
        textStyleConfiguration: TextStyleConfiguration(text: base),
      ),
    );
  }
}
