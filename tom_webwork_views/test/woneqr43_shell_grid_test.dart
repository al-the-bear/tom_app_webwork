/// woneqr43 and woneqr24 item 6, through the shell: a spreadsheet opened as a
/// tab hands its D7 §5.3 commands to the section frame's overflow menu (the
/// touch path), *Embed section in cell…* runs the shell's picker with its
/// cycle refusal, *Clear cell* leaves the section, and the §2.3 reference
/// picker lists the sheets of every open document and inserts a reference
/// that the tab's grid resolves across documents.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const _home = 'home.webwork';
const _other = 'other.webwork';
const _idHomeRoot = '00000000-0000-4000-8000-000000430100';
const _idSheet = '00000000-0000-4000-8000-000000430101';
const _idNote = '00000000-0000-4000-8000-000000430102';
const _idHolder = '00000000-0000-4000-8000-000000430103';
const _idOtherRoot = '00000000-0000-4000-8000-000000430200';
const _idOtherSheet = '00000000-0000-4000-8000-000000430201';

WebworkSection _sheet(
  String id,
  String headline,
  Map<String, Object?> cells, {
  List<WebworkChild> children = const [],
}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'},
          {'key': 'B'},
        ],
        'cells': cells,
      },
      children: children,
    );

/// Home holds the sheet under test, a note, and a holder sheet whose cell
/// embeds the sheet under test — so embedding the holder there is a cycle.
WebworkDocument _homeDocument() =>
    WebworkDocument.of(rootId: _idHomeRoot, sections: [
      WebworkSection(
        id: _idHomeRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: _idSheet)),
          WebworkChild(ref: WebworkRef(sectionId: _idNote)),
          WebworkChild(ref: WebworkRef(sectionId: _idHolder)),
        ],
      ),
      _sheet(_idSheet, 'Budget', {
        'A1': {'value': 2},
        'A2': {r'$ref': '#$_idNote'},
      }, children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idNote), embedded: true),
      ]),
      WebworkSection(
        id: _idNote,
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
      _sheet(_idHolder, 'Holder', {
        'A1': {r'$ref': '#$_idSheet'},
      }, children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idSheet), embedded: true),
      ]),
    ]);

WebworkDocument _otherDocument() =>
    WebworkDocument.of(rootId: _idOtherRoot, sections: [
      WebworkSection(
        id: _idOtherRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: _idOtherSheet))],
      ),
      _sheet(_idOtherSheet, 'Rates', {
        'A1': {'value': 5},
      }),
    ]);

class _Shell {
  final WebworkAppState state;
  final WebworkDocument home;
  final WebworkDocument other;

  _Shell(this.state, this.home, this.other);

  WebworkSection get sheet => home.sections[_idSheet]!;
  WebworkUndoStack get history => state.undoFor(_home)!;

  Map<String, Object?>? cell(String a1) =>
      ((sheet.content['cells'] as Map?)?[a1] as Map?)?.cast<String, Object?>();

  WebworkSheetGridState grid(WidgetTester tester) =>
      tester.state<WebworkSheetGridState>(find.byType(WebworkSheetGrid));

  Future<void> select(WidgetTester tester, String a1) async {
    final manager = grid(tester).stateManager!;
    final address = CellAddress.parse(a1);
    manager.setCurrentCell(
      manager.rows[address.row - 1]
          .cells[CellAddress.lettersFromColumnIndex(address.column)],
      address.row - 1,
    );
    await tester.pumpAndSettle();
  }

  /// Opens the frame's overflow menu and picks [id].
  Future<void> frameCommand(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(const Key('webwork-frame-overflow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('webwork-frame-command-$id')));
    await tester.pumpAndSettle();
  }
}

Future<_Shell> _pumpShell(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
  addTearDown(state.dispose);
  registerWebworkContentViews(state);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );
  final shell = _Shell(state, _homeDocument(), _otherDocument());
  state.workspace
    ..openDocument(WebworkOpenDocument(locator: _home, document: shell.home))
    ..openDocument(WebworkOpenDocument(locator: _other, document: shell.other));
  await tester.pumpAndSettle();
  state.workspace.openSection(locator: _home, sectionId: _idSheet);
  await tester.pumpAndSettle();
  expect(find.byType(WebworkSheetGrid), findsOneWidget);
  return shell;
}

void main() {
  testWidgets(
      'WONEQR24-G6: the frame\'s overflow menu offers the grid\'s commands at '
      'the active cell, and one runs as one undo entry [1003]', (tester) async {
    final shell = await _pumpShell(tester);
    await shell.select(tester, 'A1');
    await tester.tap(find.byKey(const Key('webwork-frame-overflow')));
    await tester.pumpAndSettle();
    for (final id in [
      'cell.embed',
      'cell.clear',
      'webwork.sheet.insertRowAbove',
      'webwork.sheet.insertRowBelow',
      'webwork.sheet.deleteRow',
      'webwork.sheet.insertColumnLeft',
      'webwork.sheet.insertColumnRight',
      'webwork.sheet.deleteColumn',
    ]) {
      expect(find.byKey(Key('webwork-frame-command-$id')), findsOneWidget,
          reason: id);
    }
    await tester
        .tap(find.byKey(const Key('webwork-frame-command-webwork.sheet.insertRowAbove')));
    await tester.pumpAndSettle();
    expect(shell.cell('A2'), {'value': 2});
    expect(shell.cell('A3'), {r'$ref': '#$_idNote'});
    expect(shell.history.undoCount, 1);
  });

  testWidgets(
      'WONEQR24-G7: Embed section in cell runs the shell\'s picker, which '
      'refuses a section that would embed the sheet in itself [1003]',
      (tester) async {
    final shell = await _pumpShell(tester);
    await shell.select(tester, 'B1');
    await shell.frameCommand(tester, 'cell.embed');
    expect(find.byKey(const Key('webwork-section-picker')), findsOneWidget);
    expect(find.text('Embed section'), findsOneWidget);
    final holder = tester.widget<ListTile>(
        find.byKey(const Key('webwork-pick-$_idHolder')));
    expect(holder.enabled, isFalse, reason: 'the holder embeds this sheet');

    await tester.enterText(
        find.byKey(const Key('webwork-pick-filter')), 'Rates');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-pick-$_idOtherSheet')));
    await tester.pumpAndSettle();
    expect(shell.cell('B1'), {r'$ref': '$_other#$_idOtherSheet'});
    expect(
      [for (final child in shell.sheet.children) child.ref.encode()],
      contains('$_other#$_idOtherSheet'),
    );
    expect(shell.history.undoCount, 1);
  });

  testWidgets(
      'WONEQR24-G8: Clear cell from the overflow menu empties a section cell '
      'and leaves the section in the document [1003]', (tester) async {
    final shell = await _pumpShell(tester);
    await shell.select(tester, 'A2');
    await shell.frameCommand(tester, 'cell.clear');
    expect(shell.cell('A2'), isNull);
    expect(shell.home.sections[_idNote], isNotNull);
    expect(shell.sheet.children.single.ref.sectionId, _idNote);
    expect(shell.history.undoCount, 1);
  });

  testWidgets(
      'WONEQR43-33: the formula bar\'s reference picker lists the sheets of '
      'every open document, refuses no formula cycle, and the inserted '
      'cross-document reference computes in the tab [1003]', (tester) async {
    final shell = await _pumpShell(tester);
    await shell.select(tester, 'B2');
    await tester.tap(find.byKey(const Key('webwork-formula-insert-reference')));
    await tester.pumpAndSettle();
    expect(find.text('Reference a sheet'), findsOneWidget);
    expect(find.byKey(const Key('webwork-pick-$_idNote')), findsNothing,
        reason: 'a formula reads sheets only');
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('webwork-pick-$_idHolder')))
          .enabled,
      isTrue,
      reason: 'a formula reference is a value, not a transclusion',
    );
    expect(find.byKey(const Key('webwork-pick-embedded')), findsNothing);

    await tester.tap(find.byKey(const Key('webwork-pick-$_idOtherSheet')));
    await tester.pumpAndSettle();
    final bar = tester
        .widget<TextField>(find.byKey(const Key('webwork-formula-bar')))
        .controller!;
    expect(bar.text, "='$_other#$_idOtherSheet'!A1");
    bar.text = "='$_other#$_idOtherSheet'!A1*A1";
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(shell.cell('B2'), {'formula': "='$_other#$_idOtherSheet'!A1*A1"});
    // In a cell — row 10's number is a "10" too, now that the grid shows 30
    // rows (D7 §5.1).
    expect(
        find.descendant(
            of: find.byType(WebworkSheetCellView), matching: find.text('10')),
        findsOneWidget,
        reason: 'Rates!A1 (5) from the other document times A1 (2)');
    expect(
      tester
          .widget<Tooltip>(find.byKey(const Key('webwork-sheet-cell-refs-B2')))
          .message,
      contains('Rates'),
    );
    expect(shell.history.undoCount, 1);
  });
}
