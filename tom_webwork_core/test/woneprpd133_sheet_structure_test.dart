/// woneprpd133 — D7 §6: inserting and deleting spreadsheet rows and columns.
///
/// The property every case below checks is the one the operation exists for:
/// after the shift, **every formula computes what it computed before** — it
/// reads the same cells, wherever those cells now are. The case a naive
/// implementation gets wrong is an insert *above* a referenced cell, which
/// renumbers the cell and leaves the formula reading whatever moved into its
/// old address; it is the first test.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idHost = '11111111-1111-4111-8111-111111111111';
const idReader = '22222222-2222-4222-8222-222222222222';

Map<String, Object?> hostBody() => {
  'columns': [
    {'key': 'A', 'width': 80.0},
    {'key': 'B', 'width': 120.0},
    {'key': 'C'},
  ],
  'rows': [
    {'key': '2', 'height': 40.0},
  ],
  'cells': {
    'A1': {'value': 1},
    'A2': {'value': 2},
    'A3': {'value': 4},
    'B1': {'formula': '=A1+A2'},
    'B2': {'formula': r'=$A$3*10'},
    'B3': {'formula': '=SUM(A1:A3)'},
    'C1': {'formula': r"=A2+'#11111111-1111-4111-8111-111111111111'!A3"},
    'C2': {'formula': '="see A1"'},
  },
};

WebworkDocument documentWith({Map<String, Object?>? reader}) {
  final document = WebworkDocument(rootId: idRoot)
    ..attachSection(
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: [
          const WebworkChild(ref: WebworkRef.section(idHost)),
          if (reader != null)
            const WebworkChild(ref: WebworkRef.section(idReader)),
        ],
      ),
    )
    ..attachSection(
      WebworkSection(
        id: idHost,
        headline: 'Host',
        type: WebworkSectionType.spreadsheet,
        content: hostBody(),
      ),
    );
  if (reader != null) {
    document.attachSection(
      WebworkSection(
        id: idReader,
        headline: 'Reader',
        type: WebworkSectionType.spreadsheet,
        content: reader,
      ),
    );
  }
  return document;
}

WebworkSection host(WebworkDocument d) => d.sections[idHost]!;

WebworkSheet sheetOf(WebworkSection s) =>
    const WebworkSheetCodec().sheetFromSection(s);

String? formulaAt(WebworkSection s, String a1) =>
    sheetOf(s).cells[CellAddress.parse(a1)]?.formula;

Object? valueAt(WebworkSection s, String a1) =>
    formulaValueToDart(webworkSheetEngine(s).valueOf(CellAddress.parse(a1)));

void main() {
  group('WONEPRPD133 — rows', () {
    test('WONEPRPD133-1: an insert ABOVE a referenced cell keeps every formula '
        'on its cells', () {
      final document = documentWith();
      final before = {
        for (final a1 in ['B1', 'B2', 'B3', 'C1'])
          a1: valueAt(host(document), a1),
      };
      webworkRestructureSheet(host(document), WebworkSheetShift.insertRows(0));

      final h = host(document);
      expect(formulaAt(h, 'B2'), '=A2+A3');
      // `$` is a copy/fill marker: the structural edit moves it anyway, and
      // keeps the marker (D7 §2.2).
      expect(formulaAt(h, 'B3'), r'=$A$4*10');
      expect(formulaAt(h, 'B4'), '=SUM(A2:A4)');
      // A reference back into this sheet by its own id is a local one.
      expect(formulaAt(h, 'C2'), "=A3+'#$idHost'!A4");
      // A string that looks like an address is not a reference.
      expect(formulaAt(h, 'C3'), '="see A1"');
      expect(sheetOf(h).cells[CellAddress.parse('A1')], isNull);
      for (final entry in before.entries) {
        final moved = CellAddress.parse(entry.key);
        expect(
          valueAt(h, CellAddress(moved.column, moved.row + 1).encode()),
          entry.value,
          reason: '${entry.key} computes what it computed before',
        );
      }
    });

    test('WONEPRPD133-2: an insert inside a range widens it', () {
      final document = documentWith();
      webworkRestructureSheet(host(document), WebworkSheetShift.insertRows(1));
      final h = host(document);
      expect(formulaAt(h, 'B4'), '=SUM(A1:A4)');
      expect(formulaAt(h, 'B1'), '=A1+A3');
    });

    test('WONEPRPD133-3: a delete turns a reference to a deleted cell into '
        '#REF! and narrows a range through it', () {
      final document = documentWith();
      webworkRestructureSheet(host(document), WebworkSheetShift.deleteRows(1));
      final h = host(document);
      expect(formulaAt(h, 'B1'), '=A1+#REF!');
      expect(valueAt(h, 'B1'), FormulaError.ref);
      expect(formulaAt(h, 'B2'), '=SUM(A1:A2)');
      expect(valueAt(h, 'B2'), 5);
      expect(
        sheetOf(h).cells[CellAddress.parse('B3')],
        isNull,
        reason: 'row 3 moved up to row 2',
      );
      // Deleting the whole range is the only way it becomes #REF!.
      webworkRestructureSheet(h, WebworkSheetShift.deleteRows(0, count: 2));
      expect(sheetOf(h).cells, isEmpty);
    });

    test(
      'WONEPRPD133-4: row heights move with their rows and go with them',
      () {
        final document = documentWith();
        webworkRestructureSheet(
          host(document),
          WebworkSheetShift.insertRows(0),
        );
        expect(host(document).content['rows'], [
          {'key': '3', 'height': 40.0},
        ]);
        webworkRestructureSheet(
          host(document),
          WebworkSheetShift.deleteRows(2),
        );
        expect(host(document).content.containsKey('rows'), isFalse);
      },
    );
  });

  group('WONEPRPD133 — columns', () {
    test('WONEPRPD133-5: a column insert re-letters the columns, moves the '
        'widths and keeps every formula on its cells', () {
      final document = documentWith();
      final before = valueAt(host(document), 'B3');
      webworkRestructureSheet(
        host(document),
        WebworkSheetShift.insertColumns(0),
      );
      final h = host(document);
      expect(h.content['columns'], [
        {'key': 'A'},
        {'key': 'B', 'width': 80.0},
        {'key': 'C', 'width': 120.0},
        {'key': 'D'},
      ]);
      expect(formulaAt(h, 'C1'), '=B1+B2');
      expect(formulaAt(h, 'C2'), r'=$B$3*10');
      expect(formulaAt(h, 'C3'), '=SUM(B1:B3)');
      expect(valueAt(h, 'C3'), before);
    });

    test(
      'WONEPRPD133-6: a column delete drops the width and #REFs its cells',
      () {
        final document = documentWith();
        webworkRestructureSheet(
          host(document),
          WebworkSheetShift.deleteColumns(0),
        );
        final h = host(document);
        expect(h.content['columns'], [
          {'key': 'A', 'width': 120.0},
          {'key': 'B'},
        ]);
        expect(formulaAt(h, 'A1'), '=#REF!+#REF!');
        expect(formulaAt(h, 'A3'), '=SUM(#REF!)');
        expect(valueAt(h, 'A3'), FormulaError.ref);
      },
    );
  });

  group('WONEPRPD133 — the sheets that read this one', () {
    const readerBody = {
      'columns': [
        {'key': 'A'},
      ],
      'cells': {
        'A1': {'formula': "='#$idHost'!A2*2"},
        'A2': {'formula': "=SUM('#$idHost'!A1:A3)"},
        'A3': {'formula': '=A1'},
      },
    };

    test('WONEPRPD133-7: a sheet of the same document that reads this one is '
        'rewritten, and its own references are not', () {
      final document = documentWith(reader: readerBody);
      final reader = document.sections[idReader]!;
      final before = [valueAt(reader, 'A1'), valueAt(reader, 'A2')];
      webworkRestructureSheet(host(document), WebworkSheetShift.insertRows(0));
      expect(formulaAt(reader, 'A1'), "='#$idHost'!A3*2");
      expect(formulaAt(reader, 'A2'), "=SUM('#$idHost'!A2:A4)");
      expect(formulaAt(reader, 'A3'), '=A1');
      expect([valueAt(reader, 'A1'), valueAt(reader, 'A2')], before);
    });

    test('WONEPRPD133-8: the whole operation is ONE undo entry, and undo and '
        'redo move every sheet', () async {
      final document = documentWith(reader: readerBody);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      final hostBefore = Map<String, Object?>.of(host(document).content);
      final readerBefore = Map<String, Object?>.of(
        document.sections[idReader]!.content,
      );

      webworkRestructureSheet(host(document), WebworkSheetShift.insertRows(0));
      final hostAfter = Map<String, Object?>.of(host(document).content);
      expect(stack.undoCount, 1);

      await stack.undo();
      expect(host(document).content, hostBefore);
      expect(document.sections[idReader]!.content, readerBefore);
      await stack.redo();
      expect(host(document).content, hostAfter);
    });

    test('WONEPRPD133-9: a sheet in ANOTHER loaded document is rewritten, and '
        'its reversal joins the host history', () async {
      final home = documentWith();
      final elsewhere = WebworkDocument(rootId: idRoot)
        ..attachSection(
          WebworkSection(
            id: idRoot,
            headline: 'Other root',
            type: WebworkSectionType.container,
            children: [const WebworkChild(ref: WebworkRef.section(idReader))],
          ),
        )
        ..attachSection(
          WebworkSection(
            id: idReader,
            headline: 'Reader',
            type: WebworkSectionType.spreadsheet,
            content: {
              'columns': [
                {'key': 'A'},
              ],
              'cells': {
                'A1': {'formula': "='../home.webwork#$idHost'!A3+1"},
              },
            },
          ),
        );
      final homeStack = WebworkUndoStack(home);
      final otherStack = WebworkUndoStack(elsewhere);
      addTearDown(homeStack.dispose);
      addTearDown(otherStack.dispose);
      final reader = elsewhere.sections[idReader]!;

      final shift = WebworkSheetShift.insertRows(0);
      await homeStack.group(shift.label, () async {
        webworkRestructureSheet(host(home), shift);
        for (final (document, inverse) in webworkRewriteForeignSheetReferences(
          idHost,
          shift,
          [home, elsewhere],
        )) {
          homeStack.recordForeign(document, inverse);
        }
      });

      expect(formulaAt(reader, 'A1'), "='../home.webwork#$idHost'!A4+1");
      expect(homeStack.undoCount, 1);
      expect(
        otherStack.undoCount,
        0,
        reason: 'the gesture is the home document\'s, not the reader\'s',
      );
      await homeStack.undo();
      expect(formulaAt(reader, 'A1'), "='../home.webwork#$idHost'!A3+1");
      expect(formulaAt(host(home), 'B1'), '=A1+A2');
    });
  });

  group('WONEPRPD133 — annotation anchors (D7 §7)', () {
    final t0 = DateTime.utc(2026, 9, 30, 12);

    Future<WebworkSidecarAnnotationStore> storeWith() async {
      final store = WebworkSidecarAnnotationStore(
        medium: TomMemoryBundleMedium(),
        scope: const WebworkAnnotationScope('/folder'),
      );
      await store.load();
      await store.addComment(
        idHost,
        WebworkComment(
          id: 'c-a2',
          created: t0,
          author: 'ana',
          blockId: 'A2',
          body: 'x',
        ),
      );
      await store.addComment(
        idHost,
        WebworkComment(
          id: 'c-a1',
          created: t0,
          author: 'ana',
          blockId: 'A1',
          body: 'y',
        ),
      );
      await store.addComment(
        idHost,
        WebworkComment(
          id: 'c-sec',
          created: t0,
          author: 'ana',
          body: 'section-level',
        ),
      );
      await store.addTodo(
        idHost,
        WebworkAnnotatedTodo(
          todo: TomTodo(id: 't-a3', title: 'check'),
          envelope: WebworkAnnotationEnvelope(
            created: t0,
            author: 'ana',
            blockId: 'A3',
          ),
        ),
      );
      return store;
    }

    String? anchorOf(WebworkAnnotationStore store, String id) {
      final a = store.annotationsFor(idHost);
      for (final c in a.comments) {
        if (c.id == id) return c.blockId;
      }
      for (final t in a.todos) {
        if (t.id == id) return t.envelope.blockId;
      }
      throw StateError('no annotation $id');
    }

    test('WONEPRPD133-10: anchors move with their cells; one on a deleted cell '
        'becomes section-level and is kept', () async {
      final store = await storeWith();
      addTearDown(store.dispose);
      final edits = await webworkReanchorSheetAnnotations(
        store,
        idHost,
        WebworkSheetShift.deleteRows(0),
        author: 'bo',
        now: t0.add(const Duration(hours: 1)),
      );
      expect(anchorOf(store, 'c-a2'), 'A1');
      expect(anchorOf(store, 'c-a1'), isNull, reason: 'degrade, never delete');
      expect(anchorOf(store, 't-a3'), 'A2');
      expect(anchorOf(store, 'c-sec'), isNull);
      expect(edits, hasLength(3), reason: 'the section-level one did not move');
    });

    test('WONEPRPD133-11: the cells, the formulas and the anchors are one '
        'history entry, and undo puts the anchors back', () async {
      final document = documentWith();
      final store = await storeWith();
      addTearDown(store.dispose);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      final shift = WebworkSheetShift.insertRows(0);

      await stack.group(shift.label, () async {
        webworkRestructureSheet(host(document), shift);
        final edits = await webworkReanchorSheetAnnotations(
          store,
          idHost,
          shift,
          author: 'bo',
          now: t0.add(const Duration(hours: 1)),
        );
        edits.forEach(stack.recordAnnotation);
      });
      expect(stack.undoCount, 1);
      expect(anchorOf(store, 'c-a2'), 'A3');
      expect(formulaAt(host(document), 'B2'), '=A2+A3');

      await stack.undo();
      expect(anchorOf(store, 'c-a2'), 'A2');
      expect(anchorOf(store, 't-a3'), 'A3');
      expect(formulaAt(host(document), 'B1'), '=A1+A2');
    });

    test(
      'WONEPRPD133-12: an anchor that is not an A1 address is left alone',
      () {
        final shift = WebworkSheetShift.insertRows(0);
        expect(shift.moveAnchor('b7'), 'b7');
        expect(shift.moveAnchor('A1'), 'A2');
      },
    );
  });

  group('WONEPRPD133 — the D32 §2.4 script view', () {
    test('WONEPRPD133-13: SheetView.insertRow performs the whole rewrite as '
        'one command, and the owner learns what moved', () {
      const readerBody = {
        'columns': [
          {'key': 'A'},
        ],
        'cells': {
          'A1': {'formula': "='#$idHost'!A1"},
        },
      };
      final document = documentWith(reader: readerBody);
      final sink = WebworkLocalDomSink(document);
      final dom = WebworkDom(document, sink);
      final view = dom.currentDocument.require(idHost).view as WebworkSheetContentView;

      view.insertRow(0);
      view.deleteColumn(2);

      expect(sink.mutationCount, 2);
      expect(sink.sheetShifts, [
        WebworkSheetShiftRecord(idHost, WebworkSheetShift.insertRows(0)),
        WebworkSheetShiftRecord(idHost, WebworkSheetShift.deleteColumns(2)),
      ]);
      expect(formulaAt(host(document), 'B2'), '=A2+A3');
      expect(formulaAt(document.sections[idReader]!, 'A1'), "='#$idHost'!A2");
      expect(view.columnCount, 2);
    });

    test(
      'WONEPRPD133-14: the command refuses a section that is not a sheet',
      () {
        final document = documentWith();
        final sink = WebworkLocalDomSink(document);
        final dom = WebworkDom(document, sink);
        expect(
          () => dom.currentDocument
              .require(idRoot)
              .applySheetShift(WebworkSheetShift.insertRows(0)),
          throwsStateError,
        );
      },
    );
  });

  group('WONEPRPD133 — the #REF! literal (D7 §2.2)', () {
    test('WONEPRPD133-15: parses, prints and evaluates as the error', () {
      final node = FormulaParser.parse('=#REF!+1');
      expect(formulaSource(node), '=#REF!+1');
      expect(
        FormulaEvaluator(FormulaEvaluationContext(
          currentSheet: FormulaLookupSheet((_) => FormulaBlank.instance),
          sheet: (_) => const FormulaUnresolvedSheet(),
        )).evaluate(node),
        FormulaError.ref,
      );
      expect(() => FormulaParser.parse('=#NOPE!'), throwsFormatException);
    });
  });
}
