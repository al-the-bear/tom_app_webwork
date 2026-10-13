/// wonetestb3 — a read-only grid (an embed in a host's frame, a D5 §5 merge
/// pane) always draws its scrollbars, so columns clipped at the frame's edge
/// are discoverable; an editable grid in a tab keeps PlutoGrid's default.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pluto_grid/pluto_grid.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idSheet = 'b3000000-3333-4a5b-8c6d-000000000003';

Future<PlutoGridScrollbarConfig> _pump(WidgetTester tester,
    {required bool readOnly}) async {
  final section = WebworkSection(
    id: _idSheet,
    headline: 'Budget',
    type: WebworkSectionType.spreadsheet,
    content: {
      'columns': [
        for (final k in ['A', 'B', 'C', 'D', 'E', 'F']) {'key': k},
      ],
      'cells': {
        'A1': {'value': 'Hosting'},
        'F1': {'value': 'far right'},
      },
    },
  );
  final doc = WebworkDocument.of(rootId: _idSheet, sections: [section]);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 400,
        child: WebworkSheetGrid(
          readOnly: readOnly,
          section: doc.sections[_idSheet]!,
          scope: WebworkRenderScope(
            document: doc,
            registry: WebworkContentViewRegistry(),
            resolver: (ref) => doc.resolveRef(ref),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return tester
      .widget<PlutoGrid>(find.byType(PlutoGrid))
      .configuration
      .scrollbar;
}

void main() {
  testWidgets('WONETESTB3-S1: a read-only grid always draws its scrollbars '
      '[1013]', (tester) async {
    final scrollbar = await _pump(tester, readOnly: true);
    expect(tester.takeException(), isNull);
    expect(scrollbar.isAlwaysShown, isTrue);
  });

  testWidgets('WONETESTB3-S2: an editable grid keeps the default [1013]',
      (tester) async {
    final scrollbar = await _pump(tester, readOnly: false);
    expect(scrollbar.isAlwaysShown, isFalse);
  });
}
