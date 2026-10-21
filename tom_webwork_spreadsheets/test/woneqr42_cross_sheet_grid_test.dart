/// woneqr42 — the grid's half of D7 §2.3: it takes its engine from the
/// shell's [WebworkSheetEngines] registry, so an edit in one grid repaints
/// every open grid that reads the edited cell; without a registry it resolves
/// a cross-document reference through the scope's open set rather than
/// reading `#REF!`; and a body whose column keys break §1.1 shows the reason.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '44444444-0042-4444-8444-000000000000';
const idSource = '44444444-0042-4444-8444-0000000000a1';
const idReader = '44444444-0042-4444-8444-0000000000b1';
const idBookRoot = '44444444-0042-4444-8444-000000000002';
const idBook = '44444444-0042-4444-8444-0000000000c1';

WebworkSection sheet(String id, Map<String, Object?> cells,
        {List<Object?> columns = const [
          {'key': 'A'},
        ]}) =>
    WebworkSection(
      id: id,
      type: WebworkSectionType.spreadsheet,
      headline: id.substring(id.length - 2),
      created: DateTime.utc(2026),
      modified: DateTime.utc(2026),
      content: {'columns': columns, 'cells': cells},
    );

WebworkDocument documentOf(String rootId, List<WebworkSection> sheets) =>
    WebworkDocument.of(rootId: rootId, sections: [
      WebworkSection(
        id: rootId,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: [
          for (final s in sheets) WebworkChild(ref: WebworkRef(sectionId: s.id)),
        ],
      ),
      ...sheets,
    ]);

Future<void> pumpGrids(
  WidgetTester tester,
  List<(GlobalKey<WebworkSheetGridState>, WebworkSection)> grids,
  WebworkRenderScope scope,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            for (final (key, section) in grids)
              SizedBox(
                height: 200,
                child: WebworkSheetGrid(
                  key: key,
                  section: section,
                  rowCount: 2,
                  scope: scope,
                ),
              ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'WONEQR42-G1: an edit in one grid repaints the grid of another section '
    'that reads it, through the registry [1003]',
    (tester) async {
      final document = documentOf(idRoot, [
        sheet(idSource, {'A1': {'value': 2}}),
        sheet(idReader, {'A1': {'formula': "='#$idSource'!A1*100"}}),
      ]);
      final engines = WebworkSheetEngines()..follow('one.webwork', document);
      addTearDown(engines.dispose);
      final scope = WebworkRenderScope.over(
        document,
        registry: WebworkContentViewRegistry(),
        sheetEngines: engines,
      );
      final source = GlobalKey<WebworkSheetGridState>();
      final reader = GlobalKey<WebworkSheetGridState>();
      await pumpGrids(tester, [
        (source, document.sections[idSource]!),
        (reader, document.sections[idReader]!),
      ], scope);

      expect(source.currentState!.engine,
          same(engines.engineFor(document.sections[idSource]!)));
      expect(find.text('200'), findsOneWidget);

      source.currentState!.applyRawEdit(CellAddress.parse('A1'), '7');
      await tester.pumpAndSettle();

      expect(find.text('700'), findsOneWidget);
      expect(find.text('200'), findsNothing);
    },
  );

  testWidgets(
    'WONEQR42-G2: without a registry a cross-document reference resolves '
    'through the scope\'s open set [1003]',
    (tester) async {
      final book = documentOf(idBookRoot, [
        sheet(idBook, {'A1': {'value': 41}}),
      ]);
      final document = documentOf(idRoot, [
        sheet(idReader, {'A1': {'formula': "='book.webwork#$idBook'!A1+1"}}),
      ]);
      final scope = WebworkRenderScope.over(
        document,
        registry: WebworkContentViewRegistry(),
        documents: WebworkOpenDocuments({
          'one.webwork': document,
          'book.webwork': book,
        }),
      );
      final reader = GlobalKey<WebworkSheetGridState>();
      await pumpGrids(tester, [(reader, document.sections[idReader]!)], scope);

      expect(find.text('42'), findsOneWidget);
      expect(find.text('#REF!'), findsNothing);
    },
  );

  testWidgets(
    'WONEQR42-G3: a body whose column keys break D7 §1.1 shows the format '
    'error instead of a grid [1003]',
    (tester) async {
      final document = documentOf(idRoot, [
        sheet(idSource, {'A1': {'value': 1}}, columns: const [
          {'key': 'B'},
        ]),
      ]);
      final scope = WebworkRenderScope.over(
        document,
        registry: WebworkContentViewRegistry(),
      );
      final grid = GlobalKey<WebworkSheetGridState>();
      await pumpGrids(tester, [(grid, document.sections[idSource]!)], scope);

      expect(find.byKey(const Key('webwork-sheet-format-error')), findsOneWidget);
      expect(find.textContaining('"B"'), findsOneWidget);
    },
  );
}
