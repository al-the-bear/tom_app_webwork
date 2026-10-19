/// The D6 §2.2 `code` block in the editor: monospaced, literal, **never
/// executed** (D6 §2.2: sections execute, blocks never do).
///
/// The editor package ships no code block of its own — its `code` support is
/// a markdown parser and nothing that draws — so one that is stored would be
/// drawn by the package's generic placeholder, and the formatting group could
/// not make one. This is the component, and it is deliberately plain: a
/// monospaced text body over a tinted box, a language label, and no
/// highlighting, no Run affordance and no document-object-model access.
///
/// **The language is chosen on the block**, from the menu its label opens,
/// not by a toolbar command: `language` is an attribute of one block, and a
/// toolbar command acts on a selection. The menu offers a fixed list rather
/// than a text field, because a field inside the editor competes with the
/// editor's own keyboard service for focus and IME input, and because the
/// stored value only ever labels — nothing in any wave runs it, so an open
/// list buys nothing. A stored value outside the list is shown as it is and
/// kept until another is chosen (D6 §2.2: unknown is preserved). The choice
/// is one transaction, so it writes through the D2 §2.3 mutation API as one
/// undo entry, like typing.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The node type: the D6 §2.2 member, named rather than restated (S20).
final String webworkCodeBlockNodeType = WebworkBlockType.code.wire;

/// The D6 §2.2 attribute. `''` is "none".
const String webworkCodeBlockLanguageKey = 'language';

/// Code-node attribute on a document made from a Markdown file (D36 §8.2):
/// the block is source the editor shows but does not edit — front matter, an
/// HTML comment, Markdown the editor cannot draw — and its value says which.
const String webworkMarkdownVerbatimKey = 'markdown_verbatim';

/// The languages the block's menu offers. `''` is "none"; it is listed so a
/// block can be taken back to plain.
const List<String> webworkCodeBlockLanguages = [
  '',
  'dart',
  'yaml',
  'json',
  'markdown',
  'html',
  'css',
  'javascript',
  'typescript',
  'python',
  'shell',
  'sql',
];

/// The `language` a code [node] carries, `''` when none or not a string.
String webworkCodeBlockLanguageOf(Node node) {
  final raw = node.attributes[webworkCodeBlockLanguageKey];
  return raw is String ? raw : '';
}

/// Enter inside a code block puts a newline **into the block**, where in
/// every other text block it starts a new one — code is lines, and a block
/// per line would be a block per statement.
///
/// Listed before the package's `insertNewLine`, which it defers to for any
/// other block by returning false. Shift+Enter is left to the package, whose
/// handling of it is already "a newline in this block".
final CharacterShortcutEvent webworkInsertNewLineInCodeBlock =
    CharacterShortcutEvent(
  key: 'insert a newline inside a code block',
  character: '\n',
  handler: (editorState) async {
    final selection = editorState.selection?.normalized;
    if (selection == null) return false;
    final node = editorState.getNodeAtPath(selection.start.path);
    if (node == null || node.type != webworkCodeBlockNodeType) return false;
    if (!selection.isCollapsed) await editorState.deleteSelection(selection);
    await editorState.insertTextAtCurrentSelection('\n');
    return true;
  },
);

class WebworkCodeBlockComponentBuilder extends BlockComponentBuilder {
  WebworkCodeBlockComponentBuilder({super.configuration});

  @override
  BlockComponentWidget build(BlockComponentContext blockComponentContext) {
    final node = blockComponentContext.node;
    return WebworkCodeBlockComponentWidget(
      key: node.key,
      node: node,
      configuration: configuration,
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
  BlockComponentValidate get validate => (node) => node.delta != null;
}

class WebworkCodeBlockComponentWidget extends BlockComponentStatefulWidget {
  const WebworkCodeBlockComponentWidget({
    super.key,
    required super.node,
    super.showActions,
    super.actionBuilder,
    super.actionTrailingBuilder,
    super.configuration = const BlockComponentConfiguration(),
  });

  @override
  State<WebworkCodeBlockComponentWidget> createState() =>
      _WebworkCodeBlockComponentWidgetState();
}

class _WebworkCodeBlockComponentWidgetState
    extends State<WebworkCodeBlockComponentWidget>
    with
        SelectableMixin,
        DefaultSelectableMixin,
        BlockComponentConfigurable,
        BlockComponentBackgroundColorMixin,
        BlockComponentTextDirectionMixin {
  @override
  final forwardKey = GlobalKey(debugLabel: 'flowy_rich_text');

  @override
  GlobalKey<State<StatefulWidget>> get containerKey => widget.node.key;

  @override
  GlobalKey<State<StatefulWidget>> blockComponentKey = GlobalKey(
    debugLabel: webworkCodeBlockNodeType,
  );

  @override
  BlockComponentConfiguration get configuration => widget.configuration;

  @override
  Node get node => widget.node;

  @override
  late final editorState = Provider.of<EditorState>(context, listen: false);

  /// The language, as one transaction: one write, one inverse (D6 §4).
  Future<void> _setLanguage(String language) => editorState.apply(
        editorState.transaction
          ..updateNode(node, {webworkCodeBlockLanguageKey: language}),
      );

  @override
  Widget build(BuildContext context) {
    final textDirection = calculateTextDirection(
      layoutDirection: Directionality.maybeOf(context),
    );
    final theme = Theme.of(context);
    final language = webworkCodeBlockLanguageOf(node);
    final verbatim = node.attributes[webworkMarkdownVerbatimKey];

    // Source a Markdown file carries that the editor shows but does not edit
    // (D36 §8.2): drawn as text the caret passes over but does not stop in.
    if (verbatim is String) {
      return Container(
        key: blockComponentKey,
        padding: padding,
        child: Container(
          key: const Key('webwork-markdown-verbatim'),
          width: double.infinity,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest
                .withValues(alpha: .5),
            borderRadius: BorderRadius.circular(4),
          ),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${verbatim[0].toUpperCase()}${verbatim.substring(1)} — '
                'kept as written',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 4),
              // appflowy's rich text, so the caret can pass through the
              // block — the editor's arrow keys measure every block they
              // cross — while the editable view never leaves it here
              // (WebworkMarkdownWysiwyg keeps the selection out).
              AppFlowyRichText(
                key: forwardKey,
                delegate: this,
                node: widget.node,
                editorState: editorState,
                textSpanDecorator: (textSpan) => textSpan.updateTextStyle(
                  textStyleWithTextSpan(textSpan: textSpan).copyWith(
                    fontFamily: 'monospace',
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                cursorColor: editorState.editorStyle.cursorColor,
                selectionColor: editorState.editorStyle.selectionColor,
                cursorWidth: editorState.editorStyle.cursorWidth,
              ),
            ],
          ),
        ),
      );
    }

    Widget child = Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(4),
      ),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _LanguageMenu(
                language: language,
                enabled: editorState.editable,
                onChosen: _setLanguage,
              ),
            ],
          ),
          AppFlowyRichText(
            key: forwardKey,
            delegate: this,
            node: widget.node,
            editorState: editorState,
            textAlign: textAlign,
            placeholderText: placeholderText,
            textSpanDecorator: (textSpan) => textSpan.updateTextStyle(
              textStyleWithTextSpan(textSpan: textSpan)
                  .copyWith(fontFamily: 'monospace'),
            ),
            placeholderTextSpanDecorator: (textSpan) =>
                textSpan.updateTextStyle(
              placeholderTextStyleWithTextSpan(textSpan: textSpan),
            ),
            textDirection: textDirection,
            cursorColor: editorState.editorStyle.cursorColor,
            selectionColor: editorState.editorStyle.selectionColor,
            cursorWidth: editorState.editorStyle.cursorWidth,
          ),
        ],
      ),
    );

    child = Container(
      key: blockComponentKey,
      padding: padding,
      child: child,
    );

    child = BlockSelectionContainer(
      node: node,
      delegate: this,
      listenable: editorState.selectionNotifier,
      remoteSelection: editorState.remoteSelections,
      blockColor: editorState.editorStyle.selectionColor,
      supportTypes: const [BlockSelectionType.block],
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
}

/// The block's language label, which opens the fixed list.
class _LanguageMenu extends StatelessWidget {
  const _LanguageMenu({
    required this.language,
    required this.enabled,
    required this.onChosen,
  });

  final String language;
  final bool enabled;
  final ValueChanged<String> onChosen;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    final choices = [
      ...webworkCodeBlockLanguages,
      // A stored value outside the list stays choosable, so that choosing
      // "dart" and then changing one's mind can put it back.
      if (!webworkCodeBlockLanguages.contains(language)) language,
    ];
    return PopupMenuButton<String>(
      key: const Key('webwork-code-block-language'),
      tooltip: 'Language',
      enabled: enabled,
      padding: EdgeInsets.zero,
      onSelected: onChosen,
      itemBuilder: (context) => [
        for (final choice in choices)
          CheckedPopupMenuItem(
            key: Key('webwork-code-block-language-'
                '${choice.isEmpty ? 'none' : choice}'),
            value: choice,
            checked: choice == language,
            child: Text(choice.isEmpty ? 'None' : choice),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Text(
          language.isEmpty ? 'plain' : language,
          key: const Key('webwork-code-block-language-label'),
          style: style?.copyWith(fontStyle: FontStyle.italic),
        ),
      ),
    );
  }
}
