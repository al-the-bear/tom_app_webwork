import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'blocks_codec.dart';
import 'embed_block.dart';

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
/// are left on.
class WebworkDocumentEditor extends StatefulWidget {
  const WebworkDocumentEditor({super.key, required this.data});

  final WebworkContentViewContext data;

  @override
  State<WebworkDocumentEditor> createState() => _WebworkDocumentEditorState();
}

class _WebworkDocumentEditorState extends State<WebworkDocumentEditor> {
  static const _codec = WebworkBlocksCodec();

  late EditorState _editorState;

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
    if (!widget.data.readOnly) {
      _transactions = _editorState.transactionStream.listen((_) => _writeBack());
    }
  }

  void _writeBack() {
    if (widget.data.readOnly) return;
    _writing = true;
    try {
      final edit = _codec.storeDocumentInSection(
        widget.data.section,
        _editorState.document,
      );
      if (edit == null) return;
      _written = Map<String, Object?>.from(widget.data.section.content);
      widget.data.onChanged();
    } finally {
      _writing = false;
    }
  }

  static bool _sameBody(Map<String, Object?> a, Map<String, Object?>? b) =>
      b != null && const DeepCollectionEquality().equals(a, b);

  void _dispose() {
    _transactions?.cancel();
    _transactions = null;
    _editorState.dispose();
  }

  @override
  void dispose() {
    _dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final unreadable = _unreadable;
    if (unreadable != null) {
      return _UnreadableBody(message: unreadable);
    }
    return AppFlowyEditor(
      key: ValueKey(widget.data.section.id),
      editorState: _editorState,
      editable: !widget.data.readOnly,
      blockComponentBuilders: {
        ...standardBlockComponentBuilderMap,
        // The embed block renders the referenced section through the §3.7
        // frame, which reaches the one content-view registry through the
        // scope this context carries.
        webworkEmbedBlockType: WebworkEmbedBlockComponentBuilder(
          scope: widget.data.scope,
          hostDepth: 1,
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
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          SelectableText(message, style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          Text(
            'Switch to the source view to see and repair the stored body.',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontStyle: FontStyle.italic),
          ),
        ],
      ),
    );
  }
}
