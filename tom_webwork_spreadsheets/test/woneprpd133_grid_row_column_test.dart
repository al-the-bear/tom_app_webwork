/// woneprpd133 — the C2 editor's row and column commands (D7 §5.3, §6).
///
/// The rewrite itself is tested in core. What is tested here is the editor's
/// half: the commands are the cell's context menu, a read-only grid offers
/// none, the grid hands the operation to the shell when there is one, and it
/// shows a body something else rewrote instead of writing its stale copy back.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idSheet = '44444444-1330-4444-8444-444444444444';

WebworkSection sheetSection() {
  final section = WebworkSection(
    id: idSheet,
    type: WebworkSectionType.spreadsheet,
    headline: 'Budget',
    created: DateTime.utc(2026),
    modified: DateTime.utc(2026),
    content: {
      'columns': [
        {'key': 'A'},
        {'key': 'B'},
      ],
      'cells': {
        'A1': {'value': 42},
        'A2': {'value': 8},
        'B2': {'formula': '=A1+A2'},
      },
    },
  );
  WebworkDocument(rootId: idSheet).attachSection(section);
  return section;
}

String? formulaAt(WebworkSection s, String a1) => const WebworkSheetCodec()
    .sheetFromSection(s)
    .cells[CellAddress.parse(a1)]
    ?.formula;

WebworkRenderScope scopeFor(
  WebworkSection section, {
  Future<void> Function(WebworkSection, WebworkSheetShift)? restructure,
}) => WebworkRenderScope(
  document: section.document!,
  registry: WebworkContentViewRegistry(),
  resolver: (_) => null,
  restructureSheet: restructure,
);

Future<WebworkSheetGridState> pumpGrid(
  WidgetTester tester,
  WebworkSection section, {
  bool readOnly = false,
  Future<void> Function(WebworkSection, WebworkSheetShift)? restructure,
  VoidCallback? onChanged,
  GlobalKey<WebworkSheetGridState>? key,
}) async {
  key ??= GlobalKey<WebworkSheetGridState>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: WebworkSheetGrid(
          key: key,
          section: section,
          rowCount: 3,
          readOnly: readOnly,
          onChanged: onChanged,
          scope: scopeFor(section, restructure: restructure),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key.currentState!;
}

Future<void> rightClickCell(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).first, buttons: kSecondaryButton);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'WONEPRPD133-G1: the commands follow D7 §5.3 and act at the cell',
    (tester) async {
      expect(
        [
          for (final action in webworkActionsIn(WebworkActionGroup.sheet))
            webworkSheetActionLabel(action, CellAddress.parse('B3')),
        ],
        [
          'Insert row above',
          'Insert row below',
          'Delete row 3',
          'Insert column left',
          'Insert column right',
          'Delete column B',
        ],
      );
      expect(
        [
          for (final action in webworkActionsIn(WebworkActionGroup.sheet))
            webworkSheetShiftFor(action.id, CellAddress.parse('B3')),
        ],
        [
          WebworkSheetShift.insertRows(2),
          WebworkSheetShift.insertRows(3),
          WebworkSheetShift.deleteRows(2),
          WebworkSheetShift.insertColumns(1),
          WebworkSheetShift.insertColumns(2),
          WebworkSheetShift.deleteColumns(1),
        ],
      );
    },
  );

  testWidgets(
    'WONEPRPD133-G2: a right-click opens the commands, and inserting a row '
    'above a referenced cell keeps the formula on it',
    (tester) async {
      final section = sheetSection();
      var changed = 0;
      await pumpGrid(tester, section, onChanged: () => changed++);

      await rightClickCell(tester, '42');
      expect(find.text('Insert row above'), findsOneWidget);
      await tester.tap(find.text('Insert row above'));
      await tester.pumpAndSettle();

      expect(formulaAt(section, 'B3'), '=A2+A3');
      expect(changed, 1);
      // The grid shows the rewritten body: the value is where the cell went.
      expect(find.text('42'), findsOneWidget);
      expect(find.text('50'), findsOneWidget);
    },
  );

  testWidgets('WONEPRPD133-G3: with a shell, the shell performs it', (
    tester,
  ) async {
    final section = sheetSection();
    final calls = <WebworkSheetShift>[];
    await pumpGrid(
      tester,
      section,
      restructure: (s, shift) async {
        calls.add(shift);
        webworkRestructureSheet(s, shift);
      },
    );
    await rightClickCell(tester, '42');
    await tester.tap(find.text('Delete column A'));
    await tester.pumpAndSettle();
    expect(calls, [WebworkSheetShift.deleteColumns(0)]);
    expect(formulaAt(section, 'A2'), '=#REF!+#REF!');
  });

  testWidgets('WONEPRPD133-G4: a read-only grid offers no commands', (
    tester,
  ) async {
    final section = sheetSection();
    await pumpGrid(tester, section, readOnly: true);
    await rightClickCell(tester, '42');
    expect(find.text('Insert row above'), findsNothing);
  });

  testWidgets(
    'WONEPRPD133-G5: a body rewritten elsewhere is shown, not overwritten',
    (tester) async {
      final section = sheetSection();
      final key = GlobalKey<WebworkSheetGridState>();
      final state = await pumpGrid(tester, section, key: key);
      webworkRestructureSheet(section, WebworkSheetShift.insertRows(0));
      // The shell repaints on the §8.2 event; a new widget over the same
      // section, in the same place, is what that repaint delivers.
      expect(await pumpGrid(tester, section, key: key), same(state));
      expect(find.text('50'), findsOneWidget);

      // A cell edit now writes over the rewritten body, not the stale copy.
      state.applyRawEdit(CellAddress.parse('C1'), '=B3');
      expect(formulaAt(section, 'B3'), '=A2+A3');
      expect(formulaAt(section, 'C1'), '=B3');
    },
  );
}
