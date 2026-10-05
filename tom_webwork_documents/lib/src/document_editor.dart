import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'blocks_codec.dart';
import 'code_block.dart';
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
/// Three properties are the design.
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

  @override
  State<WebworkDocumentEditor> createState() => _WebworkDocumentEditorState();
}

class _WebworkDocumentEditorState extends State<WebworkDocumentEditor> {
  static const _codec = WebworkBlocksCodec();

  late EditorState _editorState;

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
    _dispose();
    _load();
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
    _editorState = EditorState(document: document);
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
    return WebworkEditingSurface(
      kind: WebworkEditingSurfaceKind.richText,
      perform: widget.data.readOnly ? null : _perform,
      child: _editor(),
    );
  }

  bool _perform(WebworkEditingCommand command) {
    final event = switch (command) {
      WebworkEditingCommand.cut => cutCommand,
      WebworkEditingCommand.copy => copyCommand,
      WebworkEditingCommand.paste => pasteCommand,
      WebworkEditingCommand.selectAll => selectAllCommand,
    };
    return event.handler(_editorState) == KeyEventResult.handled;
  }

  Widget _editor() {
    return AppFlowyEditor(
      key: ValueKey(widget.data.section.id),
      editorState: _editorState,
      editable: !widget.data.readOnly,
      characterShortcutEvents: _characterShortcuts(),
      blockComponentBuilders: {
        ...standardBlockComponentBuilderMap,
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
    );
  }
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
