/// woneqrb11 — the grid draws D7 §6 row heights: a row with a `rows.height`
/// override and a row holding a section cell (4× base) are laid out at their
/// heights, the divider drag shows the height it reaches as it goes, and
/// scrolling, keyboard navigation and the selection follow the rows' own
/// extents.
///
/// The heights themselves are core's (`WebworkSheet.heightOf`) and the write
/// is woneqr43's (`webworkSetSheetRowHeight`); what is tested here is that
/// the editor draws what they say, through the fork's `PlutoRow.height`.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pluto_grid/pluto_grid.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '44444444-00b1-4444-8444-000000000000';
const idSheet = '44444444-00b1-4444-8444-0000000000a1';
const idText = '44444444-00b1-4444-8444-0000000000b1';

const double base = WebworkSheetGrid.baseRowHeight;
const double border = PlutoGridSettings.rowBorderWidth;

/// A sheet whose row 3 holds a section cell and whose row 5 carries a
/// `rows.height` of [overrideHeight].
const double overrideHeight = 100;

WebworkDocument documentOf() => WebworkDocument.of(
  rootId: idRoot,
  sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idSheet))],
    ),
    WebworkSection(
      id: idSheet,
      headline: 'Budget',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'},
          {'key': 'B'},
        ],
        'cells': {
          'A1': {'value': 42},
          'A2': {'value': 8},
          'A3': {r'$ref': '#$idText'},
          'B5': {'value': 'five'},
          'A30': {'value': 'thirty'},
        },
        'rows': [
          {'key': '5', 'height': overrideHeight},
        ],
      },
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idText), embedded: true),
      ],
    ),
    WebworkSection(
      id: idText,
      headline: 'Note',
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'id': 'p1',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Shared words'},
              ],
            },
          },
        ],
      },
    ),
  ],
);

CellAddress at(String a1) => CellAddress.parse(a1);

class Rig {
  final WebworkDocument document;
  final WebworkSection sheet;
  final WebworkUndoStack history;
  final GlobalKey<WebworkSheetGridState> key;

  Rig(this.document, this.key)
    : sheet = document.sections[idSheet]!,
      history = WebworkUndoStack(document);

  /// Builds the tree [pumpGrid] pumps, so a test can pump a fresh one — what
  /// a shell's rebuild does after an undo it performed. Fresh, because a
  /// tree pumped twice as the same instance is not updated at all.
  late Widget Function() tree;

  WebworkSheetGridState get state => key.currentState!;
  PlutoGridStateManager get manager => state.stateManager!;

  Future<void> repump(WidgetTester tester) async {
    await tester.pumpWidget(tree());
    await tester.pumpAndSettle();
  }

  /// The grid's own row for sheet row [row] (1-based), as the body draws it.
  Finder bodyRow(int row) =>
      find.byKey(ValueKey('body_row_${manager.refRows[row - 1].key}'));

  /// The same row in the frozen row-number column.
  Finder numberRow(int row) =>
      find.byKey(ValueKey('left_frozen_row_${manager.refRows[row - 1].key}'));

  double heightOfRow(WidgetTester tester, int row) =>
      tester.getSize(bodyRow(row)).height;
}

Future<Rig> pumpGrid(
  WidgetTester tester, {
  int rowCount = 6,
  Size window = const Size(1200, 900),
}) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rig = Rig(documentOf(), GlobalKey<WebworkSheetGridState>());
  addTearDown(rig.history.dispose);
  final scope = WebworkRenderScope.over(
    rig.document,
    registry: WebworkContentViewRegistry(),
  );
  rig.tree = () => MaterialApp(
    home: Scaffold(
      body: WebworkSheetGrid(
        key: rig.key,
        section: rig.sheet,
        scope: scope,
        rowCount: rowCount,
      ),
    ),
  );
  await rig.repump(tester);
  return rig;
}

/// The grid's body area: below the column header, above the bottom.
Rect bodyArea(WidgetTester tester, Rig rig) {
  final grid = tester.getRect(find.byType(PlutoGrid));
  return Rect.fromLTRB(
    grid.left,
    grid.top + rig.manager.rowsTopOffset,
    grid.right,
    grid.bottom,
  );
}

void main() {
  testWidgets(
    'WONEQRB11-1: a section row is drawn at 4x base, an overridden row at '
    'its rows.height, the others at base; the row numbers follow [1005]',
    (tester) async {
      final rig = await pumpGrid(tester);
      expect(rig.heightOfRow(tester, 1), base + border);
      expect(rig.heightOfRow(tester, 2), base + border);
      expect(rig.heightOfRow(tester, 3), 4 * base + border);
      expect(rig.heightOfRow(tester, 4), base + border);
      expect(rig.heightOfRow(tester, 5), overrideHeight + border);
      expect(rig.heightOfRow(tester, 6), base + border);
      // The rows stack at their own extents: row 4 starts where row 3 ends.
      expect(
        tester.getTopLeft(rig.bodyRow(4)).dy,
        tester.getTopLeft(rig.bodyRow(3)).dy + 4 * base + border,
      );
      // The frozen row-number column draws the same extents, so the number
      // stays beside its row.
      for (final row in [3, 5]) {
        expect(
          tester.getSize(rig.numberRow(row)).height,
          rig.heightOfRow(tester, row),
        );
        expect(
          tester.getTopLeft(rig.numberRow(row)).dy,
          tester.getTopLeft(rig.bodyRow(row)).dy,
        );
      }
      // And the number's tooltip says what is drawn.
      expect(
        find.byTooltip('Row 3 · ${(4 * base).round()} px'),
        findsOneWidget,
      );
      expect(
        find.byTooltip('Row 5 · ${overrideHeight.round()} px'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'WONEQRB11-2: the section cell renders its section inside the taller '
    'row, within the row\'s bounds [1005]',
    (tester) async {
      final rig = await pumpGrid(tester);
      final embed = find.byType(WebworkEmbedView);
      expect(embed, findsOneWidget);
      // The embed lays out at its natural height and scrolls inside the
      // clip the cell draws it through; the clip is what the row bounds.
      final clip = find.ancestor(of: embed, matching: find.byType(ClipRect));
      final clipRect = tester.getRect(clip.first);
      final rowRect = tester.getRect(rig.bodyRow(3));
      expect(rowRect.contains(clipRect.topLeft), isTrue);
      expect(clipRect.bottom, lessThanOrEqualTo(rowRect.bottom));
      expect(
        clipRect.height,
        greaterThan(base),
        reason: 'the embed has the 4× row to lay out in, not one base row',
      );
      expect(tester.getRect(embed).top, clipRect.top);
    },
  );

  testWidgets(
    'WONEQRB11-3: a divider drag draws the row at the height it reaches '
    'while it lasts, and the written height afterwards [1005]',
    (tester) async {
      final rig = await pumpGrid(tester);
      final divider = find.byKey(const Key('webwork-sheet-row-divider-2'));
      final gesture = await tester.startGesture(tester.getCenter(divider));
      await tester.pump();
      // Two moves: the first carries the pointer past the recognizer's slop
      // and starts the drag, the second is a drag update.
      await gesture.moveBy(const Offset(0, 25));
      await tester.pumpAndSettle();
      await gesture.moveBy(const Offset(0, 25));
      await tester.pumpAndSettle();
      // Mid-drag: the number shows the height reached, the grid's own row is
      // drawn at it, and nothing is written yet.
      final shown = double.parse(
        tester
            .widget<Text>(find.byKey(const Key('webwork-sheet-row-header-2')))
            .data!,
      );
      expect(shown, greaterThan(base));
      expect(rig.heightOfRow(tester, 2), shown + border);
      expect(rig.sheet.content['rows'], hasLength(1));
      expect(rig.history.undoCount, 0);
      await gesture.up();
      await tester.pumpAndSettle();
      // Written, one undo entry, and drawn from the stored height.
      final rows = rig.sheet.content['rows']! as List;
      final written = rows.firstWhere((r) => (r as Map)['key'] == '2') as Map;
      expect(written['height'], shown);
      expect(rig.history.undoCount, 1);
      expect(rig.heightOfRow(tester, 2), shown + border);
      expect(find.byTooltip('Row 2 · ${shown.round()} px'), findsOneWidget);
      // Undo puts the row back at base; the grid reloads on the rebuild a
      // shell performs after an undo, and draws it.
      await rig.history.undo();
      await rig.repump(tester);
      expect(rig.sheet.content['rows'], hasLength(1));
      expect(rig.heightOfRow(tester, 2), base + border);
    },
  );

  testWidgets(
    'WONEQRB11-4: arrow keys land on the tall rows and the formula bar '
    'follows [1005]',
    (tester) async {
      final rig = await pumpGrid(tester);
      await tester.tap(find.text('42'));
      await tester.pumpAndSettle();
      expect(rig.state.active.value, at('A1'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(rig.state.active.value, at('A3'));
      expect(rig.manager.currentRowIdx, 2);
      // The bar shows the section cell, read-only.
      final bar = tester.widget<TextField>(
        find.byKey(const Key('webwork-formula-bar')),
      );
      expect(bar.controller!.text, '#$idText');
      expect(bar.readOnly, isTrue);
      // Two more: past the tall row onto row 5, the overridden one.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(rig.state.active.value, at('A5'));
      final rowRect = tester.getRect(rig.bodyRow(5));
      final area = bodyArea(tester, rig);
      expect(rowRect.top, greaterThanOrEqualTo(area.top));
      expect(rowRect.bottom, lessThanOrEqualTo(area.bottom));
    },
  );

  testWidgets(
    'WONEQRB11-5: in a sheet taller than the grid, navigating past the tall '
    'rows scrolls each current row fully into view, and a pointer inside '
    'the tall row selects through it [1005]',
    (tester) async {
      final rig = await pumpGrid(
        tester,
        rowCount: 40,
        window: const Size(1000, 420),
      );
      await tester.tap(find.text('42'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final row = i + 2;
        expect(rig.state.active.value, at('A$row'));
        final rowRect = tester.getRect(rig.bodyRow(row));
        final area = bodyArea(tester, rig);
        expect(
          rowRect.top,
          greaterThanOrEqualTo(area.top - 0.5),
          reason: 'row $row is scrolled into view at the top',
        );
        expect(
          rowRect.bottom,
          lessThanOrEqualTo(area.bottom + 0.5),
          reason: 'row $row is scrolled into view at the bottom',
        );
      }
      // The scroll offset is the rows' own extents, not a multiple of base:
      // rows 1–2 at base, row 3 at 4× base, row 4 at base, row 5 at the
      // override — row 13 starts past all of them.
      expect(
        rig.manager.rowsOffsetAt(12),
        10 * (base + border) + (4 * base + border) + (overrideHeight + border),
      );
      // Back to the top, then a shift-selection by pointer into the tall row.
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
      }
      expect(rig.state.active.value, at('A1'));
      rig.manager.setSelectingMode(PlutoGridSelectingMode.cell);
      rig.manager.setCurrentSelectingPositionWithOffset(
        tester.getCenter(rig.bodyRow(3)) + const Offset(0, 60),
      );
      await tester.pumpAndSettle();
      expect(
        rig.manager.currentSelectingPosition?.rowIdx,
        2,
        reason: 'the lower half of the 4× row is still row 3',
      );
      expect(rig.state.selection!.height, 3);
    },
  );

  testWidgets(
    'WONEQRB11-6: an unbounded grid takes the rows\' own heights, and '
    'embeddedHeight counts them [1005]',
    (tester) async {
      final document = documentOf();
      final section = document.sections[idSheet]!;
      final sheet = const WebworkSheetCodec().sheetFromSection(section);
      // Four rows, so the natural height stays under the cap: rows 1, 2 and
      // 4 at base, row 3 at 4× base.
      const rows = 4;
      expect(
        WebworkSheetGrid.embeddedHeight(rows, sheet: sheet),
        WebworkSheetGrid.embeddedHeight(rows) + 3 * base,
      );
      expect(
        WebworkSheetGrid.embeddedHeight(rows, sheet: sheet),
        lessThan(WebworkSheetGrid.maxEmbeddedHeight),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WebworkSheetGrid(
                section: section,
                scope: WebworkRenderScope.over(
                  document,
                  registry: WebworkContentViewRegistry(),
                ),
                rowCount: rows,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(WebworkSheetGrid)).height,
        WebworkSheetGrid.embeddedHeight(rows, sheet: sheet),
      );
      expect(find.text('42'), findsOneWidget);
    },
  );
}
