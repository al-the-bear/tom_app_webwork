import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Block component builder for the custom `webwork-embed` block
/// (strategy §2.3 C1, point s): registered under
/// [webworkEmbedBlockType] in the editor's `blockComponentBuilders`,
/// it renders the referenced section — of any type — inline through
/// Webwork's own frame ([WebworkSectionView]), scope-aware per §3.7, whose
/// body comes from the one content-view registry.
class WebworkEmbedBlockComponentBuilder extends BlockComponentBuilder {
  WebworkEmbedBlockComponentBuilder({
    super.configuration,
    required this.scope,
    this.hostDepth = 1,
  });

  /// Registry, resolver and rooting document for the embedded render.
  final WebworkRenderScope scope;

  /// Headline level of the hosting section; embedded sections render one
  /// level below it (§3.7 scope rebasing).
  final int hostDepth;

  @override
  BlockComponentWidget build(BlockComponentContext blockComponentContext) {
    final node = blockComponentContext.node;
    return WebworkEmbedBlockComponentWidget(
      key: node.key,
      node: node,
      configuration: configuration,
      scope: scope,
      hostDepth: hostDepth,
      showActions: showActions(node),
      actionBuilder: (context, state) => actionBuilder(
        blockComponentContext,
        state,
      ),
      actionTrailingBuilder: (context, state) => actionTrailingBuilder(
        blockComponentContext,
        state,
      ),
    );
  }

  @override
  BlockComponentValidate get validate =>
      (node) =>
          node.type == webworkEmbedBlockType &&
          node.attributes[webworkEmbedRefKey] is String;
}

class WebworkEmbedBlockComponentWidget extends BlockComponentStatefulWidget {
  const WebworkEmbedBlockComponentWidget({
    super.key,
    required super.node,
    super.showActions,
    super.actionBuilder,
    super.actionTrailingBuilder,
    super.configuration = const BlockComponentConfiguration(),
    required this.scope,
    required this.hostDepth,
  });

  final WebworkRenderScope scope;
  final int hostDepth;

  @override
  State<WebworkEmbedBlockComponentWidget> createState() =>
      _WebworkEmbedBlockComponentWidgetState();
}

class _WebworkEmbedBlockComponentWidgetState
    extends State<WebworkEmbedBlockComponentWidget>
    with SelectableMixin, BlockComponentConfigurable {
  @override
  BlockComponentConfiguration get configuration => widget.configuration;

  @override
  Node get node => widget.node;

  final _embedKey = GlobalKey();

  RenderBox? get _renderBox => context.findRenderObject() as RenderBox?;

  @override
  Widget build(BuildContext context) {
    final refString =
        node.attributes[webworkEmbedRefKey] as String? ?? '';
    Widget child = WebworkEmbedView(
      refString: refString,
      scope: widget.scope,
      depth: widget.hostDepth + 1,
    );

    child = Padding(
      key: _embedKey,
      padding: padding,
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
    final embedBox = _embedKey.currentContext?.findRenderObject();
    if (parentBox is RenderBox && embedBox is RenderBox) {
      return [
        (shiftWithBaseOffset
                ? embedBox.localToGlobal(Offset.zero, ancestor: parentBox)
                : Offset.zero) &
            embedBox.size,
      ];
    }
    return [Offset.zero & _renderBox!.size];
  }

  @override
  Selection getSelectionInRange(Offset start, Offset end) => Selection.single(
        path: widget.node.path,
        startOffset: 0,
        endOffset: 1,
      );

  @override
  Offset localToGlobal(Offset offset, {bool shiftWithBaseOffset = false}) =>
      _renderBox!.localToGlobal(offset);

  @override
  TextDirection textDirection() => TextDirection.ltr;
}

/// The name of the selection-menu entry that embeds a section (D6 §3.2).
const String webworkEmbedMenuName = 'Embed section…';

/// Selection-menu ("/") item that embeds a section (D6 §3.2).
///
/// It inserts nothing itself. [onEmbed] is the shell's flow — the section
/// picker, the cycle check and core's one write of the child slot and the
/// block together — and is handed the id of the **top-level** block the caret
/// is in, after which the embed is placed. A caret inside a nested list item
/// names the list item's outermost ancestor: an embed is a block of the body,
/// and the body's blocks are what core positions among.
///
/// The editor sees the embed when the section changes underneath it, as it
/// sees any write it did not make.
SelectionMenuItem webworkEmbedMenuItem({
  required Future<void> Function(String? afterBlockId) onEmbed,
}) {
  return SelectionMenuItem(
    getName: () => webworkEmbedMenuName,
    icon: (editorState, isSelected, style) => const Icon(Icons.link, size: 18),
    keywords: ['embed', 'webwork', 'section', 'ref'],
    handler: (editorState, menuService, context) {
      final selection = editorState.selection;
      final block = selection == null || selection.start.path.isEmpty
          ? null
          : editorState.document.nodeAtPath([selection.start.path.first]);
      menuService.dismiss();
      unawaited(onEmbed(block?.id));
    },
  );
}
