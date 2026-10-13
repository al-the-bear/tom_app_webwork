/// woneprpd82 — the grid renders where nothing bounds its height.
///
/// A PlutoGrid lays itself out to fill its constraints, so under the §3.7
/// frame's unbounded `Column` it asserted, and the section was a red box
/// wherever a sheet was embedded — in a text host, or in a cell of another
/// sheet (D7 §5). The grid now takes its rows' own height there, up to a cap.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idSheet = 'd8200000-0000-4000-8000-000000000001';

WebworkSection sheet(int rows) => WebworkSection(
  id: idSheet,
  headline: 'Budget',
  type: WebworkSectionType.spreadsheet,
  content: {
    'columns': [
      {'key': 'A'},
    ],
    'cells': {
      for (var r = 1; r <= rows; r++) 'A$r': {'value': r * 1000},
    },
  },
);

Widget unbounded(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

WebworkRenderScope scope(WebworkSection section) => WebworkRenderScope(
  document: WebworkDocument.of(rootId: idSheet, sections: [
    section,
  ]),
  registry: WebworkContentViewRegistry(),
  resolver: (_) => null,
);

void main() {
  testWidgets('D82-04: a small sheet takes its rows\' height [0930]', (
    tester,
  ) async {
    final section = sheet(3);
    // Where nothing bounds the grid it is an embed, and an embed is a view
    // (D6 §3.3): read-only, so it shows the rows the sheet has rather than
    // the editor's empty rows to type into (D7 §5.1).
    await tester.pumpWidget(
      unbounded(WebworkSheetGrid(
        section: section,
        scope: scope(section),
        readOnly: true,
      )),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('3000'), findsOneWidget);
    expect(
      tester.getSize(find.byType(WebworkSheetGrid)).height,
      WebworkSheetGrid.embeddedHeight(3),
    );
    expect(WebworkSheetGrid.embeddedHeight(3),
        lessThan(WebworkSheetGrid.maxEmbeddedHeight));
  });

  testWidgets('D82-05: a large sheet is capped and scrolls on its own [0930]', (
    tester,
  ) async {
    final section = sheet(40);
    await tester.pumpWidget(
      unbounded(WebworkSheetGrid(section: section, scope: scope(section))),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('1000'), findsOneWidget);
    expect(
      tester.getSize(find.byType(WebworkSheetGrid)).height,
      WebworkSheetGrid.maxEmbeddedHeight,
    );
  });
}
