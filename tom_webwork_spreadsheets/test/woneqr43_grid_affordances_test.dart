/// woneqr43 and woneqr24 item 6 — the D7 grid editor's affordances: the §5.1
/// formula bar, §5.2 section cells that cannot be typed over, §5.4 copy, paste
/// and fill, §6 row heights and column widths, the §2.3 reference picker and
/// headline tooltips, and the §5.3 commands (embed, clear, the six row and
/// column commands) handed to the section frame's overflow menu.
///
/// The shifting and the writes are core's and tested there
/// (`woneqr43_sheet_clipboard_test.dart`); what is tested here is the editor:
/// which gesture reaches which write, that each is one undo entry, and what
/// the grid shows afterwards.
library;

import 'package:tom_formula/tom_formula.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pluto_grid/pluto_grid.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '44444444-0043-4444-8444-000000000000';
const idSheet = '44444444-0043-4444-8444-0000000000a1';
const idText = '44444444-0043-4444-8444-0000000000b1';
const idOther = '44444444-0043-4444-8444-0000000000c1';

WebworkDocument documentOf() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idSheet)),
          WebworkChild(ref: WebworkRef(sectionId: idOther)),
        ],
      ),
      WebworkSection(
        id: idSheet,
        headline: 'Budget',
        type: WebworkSectionType.spreadsheet,
        content: {
          'columns': [
            {'key': 'A'},
            {'key': 'B'},
            {'key': 'C'},
          ],
          'cells': {
            'A1': {'value': 42},
            'A2': {'value': 8},
            'B2': {'formula': '=A1+A2'},
            'A3': {r'$ref': '#$idText'},
          },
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
      WebworkSection(
        id: idOther,
        headline: 'Other sheet',
        type: WebworkSectionType.spreadsheet,
        content: {
          'columns': [
            {'key': 'A'},
          ],
          'cells': {
            'A1': {'value': 7},
          },
        },
      ),
    ]);

CellAddress at(String a1) => CellAddress.parse(a1);

Map<String, Object?>? cellOf(WebworkSection section, String a1) =>
    ((section.content['cells'] as Map?)?[a1] as Map?)?.cast<String, Object?>();

/// The system clipboard, as the platform channel would hold it.
String? clipboardText;

void mockClipboard(WidgetTester tester) {
  clipboardText = null;
  WebworkSheetClipboard.reset();
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    switch (call.method) {
      case 'Clipboard.setData':
        clipboardText = (call.arguments as Map)['text'] as String?;
        return null;
      case 'Clipboard.getData':
        return clipboardText == null ? null : {'text': clipboardText};
    }
    return null;
  });
  addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

class Rig {
  final WebworkDocument document;
  final WebworkSection sheet;
  final WebworkUndoStack history;
  final GlobalKey<WebworkSheetGridState> key;
  final List<WebworkSection> opened;
  final List<String?> embeds;
  WebworkFrameCommandSource? frameCommands;
  int withdrawn = 0;

  Rig(this.document, this.key)
      : sheet = document.sections[idSheet]!,
        history = WebworkUndoStack(document),
        opened = [],
        embeds = [];

  WebworkSheetGridState get state => key.currentState!;
  PlutoGridStateManager get manager => state.stateManager!;

  /// Moves PlutoGrid's cursor to [a1], as a click would.
  Future<void> select(WidgetTester tester, String a1) async {
    final address = at(a1);
    manager.setCurrentCell(
      manager.rows[address.row - 1]
          .cells[CellAddress.lettersFromColumnIndex(address.column)],
      address.row - 1,
    );
    await tester.pumpAndSettle();
  }

  WebworkFrameCommand command(String a1, String id) =>
      state.commandsAt(at(a1)).firstWhere((c) => c.id == id);
}

Future<Rig> pumpGrid(
  WidgetTester tester, {
  bool readOnly = false,
  bool shell = true,
  Future<WebworkRef?> Function(BuildContext, WebworkSection)? pick,
  Future<void> Function(Rig rig, String? cell)? embed,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rig = Rig(documentOf(), GlobalKey<WebworkSheetGridState>());
  addTearDown(rig.history.dispose);
  final scope = WebworkRenderScope.over(
    rig.document,
    registry: WebworkContentViewRegistry(),
    onOpenSection: rig.opened.add,
    pickSheetReference: pick,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: WebworkSheetGrid(
          key: rig.key,
          section: rig.sheet,
          scope: scope,
          rowCount: 5,
          readOnly: readOnly,
          onEmbedSection: !shell
              ? null
              : (cell) async {
                  rig.embeds.add(cell);
                  await embed?.call(rig, cell);
                },
          onFrameCommands: !shell
              ? null
              : (source) {
                  rig.frameCommands = source;
                  return () => rig.withdrawn++;
                },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return rig;
}

TextField formulaBar(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(const Key('webwork-formula-bar')));

Future<void> submitBar(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('webwork-formula-bar')), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> keys(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
  await tester.pumpAndSettle();
}

void main() {
  group('§5.1 — the formula bar', () {
    testWidgets(
        'WONEQR43-20: it shows the active cell\'s address and raw form, and '
        'an edit in it is one undo entry [1003]', (tester) async {
      final rig = await pumpGrid(tester);
      await rig.select(tester, 'B2');
      expect(find.text('B2'), findsWidgets);
      expect(formulaBar(tester).controller!.text, '=A1+A2');
      expect(find.text('50'), findsOneWidget, reason: 'the cell computes');

      await rig.select(tester, 'A1');
      expect(formulaBar(tester).controller!.text, '42');

      await rig.select(tester, 'B2');
      await submitBar(tester, '=A1*3');
      expect(cellOf(rig.sheet, 'B2'), {'formula': '=A1*3'});
      expect(find.text('126'), findsOneWidget);
      expect(rig.history.undoCount, 1);
      // The cursor survives the grid's rebuild.
      expect(rig.state.active.value, at('B2'));
      expect(formulaBar(tester).controller!.text, '=A1*3');

      await rig.history.undo();
      expect(cellOf(rig.sheet, 'B2'), {'formula': '=A1+A2'});
    });

    testWidgets('WONEQR43-21: an empty entry clears the cell, in one entry '
        '[1003]', (tester) async {
      final rig = await pumpGrid(tester);
      await rig.select(tester, 'A2');
      await submitBar(tester, '');
      expect(cellOf(rig.sheet, 'A2'), isNull);
      expect(rig.history.undoCount, 1);
    });

    testWidgets('WONEQR43-22: an embed of the grid has no formula bar [1003]',
        (tester) async {
      await pumpGrid(tester, readOnly: true);
      expect(find.byKey(const Key('webwork-formula-bar')), findsNothing);
    });
  });

  group('§5.2 — a section cell is never edited as text', () {
    testWidgets(
        'WONEQR43-23: it has no raw value in the grid, the bar shows its '
        'reference read-only with Open section, and typing does nothing '
        '[1003]', (tester) async {
      final rig = await pumpGrid(tester);
      expect(rig.manager.rows[2].cells['A']!.value, '');
      await rig.select(tester, 'A3');
      expect(formulaBar(tester).controller!.text, '#$idText');
      expect(formulaBar(tester).readOnly, isTrue);

      await tester.tap(find.byKey(const Key('webwork-formula-open-section')));
      await tester.pumpAndSettle();
      expect(rig.opened.single.id, idText);

      // Typing: PlutoGrid would open its editor; the grid closes it at once,
      // and nothing reaches the body.
      final before = Map.of(rig.sheet.content);
      rig.manager.gridFocusNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
      await tester.pumpAndSettle();
      expect(rig.manager.isEditing, isFalse);
      expect(rig.sheet.content, before);

      // And the guard is the grid's, whoever calls it.
      expect(rig.state.applyRawEdit(at('A3'), 'typed over'), isFalse);
      expect(cellOf(rig.sheet, 'A3'), {r'$ref': '#$idText'});
      expect(rig.history.undoCount, 0);

      // A value cell, by contrast, takes the same keystroke.
      await rig.select(tester, 'A1');
      rig.manager.gridFocusNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
      await tester.pumpAndSettle();
      expect(rig.manager.isEditing, isTrue);
    });
  });

  group('§5.4 — copy, paste and fill', () {
    testWidgets(
        'WONEQR43-24: Copy from the context menu puts the value on the '
        'clipboard; Paste writes the shifted source, one undo entry [1003]',
        (tester) async {
      mockClipboard(tester);
      final rig = await pumpGrid(tester);
      await tester.tap(find.text('50'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(
          find.byKey(const Key('webwork-sheet-command-clipboard.copy')));
      await tester.pumpAndSettle();
      expect(clipboardText, '50', reason: 'a non-sheet target gets the value');

      await rig.command('C3', 'clipboard.paste').run();
      await tester.pumpAndSettle();
      expect(cellOf(rig.sheet, 'C3'), {'formula': '=B2+B3'});
      expect(rig.history.undoCount, 1);
      await rig.history.undo();
      expect(cellOf(rig.sheet, 'C3'), isNull);
    });

    testWidgets(
        'WONEQR43-25: a copied section cell pastes as another transclusion of '
        'the same section [1003]', (tester) async {
      mockClipboard(tester);
      final rig = await pumpGrid(tester);
      await rig.command('A3', 'clipboard.copy').run();
      expect(clipboardText, 'Shared words');
      await rig.command('C1', 'clipboard.paste').run();
      await tester.pumpAndSettle();
      expect(cellOf(rig.sheet, 'C1'), {r'$ref': '#$idText'});
      expect(rig.document.sections, hasLength(4), reason: 'shared, not copied');
      expect(rig.sheet.children, hasLength(1));
      expect(rig.history.undoCount, 1);
    });

    testWidgets(
        'WONEQR43-26: Ctrl+C / Ctrl+V move sources and Ctrl+D fills a '
        'selection down, each one undo entry [1003]', (tester) async {
      mockClipboard(tester);
      final rig = await pumpGrid(tester);
      await rig.select(tester, 'B2');
      rig.manager.gridFocusNode.requestFocus();
      await tester.pump();
      await keys(tester, LogicalKeyboardKey.keyC);
      expect(clipboardText, '50');

      await rig.select(tester, 'C2');
      rig.manager.gridFocusNode.requestFocus();
      await tester.pump();
      await keys(tester, LogicalKeyboardKey.keyV);
      expect(cellOf(rig.sheet, 'C2'), {'formula': '=B1+B2'});
      expect(rig.history.undoCount, 1);

      await rig.select(tester, 'B2');
      // B2 down to B4: the row-number column is position 0.
      rig.manager.setCurrentSelectingPosition(
        cellPosition: const PlutoGridCellPosition(columnIdx: 2, rowIdx: 3),
      );
      rig.manager.gridFocusNode.requestFocus();
      await tester.pump();
      expect(rig.state.selection!.encode(), 'B2:B4');
      await keys(tester, LogicalKeyboardKey.keyD);
      expect(cellOf(rig.sheet, 'B3'), {'formula': '=A2+A3'});
      expect(cellOf(rig.sheet, 'B4'), {'formula': '=A3+A4'});
      expect(rig.history.undoCount, 2);
    });

    testWidgets(
        'WONEQR43-27: Fill right from the menu, and text copied elsewhere '
        'pastes as typed entries [1003]', (tester) async {
      mockClipboard(tester);
      final rig = await pumpGrid(tester);
      await rig.select(tester, 'A2');
      rig.manager.setCurrentSelectingPosition(
        cellPosition: const PlutoGridCellPosition(columnIdx: 3, rowIdx: 1),
      );
      await tester.pump();
      final fill = rig.command('A2', 'clipboard.fill-right');
      expect(fill.enabled, isTrue);
      expect(rig.command('A2', 'clipboard.fill-down').enabled, isFalse);
      await fill.run();
      await tester.pumpAndSettle();
      expect(cellOf(rig.sheet, 'B2'), {'value': 8});
      expect(cellOf(rig.sheet, 'C2'), {'value': 8});
      expect(rig.history.undoCount, 1);

      clipboardText = '1\t=A1*2';
      await rig.state.paste(at('B5'));
      await tester.pumpAndSettle();
      expect(cellOf(rig.sheet, 'B5'), {'value': 1});
      expect(cellOf(rig.sheet, 'C5'), {'formula': '=A1*2'});
      expect(rig.history.undoCount, 2);
    });

    testWidgets(
        'WONEQR43-28: a paste that would make the sheet embed itself is '
        'refused, says why, and writes nothing [1003]', (tester) async {
      mockClipboard(tester);
      final rig = await pumpGrid(tester);
      final holder = WebworkSection(
        id: '44444444-0043-4444-8444-0000000000d1',
        headline: 'Holder',
        type: WebworkSectionType.spreadsheet,
        content: {
          'columns': [
            {'key': 'A'},
          ],
          'cells': {
            'A1': {r'$ref': '#$idSheet'},
          },
        },
      );
      rig.document.attachSection(holder);
      await WebworkSheetClipboard.put(
        webworkCopySheetCells(holder, CellRect.parse('A1')),
        const WebworkSystemTextClipboard(),
      );
      final before = Map.of(rig.sheet.content);
      final undos = rig.history.undoCount;
      expect(await rig.state.paste(at('C1')), isFalse);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-sheet-refused')), findsOneWidget);
      expect(rig.sheet.content, before);
      expect(rig.history.undoCount, undos);
    });
  });

  group('§6 — heights and widths', () {
    testWidgets(
        'WONEQR43-29: a section row defaults to 4x the base height, and '
        'dragging a row divider writes rows.height, one undo entry [1003]',
        (tester) async {
      final rig = await pumpGrid(tester);
      const base = WebworkSheetGrid.baseRowHeight;
      expect(find.byTooltip('Row 3 · ${(4 * base).round()} px'), findsOneWidget);
      expect(find.byTooltip('Row 2 · ${base.round()} px'), findsOneWidget);

      await tester.drag(
        find.byKey(const Key('webwork-sheet-row-divider-2')),
        const Offset(0, 40),
      );
      await tester.pumpAndSettle();
      final rows = rig.sheet.content['rows']! as List;
      expect((rows.single as Map)['key'], '2');
      expect((rows.single as Map)['height'] as double, greaterThan(base));
      expect(rig.history.undoCount, 1);
    });

    testWidgets(
        'WONEQR43-30: resizing a column writes columns.width when the pointer '
        'lifts, one undo entry [1003]', (tester) async {
      final rig = await pumpGrid(tester);
      final b = rig.manager.refColumns.firstWhere((c) => c.field == 'B');
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PlutoGrid)),
      );
      rig.manager.resizeColumn(b, 40);
      await gesture.up();
      await tester.pumpAndSettle();
      expect((rig.sheet.content['columns']! as List)[1], {
        'key': 'B',
        'width': PlutoGridSettings.columnWidth + 40,
      });
      expect(rig.history.undoCount, 1);
      // The grid now draws the column at its stored width.
      expect(
        rig.manager.refColumns.firstWhere((c) => c.field == 'B').width,
        PlutoGridSettings.columnWidth + 40,
      );
    });
  });

  group('§2.3 — the reference picker and the headline', () {
    testWidgets(
        'WONEQR43-31: the picker inserts a quoted reference into the formula '
        'being edited, and the target\'s headline is the tooltip in the bar '
        'and on the cell [1003]', (tester) async {
      final asked = <String>[];
      final rig = await pumpGrid(
        tester,
        pick: (context, host) async {
          asked.add(host.id);
          return const WebworkRef(sectionId: idOther);
        },
      );
      await rig.select(tester, 'C1');
      await tester
          .tap(find.byKey(const Key('webwork-formula-insert-reference')));
      await tester.pumpAndSettle();
      expect(asked, [idSheet]);
      final bar = formulaBar(tester).controller!;
      expect(bar.text, "='#$idOther'!A1");
      expect(bar.selection.textInside(bar.text), 'A1',
          reason: 'the address is the next thing typed');
      expect(
        tester
            .widget<Tooltip>(
                find.byKey(const Key('webwork-formula-ref-tooltip')))
            .message,
        contains('Other sheet'),
      );

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(cellOf(rig.sheet, 'C1'), {'formula': "='#$idOther'!A1"});
      expect(find.text('7'), findsOneWidget);
      expect(
        tester
            .widget<Tooltip>(
                find.byKey(const Key('webwork-sheet-cell-refs-C1')))
            .message,
        contains('Other sheet'),
      );
      expect(rig.history.undoCount, 1);
    });

    testWidgets('WONEQR43-32: without a shell there is no picker [1003]',
        (tester) async {
      final rig = await pumpGrid(tester);
      await rig.select(tester, 'C1');
      expect(find.byKey(const Key('webwork-formula-insert-reference')),
          findsNothing);
    });
  });

  group('woneqr24 item 6 — the cell commands', () {
    testWidgets(
        'WONEQR24-G1: the commands are the six row and column commands, '
        'Embed section in cell and Clear cell; a read-only grid offers none '
        'of them [1003]', (tester) async {
      final rig = await pumpGrid(tester);
      List<String> ids(String a1) =>
          [for (final c in rig.state.commandsAt(at(a1))) c.id];
      expect(ids('C1'), containsAllInOrder([
        'cell.embed',
        'cell.clear',
        'webwork.sheet.insertRowAbove',
        'webwork.sheet.insertRowBelow',
        'webwork.sheet.deleteRow',
        'webwork.sheet.insertColumnLeft',
        'webwork.sheet.insertColumnRight',
        'webwork.sheet.deleteColumn',
      ]));
      expect(rig.command('C1', 'cell.embed').enabled, isTrue);
      expect(rig.command('C1', 'cell.clear').enabled, isFalse);
      expect(rig.command('A1', 'cell.embed').enabled, isFalse,
          reason: 'a cell holds one thing; clear it first');
      expect(rig.command('A3', 'cell.open').label, 'Open section');

      await tester.tap(find.text('42'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Embed section in cell…'), findsOneWidget);
      expect(find.text('Clear cell'), findsOneWidget);
      expect(find.text('Insert row above'), findsOneWidget);
    });

    testWidgets('WONEQR24-G2: a read-only grid offers no embed, clear or row '
        'command [1003]', (tester) async {
      final rig = await pumpGrid(tester, readOnly: true);
      final ids = [for (final c in rig.state.commandsAt(at('C1'))) c.id];
      expect(ids.where((id) => id.startsWith('webwork.sheet.')), isEmpty);
      expect(ids, isNot(contains('cell.embed')));
      expect(ids, isNot(contains('cell.clear')));
      expect(rig.frameCommands, isNull);
    });

    testWidgets(
        'WONEQR24-G3: Embed section in cell runs the shell\'s flow for that '
        'cell [1003]', (tester) async {
      final rig = await pumpGrid(
        tester,
        embed: (rig, cell) async => webworkInsertReference(
          host: rig.sheet,
          ref: const WebworkRef(sectionId: idOther),
          newId: () => 'unused',
          cell: CellAddress.parse(cell!),
        ),
      );
      await rig.command('C1', 'cell.embed').run();
      await tester.pumpAndSettle();
      expect(rig.embeds, ['C1']);
      expect(cellOf(rig.sheet, 'C1'), {r'$ref': '#$idOther'});
      expect(rig.history.undoCount, 1);
    });

    testWidgets(
        'WONEQR24-G4: Clear cell on a section cell empties the cell and '
        'leaves the section, one undo entry [1003]', (tester) async {
      final rig = await pumpGrid(tester);
      await rig.command('A3', 'cell.clear').run();
      await tester.pumpAndSettle();
      expect(cellOf(rig.sheet, 'A3'), isNull);
      expect(rig.document.sections[idText], isNotNull);
      expect(rig.sheet.children.single.ref.sectionId, idText);
      expect(rig.history.undoCount, 1);
      await rig.history.undo();
      expect(cellOf(rig.sheet, 'A3'), {r'$ref': '#$idText'});
    });

    testWidgets(
        'WONEQR24-G5: the grid hands the frame its commands at the active '
        'cell, and withdraws them when it goes [1003]', (tester) async {
      final rig = await pumpGrid(tester);
      await rig.select(tester, 'A1');
      final source = rig.frameCommands!;
      final insert =
          source().firstWhere((c) => c.id == 'webwork.sheet.insertRowAbove');
      expect(insert.label, 'Insert row above');
      await insert.run();
      await tester.pumpAndSettle();
      expect(cellOf(rig.sheet, 'A2'), {'value': 42});
      expect(rig.history.undoCount, 1);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(rig.withdrawn, 1);
    });
  });
}
