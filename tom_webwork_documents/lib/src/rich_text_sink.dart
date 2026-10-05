import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'code_block.dart';
import 'page_break_block.dart';

/// The D6 editor, as the shell's formatting group sees it (D6 §4).
///
/// Every command becomes a transaction on the [EditorState], and the editor
/// writes every transaction through the D2 §2.3 mutation API. So a control in
/// the icon bar changes the section the way typing does: one write, one
/// inverse, one §8.2 event.
///
/// **It remembers the selection.** Using a control means pointing at it, and
/// the editor drops its selection when it loses focus. The last selection the
/// editor had is what a command acts on, and is put back before it runs.
class WebworkEditorRichTextSink extends ChangeNotifier
    implements WebworkRichTextCommandSink {
  WebworkEditorRichTextSink(this.editorState) {
    _remembered = editorState.selection;
    editorState.selectionNotifier.addListener(_onSelection);
  }

  final EditorState editorState;
  Selection? _remembered;

  void _onSelection() {
    final selection = editorState.selection;
    if (selection != null) _remembered = selection;
    notifyListeners();
  }

  Selection? get _selection => editorState.selection ?? _remembered;

  static final _blockTypes = {
    ParagraphBlockKeys.type: WebworkRichTextBlock.paragraph,
    HeadingBlockKeys.type: WebworkRichTextBlock.heading,
    QuoteBlockKeys.type: WebworkRichTextBlock.quote,
    BulletedListBlockKeys.type: WebworkRichTextBlock.bulletedList,
    NumberedListBlockKeys.type: WebworkRichTextBlock.numberedList,
    TodoListBlockKeys.type: WebworkRichTextBlock.todoList,
    webworkCodeBlockNodeType: WebworkRichTextBlock.code,
  };

  @override
  WebworkRichTextState get state {
    final selection = _selection?.normalized;
    if (selection == null) return WebworkRichTextState.none;
    final nodes = editorState.getNodesInSelection(selection);
    final first = editorState.getNodeAtPath(selection.start.path);
    final block = first == null ? null : _blockTypes[first.type];
    return WebworkRichTextState(
      hasRange: !selection.isCollapsed,
      block: block,
      headingLevel: block == WebworkRichTextBlock.heading
          ? first!.attributes[HeadingBlockKeys.level] as int?
          : null,
      marks: {
        if (!selection.isCollapsed)
          for (final mark in WebworkRichTextMark.values)
            if (nodes.allSatisfyInSelection(
              selection,
              (delta) =>
                  delta.isNotEmpty &&
                  delta.everyAttributes(
                      (attributes) => attributes[mark.attribute] == true),
            ))
              mark,
      },
    );
  }

  /// Every command of the set. A block the selection starts in that carries no
  /// text — a divider, an embed — takes none of the text commands, and that is
  /// answered per selection by the editor doing nothing, not here.
  @override
  bool supports(WebworkRichTextCommand command) => true;

  @override
  Future<void> apply(WebworkRichTextCommand command) async {
    final selection = _selection;
    if (selection == null) return;
    if (editorState.selection == null) {
      await editorState.updateSelectionWithReason(
        selection,
        reason: SelectionUpdateReason.uiEvent,
      );
    }
    switch (command) {
      case WebworkToggleMark(:final mark):
        await editorState.toggleAttribute(mark.attribute, selection: selection);
      case WebworkSetLink(:final href):
        await editorState.formatDelta(
            selection, {AppFlowyRichTextKeys.href: href});
      case WebworkSetTextColor(:final color):
        await editorState.formatDelta(
            selection, {AppFlowyRichTextKeys.textColor: color});
      case WebworkSetBackgroundColor(:final color):
        await editorState.formatDelta(
            selection, {AppFlowyRichTextKeys.backgroundColor: color});
      case WebworkSetBlock(:final block, :final level):
        await _setBlock(selection, block, level);
      case WebworkIndent():
        indentCommand.execute(editorState);
      case WebworkOutdent():
        outdentCommand.execute(editorState);
      case WebworkInsertDivider():
        await _insertAfter(selection, dividerNode());
      case WebworkInsertPageBreak():
        await _insertAfter(selection, webworkPageBreakNode());
    }
    notifyListeners();
  }

  /// Puts [node] after the block the selection ends in, keeping the
  /// selection where it was.
  Future<void> _insertAfter(Selection selection, Node node) {
    final transaction = editorState.transaction
      ..insertNode(selection.normalized.end.path.next, node)
      ..afterSelection = selection;
    return editorState.apply(transaction);
  }

  Future<void> _setBlock(
    Selection selection,
    WebworkRichTextBlock block,
    int level,
  ) {
    final type = _blockTypes.entries
        .firstWhere((entry) => entry.value == block)
        .key;
    return editorState.formatNode(
      selection,
      (node) => node.copyWith(
        type: type,
        attributes: {
          // The text is the block's; what kind of block it is, is what
          // changes. A block with no text keeps none.
          blockComponentDelta: (node.delta ?? Delta()).toJson(),
          blockComponentBackgroundColor:
              node.attributes[blockComponentBackgroundColor],
          blockComponentTextDirection:
              node.attributes[blockComponentTextDirection],
          if (block == WebworkRichTextBlock.heading)
            HeadingBlockKeys.level: level,
          if (block == WebworkRichTextBlock.todoList)
            TodoListBlockKeys.checked:
                node.attributes[TodoListBlockKeys.checked] ?? false,
          // A block that was a code block keeps its language; one that was
          // not starts plain. The language is chosen on the block (D6 §4).
          if (block == WebworkRichTextBlock.code)
            webworkCodeBlockLanguageKey: webworkCodeBlockLanguageOf(node),
        },
      ),
    );
  }

  @override
  void dispose() {
    editorState.selectionNotifier.removeListener(_onSelection);
    super.dispose();
  }
}
