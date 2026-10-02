/// woneprpc56 — the D6 editor is reachable, and its edits reach the section.
///
/// The composition root registered a **read-only renderer** for
/// `WebworkSectionType.text`, so the block editor, the `webwork-embed` block's
/// in-place rendering and the editor's shortcuts were all built and none of
/// them could be got at. This package's own tests passed throughout, because
/// they stood an `AppFlowyEditor` up themselves — which is exactly why nothing
/// said so, and why the case that matters here is that the *registered* body
/// is editable.
///
/// Four properties carry the design:
///
///  * **every transaction is written through** (C56-02), rather than
///    debounced — a debounce buys a tidier undo stack and pays with a window
///    in which a save writes a document missing the last few seconds of
///    typing;
///  * **the write goes through the D2 §2.3 mutation API** (C56-03), so the
///    inverse, the `modified` stamp and the §8.2 event are produced where
///    every other body write produces them;
///  * **it reconciles when the section changes underneath it** (C56-04/05) —
///    without this, a shell undo on a text section appears to do nothing;
///  * **an unreadable body is shown, never opened** (C56-06/07). A blank
///    editable document over a body the codec could not read is a data-loss
///    trap: the first keystroke writes the blank back, and the write looks
///    like an ordinary edit.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idText = '7f3c9e21-1111-4a5b-8c6d-000000000001';

WebworkSection textSection({
  String text = 'Hello world',
  Map<String, Object?>? content,
}) =>
    WebworkSection(
      id: idText,
      headline: 'A note',
      type: WebworkSectionType.text,
      created: DateTime.utc(2026),
      modified: DateTime.utc(2026),
      content: content ??
          {
            'format': webworkDocFormat,
            'blocks': [
              {
                'type': 'paragraph',
                'data': {
                  'delta': [
                    {'insert': text}
                  ],
                },
              },
            ],
          },
    );

WebworkDocument documentWith(WebworkSection section) =>
    WebworkDocument.of(rootId: section.id, sections: [
      section,
    ]);

({Widget widget, WebworkDocument document, int Function() changes}) harness(
  WebworkSection section, {
  bool readOnly = false,
}) {
  final doc = documentWith(section);
  var changed = 0;
  final scope = WebworkRenderScope(
    document: doc,
    registry: WebworkContentViewRegistry(),
    resolver: (ref) => doc.resolveRef(ref),
  );
  return (
    document: doc,
    changes: () => changed,
    widget: MaterialApp(
      localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
      home: Scaffold(
        body: _Host(
          document: doc,
          scope: scope,
          readOnly: readOnly,
          onChanged: () => changed++,
        ),
      ),
    ),
  );
}

/// Rebuilds the editor from the live document on every change, which is what
/// the shell does — and is what makes C56-04's reconciliation observable.
class _Host extends StatefulWidget {
  const _Host({
    required this.document,
    required this.scope,
    required this.readOnly,
    required this.onChanged,
  });

  final WebworkDocument document;
  final WebworkRenderScope scope;
  final bool readOnly;
  final VoidCallback onChanged;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  @override
  Widget build(BuildContext context) => WebworkDocumentEditor(
        data: WebworkContentViewContext(
          scope: widget.scope,
          section: widget.document.sections[idText]!,
          mode: WebworkViewMode.rendered,
          readOnly: widget.readOnly,
          onChanged: () {
            widget.onChanged();
            setState(() {});
          },
        ),
      );

  void refresh() => setState(() {});
}

EditorState stateOf(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

List<Object?> blocksOf(WebworkDocument doc) =>
    (doc.sections[idText]!.content['blocks'] as List).cast<Object?>();

String firstInsert(WebworkDocument doc) {
  final block = (blocksOf(doc).first as Map)['data'] as Map;
  return ((block['delta'] as List).first as Map)['insert'] as String;
}

void main() {
  group('WONEPRPC56 the registered text body is editable', () {
    testWidgets('C56-01: it opens on the stored body [0921]', (tester) async {
      final h = harness(textSection());
      await tester.pumpWidget(h.widget);
      await tester.pump();

      expect(find.byType(AppFlowyEditor), findsOneWidget);
      final editor =
          tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor));
      expect(editor.editable, isTrue,
          reason: 'the registration this replaced was read-only, which is the '
              'whole finding');
      expect(
        _withoutIds(
          const WebworkBlocksCodec()
              .contentFromDocument(editor.editorState.document)['blocks'],
        ),
        blocksOf(h.document),
      );
    });

    testWidgets(
        'C56-02: an edit round-trips through the codec into the section '
        '[0921]', (tester) async {
      final h = harness(textSection());
      await tester.pumpWidget(h.widget);
      await tester.pump();

      final state = stateOf(tester);
      final transaction = state.transaction
        ..insertText(state.document.root.children.first, 11, ' again');
      await state.apply(transaction);
      await tester.pump();

      expect(firstInsert(h.document), 'Hello world again',
          reason: 'the section body is what a save writes, so an edit that '
              'reached only the editor is an edit that would be lost');
      expect(h.changes(), greaterThan(0),
          reason: 'and the shell is told, so the document is marked dirty and '
              'reindexed');
    });

    testWidgets(
        'C56-03: the write goes through the §2.3 mutation API, so the '
        'document records an inverse [0921]', (tester) async {
      final h = harness(textSection());
      // Installs itself as the document's recorder in its constructor —
      // a stack that is not the recorder records nothing.
      final undo = WebworkUndoStack(h.document);
      await tester.pumpWidget(h.widget);
      await tester.pump();

      final state = stateOf(tester);
      await state.apply(state.transaction
        ..insertText(state.document.root.children.first, 11, '!'));
      await tester.pump();

      expect(undo.canUndo, isTrue,
          reason: 'a body write that did not go through the mutation API '
              'would leave nothing to undo — seam S8');
      await undo.undo();
      expect(firstInsert(h.document), 'Hello world');
    });

    testWidgets(
        'WONEPRPC99-1: one transaction is exactly one entry, and it redoes '
        '[0922]', (tester) async {
      // C56-03 proves an inverse exists. What a user feels is the *count*: an
      // editor that split one keystroke across two entries would pass that
      // test and still take two presses to reverse one edit. And redo is the
      // half that makes it history rather than an escape hatch.
      final h = harness(textSection());
      final undo = WebworkUndoStack(h.document);
      await tester.pumpWidget(h.widget);
      await tester.pump();

      final state = stateOf(tester);
      await state.apply(state.transaction
        ..insertText(state.document.root.children.first, 11, '!'));
      await tester.pump();

      expect(undo.undoCount, 1,
          reason: 'one transaction is one §2.3 write, so it is one entry');
      expect(firstInsert(h.document), 'Hello world!');

      await undo.undo();
      expect(firstInsert(h.document), 'Hello world');
      expect(undo.redoCount, 1);

      await undo.redo();
      expect(firstInsert(h.document), 'Hello world!',
          reason: 'an entry that only goes one way is an escape hatch, not '
              'history');
    });

    testWidgets(
        'C56-04: an external write reloads the editor, so undo is visible '
        '[0921]', (tester) async {
      // Without reconciliation the editor keeps its own copy and a shell undo
      // looks like it did nothing at all — the section changes, the screen
      // does not.
      final h = harness(textSection());
      await tester.pumpWidget(h.widget);
      await tester.pump();

      webworkWriteContent(
        h.document.sections[idText]!,
        {
          'format': webworkDocFormat,
          'blocks': [
            {
              'type': 'paragraph',
              'data': {
                'delta': [
                  {'insert': 'Replaced from outside'}
                ],
              },
            },
          ],
        },
      );
      tester.state<_HostState>(find.byType(_Host)).refresh();
      await tester.pump();

      expect(
        _withoutIds(
          const WebworkBlocksCodec()
              .contentFromDocument(stateOf(tester).document)['blocks'],
        ),
        blocksOf(h.document),
        reason: 'the section is the authority; the editor holds a derived copy '
            'and has nothing worth preserving against it',
      );
    });

    testWidgets(
        'C56-05: the editor is not reloaded by its own write [0921]',
        (tester) async {
      // The §8.2 event a write emits reaches the shell and comes back as a
      // rebuild. Reloading on that would rebuild the editor state mid-typing
      // and drop the caret.
      final h = harness(textSection());
      await tester.pumpWidget(h.widget);
      await tester.pump();

      final before = stateOf(tester);
      final state = stateOf(tester);
      await state.apply(state.transaction
        ..insertText(state.document.root.children.first, 11, 'X'));
      await tester.pump();

      expect(identical(stateOf(tester), before), isTrue,
          reason: 'same EditorState — a reload here would be the editor '
              'reacting to itself');
    });

    testWidgets('C56-06: a read-only context is not editable [0921]',
        (tester) async {
      final h = harness(textSection(), readOnly: true);
      await tester.pumpWidget(h.widget);
      await tester.pump();

      expect(
          tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editable,
          isFalse,
          reason: 'the D5 §5 merge view renders three historical versions '
              'through this same builder');
    });
  });

  group('WONEPRPC56 an unreadable body is shown, not opened', () {
    testWidgets(
        'C56-07: a foreign dialect gets a diagnostic and no editor [0921]',
        (tester) async {
      final h = harness(textSection(content: {
        'format': 'some-other-doc/9',
        'blocks': const [],
      }));
      await tester.pumpWidget(h.widget);
      await tester.pump();

      expect(find.byType(AppFlowyEditor), findsNothing,
          reason: 'a blank editable document over a body we could not read is '
              'a data-loss trap: the first keystroke writes the blank back');
      expect(find.textContaining('cannot be opened for editing'),
          findsOneWidget);
      expect(find.textContaining('some-other-doc/9'), findsOneWidget,
          reason: 'naming the dialect is what makes it repairable');
    });

    testWidgets(
        'C56-08: an absent `format` is the default dialect, not a foreign one '
        '[0921]', (tester) async {
      // D6 §2.1 states what `content.format` *is*; it does not make the key
      // load-bearing on the way in, and core already reads it that way
      // (`generated_text.dart` writes `content['format'] ?? webworkDocFormat`).
      // Before woneprpc56 the codec rejected absence, which rejects every
      // hand-written body and catches no foreign dialect at all.
      final h = harness(textSection(content: {
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'No format key'}
              ],
            },
          },
        ],
      }));
      await tester.pumpWidget(h.widget);
      await tester.pump();

      expect(find.byType(AppFlowyEditor), findsOneWidget);
      expect(
        _withoutIds(
          const WebworkBlocksCodec()
              .contentFromDocument(stateOf(tester).document)['blocks'],
        ),
        blocksOf(h.document),
      );
    });
  });
}


/// Strips the stable block `id` woneprpc67 stamps on write.
///
/// These cases are about *reload semantics*, and their fixtures are hand-written
/// literals that carry no id — so a body authored by hand gains one the first
/// time the editor writes it back. That is the intended behaviour, not a
/// difference worth failing on here; the id round trip is asserted on its own in
/// `woneprpc67_block_selection_test.dart`.
Object? _withoutIds(Object? json) {
  if (json is List) return json.map(_withoutIds).toList();
  if (json is Map) {
    return <String, Object?>{
      for (final entry in json.entries)
        if (entry.key != 'id') '${entry.key}': _withoutIds(entry.value),
    };
  }
  return json;
}
