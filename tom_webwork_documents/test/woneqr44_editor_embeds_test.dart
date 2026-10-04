/// woneqr44 — the D6 residuals that live in the editor package.
///
/// - §2.2 / §2.3 (item 2): an unknown block and an unknown inline attribute
///   survive `WebworkBlocksCodec` and an editor write, verbatim.
/// - §2.3 / S20 (item 3): what the editor writes is normalized — adjacent
///   identical runs merged — through core's one merge function.
/// - §3.1 / D5 §6 (item 5): the editor's embed builder passes the host's real
///   depth and path, as the read-only text body does: a tab is depth 0, so an
///   embed in it draws at 1, and a section that embeds itself is a cycle at
///   the first hop.
/// - §3.1 (item 6): an embed whose `ref` is missing or malformed draws the
///   placeholder in the editor instead of throwing during build.
/// - §3.3 (item 7): an embed block is selected, moved and deleted as one unit
///   in the editor, and deleting it removes its child slot in the same undo
///   group.
library;

import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idHost = '44440000-0000-4000-8000-000000000001';
const idPart = '44440000-0000-4000-8000-000000000002';
final t0 = DateTime.utc(2026, 10, 4);

Map<String, Object?> paragraph(String id, List<Object?> delta) => {
      'id': id,
      'type': 'paragraph',
      'data': {'delta': delta},
    };

/// The later build's block: a type outside D6 §2.2, data this build does not
/// read, and an id.
const unknownBlock = {
  'id': 'u1',
  'type': 'later_block',
  'data': {
    'payload': {'a': 1, 'b': 'two'},
    'delta': [
      {'insert': 'later text'},
    ],
  },
};

/// A run carrying an inline attribute outside D6 §2.3 beside a known one.
const unknownAttributeRun = {
  'insert': 'marked',
  'attributes': {'bold': true, 'x_later_mark': 'v1'},
};

WebworkDocument documentWith({
  required List<Object?> blocks,
  List<WebworkChild> children = const [],
  bool withPart = true,
}) {
  final doc = WebworkDocument.of(rootId: idHost, sections: [
    WebworkSection(
      id: idHost,
      headline: 'Host',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'format': webworkDocFormat, 'blocks': blocks},
      children: children,
    ),
    if (withPart)
      WebworkSection(
        id: idPart,
        headline: 'Part',
        type: WebworkSectionType.text,
        created: t0,
        modified: t0,
        content: {
          'format': webworkDocFormat,
          'blocks': [
            paragraph('pp', [
              {'insert': 'Part body'},
            ]),
          ],
        },
      ),
  ]);
  doc.markClean();
  return doc;
}

/// The editor as a tab hosts it: depth 0, the tab's section heading the path,
/// the real `text` body registered for what it embeds.
Widget editorFor(WebworkDocument doc, {ValueChanged<String?>? onBlock}) {
  final scope = WebworkRenderScope(
    document: doc,
    registry: WebworkContentViewRegistry()
      ..register(
        WebworkSectionType.text,
        (context, data) => WebworkTextSectionBody(data: data),
      ),
    resolver: (ref) => doc.resolveRef(ref),
  );
  return MaterialApp(
    localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
    home: Scaffold(
      body: _Host(document: doc, scope: scope, onBlock: onBlock),
    ),
  );
}

class _Host extends StatefulWidget {
  const _Host({required this.document, required this.scope, this.onBlock});

  final WebworkDocument document;
  final WebworkRenderScope scope;
  final ValueChanged<String?>? onBlock;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  StreamSubscription<WebworkChangeEvent>? _changes;

  @override
  void initState() {
    super.initState();
    // What the shell does: a write anywhere rebuilds the tab.
    _changes = widget.document.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WebworkDocumentEditor(
        data: WebworkContentViewContext(
          scope: widget.scope,
          section: widget.document.sections[idHost]!,
          ancestors: {idHost},
          onBlockSelected: widget.onBlock ?? (_) {},
        ),
      );
}

EditorState stateOf(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

List<Object?> blocksOf(WebworkDocument doc) =>
    (doc.sections[idHost]!.content['blocks'] as List).cast<Object?>();

Map<Object?, Object?> blockWithId(WebworkDocument doc, String id) =>
    blocksOf(doc).cast<Map<Object?, Object?>>().singleWhere((b) => b['id'] == id);

Future<void> pumpEditor(WidgetTester tester, WebworkDocument doc,
    {ValueChanged<String?>? onBlock}) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(editorFor(doc, onBlock: onBlock));
  await tester.pumpAndSettle();
}

void main() {
  const codec = WebworkBlocksCodec();

  group('WONEQR44-2: unknown content survives (§2.2, §2.3)', () {
    test('WONEQR44-2a: an unknown block and an unknown inline attribute '
        'survive the codec [1004]', () {
      final content = {
        'format': webworkDocFormat,
        'blocks': [
          unknownBlock,
          paragraph('p1', [unknownAttributeRun]),
        ],
      };
      final stored = codec.contentFromDocument(codec.documentFromContent(content));
      expect(webworkDeepEquals(stored['blocks'], content['blocks']), isTrue,
          reason: 'read and written back, nothing added and nothing lost: '
              '${stored['blocks']}');
    });

    testWidgets('WONEQR44-2b: and an editor write, including one into the '
        'block that carries the attribute [1004]', (tester) async {
      final doc = documentWith(blocks: [
        unknownBlock,
        paragraph('p1', [unknownAttributeRun]),
        paragraph('p2', [
          {'insert': 'plain'},
        ]),
      ], withPart: false);
      await pumpEditor(tester, doc);
      expect(tester.takeException(), isNull,
          reason: 'an unknown block is drawn as a placeholder, not an error');

      final state = stateOf(tester);
      await state.apply(state.transaction
        ..insertText(state.document.nodeAtPath([2])!, 5, ' text'));
      await tester.pumpAndSettle();
      expect(blockWithId(doc, 'p2')['data'], {
        'delta': [
          {'insert': 'plain text'},
        ],
      });
      expect(webworkDeepEquals(blockWithId(doc, 'u1'), unknownBlock), isTrue,
          reason: 'the unknown block is written back exactly');

      await state.apply(state.transaction
        ..insertText(state.document.nodeAtPath([1])!, 0, 'Now '));
      await tester.pumpAndSettle();
      expect(blockWithId(doc, 'p1')['data'], {
        'delta': [
          {'insert': 'Now '},
          unknownAttributeRun,
        ],
      });
    });
  });

  group('WONEQR44-3: the editor writes a normalized delta (§2.3, S20)', () {
    testWidgets('WONEQR44-3c: split runs the editor holds are stored merged '
        '[1004]', (tester) async {
      final doc = documentWith(blocks: [
        paragraph('p1', [
          {'insert': 'one'},
        ]),
      ], withPart: false);
      await pumpEditor(tester, doc);
      final state = stateOf(tester);
      final node = state.document.nodeAtPath([0])!;
      // A delta of four runs, two pairs identically marked — what typing one
      // character at a time leaves behind.
      await state.apply(state.transaction
        ..updateNode(node, {
          'delta': Delta(operations: [
            TextInsert('ty'),
            TextInsert('ped '),
            TextInsert('bo', attributes: {'bold': true}),
            TextInsert('ld', attributes: {'bold': true}),
          ]).toJson(),
        }));
      await tester.pumpAndSettle();
      expect(blockWithId(doc, 'p1')['data'], {
        'delta': [
          {'insert': 'typed '},
          {
            'insert': 'bold',
            'attributes': {'bold': true},
          },
        ],
      });
    });
  });

  group('WONEQR44-5: the embed builder passes the host depth and path', () {
    testWidgets('WONEQR44-5a: an embed in a tab draws at level 1, as the '
        'text body would [1004]', (tester) async {
      final doc = documentWith(blocks: [
        paragraph('p1', [
          {'insert': 'Before'},
        ]),
        {
          'id': 'e1',
          'type': webworkEmbedBlockType,
          'data': {webworkEmbedRefKey: '#$idPart'},
        },
      ], children: [
        WebworkChild(ref: WebworkRef.section(idPart), embedded: true),
      ]);
      await pumpEditor(tester, doc);
      final part = tester
          .widgetList<WebworkHeadline>(find.byType(WebworkHeadline))
          .singleWhere((h) => h.text == 'Part');
      expect(part.level, 1,
          reason: 'the tab is depth 0; its embed is one level below it, not '
              'two (the builder used to pretend the host was at depth 1)');
      expect(find.text('Part body'), findsOneWidget);
    });

    testWidgets('WONEQR44-5b: a section embedding itself is a cycle at the '
        'first hop [1004]', (tester) async {
      final doc = documentWith(blocks: [
        {
          'id': 'e1',
          'type': webworkEmbedBlockType,
          'data': {webworkEmbedRefKey: '#$idHost'},
        },
      ], withPart: false);
      await pumpEditor(tester, doc);
      expect(find.byKey(const Key('webwork-embed-cycle')), findsOneWidget,
          reason: 'the tab\'s section heads the path the builder now passes; '
              'without it the self-embed recursed to the depth limit');
      expect(find.byKey(const Key('webwork-embed-collapsed')), findsNothing);
    });
  });

  group('WONEQR44-6: a missing or malformed ref is a placeholder', () {
    testWidgets('WONEQR44-6c: in the editor, nothing throws during build '
        '[1004]', (tester) async {
      final doc = documentWith(blocks: [
        {
          'id': 'e1',
          'type': webworkEmbedBlockType,
          'data': {webworkEmbedRefKey: 42},
        },
        {
          'id': 'e2',
          'type': webworkEmbedBlockType,
          'data': {webworkEmbedRefKey: 'not a reference'},
        },
        {
          'id': 'e3',
          'type': webworkEmbedBlockType,
          'data': <String, Object?>{},
        },
      ], withPart: false);
      await pumpEditor(tester, doc);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('webwork-embed-invalid')), findsNWidgets(3));
      expect(find.textContaining('invalid reference: 42'), findsOneWidget);
      expect(find.textContaining('invalid reference: not a reference'),
          findsOneWidget);
      expect(find.textContaining('without a reference'), findsOneWidget);
    });

    testWidgets('WONEQR44-6d: in the read-only text body, the projection\'s '
        'marker [1004]', (tester) async {
      final doc = documentWith(blocks: [
        {
          'id': 'e1',
          'type': webworkEmbedBlockType,
          'data': {webworkEmbedRefKey: 7},
        },
      ], withPart: false);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WebworkTextSectionBody(
            data: WebworkContentViewContext(
              scope: WebworkRenderScope(
                document: doc,
                registry: WebworkContentViewRegistry(),
                resolver: (ref) => doc.resolveRef(ref),
              ),
              section: doc.sections[idHost]!,
              depth: 1,
              readOnly: true,
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('[webwork-embed with an invalid reference: 7]'),
          findsOneWidget);
    });
  });

  group('WONEQR44-7: an embed is selected, moved and deleted as one unit '
      '(§3.3)', () {
    testWidgets('WONEQR44-7c: deleting it in the editor removes its slot in '
        'the same undo group [1004]', (tester) async {
      final doc = documentWith(blocks: [
        paragraph('p1', [
          {'insert': 'First'},
        ]),
        paragraph('p2', [
          {'insert': 'Second'},
        ]),
      ]);
      // The reference the shell inserts: slot and block, one group (D5 §3.2).
      webworkInsertReference(
        host: doc.sections[idHost]!,
        ref: WebworkRef.section(idPart),
        newId: () => 'e1',
        blockIndex: 1,
      );
      doc.markClean();
      final history = WebworkUndoStack(doc);
      String? selected;
      await pumpEditor(tester, doc, onBlock: (id) => selected = id);
      final host = doc.sections[idHost]!;
      expect(host.children.single.embedded, isTrue);
      final state = stateOf(tester);

      // Select: the whole block, one unit, reported as its own anchor.
      state.selection = Selection.single(path: [1], startOffset: 0, endOffset: 1);
      await tester.pumpAndSettle();
      expect(state.document.nodeAtPath([1])!.type, webworkEmbedBlockType);
      expect(selected, 'e1');

      // Move: below the second paragraph. The reference moves with its
      // block; the slot stays.
      final embed = state.document.nodeAtPath([1])!;
      await state.apply(state.transaction..moveNode([3], embed));
      await tester.pumpAndSettle();
      expect(blocksOf(doc).map((b) => (b! as Map)['id']), ['p1', 'p2', 'e1']);
      expect(host.children, hasLength(1));
      final beforeDelete = history.undoCount;

      // Delete: the block goes, and so does its slot — and only the slot.
      await state.apply(
          state.transaction..deleteNode(state.document.nodeAtPath([2])!));
      await tester.pumpAndSettle();
      expect(blocksOf(doc).map((b) => (b! as Map)['id']), ['p1', 'p2']);
      expect(host.children, isEmpty,
          reason: 'a deleted embed leaves no slot behind to be drawn after '
              'the body');
      expect(doc.sections.containsKey(idPart), isTrue,
          reason: 'deleting an embed removes the reference, not the section');
      expect(history.undoCount, beforeDelete + 1,
          reason: 'block and slot are one undo entry');

      // One undo puts both back.
      await history.undo();
      await tester.pumpAndSettle();
      expect(host.children.single.ref, WebworkRef.section(idPart));
      expect(webworkBodyRefs(host), [WebworkRef.section(idPart)]);
    });
  });
}
