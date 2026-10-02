/// woneprpc67 — stable block ids, and the editor's report of which one is
/// selected.
///
/// D2 §4.1 lets an annotation anchor on a block rather than a whole section,
/// and for `text` that was unreachable — not because the shell lacked a
/// setter, but one layer further down. `Node.toJson` does not emit `id` and
/// `Node.fromJson` ignores one, minting a fresh `nanoid(6)` instead, so a
/// stored body carried no block identity at all: an id the editor reported
/// named nothing in `content.blocks`, and the annotation quoting it came back
/// empty.
///
/// The two halves had to land together. An id written but not restored is a
/// *new* id on every load, which orphans every annotation on the section each
/// time it is opened — strictly worse than having none, because the anchors
/// look valid.
///
/// What this file does **not** assert is that a hand-written body gains ids on
/// load. It does not: a block with no stored id keeps the one appflowy minted,
/// and the next write makes it stable. That is the deliberate answer — a load
/// that rewrote the body would dirty a document by opening it.
library;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idText = '7f3c9e21-6767-4a5b-8c6d-000000000001';
const codec = WebworkBlocksCodec();

WebworkSection textSection({Map<String, Object?>? content}) => WebworkSection(
  id: idText,
  headline: 'A note',
  type: WebworkSectionType.text,
  created: DateTime.utc(2026),
  modified: DateTime.utc(2026),
  content:
      content ??
      {
        'format': webworkDocFormat,
        'blocks': [
          {
            'id': 'blk-one',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'First'},
              ],
            },
            'children': [
              {
                'id': 'blk-child',
                'type': 'paragraph',
                'data': {
                  'delta': [
                    {'insert': 'Nested'},
                  ],
                },
              },
            ],
          },
          {
            'id': 'blk-two',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Second'},
              ],
            },
          },
        ],
      },
);

List<String?> idsOf(Object? blocks) {
  final out = <String?>[];
  void walk(Object? node) {
    if (node is List) {
      for (final item in node) {
        walk(item);
      }
    } else if (node is Map) {
      out.add(node['id'] as String?);
      walk(node['children']);
    }
  }

  walk(blocks);
  return out;
}

class _Harness extends StatefulWidget {
  const _Harness({required this.document, required this.onSelected});

  final WebworkDocument document;
  final ValueChanged<String?> onSelected;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  @override
  Widget build(BuildContext context) {
    final doc = widget.document;
    return WebworkDocumentEditor(
      data: WebworkContentViewContext(
        scope: WebworkRenderScope(
          document: doc,
          registry: WebworkContentViewRegistry(),
          resolver: doc.resolveRef,
        ),
        section: doc.sections[idText]!,
        mode: WebworkViewMode.rendered,
        onChanged: () => setState(() {}),
        onBlockSelected: widget.onSelected,
      ),
    );
  }
}

({Widget widget, WebworkDocument document, List<String?> reports}) harness(
  WebworkSection section,
) {
  final doc = WebworkDocument.of(rootId: section.id, sections: [
    section,
  ]);
  final reports = <String?>[];
  return (
    document: doc,
    reports: reports,
    widget: MaterialApp(
      localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
      home: Scaffold(
        body: _Harness(document: doc, onSelected: reports.add),
      ),
    ),
  );
}

EditorState stateOf(WidgetTester tester) =>
    tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

void main() {
  group('woneprpc67 block ids survive a round trip', () {
    test('C67-07: stored ids are restored onto the parsed nodes [0921]', () {
      final section = textSection();
      final document = codec.documentFromSection(section);
      expect(
        document.root.children.map((n) => n.id).toList(),
        ['blk-one', 'blk-two'],
        reason:
            'without this every load mints fresh ids and every anchor on '
            'the section is orphaned',
      );
      expect(
        document.root.children.first.children.single.id,
        'blk-child',
        reason: 'nesting is anchorable too, so the restore recurses',
      );
    });

    test('C67-08: a write puts the ids back into the body [0921]', () {
      final section = textSection();
      final document = codec.documentFromSection(section);
      final written = codec.contentFromDocument(document);
      expect(idsOf(written['blocks']), ['blk-one', 'blk-child', 'blk-two']);
    });

    test('C67-09: an id-less body gains ids on the first write [0921]', () {
      // Every body authored before this — and anything hand-edited — arrives
      // without ids. It is not rewritten on load (that would dirty a document
      // by opening it); the first real write is what makes it anchorable.
      final section = textSection(
        content: {
          'format': webworkDocFormat,
          'blocks': [
            {
              'type': 'paragraph',
              'data': {
                'delta': [
                  {'insert': 'Unstamped'},
                ],
              },
            },
          ],
        },
      );
      expect(
        idsOf(section.content['blocks']),
        [null],
        reason: 'the premise: the stored body carries no identity',
      );

      final document = codec.documentFromSection(section);
      final written = codec.contentFromDocument(document);
      final ids = idsOf(written['blocks']);
      expect(ids.single, isNotNull);
      expect(
        webworkSectionHasBlock(textSection(content: written), ids.single!),
        isTrue,
        reason: 'the point of stamping: after a write the id resolves',
      );
    });

    test('C67-10: ids are stable across repeated round trips [0921]', () {
      var content = textSection().content;
      for (var i = 0; i < 3; i++) {
        content = codec.contentFromDocument(
          codec.documentFromSection(textSection(content: content)),
        );
      }
      expect(
        idsOf(content['blocks']),
        ['blk-one', 'blk-child', 'blk-two'],
        reason:
            'an id that changed per load would orphan every anchor on '
            'every open',
      );
    });
  });

  group('woneprpc67 the editor reports its selection', () {
    testWidgets('C67-11: the caret block is reported, and it quotes [0921]', (
      tester,
    ) async {
      final h = harness(textSection());
      await tester.pumpWidget(h.widget);
      await tester.pump();

      stateOf(tester).selection = Selection.collapsed(Position(path: [1]));
      await tester.pump();

      expect(h.reports.last, 'blk-two');
      expect(
        webworkSectionPlainText(
          h.document.sections[idText]!,
          blockId: h.reports.last!,
        ),
        contains('Second'),
        reason:
            'the whole point of the anchor: what the panel quotes is the '
            'block the caret was in',
      );
    });

    testWidgets('C67-12: the start of a range anchors it [0921]', (
      tester,
    ) async {
      final h = harness(textSection());
      await tester.pumpWidget(h.widget);
      await tester.pump();

      // A selection spanning both paragraphs has to anchor on one of them.
      // Anchoring on the start makes a downward and an upward drag over the
      // same text agree; anchoring on the end would not.
      stateOf(tester).selection = Selection(
        start: Position(path: [0]),
        end: Position(path: [1], offset: 6),
      );
      await tester.pump();
      expect(h.reports.last, 'blk-one');
    });

    testWidgets('C67-13: an unstamped block reports null, not itself [0921]', (
      tester,
    ) async {
      final h = harness(
        textSection(
          content: {
            'format': webworkDocFormat,
            'blocks': [
              {
                'type': 'paragraph',
                'data': {
                  'delta': [
                    {'insert': 'Unstamped'},
                  ],
                },
              },
            ],
          },
        ),
      );
      await tester.pumpWidget(h.widget);
      await tester.pump();

      stateOf(tester).selection = Selection.collapsed(Position(path: [0]));
      await tester.pump();

      expect(h.reports, isNotEmpty, reason: 'it must report *something*');
      expect(
        h.reports.last,
        isNull,
        reason:
            'the runtime id names nothing in the body, so reporting it '
            'would anchor an annotation that quotes as empty; a '
            'section-level anchor is the weaker but true answer',
      );
    });

    testWidgets('C67-14: clearing the selection clears the anchor [0921]', (
      tester,
    ) async {
      final h = harness(textSection());
      await tester.pumpWidget(h.widget);
      await tester.pump();
      stateOf(tester).selection = Selection.collapsed(Position(path: [0]));
      await tester.pump();
      expect(h.reports.last, 'blk-one');

      stateOf(tester).selection = null;
      await tester.pump();
      expect(h.reports.last, isNull);
    });

    testWidgets('C67-15: disposing clears it [0921]', (tester) async {
      final h = harness(textSection());
      await tester.pumpWidget(h.widget);
      await tester.pump();
      stateOf(tester).selection = Selection.collapsed(Position(path: [0]));
      await tester.pump();
      expect(h.reports.last, 'blk-one');

      // A closed tab must not leave an anchor pointing into a section nothing
      // is showing any more.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
      expect(h.reports.last, isNull);
    });
  });
}
