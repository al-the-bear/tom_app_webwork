/// woneprpc67 — the grid reports its selected cell as a D2 §4.1 block anchor.
///
/// The id is the cell's **A1 reference**, because that is what
/// `webworkSectionPlainText` resolves against `content.cells`. A row index, a
/// PlutoGrid row key or the rendered display value would all name nothing, and
/// naming nothing is silent: the annotation is written, looks anchored, and
/// quotes as the empty string.
///
/// The case worth its own test is the **empty cell** (C67-18). A grid shows
/// rows and columns whether or not anything is stored there, so a selection is
/// routinely on a cell the body does not contain. Forwarding its reference
/// would be the same silent anchor by a different route.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idSheet = '44444444-6767-4444-8444-444444444444';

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
        'B1': {'formula': '=A1*2'},
      },
    },
  );
  WebworkDocument(rootId: idSheet).attachSection(section);
  return section;
}

void main() {
  group('woneprpc67 the grid reports its selected cell', () {
    late List<String?> reports;
    late WebworkSection section;

    Future<WebworkSheetGridState> pumpGrid(WidgetTester tester) async {
      reports = <String?>[];
      section = sheetSection();
      final key = GlobalKey<WebworkSheetGridState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WebworkSheetGrid(
              key: key,
              section: section,
              // 4 rows, so there are cells below the stored ones to select.
              rowCount: 4,
              scope: WebworkRenderScope(
                document: WebworkDocument(rootId: idSheet),
                registry: WebworkContentViewRegistry(),
                resolver: (_) => null,
              ),
              onBlockSelected: reports.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return key.currentState!;
    }

    void select(WebworkSheetGridState state, String column, int row) {
      final manager = state.stateManager!;
      manager.setCurrentCell(
        manager.rows[row - 1].cells[column],
        row - 1,
        notify: true,
      );
    }

    testWidgets('C67-16: a populated cell is reported, and it quotes [0921]', (
      tester,
    ) async {
      final state = await pumpGrid(tester);
      select(state, 'A', 1);
      await tester.pump();

      expect(reports.last, 'A1');
      expect(
        webworkSectionPlainText(section, blockId: reports.last!),
        '42',
        reason:
            'the id has to be the one the projection resolves, or the '
            'annotation quotes nothing',
      );
    });

    testWidgets('C67-17: a formula cell is reported by its reference [0921]', (
      tester,
    ) async {
      final state = await pumpGrid(tester);
      select(state, 'B', 1);
      await tester.pump();
      expect(reports.last, 'B1');
      expect(webworkSectionPlainText(section, blockId: 'B1'), '=A1*2');
    });

    testWidgets('C67-18: an empty cell reports null, not its ref [0921]', (
      tester,
    ) async {
      final state = await pumpGrid(tester);
      select(state, 'A', 1);
      await tester.pump();
      expect(reports.last, 'A1');

      // Row 3 is inside the grid but not in the body. Selecting blank space is
      // not selecting a block.
      select(state, 'A', 3);
      await tester.pump();
      expect(reports.last, isNull);
    });

    testWidgets('C67-19: an unmoved selection is not re-reported [0921]', (
      tester,
    ) async {
      final state = await pumpGrid(tester);
      select(state, 'A', 1);
      await tester.pump();
      final afterFirst = reports.length;

      // The state manager notifies for scrolling, focus and every recalculated
      // cell. Without the dedupe the shell would be marked dirty on each one.
      state.stateManager!.notifyListeners();
      state.stateManager!.notifyListeners();
      await tester.pump();
      expect(reports.length, afterFirst);
    });

    testWidgets('C67-20: disposing clears the anchor [0921]', (tester) async {
      final state = await pumpGrid(tester);
      select(state, 'A', 1);
      await tester.pump();
      expect(reports.last, 'A1');

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
      expect(
        reports.last,
        isNull,
        reason:
            'a closed tab must not leave an anchor into a section '
            'nothing is showing',
      );
    });
  });
}
