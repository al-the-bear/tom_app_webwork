/// woneprpc67 — the composition root passes the block report through to every
/// real editor.
///
/// This is the join neither half's own tests can see. Each content-type
/// package asserts that its editor reports (`C67-11`..`C67-29`), and
/// `tom_webwork_ui` asserts that a tab turns a report into a
/// `WebworkBlockSelection` (`C67-30`..`C67-33`) — against a stub, because seam
/// S26 forbids the shell from naming a content-type package at all. What joins
/// them is this root's registrations, and an omitted `onBlockSelected:` on any
/// one of them fails nowhere else: the parameter is optional, the default
/// discards, and the section simply goes on anchoring at section level
/// forever.
///
/// The test drives the **whole shell** rather than a builder in isolation,
/// because the wiring under test is precisely the argument the root hands the
/// registry, and reaching it any other way would supply it from the test.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_calendar_ui/tom_calendar_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = 'c67.webwork';
const idRoot = 'c6700000-0000-4000-8000-000000000001';
const idText = 'c6700000-0000-4000-8000-000000000002';
const idSheet = 'c6700000-0000-4000-8000-000000000003';
const idTodo = 'c6700000-0000-4000-8000-000000000004';
const idCalendar = 'c6700000-0000-4000-8000-000000000005';

/// Today, at noon local time, in UTC.
///
/// The composition root gives the calendar no `initialFocusedDay` — the real
/// app opens on today — so an appointment on a fixed date in the past would
/// simply not be in the day list, and the case would fail for a reason that
/// has nothing to do with what it asserts. Noon keeps the UTC instant on the
/// same *local* day in every timezone the fleet runs in.
final DateTime appointmentStart = () {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, 12).toUtc();
}();

WebworkDocument doc() {
  final d = WebworkDocument.of(
    rootId: idRoot,
    sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkBodyKind.container,
      ),
      WebworkSection(
        id: idText,
        headline: 'A note',
        type: WebworkBodyKind.richtext,
        content: {
          'blocks': [
            {
              'id': 'blk-one',
              'type': 'paragraph',
              'data': {
                'delta': [
                  {'insert': 'Hello'},
                ],
              },
            },
          ],
        },
      ),
      WebworkSection(
        id: idSheet,
        headline: 'Budget',
        type: WebworkBodyKind.spreadsheet,
        content: {
          'columns': [
            {'key': 'A'},
          ],
          'cells': {
            'A1': {'value': 42},
          },
        },
      ),
      WebworkSection(
        id: idTodo,
        headline: 'Sprint',
        type: WebworkBodyKind.list,
        children: webworkInlineItems([
          {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
        ]),
      ),
      WebworkSection(
        id: idCalendar,
        headline: 'Team calendar',
        type: WebworkBodyKind.calendar,
        content: {
          'appointments': [
            {
              'id': 'a1',
              'title': 'Review',
              'start': CalendarAppointment.encodeTime(appointmentStart),
              'end': CalendarAppointment.encodeTime(
                appointmentStart.add(const Duration(hours: 1)),
              ),
            },
          ],
        },
      ),
    ],
  );
  for (final id in [idText, idSheet, idTodo, idCalendar]) {
    d.insertChild(idRoot, null, WebworkRef(sectionId: id));
  }
  return d;
}

/// A collaboration store that keeps its annotations in memory.
final class _MemoryStore extends TomAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final TomAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

late TomAnnotationStore annotations;

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  annotations = _MemoryStore(webworkAnnotationScopeFor(locator));
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(),
      createStore: (scope, backend, form) =>
          TomAnnotationStoreResult(annotations),
    ),
  );
  registerWebworkContentViews(state);
  return state;
}

Widget host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(body: SafeArea(child: WebworkShell())),
  ),
);

/// Opens [sectionId] in a tab of the real shell.
Future<WebworkAppState> open(WidgetTester tester, String sectionId) async {
  final state = buildState();
  addTearDown(state.dispose);
  await tester.pumpWidget(host(state));
  state.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: doc()),
  );
  state.tabs.openSection(locator: locator, sectionId: sectionId);
  await tester.pumpAndSettle();
  return state;
}

/// What the annotation panel would quote from the current selection.
String quoted(WebworkAppState state) {
  final selection = state.blockSelection!;
  final section = state
      .workspace
      .openDocuments[selection.documentLocator]!
      .document
      .sections[selection.sectionId]!;
  return webworkSectionPlainText(section, blockId: selection.blockId);
}

void main() {
  testWidgets('C67-34: the D6 editor\'s caret reaches the shell [0921]', (
    tester,
  ) async {
    final state = await open(tester, idText);
    // The text body is the one of the four this root builds by handing over
    // the whole `WebworkContentViewContext` rather than named arguments — so
    // what it owes is that the context reaching it carries the shell's
    // callback, and that is what is exercised here. Driving the caret would
    // mean naming `EditorState`, i.e. this root taking a dependency on the
    // editor's own package purely for a test; and the editor's end of the
    // wire — which id it picks, and when it declines to pick one — is
    // asserted where the editor is, in `woneprpc67_block_ids_test.dart`.
    final editor = tester.widget<WebworkDocumentEditor>(
      find.byType(WebworkDocumentEditor),
    );
    editor.data.onBlockSelected('blk-one');
    await tester.pumpAndSettle();

    expect(state.blockSelection?.blockId, 'blk-one');
    expect(state.blockSelection!.appliesTo(locator, idText), isTrue);
    expect(quoted(state), contains('Hello'));
  });

  testWidgets('C67-35: the grid\'s selected cell reaches the shell [0921]', (
    tester,
  ) async {
    final state = await open(tester, idSheet);
    final grid = tester.state<WebworkSheetSectionViewState>(
      find.byType(WebworkSheetSectionView),
    );
    final manager = grid.stateManager!;
    manager.setCurrentCell(manager.rows.first.cells['A'], 0, notify: true);
    await tester.pumpAndSettle();

    expect(state.blockSelection?.blockId, 'A1');
    expect(state.blockSelection!.appliesTo(locator, idSheet), isTrue);
    expect(quoted(state), '42');
  });

  testWidgets('WONEB7-J1: a Problems jump to a cell selects it once the '
      'grid has loaded (D4 §2.11)', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(
      WebworkOpenDocument(locator: locator, document: doc()),
    );
    state.requestBlockReveal(locator, idSheet, 'A1');
    state.tabs.openSection(locator: locator, sectionId: idSheet);
    await tester.pumpAndSettle();
    final grid = tester.state<WebworkSheetSectionViewState>(
      find.byType(WebworkSheetSectionView),
    );
    expect(grid.stateManager!.currentCellPosition?.rowIdx, 0);
    expect(grid.stateManager!.currentColumnField, 'A');
    // Taken once.
    expect(
      state.takeBlockReveal(const WebworkSectionTarget(locator, idSheet)),
      isNull,
    );
  });

  testWidgets('C67-36: the checklist\'s focused row reaches the shell [0921]', (
    tester,
  ) async {
    final state = await open(tester, idTodo);
    await tester.tap(find.text('Write the spec'));
    await tester.pumpAndSettle();

    expect(state.blockSelection?.blockId, 'i1');
    expect(state.blockSelection!.appliesTo(locator, idTodo), isTrue);
    expect(quoted(state), contains('Write the spec'));
  });

  testWidgets('C67-37: the calendar\'s tapped event reaches the shell [0921]', (
    tester,
  ) async {
    final state = await open(tester, idCalendar);
    final event = find.byKey(tomCalendarEventKey('a1', appointmentStart));
    await tester.ensureVisible(event);
    await tester.pumpAndSettle();
    await tester.tap(event);
    await tester.pumpAndSettle();

    expect(state.blockSelection?.blockId, 'a1');
    expect(state.blockSelection!.appliesTo(locator, idCalendar), isTrue);
    expect(quoted(state), contains('Review'));
  });

  testWidgets('C67-39: a comment written after selecting is block-anchored '
      '[0921]', (tester) async {
    // The todo's own DONE WHEN, end to end and through the real
    // registrations: select a unit, write a comment, and the annotation that
    // lands carries the block id — and quotes the block rather than the
    // section. Every other case in this file stops at the shell slot; this is
    // the one that shows the slot is *consumed*, which is what the D11 §8.1
    // panel's block branch had never been in the running app.
    //
    // The panel is mounted **beside** the shell and in the same pump. That is
    // where it lives in the running app (the Collaboration activity area on
    // the left, the editor pane in the middle) and it is not incidental: an
    // anchor lives exactly as long as the view that reported it, so pumping
    // the panel in afterwards would tear the editor down, clear the
    // selection, and leave this case asserting the opposite of its subject.
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: const Scaffold(
            body: SafeArea(
              child: Row(
                children: [
                  SizedBox(
                    width: 360,
                    child: WebworkSectionAnnotationPanel(
                      documentLocator: locator,
                      sectionId: idTodo,
                    ),
                  ),
                  Expanded(child: WebworkShell()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    state.workspace.openDocument(
      WebworkOpenDocument(locator: locator, document: doc()),
    );
    state.tabs.openSection(locator: locator, sectionId: idTodo);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Write the spec'));
    await tester.pumpAndSettle();
    expect(state.blockSelection?.blockId, 'i1');

    await tester.tap(find.byKey(const Key('tom-annotation-add-comment')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tom-comment-draft')),
      'about this row',
    );
    await tester.tap(find.byKey(const Key('tom-comment-submit')));
    await tester.pumpAndSettle();

    final comment = annotations.annotationsFor(idTodo).comments.single;
    expect(comment.body, 'about this row');
    expect(
      comment.blockId,
      'i1',
      reason:
          'section-level is the silent failure this whole change '
          'removes: the user selected a row and would have got a comment '
          'about the list',
    );
    expect(
      webworkSectionPlainText(
        state.workspace.openDocuments[locator]!.document.sections[idTodo]!,
        blockId: comment.blockId!,
      ),
      contains('Write the spec'),
      reason: 'and the anchor has to quote the row, not nothing',
    );
  });

  testWidgets('C67-38: switching tabs does not leave a stale anchor [0921]', (
    tester,
  ) async {
    final state = await open(tester, idTodo);
    await tester.tap(find.text('Write the spec'));
    await tester.pumpAndSettle();
    expect(state.blockSelection?.sectionId, idTodo);

    // The anchor names a section the user is no longer looking at. Leaving it
    // standing would let a comment written on the next section be anchored
    // against a block of the previous one.
    state.tabs.remove(state.tabs.activeItem!);
    await tester.pumpAndSettle();
    expect(state.blockSelection, isNull);
  });
}
