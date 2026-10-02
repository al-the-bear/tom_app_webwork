/// swb3 — SP-SHEET validation experiment (strategy §2.3 C2, §5.3, §9 item 3).
///
/// Confirms the "PlutoGrid + formula engine + section-in-cell" trial decision:
///
/// 1. Excel-style formula evaluation (`=A1*2`) via a Dart expression
///    evaluator with cell-reference dependency tracking and recalculation
///    on edit;
/// 2. a cell holding an embedded section (`$ref`) renders that section in
///    place via a custom cell renderer — realized at the Webwork layer,
///    where the per-cell kind takes precedence over any column-wide default;
/// 3. each cell is exactly one of value / formula / embedded-section per
///    the §5.3 format;
/// 4. round-trip through the §5.3 YAML body preserves values, formulas,
///    and refs (deterministic, byte-identical re-encode).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';

// Fixed UUIDs so refs are deterministic.
const idSheet = '44444444-4444-4444-8444-444444444444';
const idTodo = '55555555-5555-4555-8555-555555555555';
const idText = '66666666-6666-4666-8666-666666666666';

final fixedCreated = DateTime.utc(2026, 7, 20, 10);

/// The §5.3 spreadsheet section used across the suite: values, formulas
/// (chained), and two section-in-cell refs in the same column as a plain
/// value (per-cell precedence evidence) — **owned by a document**.
///
/// Ownership is load-bearing: since woneprpb27 a cell edit is a D2 §2.3
/// `updateContent` on the owning document, so an orphan section would not be
/// editable at all and the §7 inverse the grid reports would have nothing to
/// replay against. For the same reason [cells] exists rather than a test poking
/// the body afterwards: `content` is unmodifiable, so a variant sheet is a
/// *different fixture*, not an edited one.
WebworkSection sheetSection({Map<String, Object?> cells = const {}}) {
  final section = WebworkSection(
    id: idSheet,
    type: WebworkSectionType.spreadsheet,
    headline: 'Budget',
    created: fixedCreated,
    modified: fixedCreated,
    content: {
      'columns': [
        {'key': 'A', 'width': 120.0},
        {'key': 'B'},
        {'key': 'C'},
      ],
      'cells': {
        'A1': {'value': 42},
        'B1': {'formula': '=A1*2'},
        'C1': {'formula': '=B1+1'},
        'A2': {r'$ref': '#$idTodo'},
        'B2': {'value': 'label'},
        'B3': {r'$ref': '#$idText'},
        'A3': {'value': 8},
        'C3': {'formula': '=SUM(A1:A3)'},
        ...cells,
      },
    },
    children: [
      WebworkChild(ref: WebworkRef.parse('#$idTodo'), embedded: true),
      WebworkChild(ref: WebworkRef.parse('#$idText'), embedded: true),
    ],
  );
  WebworkDocument(rootId: idSheet).attachSection(section);
  return section;
}

/// Non-text section embedded in cell A2.
WebworkSection todoSection() => WebworkSection(
      id: idTodo,
      type: WebworkSectionType.todo,
      headline: 'Sheet Todos',
      created: fixedCreated,
      modified: fixedCreated,
      content: {
        'items': [
          {'id': 't1', 'title': 'Check numbers', 'status': 'not-started'},
          {'id': 't2', 'title': 'File report', 'status': 'completed'},
        ],
      },
    );

/// Text section embedded in cell B3.
WebworkSection textSection() => WebworkSection(
      id: idText,
      type: WebworkSectionType.text,
      headline: 'Cell Note',
      created: fixedCreated,
      modified: fixedCreated,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Numbers reviewed quarterly.'},
              ],
            },
          },
        ],
      },
    );

/// A scope whose registry carries stub bodies for the two types these tests
/// embed.
///
/// Stubs rather than the real editors, and that is the point rather than a
/// shortcut: seam ARC5-CT forbids one content-type package depending on
/// another, so `tom_webwork_spreadsheets` cannot reach the C3 checklist or the
/// D6 text body even in a test. What a cell owes is that it draws the
/// referenced section **through the one registry**; what that body looks like
/// is the composition root's answer, asserted where the root is
/// (`tom_webwork_app/test/content_views_test.dart`).
WebworkRenderScope testScope(WebworkSectionResolver resolver) =>
    WebworkRenderScope(
      document: WebworkDocument(rootId: 'sheet-host'),
      registry: WebworkContentViewRegistry()
        ..register(
          WebworkSectionType.todo,
          (context, data) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in const WebworkTodoCodec()
                  .listFromContent(data.section.content)
                  .items)
                Text(item.title),
            ],
          ),
        )
        ..register(
          WebworkSectionType.text,
          (context, data) => Text(
            ((data.section.content['blocks'] as List?) ?? const [])
                .cast<Map>()
                .map((b) => (((b['data'] as Map?) ?? const {})['delta']
                        as List?)
                    ?.cast<Map>()
                    .map((op) => op['insert']?.toString() ?? '')
                    .join())
                .join('\n'),
          ),
        ),
      resolver: resolver,
    );

WebworkSection? testResolver(WebworkRef ref) => switch (ref.sectionId) {
      idTodo => todoSection(),
      idText => textSection(),
      _ => null,
    };

CellAddress addr(String a) => CellAddress.parse(a);

void main() {
  const codec = WebworkSheetCodec();

  group('SHEET-1 formula evaluation + dependency tracking (assertion 1)', () {
    test('SHEET-1.1: =A1*2 evaluates against the referenced cell', () {
      final engine = SheetEngine(codec.sheetFromSection(sheetSection()));
      expect(formulaValueToDart(engine.valueOf(addr('A1'))), 42);
      expect(formulaValueToDart(engine.valueOf(addr('B1'))), 84);
    });

    test('SHEET-1.2: chained formulas evaluate through dependencies', () {
      final engine = SheetEngine(codec.sheetFromSection(sheetSection()));
      expect(formulaValueToDart(engine.valueOf(addr('C1'))), 85); // =B1+1 over =A1*2
      expect(formulaValueToDart(engine.valueOf(addr('C3'))), 50); // =SUM(A1:A3): 42 + 8
    });

    test('SHEET-1.3: edit recalculates exactly the transitive dependents', () {
      final engine = SheetEngine(codec.sheetFromSection(sheetSection()));
      engine.setValue(addr('A1'), 10);
      expect(formulaValueToDart(engine.valueOf(addr('B1'))), 20);
      expect(formulaValueToDart(engine.valueOf(addr('C1'))), 21);
      expect(formulaValueToDart(engine.valueOf(addr('C3'))), 18); // range dependency 10 + 8
      // Dependency-tracking evidence: edited cell + its transitive
      // dependents, nothing else.
      expect(
        engine.lastRecalculated.toSet(),
        {addr('A1'), addr('B1'), addr('C1'), addr('C3')},
      );
    });

    test('SHEET-1.4: dependentsOf reports transitive formula dependents', () {
      final engine = SheetEngine(codec.sheetFromSection(sheetSection()));
      expect(
        engine.dependentsOf(addr('A1')),
        {addr('B1'), addr('C1'), addr('C3')},
      );
      expect(engine.dependentsOf(addr('B2')), isEmpty);
    });

    test('SHEET-1.5: raw edits distinguish formula, number, and text', () {
      final engine = SheetEngine(codec.sheetFromSection(sheetSection()));
      engine.setRaw(addr('B2'), '=A1+1');
      expect(formulaValueToDart(engine.valueOf(addr('B2'))), 43);
      engine.setRaw(addr('B2'), '7');
      expect(formulaValueToDart(engine.valueOf(addr('B2'))), 7);
      engine.setRaw(addr('B2'), 'plain');
      expect(formulaValueToDart(engine.valueOf(addr('B2'))), 'plain');
    });

    test('SHEET-1.6: Excel operators and functions', () {
      final engine = SheetEngine(WebworkSheet(
        columns: const [WebworkSheetColumn(key: 'A')],
        cells: {addr('A1'): WebworkSheetCell.value(5)},
      ));
      engine.setFormula(addr('A2'), '=IF(A1>3, "big", "small")');
      expect(formulaValueToDart(engine.valueOf(addr('A2'))), 'big');
      engine.setFormula(addr('A3'), '="v=" & A1 * 2');
      expect(formulaValueToDart(engine.valueOf(addr('A3'))), 'v=10');
      engine.setFormula(addr('A4'), '=2^10');
      expect(formulaValueToDart(engine.valueOf(addr('A4'))), 1024);
      engine.setFormula(addr('A5'), '=ROUND(3.14159, 2)');
      expect(formulaValueToDart(engine.valueOf(addr('A5'))), 3.14);
    });

    test('SHEET-1.7: errors — #DIV/0!, #NAME?, #CYCLE! — and propagation',
        () {
      final engine = SheetEngine(WebworkSheet(
        columns: const [WebworkSheetColumn(key: 'A')],
      ));
      engine.setFormula(addr('A1'), '=1/0');
      expect(formulaValueToDart(engine.valueOf(addr('A1'))), FormulaError.div0);
      engine.setFormula(addr('A2'), '=A1+1'); // error propagates
      expect(formulaValueToDart(engine.valueOf(addr('A2'))), FormulaError.div0);
      engine.setFormula(addr('A3'), '=NOSUCHFN(1)');
      expect(formulaValueToDart(engine.valueOf(addr('A3'))), FormulaError.name);
      engine.setFormula(addr('B1'), '=B2+1');
      engine.setFormula(addr('B2'), '=B1+1');
      expect(formulaValueToDart(engine.valueOf(addr('B1'))), FormulaError.cycle);
      expect(formulaValueToDart(engine.valueOf(addr('B2'))), FormulaError.cycle);
      // Breaking the cycle recovers both cells.
      engine.setValue(addr('B2'), 1);
      expect(formulaValueToDart(engine.valueOf(addr('B1'))), 2);
    });

    test('SHEET-1.8: a formula referencing a section cell sees #VALUE!', () {
      final engine = SheetEngine(codec.sheetFromSection(sheetSection()));
      engine.setFormula(addr('C2'), '=A2+1'); // A2 holds a $ref
      expect(formulaValueToDart(engine.valueOf(addr('C2'))), FormulaError.value);
    });
  });

  group('SHEET-2 section-in-cell rendering via cell renderer (assertion 2)',
      () {
    Future<WebworkSheetGridState> pumpGrid(WidgetTester tester,
        {required WebworkSection section}) async {
      final key = GlobalKey<WebworkSheetGridState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WebworkSheetGrid(
              key: key,
              section: section,
              scope: testScope(testResolver),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return key.currentState!;
    }

    testWidgets(
        'SHEET-2.1: a \$ref cell renders the referenced todo section in '
        'place, through the one registry (not raw text)', (tester) async {
      await pumpGrid(tester, section: sheetSection());
      // The embedded todo section renders through Webwork's own renderer:
      // headline + items appear inside the grid.
      expect(find.text('Sheet Todos'), findsOneWidget);
      expect(find.text('Check numbers'), findsOneWidget);
      expect(find.text('File report'), findsOneWidget);
      expect(find.byType(WebworkSectionView), findsWidgets);
      // The raw ref string is never shown.
      expect(find.textContaining(idTodo), findsNothing);
    });

    testWidgets(
        'SHEET-2.2: a text section embeds in a cell too, and cells of the '
        'same column render per-cell (value vs section vs formula)',
        (tester) async {
      await pumpGrid(tester, section: sheetSection());
      // Column B holds a formula (B1), a value (B2), and a section (B3):
      // the per-cell kind decides the rendering — the Webwork-layer
      // realization of "cell renderer takes precedence over column
      // renderer".
      expect(find.text('84'), findsOneWidget); // B1 computed, not "=A1*2"
      expect(find.text('=A1*2'), findsNothing);
      expect(find.text('label'), findsOneWidget); // B2 literal
      expect(find.text('Cell Note'), findsOneWidget); // B3 section headline
      expect(
        find.text('Numbers reviewed quarterly.'),
        findsOneWidget,
      ); // B3 section body
    });

    testWidgets('SHEET-2.3: an unresolvable \$ref shows a placeholder',
        (tester) async {
      final section = sheetSection(cells: {
        'A2': {r'$ref': '#99999999-9999-4999-8999-999999999999'},
      });
      await pumpGrid(tester, section: section);
      expect(find.textContaining('unresolved reference'), findsOneWidget);
    });

    testWidgets(
        'SHEET-2.4: an edit recalculates dependents and rewrites the '
        'section content', (tester) async {
      final section = sheetSection();
      var changes = 0;
      // The grid hands no inverse out (woneprpc8); the document's recorder is
      // where its §2.3 write lands, so that is where the undo is checked.
      final stack = WebworkUndoStack(section.document!);
      addTearDown(stack.dispose);
      final key = GlobalKey<WebworkSheetGridState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WebworkSheetGrid(
              key: key,
              section: section,
              scope: testScope(testResolver),
              onChanged: () => changes++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('84'), findsOneWidget);

      key.currentState!.applyRawEdit(addr('A1'), '10');
      await tester.pumpAndSettle();

      // Recalculated formula results are what the grid shows.
      expect(find.text('20'), findsOneWidget); // B1 = =A1*2
      expect(find.text('21'), findsOneWidget); // C1 = =B1+1
      expect(find.text('84'), findsNothing);
      // The §5.3 body was rewritten: new value, formulas + refs intact. Since
      // woneprpb27 the body the grid wrote *is* the section's body — the write
      // went through the D2 §2.3 mutation API rather than out through a
      // content callback the host had to plumb back in.
      final cells = section.content['cells'] as Map<String, Object?>;
      expect((cells['A1'] as Map)['value'], 10);
      expect((cells['B1'] as Map)['formula'], '=A1*2');
      expect((cells['A2'] as Map)[r'$ref'], '#$idTodo');
      // …and it reported both halves of that write: one §7 entry on the undo
      // stack, one change notification for the host.
      expect(changes, 1);
      expect(stack.undoCount, 1);
      await stack.undo();
      expect(
          ((section.content['cells'] as Map)['A1'] as Map)['value'], 42);

      // WONEPRPC99-2: and forward again. A cell edit that cannot be redone is
      // an escape hatch rather than history, and the recalculated dependents
      // have to come back with it — restoring A1 alone would leave B1 and C1
      // reading from a value that is no longer there.
      expect(stack.redoCount, 1);
      await stack.redo();
      final redone = section.content['cells'] as Map<String, Object?>;
      expect((redone['A1'] as Map)['value'], 10);
      expect((redone['B1'] as Map)['formula'], '=A1*2');
      await tester.pumpAndSettle();
      expect(find.text('20'), findsOneWidget,
          reason: 'the grid shows the redone recalculation, not the stored '
              'formula text');
    });
  });

  group('SHEET-3 exactly one of value / formula / \$ref (assertion 3)', () {
    test('SHEET-3.1: each single-key cell form parses to its kind', () {
      expect(
        WebworkSheetCell.fromMap('A1', {'value': 42}).kind,
        WebworkSheetCellKind.value,
      );
      expect(
        WebworkSheetCell.fromMap('A1', {'formula': '=A1*2'}).kind,
        WebworkSheetCellKind.formula,
      );
      expect(
        WebworkSheetCell.fromMap('A1', {r'$ref': '#$idTodo'}).kind,
        WebworkSheetCellKind.section,
      );
    });

    test('SHEET-3.2: a cell holding two of the three keys is rejected', () {
      expect(
        () => WebworkSheetCell.fromMap(
            'A1', {'value': 1, 'formula': '=A1'}),
        throwsFormatException,
      );
      expect(
        () => WebworkSheetCell.fromMap(
            'A1', {'value': 1, r'$ref': '#$idTodo'}),
        throwsFormatException,
      );
      expect(
        () => WebworkSheetCell.fromMap(
            'A1', {'formula': '=A1', r'$ref': '#$idTodo'}),
        throwsFormatException,
      );
    });

    test('SHEET-3.3: a cell holding none of the three keys is rejected', () {
      expect(
        () => WebworkSheetCell.fromMap('A1', {'other': 1}),
        throwsFormatException,
      );
    });

    test('SHEET-3.4: a formula cell must carry the leading "="', () {
      expect(() => WebworkSheetCell.formula('A1*2'), throwsFormatException);
    });
  });

  group('SHEET-4 §5.3 YAML round-trip (assertion 4)', () {
    test(
        'SHEET-4.1: section YAML → sheet → content preserves values, '
        'formulas, and refs', () {
      const sectionCodec = WebworkSectionCodec();
      final original = sheetSection();
      final yamlText = sectionCodec.encode(original);

      final reloaded = sectionCodec.decode(yamlText);
      final sheet = codec.sheetFromSection(reloaded);

      expect(sheet.cells[addr('A1')]!.value, 42);
      expect(sheet.cells[addr('B1')]!.formula, '=A1*2');
      expect(sheet.cells[addr('A2')]!.ref, WebworkRef.parse('#$idTodo'));
      expect(sheet.cells[addr('B3')]!.ref, WebworkRef.parse('#$idText'));
      expect(sheet.columns.first.width, 120.0);

      // Content emitted from the reloaded sheet is structurally identical
      // to the §5.3 body it came from.
      expect(
        webworkDeepEquals(codec.contentFromSheet(sheet), original.content),
        isTrue,
      );
    });

    test('SHEET-4.2: emission is deterministic — byte-identical re-encode',
        () {
      const sectionCodec = WebworkSectionCodec();
      final section = sheetSection();
      // Normalize once through the sheet codec (cells sorted
      // column-then-row); every save goes through this path.
      codec.storeSheetInSection(section, codec.sheetFromSection(section));
      final first = sectionCodec.encode(section);

      // Reload and re-store through the sheet model: same bytes.
      final sheet = codec.sheetFromSection(sectionCodec.decode(first));
      codec.storeSheetInSection(section, sheet);
      final second = sectionCodec.encode(section);
      expect(second, first);
    });

    test(
        'SHEET-4.3: an engine edit round-trips — edited value persists, '
        'untouched formulas and refs survive verbatim', () {
      const sectionCodec = WebworkSectionCodec();
      final section = sheetSection();
      final sheet = codec.sheetFromSection(section);
      SheetEngine(sheet).setValue(addr('A1'), 10);
      codec.storeSheetInSection(section, sheet);

      final reloaded = sectionCodec.decode(sectionCodec.encode(section));
      final sheet2 = codec.sheetFromSection(reloaded);
      final engine2 = SheetEngine(sheet2);
      expect(sheet2.cells[addr('A1')]!.value, 10);
      expect(sheet2.cells[addr('B1')]!.formula, '=A1*2');
      expect(sheet2.cells[addr('A2')]!.ref, WebworkRef.parse('#$idTodo'));
      expect(formulaValueToDart(engine2.valueOf(addr('B1'))), 20); // recomputed after reload
    });
  });
}
