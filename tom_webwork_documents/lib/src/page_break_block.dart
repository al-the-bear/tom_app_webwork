/// The D6 §2.2 `webwork_page_break` block in the editor: a labelled divider
/// on screen, a new page in the D5 §8 print rendering (the HTML emitter
/// writes it as a `break-before: page` element).
///
/// A block with no text, selected as a whole like the package's divider,
/// whose component this follows. The label is what tells it from a divider:
/// a rule that reads as decoration and prints as a page boundary would be a
/// surprise on paper.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The node type: the D6 §2.2 member, named rather than restated (S20).
final String webworkPageBreakNodeType = WebworkBlockType.pageBreak.wire;

/// What the divider is labelled, on screen and in the read-only body.
const String webworkPageBreakLabel = 'page break';

/// A `webwork_page_break` node. It carries nothing.
Node webworkPageBreakNode() => Node(type: webworkPageBreakNodeType);

/// The labelled rule both the editor's block and the read-only body draw: a
/// line, [webworkPageBreakLabel], a line.
///
/// The label is bounded by the row's own width, so it ellipsizes where the
/// row is narrower than the words — an embed in a narrow pane, or double
/// text scale on a phone — and the two rules take whatever is left, down to
/// nothing. As three flex children the label would have been capped at a
/// third of the row and the rules would have left a gap beside a short one;
/// as a plain child it overflowed (woneqrc7).
class WebworkPageBreakRule extends StatelessWidget {
  const WebworkPageBreakRule({super.key, this.style});

  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Row(
      children: [
        const Expanded(child: Divider()),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              webworkPageBreakLabel,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ),
        const Expanded(child: Divider()),
      ],
    ),
  );
}

class WebworkPageBreakBlockComponentBuilder extends BlockComponentBuilder {
  WebworkPageBreakBlockComponentBuilder({super.configuration});

  @override
  BlockComponentWidget build(BlockComponentContext blockComponentContext) {
    final node = blockComponentContext.node;
    return WebworkPageBreakBlockComponentWidget(
      key: node.key,
      node: node,
      configuration: configuration,
      showActions: showActions(node),
      actionBuilder: (context, state) =>
          actionBuilder(blockComponentContext, state),
      actionTrailingBuilder: (context, state) =>
          actionTrailingBuilder(blockComponentContext, state),
    );
  }

  @override
  BlockComponentValidate get validate =>
      (node) => node.children.isEmpty;
}

class WebworkPageBreakBlockComponentWidget
    extends BlockComponentStatefulWidget {
  const WebworkPageBreakBlockComponentWidget({
    super.key,
    required super.node,
    super.showActions,
    super.actionBuilder,
    super.actionTrailingBuilder,
    super.configuration = const BlockComponentConfiguration(),
  });

  @override
  State<WebworkPageBreakBlockComponentWidget> createState() =>
      _WebworkPageBreakBlockComponentWidgetState();
}

class _WebworkPageBreakBlockComponentWidgetState
    extends State<WebworkPageBreakBlockComponentWidget>
    with SelectableMixin, BlockComponentConfigurable {
  @override
  BlockComponentConfiguration get configuration => widget.configuration;

  @override
  Node get node => widget.node;

  final _breakKey = GlobalKey();

  RenderBox? get _renderBox => context.findRenderObject() as RenderBox?;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget child = WebworkPageBreakRule(
      key: const Key('webwork-editor-page-break'),
      style: theme.textTheme.labelSmall,
    );

    child = Padding(key: _breakKey, padding: padding, child: child);

    final editorState = context.read<EditorState>();

    child = BlockSelectionContainer(
      node: node,
      delegate: this,
      listenable: editorState.selectionNotifier,
      remoteSelection: editorState.remoteSelections,
      blockColor: editorState.editorStyle.selectionColor,
      cursorColor: editorState.editorStyle.cursorColor,
      selectionColor: editorState.editorStyle.selectionColor,
      supportTypes: const [
        BlockSelectionType.block,
        BlockSelectionType.cursor,
        BlockSelectionType.selection,
      ],
      child: child,
    );

    if (widget.showActions && widget.actionBuilder != null) {
      child = BlockComponentActionWrapper(
        node: node,
        actionBuilder: widget.actionBuilder!,
        actionTrailingBuilder: widget.actionTrailingBuilder,
        child: child,
      );
    }

    return child;
  }

  // ── SelectableMixin (block-level selection, cursor covers the block) ──────

  @override
  Position start() => Position(path: widget.node.path, offset: 0);

  @override
  Position end() => Position(path: widget.node.path, offset: 1);

  @override
  Position getPositionInOffset(Offset start) => end();

  @override
  bool get shouldCursorBlink => false;

  @override
  CursorStyle get cursorStyle => CursorStyle.cover;

  @override
  Rect getBlockRect({bool shiftWithBaseOffset = false}) {
    return getRectsInSelection(Selection.invalid()).first;
  }

  @override
  Rect? getCursorRectInPosition(
    Position position, {
    bool shiftWithBaseOffset = false,
  }) {
    if (_renderBox == null) {
      return null;
    }
    return getRectsInSelection(
      Selection.collapsed(position),
      shiftWithBaseOffset: shiftWithBaseOffset,
    ).firstOrNull;
  }

  @override
  List<Rect> getRectsInSelection(
    Selection selection, {
    bool shiftWithBaseOffset = false,
  }) {
    if (_renderBox == null) {
      return [];
    }
    final parentBox = context.findRenderObject();
    final breakBox = _breakKey.currentContext?.findRenderObject();
    if (parentBox is RenderBox && breakBox is RenderBox) {
      return [
        (shiftWithBaseOffset
                ? breakBox.localToGlobal(Offset.zero, ancestor: parentBox)
                : Offset.zero) &
            breakBox.size,
      ];
    }
    return [Offset.zero & _renderBox!.size];
  }

  @override
  Selection getSelectionInRange(Offset start, Offset end) =>
      Selection.single(path: widget.node.path, startOffset: 0, endOffset: 1);

  @override
  Offset localToGlobal(Offset offset, {bool shiftWithBaseOffset = false}) =>
      _renderBox!.localToGlobal(offset);

  @override
  TextDirection textDirection() => TextDirection.ltr;
}
