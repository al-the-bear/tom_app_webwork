import 'dart:async';
import 'dart:math';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import 'blocks_codec.dart';
import 'code_block.dart';
import 'editor_style.dart';
import 'editor_state.dart';
import 'embed_block.dart';
import 'page_break_block.dart';
import 'rich_text_sink.dart';

/// The D6 editor: an `appflowy_editor` body over one Webwork `text` section.
///
/// **This is what the composition root registers for `WebworkSectionType.text`
/// at depth 0.** Until woneprpc56 it registered a read-only renderer instead,
/// so the block editor, the `webwork-embed` block's in-place rendering and the
/// editor's own shortcuts were all built and all unreachable — and
/// `tom_webwork_documents`' own tests passed throughout, because they stood the
/// editor up themselves.
///
/// Four properties are the design.
///
/// **It keeps one history, the document's.** The editor package records every
/// transaction on an `UndoManager` of its own and answers Cmd/Ctrl+Z from it,
/// which beside the shell's per-document `WebworkUndoStack` (D2 §7) is a
/// second history: it rewinds the editor's derived copy out of step with the
/// model, and it cannot know what the shell grouped with a write — an embed
/// block deleted and undone from the package's record came back without its
/// child slot (D6 §3.3). So the editor's state is a [WebworkEditorState],
/// which records nothing, and the package's undo and redo shortcuts are
/// replaced by [commandShortcutsFor]'s, which hand the keys to the
/// [WebworkContentViewContext.history] sink the shell binds — the same call
/// the icon bar, the shell's own Ctrl-Z and Forge's `forge.edit.undo` make.
/// The reversal is then a write the editor did not make, and the reconcile
/// below shows it; the caret is put back where it can be
/// ([webworkSelectionAfterReload]) and the editor keeps the focus, so typing
/// goes on after an undo. With no sink bound the keys are left unhandled and
/// pass to the shell's binding.
///
/// **Every transaction is written through**, not debounced. A debounce buys a
/// tidier undo stack and pays for it with a window in which the editor holds
/// text the model does not: a save landing inside that window writes a
/// document missing the last few seconds of typing, which is the one failure a
/// text editor may not have. The write goes through
/// [WebworkBlocksCodec.storeDocumentInSection] — the D2 §2.3 mutation API —
/// so the inverse, the `modified` stamp, the dirty flag and the §8.2 event are
/// all produced where every other body write produces them.
///
/// **It reconciles when the section changes underneath it.** An `EditorState`
/// owns its own copy of the document, so a write from anywhere else — a shell
/// undo, a merge, a D13 AI action, a D32 script — would leave the editor
/// showing text the section no longer holds. [didUpdateWidget] compares the
/// incoming body against the last one this editor wrote and rebuilds the
/// editor state when they differ. Without it, undo on a text section appears
/// to do nothing at all.
///
/// **It ships no formatting UI.** D6 §4 makes the shell icon bar's formatting
/// group the single rich-text toolbar and says a content type MUST NOT ship a
/// second one, so the floating toolbars `appflowy_editor` can provide are
/// deliberately not enabled. Keyboard shortcuts are not a formatting UI and
/// are left on. What it does instead is hand the shell a
/// [WebworkEditorRichTextSink] once it has a selection, so that the group
/// commands this body.
///
/// **It requires a bounded height**, and is the one registered body that
/// does not meet D6 §1's unbounded-layout obligation itself: `AppFlowyEditor`
/// stands up an `Overlay` of its own for its floating toolbars, and an
/// overlay asserts on infinite constraints whatever `shrinkWrap` says — an
/// upstream fact, not a choice here. So it is built only where the height is
/// bounded — a tab and a D5 §5 merge pane, both of which bound their body —
/// and the §3.7 frame, the one host that hands a body an unbounded height,
/// draws [WebworkTextSectionBody] for a `text` section instead. That body is
/// the type's unbounded rendering, and is what is held to the obligation.
class WebworkDocumentEditor extends StatefulWidget {
  const WebworkDocumentEditor({super.key, required this.data});

  final WebworkContentViewContext data;

  /// How the editor package's image entry is known among its menu items.
  static const _imageKeyword = 'image';

  /// The entries of the selection menu for [data].
  ///
  /// The menu makes blocks of the D6 §2.2 set and no other. The editor
  /// package's image entry makes its own `image` block, which is not in the
  /// set, so it is left out. "Embed section…" is there where there is a shell
  /// to run it and the body can be edited (D6 §3.2).
  static List<SelectionMenuItem> menuItemsFor(WebworkContentViewContext data) {
    final embed = data.onEmbedSection;
    return [
      for (final item in standardSelectionMenuItems)
        if (!item.keywords.contains(_imageKeyword)) item,
      if (embed != null && !data.readOnly) webworkEmbedMenuItem(onEmbed: embed),
    ];
  }

  /// The key of the undo shortcut [commandShortcutsFor] binds.
  @visibleForTesting
  static const undoShortcutKey = 'webwork.undo';

  /// The key of the redo shortcut [commandShortcutsFor] binds.
  @visibleForTesting
  static const redoShortcutKey = 'webwork.redo';

  /// The editor's command shortcuts: the package's standard set with its
  /// undo and redo replaced by two that call [reverse] — with `false` for an
  /// undo and `true` for a redo — and answer with its result.
  ///
  /// Both platform spellings are bound on every platform, as the shell binds
  /// them: Ctrl-Z and Cmd-Z undo; Ctrl-Shift-Z, Cmd-Shift-Z and Ctrl-Y redo.
  /// The shell is one build across macOS, Linux, Windows and web, and an
  /// editor that answered one spelling where the shell answers both would
  /// send the other spelling past itself to a different handler.
  static List<CommandShortcutEvent> commandShortcutsFor(
    KeyEventResult Function(bool redo) reverse,
  ) => [
    CommandShortcutEvent(
      key: undoShortcutKey,
      getDescription: () => 'Undo',
      command: 'ctrl+z,cmd+z',
      handler: (_) => reverse(false),
    ),
    CommandShortcutEvent(
      key: redoShortcutKey,
      getDescription: () => 'Redo',
      command: 'ctrl+shift+z,cmd+shift+z,ctrl+y',
      handler: (_) => reverse(true),
    ),
    for (final event in standardCommandShortcutEvents)
      if (event.key != undoCommand.key && event.key != redoCommand.key) event,
  ];

  @override
  State<WebworkDocumentEditor> createState() => _WebworkDocumentEditorState();
}

class _WebworkDocumentEditorState extends State<WebworkDocumentEditor> {
  static const _codec = WebworkBlocksCodec();

  late EditorState _editorState;

  /// The command shortcuts, built once: their handlers read the history sink
  /// from the context at the keystroke, so a rebinding needs no rebuild.
  late final List<CommandShortcutEvent> _commands =
      WebworkDocumentEditor.commandShortcutsFor(_reverse);

  /// This body, as the formatting group commands it; null for a read-only or
  /// unreadable one, which has nothing to format.
  WebworkEditorRichTextSink? _sink;
  bool _registered = false;

  /// Why the body could not be read, or null when it was.
  String? _unreadable;
  StreamSubscription<EditorTransactionValue>? _transactions;

  /// The body this editor last wrote, so an incoming body that differs is
  /// known to have come from somewhere else.
  Map<String, Object?>? _written;

  /// Set while [_writeBack] is running, because storing into the section emits
  /// a §8.2 event that reaches the shell and comes back as a rebuild — and
  /// reloading the editor from our own write would drop the caret.
  bool _writing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(WebworkDocumentEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final section = widget.data.section;
    if (section.id != oldWidget.data.section.id) {
      _dispose();
      _load();
      return;
    }
    if (_writing) return;
    if (_sameBody(section.content, _written)) return;
    // Somebody else wrote this section. Reload rather than merge: the editor
    // holds a *derived* copy, so the section is the authority and there is
    // nothing here worth preserving against it.
    //
    // Except the caret. An undo pressed inside the editor is such a write,
    // and the reload stands up a new keyboard service with a new focus node:
    // without this the user's own Ctrl-Z would drop the focus and the caret
    // and the next keystroke would go nowhere. The selection is kept only
    // when the keyboard really is in this editor — an undo from the icon bar
    // blurred it, and the button keeps the focus it took.
    final previous = _editorState.selection;
    final focused =
        previous != null &&
        tomFocusedEditingSurface(within: context) != null;
    _dispose();
    _load();
    if (focused) _restoreAfterReload(previous);
  }

  /// Puts the caret back after a reload, where [webworkSelectionAfterReload]
  /// says it can go, and with it the focus.
  ///
  /// After the frame, because the reloaded editor's keyboard service is built
  /// by it, and the service is what turns a `uiEvent` selection into a focus
  /// request and an attached text input.
  void _restoreAfterReload(Selection previous) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _unreadable != null) return;
      final selection = webworkSelectionAfterReload(
        previous,
        _editorState.document,
      );
      if (selection == null) return;
      unawaited(
        _editorState.updateSelectionWithReason(
          selection,
          reason: SelectionUpdateReason.uiEvent,
        ),
      );
    });
  }

  /// Answers an undo or redo key: hands it to the shell's history sink, or
  /// leaves it unhandled where none is bound, so that it reaches the shell's
  /// own binding.
  KeyEventResult _reverse(bool redo) {
    final history = widget.data.history;
    if (history == null) return KeyEventResult.ignored;
    unawaited(redo ? history.redo() : history.undo());
    return KeyEventResult.handled;
  }

  void _load() {
    final Document document;
    try {
      document = _codec.documentFromSection(widget.data.section);
      _unreadable = null;
    } on StateError catch (error) {
      // **Never an editable blank.** A body this codec cannot read is a
      // diagnostic — the section store decodes `content` as a generic map and
      // never runs this codec, so the editor is the first place a bad body is
      // seen. Standing up a blank editor over it would be a data-loss trap of
      // the worst kind: the first keystroke writes the blank document back and
      // the original blocks are gone, with the write looking exactly like an
      // ordinary edit. So the section is shown, not opened.
      _unreadable = error.message;
      _editorState = EditorState.blank();
      _written = null;
      return;
    }
    _editorState = WebworkEditorState(document: document);
    _written = Map<String, Object?>.from(widget.data.section.content);
    _editorState.selectionNotifier.addListener(_reportSelection);
    if (!widget.data.readOnly) {
      _sink = WebworkEditorRichTextSink(_editorState);
      // **`TransactionTime.after` only.** `transactionStream` emits twice for
      // one transaction — once before it is applied and once after — and a
      // listener that ignores the time writes back both times. That is not
      // merely redundant: the `before` write persists a document the user has
      // not edited yet (the load's freshly minted block ids, stamped for the
      // first time), so it is a *different* body from the one already stored
      // and therefore a real §2.3 write with a real inverse. One keystroke
      // then costs two undo entries, and reversing it takes two presses —
      // which is how a user learns not to trust undo.
      _transactions = _editorState.transactionStream
          .where((value) => value.$1 == TransactionTime.after)
          .listen((_) => _writeBack());
    }
  }

  /// Reports the caret's block to the shell as the D2 §4.1 anchor.
  ///
  /// The **start** of the selection, not its end: a range spanning three
  /// paragraphs has to anchor on one of them, and the one the user began at is
  /// the one they were pointing at. Reporting the end would make a downward
  /// drag and an upward drag over the same text anchor differently.
  ///
  /// A block whose id the section does not carry reports **null** rather than
  /// itself. That is not defensive — it is the ordinary case for a body written
  /// before ids were stamped, whose nodes are given fresh ones on load. Such an
  /// id names nothing, so an annotation carrying it would quote as empty; a
  /// section-level anchor is the weaker but true answer.
  void _reportSelection() {
    final selection = _editorState.selectionNotifier.value;
    // D6 §4: the body is the shell's to command from its first selection on.
    // Not withdrawn when the selection goes — that is what happens when the
    // toolbar is pointed at.
    final sink = _sink;
    if (selection != null && sink != null && !_registered) {
      _registered = true;
      widget.data.onRichTextBody(sink);
    }
    if (selection == null) {
      widget.data.onBlockSelected(null);
      return;
    }
    final node = _editorState.document.nodeAtPath(selection.start.path);
    final id = node?.id;
    widget.data.onBlockSelected(
      id != null && webworkSectionHasBlock(widget.data.section, id) ? id : null,
    );
  }

  void _writeBack() {
    if (widget.data.readOnly) return;
    _writing = true;
    try {
      final changed = _codec.storeDocumentInSection(
        widget.data.section,
        _editorState.document,
      );
      if (!changed) return;
      _written = Map<String, Object?>.from(widget.data.section.content);
      widget.data.onChanged?.call();
    } finally {
      _writing = false;
    }
  }

  static bool _sameBody(Map<String, Object?> a, Map<String, Object?>? b) =>
      b != null && const DeepCollectionEquality().equals(a, b);

  void _dispose() {
    unawaited(_transactions?.cancel());
    _transactions = null;
    _editorState.selectionNotifier.removeListener(_reportSelection);
    if (_registered) widget.data.onRichTextBody(null);
    _registered = false;
    _sink?.dispose();
    _sink = null;
    _editorState.dispose();
  }

  @override
  void dispose() {
    // Clears the shell's selection as the editor goes away, so a closed tab
    // cannot leave an anchor pointing into a section nothing is showing.
    widget.data.onBlockSelected(null);
    _dispose();
    super.dispose();
  }

  /// The editor's character shortcuts, with "Embed section…" in the
  /// selection menu where there is a shell to run it (D6 §3.2), and Enter
  /// inside a code block kept inside it — listed first, because the package's
  /// own Enter would otherwise take every Enter.
  List<CharacterShortcutEvent> _characterShortcuts() => [
    webworkInsertNewLineInCodeBlock,
    for (final event in standardCharacterShortcutEvents)
      if (event.character == slashCommand.character)
        customSlashCommand(WebworkDocumentEditor.menuItemsFor(widget.data))
      else
        event,
  ];

  @override
  Widget build(BuildContext context) {
    final unreadable = _unreadable;
    if (unreadable != null) {
      return _UnreadableBody(message: unreadable);
    }
    // Marked as a rich-text editing surface, so a host can tell the keyboard is
    // in a text body (D12 §3.1) and hand it the clipboard commands, which the
    // editor's own command events perform against its own selection.
    return TomEditingSurface(
      kind: TomEditingSurfaceKind.richText,
      perform: widget.data.readOnly ? null : _perform,
      child: _editor(),
    );
  }

  bool _perform(TomEditingCommand command) {
    final event = switch (command) {
      TomEditingCommand.cut => cutCommand,
      TomEditingCommand.copy => copyCommand,
      TomEditingCommand.paste => pasteCommand,
      TomEditingCommand.selectAll => selectAllCommand,
    };
    return event.handler(_editorState) == KeyEventResult.handled;
  }

  Widget _editor() {
    // The page margin follows the width. `EditorStyle.desktop` puts 100 px
    // on each side, which is a page's margin on a wide desktop and 200 px
    // of a 360 px phone — the body drew 160 px wide there, and every embed
    // in it narrower still (woneqrc7). The margin shrinks continuously to
    // 16 px as the pane narrows, so a resize never jumps.
    return LayoutBuilder(
      builder: (context, constraints) => AppFlowyEditor(
        key: ValueKey(widget.data.section.id),
        editorState: _editorState,
        editable: !widget.data.readOnly,
        // Every colour and the font come from the theme (wonetesta2): the
        // package's own default is black text, invisible on a dark surface.
        editorStyle: webworkEditorStyle(
          Theme.of(context),
          // The page margin follows the width (see the comment above).
          padding: EdgeInsets.symmetric(
            horizontal: webworkEditorMargin(constraints.maxWidth),
          ),
          // The editor paints its own text and does not read MediaQuery, so
          // the user's text-scale setting reaches it only through this field;
          // left at the default 1.0 the body alone stayed small while every
          // frame around it grew (woneqrc7).
          textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
        ),
        characterShortcutEvents: _characterShortcuts(),
        commandShortcutEvents: _commands,
        blockComponentBuilders: {
          ...standardBlockComponentBuilderMap,
          // The todo checkbox and quote bar in the theme's colours.
          ...webworkThemedBlockBuilders(
            Theme.of(context),
            textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
          ),
          // The two D6 §2.2 blocks the editor package does not draw. Without
          // them a stored one is the package's generic placeholder, and the
          // formatting group has nothing to make.
          webworkCodeBlockNodeType: WebworkCodeBlockComponentBuilder(
            configuration: standardBlockComponentConfiguration,
          ),
          webworkPageBreakNodeType: WebworkPageBreakBlockComponentBuilder(
            configuration: standardBlockComponentConfiguration,
          ),
          // The embed block renders the referenced section through the §3.7
          // frame, which reaches the one content-view registry through the
          // scope this context carries.
          // The host's real depth, path and categories, as the read-only text
          // body passes them (D6 §3.1, D5 §6): a tab is depth 0, so an embed in
          // it draws at 1, and the tab's section already heads the path.
          webworkEmbedBlockType: WebworkEmbedBlockComponentBuilder(
            scope: widget.data.scope,
            hostDepth: widget.data.depth,
            ancestors: widget.data.ancestors,
            categories: widget.data.categories,
          ),
        },
      ),
    );
  }
}

/// The editor's horizontal page margin for a body [width] wide.
///
/// 100 px — `EditorStyle.desktop`'s own — from 840 px up, 16 px — what the
/// shell's other bodies pad with — at 672 px and below, and the line between:
/// the margin gives way before the text column does, and never by a step.
double webworkEditorMargin(double width) {
  if (!width.isFinite) return _wideMargin;
  return ((width - _textColumn) / 2).clamp(_narrowMargin, _wideMargin);
}

const double _wideMargin = 100;
const double _narrowMargin = 16;

/// The text column the margin yields to: below this plus two narrow margins
/// the body is as narrow as the pane, margins and all.
const double _textColumn = 640;

/// Where the caret goes after the editor reloads over [document], given the
/// selection [previous] it had before — or null when the document has no
/// block to put it in.
///
/// The decision, in order:
///
/// - **The block is still there.** A text block keeps the caret at its
///   offset, clamped to the text it now holds; a range stays a range when its
///   end is also still there and in reach, and collapses to its start when it
///   is not. A block without text — an embed, a divider — is selected whole,
///   as the editor selects it.
/// - **The block is gone** — an undo of its insertion, say. The caret goes to
///   the end of the nearest text block before it, which is where the user was
///   typing from; with none before it, to the start of the first block.
///
/// The shell's stack reverses a model write and holds no editor selection, so
/// the selection the undone transaction had is not known here; the one the
/// user had at the keystroke, kept where it can be, is the honest answer.
Selection? webworkSelectionAfterReload(Selection previous, Document document) {
  final node = document.nodeAtPath(previous.start.path);
  if (node != null) {
    final delta = node.delta;
    if (delta == null) {
      return Selection.single(path: node.path, startOffset: 0, endOffset: 1);
    }
    final start = Position(
      path: node.path,
      offset: min(previous.start.offset, delta.length),
    );
    if (previous.isCollapsed) return Selection.collapsed(start);
    final endDelta = document.nodeAtPath(previous.end.path)?.delta;
    return endDelta != null && previous.end.offset <= endDelta.length
        ? Selection(start: start, end: previous.end)
        : Selection.collapsed(start);
  }
  for (
    var path = _pathBefore(previous.start.path);
    path != null;
    path = _pathBefore(path)
  ) {
    final delta = document.nodeAtPath(path)?.delta;
    if (delta != null) {
      return Selection.collapsed(Position(path: path, offset: delta.length));
    }
  }
  final first = document.root.children.firstOrNull;
  return first == null ? null : Selection.collapsed(Position(path: first.path));
}

/// The path before [path] in a walk back: the previous sibling, else the
/// parent, else null at the first root block.
List<int>? _pathBefore(List<int> path) {
  if (path.isEmpty) return null;
  if (path.last > 0) {
    return [...path.sublist(0, path.length - 1), path.last - 1];
  }
  final parent = path.sublist(0, path.length - 1);
  return parent.isEmpty ? null : parent;
}

/// A `text` body the D6 codec could not read, shown rather than opened.
class _UnreadableBody extends StatelessWidget {
  const _UnreadableBody({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'This document body cannot be opened for editing.',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          SelectableText(message, style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          Text(
            'Switch to the source view to see and repair the stored body.',
            style: theme.textTheme.bodySmall?.copyWith(
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }
}
