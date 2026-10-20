/// swd21 — Content-view wiring: the standalone app registers the production
/// document, spreadsheet, calendar, todo and kanban editors into the shell's
/// content-view registry, so opening a section of each type renders its real
/// editor instead of the read-only fallback.
///
/// `woneprpb3` added the last two: `todo` moved off the shared read-only
/// document renderer onto the D8 §4 checklist editor, and `kanban` gained the
/// §7 board where it previously had no builder at all.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idText = '00000000-0000-4000-8000-000000000002';
const idSheet = '00000000-0000-4000-8000-000000000003';
const idCalendar = '00000000-0000-4000-8000-000000000004';
const idTodo = '00000000-0000-4000-8000-000000000005';
const idBoard = '00000000-0000-4000-8000-000000000006';

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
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
  registerWebworkContentViews(state);
  return state;
}

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot);
  d
    ..attachSection(WebworkSection(
        id: idRoot, headline: 'Root', type: WebworkSectionType.container))
    ..attachSection(WebworkSection(
      id: idText,
      headline: 'A note',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Hello world'}
              ],
            },
          },
        ],
      },
    ))
    ..attachSection(WebworkSection(
      id: idSheet,
      headline: 'Numbers',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'}
        ],
        'cells': <String, Object?>{},
      },
    ))
    ..attachSection(WebworkSection(
      id: idCalendar,
      headline: 'Schedule',
      type: WebworkSectionType.calendar,
      content: {'appointments': <Object?>[]},
    ))
    ..attachSection(WebworkSection(
      id: idTodo,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
        ],
      },
    ))
    ..attachSection(WebworkSection(
      id: idBoard,
      headline: 'Sprint board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          {
            'name': 'Open',
            'match': {'status': 'not-started'},
          },
        ],
      },
    ));
  for (final id in [idText, idSheet, idCalendar, idTodo, idBoard]) {
    d.insertChild(idRoot, null, WebworkRef(sectionId: id));
  }
  return d;
}

/// A save handle for a document that has never been written.
WebworkOpenDocument opened(String locator) =>
    WebworkOpenDocument(locator: locator, document: doc());

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  testWidgets('registers editors for the six wired content types',
      (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    expect(state.registry.hasBuilderFor(WebworkSectionType.text), isTrue);
    expect(state.registry.hasBuilderFor(WebworkSectionType.spreadsheet), isTrue);
    expect(state.registry.hasBuilderFor(WebworkSectionType.calendar), isTrue);
    expect(state.registry.hasBuilderFor(WebworkSectionType.todo), isTrue);
    expect(state.registry.hasBuilderFor(WebworkSectionType.kanban), isTrue);
    // C8 (woneqrc3): the D10 read-only body.
    expect(state.registry.hasBuilderFor(WebworkSectionType.password), isTrue);
    // wonetestb1: a container draws its children, and places its embeds.
    expect(state.registry.hasBuilderFor(WebworkSectionType.container), isTrue);
    expect(state.registry.placesEmbeds(WebworkSectionType.container), isTrue);
  });

  testWidgets('a text section renders the D6 editor', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idText);
    await tester.pump();

    // The registration this root shipped until woneprpc56 pointed `text` at a
    // read-only renderer, so the D6 block editor was built and unreachable.
    expect(find.byType(WebworkDocumentEditor), findsOneWidget);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
    // What this root owes is the *registration*. That the editor then opens
    // on the stored body, writes back through the codec and reconciles is
    // `tom_webwork_documents`' own contract, asserted there — and asserting it
    // here would mean naming `appflowy_editor` in the composition root's
    // tests, which is precisely the dependency the registry seam exists to
    // keep out of everything above the content package.
    // The §3.7 body is what an *embed* gets, not a tab: a tab draws the
    // section as itself, at depth 0.
    expect(find.byType(WebworkTextSectionBody), findsNothing);
    expect(find.byType(WebworkSectionView), findsNothing);
  });

  testWidgets('a spreadsheet section renders the grid', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idSheet);
    await tester.pump();

    expect(find.byType(WebworkSheetGrid), findsOneWidget);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
  });

  testWidgets('a calendar section renders the calendar', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idCalendar);
    await tester.pump();

    expect(find.byType(WebworkCalendarView), findsOneWidget);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
  });

  testWidgets('a todo section renders the checklist editor, not the renderer',
      (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idTodo);
    await tester.pump();

    expect(find.byType(WebworkTodoChecklist), findsOneWidget);
    // `todo` used to share the read-only document renderer; it no longer does.
    expect(find.byType(WebworkSectionView), findsNothing);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
    expect(find.text('Write the spec'), findsOneWidget);
  });

  testWidgets('a kanban section renders the board', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idBoard);
    await tester.pump();

    expect(find.byType(WebworkBoardView), findsOneWidget);
    expect(find.byType(WebworkFallbackSectionBody), findsNothing);
    // The column projects the document's one open item — which is what proves
    // the board reached the *document*, not just its own section body.
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Write the spec'), findsOneWidget);
  });

  testWidgets(
      'WONEPRPD119-V1: the board holds the shell\'s converged todo index '
      '[0930]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    state.workspace.openSection(locator: 'a.webwork', sectionId: idBoard);
    await tester.pump();

    final board =
        tester.widget<WebworkBoardView>(find.byType(WebworkBoardView));
    expect(board.todoIndex, isNotNull);
    expect(identical(board.todoIndex, state.todoIndexFor('a.webwork')), isTrue,
        reason: 'a drop and the Boards area read one index (seam S5), not '
            'a second one built per gesture');
  });

  testWidgets('the source view mode is the frame\'s canonical fragment, '
      'not a body\'s dump', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(opened('a.webwork'));
    final tab =
        state.workspace.openSection(locator: 'a.webwork', sectionId: idText);
    state.workspace.setViewMode(tab, WebworkViewMode.source);
    await tester.pump();

    // Source mode replaces the rendered document with the shell's editor
    // over the §3.4 fragment; no registered body is asked for a source form.
    expect(find.byType(WebworkDocumentEditor), findsNothing);
    expect(find.byType(WebworkSectionSourceView), findsOneWidget);
  });
}
