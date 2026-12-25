/// Route 2 of the MD Browser probe: the MD Browser component as a Flutter
/// widget over `tom_som_dart_runtime` and Flutter only. It renders a
/// Markdown (SOM) document lazily, block by block; shows question blocks with
/// their options and an answer field; decides an inline mark; comments a
/// selected passage as a commented highlight with the attribution token; and
/// tracks a typed edit as a marked change.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../decisions.dart';
import 'md_blocks.dart';
import 'md_inline.dart';
import 'md_link_resolver.dart';
import 'md_review_engine.dart';

/// The document shown and every change to it. Each change rewrites only the
/// lines of the block it is on and parses only that block again.
class MdBrowserController extends ChangeNotifier {
  MdBrowserController({this.author = 'probe'});

  /// The member id changes and comments are attributed to.
  final String author;

  List<String> _lines = const [];
  List<MdBlock> _blocks = const [];
  final Expando<List<MdInlineSegment>> _inline = Expando();

  /// What happens in the view, for the probe's measurements: `focus`,
  /// `selection`, `menu`, `rendered`.
  final StreamController<Map<String, Object?>> events =
      StreamController.broadcast();

  /// The first question's answer field (the probe taps it on a phone).
  final GlobalKey firstAnswerField = GlobalKey();

  /// The first paragraph (the probe long-presses it on a phone).
  final GlobalKey firstParagraph = GlobalKey();

  final MdLinkResolver _links = MdLinkResolver(exists: (_) => false);

  /// Scrolls to a block; set by the view.
  void Function(int index)? _scrollTo;

  List<MdBlock> get blocks => _blocks;
  String get text => _lines.join('\n');
  int get lineCount => _lines.length;

  void load(String text) {
    _lines = text.split('\n');
    _blocks = mdParseLines(_lines);
    notifyListeners();
  }

  /// The block's inline segments (cached until the block changes).
  List<MdInlineSegment> inline(MdBlock block) {
    final prefix = mdListPrefix(block);
    return _inline[block] ??= mdInlineSegments(
      block.text.substring(prefix),
      offset: prefix,
    );
  }

  /// Replaces [block]'s lines with [newText]; the following blocks move.
  void replaceBlock(MdBlock block, String newText) {
    final index = _blocks.indexOf(block);
    if (index < 0) return;
    final newLines = newText.split('\n');
    _lines = [
      ..._lines.sublist(0, block.startLine),
      ...newLines,
      ..._lines.sublist(block.endLine),
    ];
    final delta = newLines.length - block.lines.length;
    final parsed = mdParseLines(newLines, firstLine: block.startLine);
    for (var k = index + 1; k < _blocks.length; k++) {
      _blocks[k].startLine += delta;
    }
    _blocks = [
      ..._blocks.sublist(0, index),
      ...parsed,
      ..._blocks.sublist(index + 1),
    ];
    notifyListeners();
  }

  /// Where a block's new text goes instead of this document's lines: set
  /// for a rendition (probe 3), which writes it into the document value
  /// behind the block and answers the new rendition to show.
  DecisionResult Function(MdBlock block, String newText)? writer;

  DecisionResult _apply(MdBlock block, DecisionResult r) {
    if (!r.ok) return r;
    final write = writer;
    if (write == null) {
      replaceBlock(block, r.text!);
      return r;
    }
    final shown = write(block, r.text!);
    if (shown.ok) load(shown.text!);
    return shown;
  }

  DecisionResult decide(MdBlock block, MdInlineMark mark, MdMarkDecision d) =>
      _apply(block, mdDecideMark(block.text, mark, d));

  DecisionResult commentPassage(
    MdBlock block,
    int start,
    int end,
    String comment,
  ) => _apply(
    block,
    mdCommentPassage(
      block.text,
      start: start,
      end: end,
      comment: comment,
      author: author,
    ),
  );

  DecisionResult trackedEdit(MdBlock block, String edited) =>
      _apply(block, mdTrackedEdit(block.text, edited, author: author));

  DecisionResult answer(MdBlock block, String answer) =>
      _apply(block, mdAnswer(block.text, block.question!.id, answer));

  /// The block index of a heading anchor, or -1.
  int anchorIndex(String anchor) =>
      _blocks.indexWhere((b) => b.anchor == anchor);

  /// Follows a link: an anchor scrolls to its heading.
  MdResolvedLink follow(String href) {
    final r = _links.resolve(href);
    if (r.action == MdLinkAction.scrollToAnchor) {
      final i = anchorIndex(r.anchor ?? '');
      if (i >= 0) _scrollTo?.call(i);
    }
    return r;
  }

  void scrollToBlock(int index) => _scrollTo?.call(index);

  /// The built view of [block], when it is built; set by the view.
  BuildContext? Function(MdBlock block)? _contextOf;
  BuildContext? contextOf(MdBlock block) => _contextOf?.call(block);

  @override
  void dispose() {
    unawaited(events.close());
    super.dispose();
  }
}

/// The length of a list item's marker (`- `, `1. `), 0 for other blocks.
int mdListPrefix(MdBlock block) {
  if (block.kind != MdBlockKind.listItem) return 0;
  return RegExp(r'^\s{0,3}([-*+]|\d+[.)])\s+').firstMatch(block.text)?.end ?? 0;
}

/// The MD Browser component.
class MdBrowserView extends StatefulWidget {
  const MdBrowserView({
    super.key,
    required this.controller,
    this.scrollController,
  });

  final MdBrowserController controller;
  final ScrollController? scrollController;

  @override
  State<MdBrowserView> createState() => _MdBrowserViewState();
}

class _MdBrowserViewState extends State<MdBrowserView> {
  late ScrollController _scroll = widget.scrollController ?? ScrollController();
  final Map<int, GlobalKey> _keys = {};
  final Expando<GlobalKey> _blockKeys = Expando();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    widget.controller._scrollTo = _scrollToBlock;
    widget.controller._contextOf = (b) => _blockKeys[b]?.currentContext;
  }

  @override
  void didUpdateWidget(MdBrowserView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      widget.controller._scrollTo = _scrollToBlock;
      widget.controller._contextOf = (b) => _blockKeys[b]?.currentContext;
    }
    if (old.scrollController != widget.scrollController) {
      _scroll = widget.scrollController ?? ScrollController();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    if (widget.scrollController == null) _scroll.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  /// The block the list is anchored at: offset 0 is its top, the blocks
  /// before it lie at negative offsets. A jump re-anchors at the target, so
  /// nothing between is laid out (a list without known item heights would
  /// lay out every block on the way).
  int _anchor = 0;
  final Key _center = UniqueKey();

  Future<void> _scrollToBlock(int index) async {
    setState(() => _anchor = index.clamp(0, widget.controller.blocks.length));
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await WidgetsBinding.instance.endOfFrame;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final firstQuestion = c.blocks.indexWhere(
      (b) => b.kind == MdBlockKind.question,
    );
    final firstParagraph = c.blocks.indexWhere(
      (b) => b.kind == MdBlockKind.paragraph,
    );
    if (_anchor > c.blocks.length) _anchor = 0;
    Widget item(int i) {
      final block = c.blocks[i];
      final key = _keys[i] = _blockKeys[block] ??= GlobalKey();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: KeyedSubtree(
          key: key,
          child: _BlockView(
            controller: c,
            block: block,
            answerKey: i == firstQuestion ? c.firstAnswerField : null,
            paragraphKey: i == firstParagraph ? c.firstParagraph : null,
          ),
        ),
      );
    }

    final anchor = _anchor;
    return SelectionContainer.disabled(
      child: CustomScrollView(
        controller: _scroll,
        center: _center,
        slivers: [
          // The blocks before the anchor, nearest first, growing upwards.
          SliverList.builder(
            itemCount: anchor,
            itemBuilder: (context, i) => item(anchor - 1 - i),
          ),
          SliverList.builder(
            key: _center,
            itemCount: c.blocks.length - anchor,
            itemBuilder: (context, i) => item(anchor + i),
          ),
        ],
      ),
    );
  }
}

class _BlockView extends StatelessWidget {
  const _BlockView({
    required this.controller,
    required this.block,
    this.answerKey,
    this.paragraphKey,
  });

  final MdBrowserController controller;
  final MdBlock block;
  final GlobalKey? answerKey;
  final GlobalKey? paragraphKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    switch (block.kind) {
      case MdBlockKind.heading:
        final style = switch (block.level) {
          1 => theme.textTheme.headlineMedium,
          2 => theme.textTheme.headlineSmall,
          3 => theme.textTheme.titleLarge,
          _ => theme.textTheme.titleMedium,
        };
        return Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 6),
          child: Text(block.title, style: style),
        );
      case MdBlockKind.paragraph:
      case MdBlockKind.listItem:
        return _InlineBlock(
          key: paragraphKey ?? ObjectKey(block),
          controller: controller,
          block: block,
        );
      case MdBlockKind.table:
        return _TableBlock(controller: controller, block: block);
      case MdBlockKind.code:
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(8),
          color: theme.colorScheme.surfaceContainerHighest,
          child: Text(
            block.lines.length > 2
                ? block.lines.sublist(1, block.lines.length - 1).join('\n')
                : block.text,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        );
      case MdBlockKind.comment:
        final body = block.lines
            .map((l) => l.replaceFirst(RegExp(r'^\s{0,3}>\s?'), ''))
            .join('\n');
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: theme.colorScheme.tertiary, width: 3),
            ),
          ),
          child: Text.rich(
            TextSpan(
              children: mdSpans(
                context,
                mdInlineSegments(body),
                onMark: (_, _) {},
                onLink: controller.follow,
              ),
            ),
          ),
        );
      case MdBlockKind.question:
        return _QuestionBlock(
          controller: controller,
          block: block,
          fieldKey: answerKey,
        );
      case MdBlockKind.rule:
        return const Divider();
      case MdBlockKind.html:
        return const SizedBox.shrink();
    }
  }
}

/// The spans of [segments]: text styled, marks and links as small widgets
/// (one placeholder character each in a selection).
List<InlineSpan> mdSpans(
  BuildContext context,
  List<MdInlineSegment> segments, {
  required void Function(MdInlineMark mark, Offset at) onMark,
  required void Function(String href) onLink,
}) {
  final scheme = Theme.of(context).colorScheme;
  return [
    for (final s in segments)
      switch (s.kind) {
        MdInlineKind.text => TextSpan(
          text: s.text,
          style: TextStyle(
            fontWeight: s.bold ? FontWeight.bold : null,
            fontStyle: s.italic ? FontStyle.italic : null,
            fontFamily: s.code ? 'monospace' : null,
            backgroundColor: s.code ? scheme.surfaceContainerHighest : null,
          ),
        ),
        MdInlineKind.link => WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            onTap: () => onLink(s.href!),
            child: Text(
              s.text,
              style: TextStyle(
                color: scheme.primary,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ),
        MdInlineKind.mark => WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: _MarkChip(mark: s.mark!, onTap: onMark),
        ),
      },
  ];
}

class _MarkChip extends StatelessWidget {
  const _MarkChip({required this.mark, required this.onTap});

  final MdInlineMark mark;
  final void Function(MdInlineMark mark, Offset at) onTap;

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF4CAF50);
    const red = Color(0xFFE57373);
    const yellow = Color(0x66FFEB3B);
    final parts = <InlineSpan>[
      if (mark.kind == MdMarkKind.deletion ||
          mark.kind == MdMarkKind.substitution)
        TextSpan(
          text: mark.oldText,
          style: const TextStyle(
            color: red,
            decoration: TextDecoration.lineThrough,
          ),
        ),
      if (mark.kind == MdMarkKind.substitution) const TextSpan(text: ' '),
      if (mark.kind == MdMarkKind.insertion ||
          mark.kind == MdMarkKind.substitution)
        TextSpan(
          text: mark.newText,
          style: const TextStyle(
            color: green,
            decoration: TextDecoration.underline,
          ),
        ),
      if (mark.kind == MdMarkKind.highlight)
        TextSpan(
          text: mark.oldText,
          style: const TextStyle(backgroundColor: yellow),
        ),
      if (mark.comment != null) const TextSpan(text: ' 💬'),
    ];
    final tip = [
      if (mark.comment != null) mark.comment!,
      if (mark.token != null) mark.token!,
    ].join('\n');
    final chip = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => onTap(mark, d.globalPosition),
      child: Text.rich(TextSpan(children: parts)),
    );
    return tip.isEmpty ? chip : Tooltip(message: tip, child: chip);
  }
}

Future<void> _markMenu(
  BuildContext context,
  MdBrowserController controller,
  MdBlock block,
  MdInlineMark mark,
  Offset at,
) async {
  controller.events.add({'event': 'menu', 'kind': mark.kind.name});
  final choice = await showMenu<MdMarkDecision>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    items: [
      PopupMenuItem(
        value: MdMarkDecision.accept,
        child: Text(mark.isChange ? 'Accept' : 'Remove'),
      ),
      if (mark.isChange)
        const PopupMenuItem(
          value: MdMarkDecision.reject,
          child: Text('Reject'),
        ),
    ],
  );
  if (choice == null || !context.mounted) return;
  _report(context, controller.decide(block, mark, choice));
}

void _report(BuildContext context, DecisionResult r) {
  if (r.ok) return;
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(r.reason ?? 'Refused')));
}

Future<String?> _ask(
  BuildContext context,
  String title, {
  String initial = '',
}) {
  final field = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: field,
        autofocus: true,
        maxLines: null,
        minLines: 2,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, field.text),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// A paragraph or list item: selectable, with Comment in the selection's
/// menu and an Edit button that tracks the edit as a marked change.
class _InlineBlock extends StatefulWidget {
  const _InlineBlock({
    super.key,
    required this.controller,
    required this.block,
  });

  final MdBrowserController controller;
  final MdBlock block;

  @override
  State<_InlineBlock> createState() => _InlineBlockState();
}

class _InlineBlockState extends State<_InlineBlock> {
  TextEditingController? _editing;

  int get _prefix => mdListPrefix(widget.block);

  Future<void> _comment(EditableTextState state) async {
    final sel = state.textEditingValue.selection;
    state.hideToolbar();
    final segments = widget.controller.inline(widget.block);
    final start = mdSourceOffset(segments, sel.start, end: false);
    final end = mdSourceOffset(segments, sel.end, end: true);
    if (start == null || end == null) {
      _report(
        context,
        const DecisionResult.refused(
          'The selection touches a mark or a link; comment a passage outside them.',
        ),
      );
      return;
    }
    final comment = await _ask(context, 'Comment on the passage');
    if (comment == null || !mounted) return;
    _report(
      context,
      widget.controller.commentPassage(widget.block, start, end, comment),
    );
  }

  void _save() {
    final edited = _editing!.text;
    setState(() => _editing = null);
    final whole = '${widget.block.text.substring(0, _prefix)}$edited';
    _report(context, widget.controller.trackedEdit(widget.block, whole));
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final prefix = _prefix;
    if (_editing != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            TextField(controller: _editing, maxLines: null, autofocus: true),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => setState(() => _editing = null),
                  child: const Text('Cancel'),
                ),
                FilledButton(onPressed: _save, child: const Text('Save')),
              ],
            ),
          ],
        ),
      );
    }
    final segments = widget.controller.inline(block);
    final text = SelectableText.rich(
      TextSpan(
        children: mdSpans(
          context,
          segments,
          onMark: (m, at) =>
              _markMenu(context, widget.controller, block, m, at),
          onLink: widget.controller.follow,
        ),
      ),
      onSelectionChanged: (s, cause) {
        if (!s.isCollapsed) {
          widget.controller.events.add({
            'event': 'selection',
            'start': s.start,
            'end': s.end,
            'cause': cause?.name,
          });
        }
      },
      contextMenuBuilder: (context, state) {
        final buttons = [
          ...state.contextMenuButtonItems,
          if (!state.textEditingValue.selection.isCollapsed)
            ContextMenuButtonItem(
              label: 'Comment',
              onPressed: () => _comment(state),
            ),
        ];
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: buttons,
        );
      },
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (block.kind == MdBlockKind.listItem)
            const Padding(
              padding: EdgeInsets.only(right: 6, left: 8),
              child: Text('•'),
            ),
          Expanded(child: text),
          IconButton(
            tooltip: 'Edit (tracked)',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => setState(
              () => _editing = TextEditingController(
                text: mdEditableText(block.text).substring(prefix),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TableBlock extends StatelessWidget {
  const _TableBlock({required this.controller, required this.block});

  final MdBrowserController controller;
  final MdBlock block;

  @override
  Widget build(BuildContext context) {
    List<String> cells(String row) {
      var r = row.trim();
      if (r.startsWith('|')) r = r.substring(1);
      if (r.endsWith('|')) r = r.substring(0, r.length - 1);
      return r.split('|').map((c) => c.trim()).toList();
    }

    final rows = [
      for (final l in block.lines)
        if (!RegExp(r'^\s*\|?\s*:?-{3,}').hasMatch(l)) cells(l),
    ];
    final width = rows.fold<int>(0, (w, r) => r.length > w ? r.length : w);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Table(
        border: TableBorder.all(color: Theme.of(context).dividerColor),
        children: [
          for (var i = 0; i < rows.length; i++)
            TableRow(
              children: [
                for (var k = 0; k < width; k++)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text.rich(
                      TextSpan(
                        style: i == 0
                            ? const TextStyle(fontWeight: FontWeight.bold)
                            : null,
                        children: mdSpans(
                          context,
                          mdInlineSegments(
                            k < rows[i].length ? rows[i][k] : '',
                          ),
                          onMark: (_, _) {},
                          onLink: controller.follow,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A question block: its text, the options (the recommended one marked), and
/// an answer field writing the team answer through the runtime.
class _QuestionBlock extends StatefulWidget {
  const _QuestionBlock({
    required this.controller,
    required this.block,
    this.fieldKey,
  });

  final MdBrowserController controller;
  final MdBlock block;
  final GlobalKey? fieldKey;

  @override
  State<_QuestionBlock> createState() => _QuestionBlockState();
}

class _QuestionBlockState extends State<_QuestionBlock> {
  final TextEditingController _answer = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _option;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus) {
        widget.controller.events.add({
          'event': 'focus',
          'question': widget.block.question?.id,
        });
      }
    });
  }

  @override
  void dispose() {
    _answer.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _save() {
    final answer = [
      if (_option != null) '($_option)',
      if (_answer.text.trim().isNotEmpty) _answer.text.trim(),
    ].join(' ');
    if (answer.isEmpty) return;
    _report(context, widget.controller.answer(widget.block, answer));
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.block.question!;
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('❓ ${q.id} — ${q.topic}', style: theme.textTheme.titleSmall),
            if (q.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text.rich(
                  TextSpan(
                    children: mdSpans(
                      context,
                      mdInlineSegments(q.text),
                      onMark: (_, _) {},
                      onLink: widget.controller.follow,
                    ),
                  ),
                ),
              ),
            Wrap(
              spacing: 6,
              children: [
                for (final o in q.options)
                  ChoiceChip(
                    label: Text(
                      '(${o.letter}) ${o.text}${o.bold ? '  ★' : ''}',
                      style: o.bold
                          ? const TextStyle(fontWeight: FontWeight.bold)
                          : null,
                    ),
                    selected: _option == o.letter,
                    onSelected: (on) =>
                        setState(() => _option = on ? o.letter : null),
                  ),
              ],
            ),
            if (!q.open)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Answer: ${q.answer}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: widget.fieldKey,
                    controller: _answer,
                    focusNode: _focus,
                    decoration: InputDecoration(
                      hintText: q.open ? 'Answer…' : 'Change the answer…',
                      isDense: true,
                    ),
                    onSubmitted: (_) => _save(),
                  ),
                ),
                TextButton(onPressed: _save, child: const Text('Save')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
