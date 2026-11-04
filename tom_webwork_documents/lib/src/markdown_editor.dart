/// D36 §8.2: the rendered-view editor for a Markdown file that round-trips.
///
/// The same `appflowy_editor` the D6 text body uses, over the file's Markdown
/// instead of a section body. Every transaction is turned back into Markdown
/// and reported; the host writes it through the file's session, so the
/// file's history and save are the file's, not a document's. The editor keeps
/// no history of its own ([WebworkEditorState]): its undo and redo keys call
/// the host's, and what they change comes back as a new [markdown]. The host only
/// mounts this editor for a file whose round trip is byte-identical, which is
/// what makes "write the whole re-encoded file" an edit of the changed bytes
/// only.
library;

import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'code_block.dart';
import 'document_editor.dart';
import 'editor_state.dart';
import 'editor_style.dart';
import 'markdown_codec.dart';

/// A Markdown file edited in place.
class WebworkMarkdownWysiwyg extends StatefulWidget {
  const WebworkMarkdownWysiwyg({
    super.key,
    required this.markdown,
    required this.onChanged,
    this.onOpenLink,
    this.onUndo,
    this.onRedo,
  });

  /// The file's text. A different value from outside — an undo, a reload,
  /// an edit made in the source view — replaces the editor's document.
  final String markdown;

  /// Called with the file's new text after every edit.
  final ValueChanged<String> onChanged;

  /// Opens a link the user follows — Cmd/Ctrl-click on its text, as in any
  /// editor where a plain click places the caret. Given, the file's reader and
  /// its editor follow a relative link the same way; null leaves appflowy's own
  /// behaviour, which hands the address to the platform.
  final ValueChanged<String>? onOpenLink;

  /// The file's undo and redo, which the editor's undo and redo keys call;
  /// null leaves the keys to the application around the editor.
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;

  @override
  State<WebworkMarkdownWysiwyg> createState() => WebworkMarkdownWysiwygState();
}

/// The editor's state: what the D36 outline reaches to jump to a heading.
class WebworkMarkdownWysiwygState extends State<WebworkMarkdownWysiwyg> {
  late EditorState _state;
  bool _loaded = false;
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
    if (_loaded) _state.selectionNotifier.removeListener(_keepOutOfVerbatim);
    _loaded = true;
    _text = markdown;
    _state = WebworkEditorState(
      document: webworkDocumentFromMarkdown(markdown),
    );
    _state.selectionNotifier.addListener(_keepOutOfVerbatim);
    _transactions = _state.transactionStream.listen((event) {
      if (event.$1 != TransactionTime.after) return;
      final next = webworkMarkdownFromDocument(_state.document);
      if (next == _text) return;
      _text = next;
      widget.onChanged(next);
    });
  }

  /// The selection last seen, to tell the direction a caret was moving in.
  Selection? _lastSelection;

  /// Moves a caret that came to rest in a verbatim block — front matter, an
  /// HTML comment, source the editor cannot draw (D36 §8.2) — on to the
  /// nearest block that can be edited, in the direction it was moving. The
  /// block is shown, not edited; a caret left in it would let typing change it.
  void _keepOutOfVerbatim() {
    final selection = _state.selection;
    final previous = _lastSelection;
    _lastSelection = selection;
    if (selection == null || !selection.isCollapsed) return;
    final here = _state.getNodeAtPath(selection.start.path);
    if (here == null || !_isVerbatim(here)) return;
    final nodes = _state.document.root.children.toList();
    final at = nodes.indexOf(here);
    final upward = previous != null &&
        previous.start.path.isNotEmpty &&
        selection.start.path.isNotEmpty &&
        previous.start.path.first > selection.start.path.first;
    Node? target;
    for (final step in upward ? const [-1, 1] : const [1, -1]) {
      for (var i = at + step; i >= 0 && i < nodes.length; i += step) {
        if (!_isVerbatim(nodes[i]) && nodes[i].delta != null) {
          target = nodes[i];
          break;
        }
      }
      if (target != null) break;
    }
    if (target == null) {
      // Nothing editable at all: no caret.
      _state.selection = null;
      return;
    }
    // Above the block, the caret goes to the end; below it, to the start.
    final offset = nodes.indexOf(target) < at ? target.delta!.length : 0;
    _state.selection =
        Selection.collapsed(Position(path: target.path, offset: offset));
  }

  static bool _isVerbatim(Node node) =>
      node.attributes[webworkMarkdownVerbatimKey] is String;

  /// The command shortcuts, built once, with the undo and redo keys reaching
  /// the file's history (the D6 editor's set).
  late final List<CommandShortcutEvent> _commands =
      WebworkDocumentEditor.commandShortcutsFor(_reverse);

  KeyEventResult _reverse(bool redo) {
    final call = redo ? widget.onRedo : widget.onUndo;
    if (call == null) return KeyEventResult.ignored;
    call();
    return KeyEventResult.handled;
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
    _state.selectionNotifier.removeListener(_keepOutOfVerbatim);
    unawaited(_transactions?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The D6 editor's own style and themed blocks — links, checkboxes and the
    // quote bar in the theme's colours at AA contrast — so a Markdown file
    // reads as a text section does; only the link decorator is this view's.
    final style = webworkEditorStyle(
      theme,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
    );
    return AppFlowyEditor(
      key: ObjectKey(_state),
      editorState: _state,
      // Enter inside a code block stays inside it, as in a section body.
      commandShortcutEvents: _commands,
      characterShortcutEvents: [
        webworkInsertNewLineInCodeBlock,
        ...standardCharacterShortcutEvents,
      ],
      blockComponentBuilders: {
        ...standardBlockComponentBuilderMap,
        ...webworkThemedBlockBuilders(
          theme,
          textScaleFactor: style.textScaleFactor,
        ),
        // A fenced code block, and the source the editor keeps as written.
        webworkCodeBlockNodeType: WebworkCodeBlockComponentBuilder(
          configuration: standardBlockComponentConfiguration,
        ),
      },
      editorStyle: widget.onOpenLink == null
          ? style
          : style.copyWith(textSpanDecorator: _linkDecorator),
    );
  }

  /// A link in the editable view: Cmd/Ctrl-click follows it through
  /// [WebworkMarkdownWysiwyg.onOpenLink]; a plain click selects it and shows
  /// the link menu, as appflowy does. appflowy's double click, which hands the
  /// address to the platform, is not kept: a relative link names a file of
  /// the workspace, not an address the platform can open.
  TextSpan _linkDecorator(
    BuildContext context,
    Node node,
    int index,
    TextInsert text,
    TextSpan before,
    TextSpan after,
  ) {
    final href = text.attributes?[AppFlowyRichTextKeys.href] as String?;
    final open = widget.onOpenLink;
    if (href == null || open == null) return before;
    final recognizer = TapGestureRecognizer()
      ..onTap = () {
        if (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed ||
            !_state.editable) {
          open(href);
          return;
        }
        final selection = Selection.single(
          path: node.path,
          startOffset: index,
          endOffset: index + text.text.length,
        );
        unawaited(_state.updateSelectionWithReason(selection,
            reason: SelectionUpdateReason.uiEvent));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            showLinkMenu(context, _state, selection, true);
          }
        });
      };
    return TextSpan(
      style: before.style,
      text: text.text,
      recognizer: recognizer,
      mouseCursor: SystemMouseCursors.click,
    );
  }
}
