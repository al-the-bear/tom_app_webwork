/// wonetestb7 — a new spreadsheet section starts with a grid to type into
/// (D7 §5.1): columns A–J and rows 1–30 at least, one empty row and column
/// past the content, none of them written to the body until a cell lands in
/// them.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'b7000000-0000-4000-8000-000000000001';
const idSheet = 'b7000000-0000-4000-8000-000000000002';

const codec = WebworkSheetCodec();

class Rig {
  Rig(this.document, this.key)
      : sheet = document.sections[idSheet]!,
        history = WebworkUndoStack(document);

  final WebworkDocument document;
  final WebworkSection sheet;
  final WebworkUndoStack history;
  final GlobalKey<WebworkSheetGridState> key;

  WebworkSheetGridState get state => key.currentState!;
}

Future<Rig> pumpEmpty(WidgetTester tester,
    {Map<String, Object?> content = const {}, bool readOnly = false}) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final document = WebworkDocument(rootId: idRoot)
    ..attachSection(WebworkSection(
        id: idRoot, headline: 'Root', type: WebworkSectionType.container))
    ..attachSection(WebworkSection(
      id: idSheet,
      headline: 'Budget',
      type: WebworkSectionType.spreadsheet,
      content: content,
    ))
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idSheet));
  final rig = Rig(document, GlobalKey<WebworkSheetGridState>());
  addTearDown(rig.history.dispose);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: WebworkSheetGrid(
        key: rig.key,
        section: rig.sheet,
        scope: WebworkRenderScope.over(
          document,
          registry: WebworkContentViewRegistry(),
        ),
        readOnly: readOnly,
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return rig;
}

Future<void> select(WidgetTester tester, Rig rig, String a1) async {
  final address = CellAddress.parse(a1);
  final manager = rig.state.stateManager!;
  manager.setCurrentCell(
    manager.rows[address.row - 1]
        .cells[CellAddress.lettersFromColumnIndex(address.column)],
    address.row - 1,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONETESTB7-E1: an empty sheet shows columns A–J and rows 1–30, '
      'and writes none of them [1013]', (tester) async {
    final rig = await pumpEmpty(tester);
    final manager = rig.state.stateManager!;
    // The row-number column, then A to J.
    expect(manager.refColumns.map((c) => c.title).skip(1),
        ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J']);
    expect(manager.refRows, hasLength(30));
    expect(rig.sheet.content, isEmpty,
        reason: 'showing columns is not writing them');
    expect(rig.history.undoCount, 0);
  });

  testWidgets('WONETESTB7-E2: typing into C5 of a new sheet writes the cell '
      'and declares A–C, as one undo entry [1013]', (tester) async {
    final rig = await pumpEmpty(tester);
    await select(tester, rig, 'C5');
    await tester.enterText(
        find.byKey(const Key('webwork-formula-bar')), 'hello');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final sheet = codec.sheetFromSection(rig.sheet);
    expect(sheet.cells[CellAddress.parse('C5')]!.value, 'hello');
    expect(sheet.columns.map((c) => c.key), ['A', 'B', 'C']);
    expect(rig.history.undoCount, 1);

    await rig.history.undo();
    expect(codec.sheetFromSection(rig.sheet).cells, isEmpty);
  });

  testWidgets('WONETESTB7-E3: the grid grows with the content — one empty '
      'column and row past it [1013]', (tester) async {
    final rig = await pumpEmpty(tester, content: {
      'columns': [
        for (var c = 0; c < 12; c++)
          {'key': CellAddress.lettersFromColumnIndex(c)},
      ],
      'cells': {
        'L40': {'value': 1},
      },
    });
    final manager = rig.state.stateManager!;
    expect(manager.refColumns.last.title, 'M');
    expect(manager.refRows, hasLength(41));
  });

  testWidgets('WONETESTB7-E4: the row and column commands are offered on an '
      'empty sheet [1013]', (tester) async {
    final rig = await pumpEmpty(tester);
    final ids =
        rig.state.commandsAt(CellAddress.parse('B2')).map((c) => c.id).toSet();
    for (final id in webworkActionsIn(WebworkActionGroup.sheet).map((a) => a.id)) {
      expect(ids, contains(id));
    }
  });

  testWidgets('WONETESTB7-E5: a read-only view of an empty sheet shows only '
      'what it has [1013]', (tester) async {
    final rig = await pumpEmpty(tester, readOnly: true, content: {
      'columns': [
        {'key': 'A'},
      ],
      'cells': {
        'A2': {'value': 'x'},
      },
    });
    final manager = rig.state.stateManager!;
    expect(manager.refColumns.map((c) => c.title).skip(1), ['A']);
    expect(manager.refRows, hasLength(2));
  });

  test('WONETESTB7-E6: inserting a column at or past the end of the declared '
      'ones declares nothing — there is nothing to shift [1013]', () {
    final sheet = WebworkSheet(columns: [const WebworkSheetColumn(key: 'A')]);
    expect(
        WebworkSheetShift.insertColumns(4).applyTo(sheet).columns.map((c) => c.key),
        ['A']);
    expect(
        WebworkSheetShift.insertColumns(1).applyTo(sheet).columns.map((c) => c.key),
        ['A']);
    expect(
        WebworkSheetShift.insertColumns(0).applyTo(sheet).columns.map((c) => c.key),
        ['A', 'B'],
        reason: 'before a declared column it shifts that column right');
  });
}
