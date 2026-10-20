/// woneqr15 — D34 §3.4's *Show as Dart*: a read-only, copyable view of a
/// formula cell's lowered expression, offered in the cell's context menu
/// beside D7 §5.3's grid commands, on read-only grids too.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idSheet = '44444444-1500-4444-8444-444444444444';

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
        'B1': {'formula': '=1+'},
        'B2': {'formula': '=SUM(A1:A2)'},
      },
    },
  );
  WebworkDocument(rootId: idSheet).attachSection(section);
  return section;
}

Future<void> pumpGrid(
  WidgetTester tester,
  WebworkSection section, {
  bool readOnly = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: WebworkSheetGrid(
          section: section,
          rowCount: 3,
          readOnly: readOnly,
          scope: WebworkRenderScope(
            document: section.document!,
            registry: WebworkContentViewRegistry(),
            resolver: (_) => null,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> rightClick(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).first, buttons: kSecondaryButton);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEQR15-S1: a formula cell shows its lowered expression',
      (tester) async {
    final section = sheetSection();
    final before = tomEmitCanonicalFragment(section.content);
    await pumpGrid(tester, section);
    await rightClick(tester, '50');
    expect(find.text('Insert row above'), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-sheet-show-as-dart')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SelectableText>(
              find.byKey(const Key('webwork-sheet-dart-expression')))
          .data,
      'formula.rangeSum(currentSheet.range(0, 0, 1, 0))',
    );
    expect(find.byKey(const Key('webwork-sheet-dart-copy')), findsOneWidget);
    expect(tomEmitCanonicalFragment(section.content), before,
        reason: 'diagnostic only — nothing is stored (§3.3)');
  });

  testWidgets('WONEQR15-S2: a value cell offers no Dart form', (tester) async {
    await pumpGrid(tester, sheetSection());
    await rightClick(tester, '42');
    expect(find.byKey(const Key('webwork-sheet-show-as-dart')), findsNothing);
  });

  testWidgets('WONEQR15-S3: a read-only grid keeps only Show as Dart',
      (tester) async {
    await pumpGrid(tester, sheetSection(), readOnly: true);
    await rightClick(tester, '50');
    expect(find.text('Insert row above'), findsNothing);
    expect(find.byKey(const Key('webwork-sheet-show-as-dart')), findsOneWidget);
  });

  testWidgets('WONEQR15-S4: a formula that does not parse says so',
      (tester) async {
    await pumpGrid(tester, sheetSection());
    await rightClick(tester, '#ERROR!');
    await tester.tap(find.byKey(const Key('webwork-sheet-show-as-dart')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-sheet-dart-unparseable')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-sheet-dart-copy')), findsNothing);
  });
}
