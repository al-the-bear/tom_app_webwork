/// woneqr45 item 4 — seam S13: the D5 §5 merge view accepts a
/// `(base, ours, theirs)` triple from **any caller**, and draws each pane in
/// the section's own content type.
///
/// The view used to read its conflicts only from the workspace's sync queue,
/// so a caller with a triple of its own — a D28 surface, an agent — had to
/// pretend to be a sync cycle to show one. Here the triples are handed to the
/// view directly, the queue stays empty throughout, and each pane is the
/// type's registered body: a checklist, a grid, a calendar.
///
/// Through the real registration, because "in that type's own view" is a
/// property of the bodies the product ships.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const locator = 'qr45.webwork';
const idRoot = '45400000-0000-4000-8000-000000000001';
const idTodo = '45400000-0000-4000-8000-000000000002';
const idSheet = '45400000-0000-4000-8000-000000000003';
const idCalendar = '45400000-0000-4000-8000-000000000004';

final t0 = DateTime.utc(2026, 10, 4, 9);

WebworkSection todo(String side) => WebworkSection(
      id: idTodo,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      created: t0,
      modified: t0,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Task $side', 'status': 'not-started'},
        ],
      },
    );

WebworkSection sheet(String side, int value) => WebworkSection(
      id: idSheet,
      headline: 'Budget',
      type: WebworkSectionType.spreadsheet,
      created: t0,
      modified: t0,
      content: {
        'cells': {
          'A1': {'value': 'Rent $side'},
          'B1': {'value': value},
        },
      },
    );

WebworkSection calendar(String side) => WebworkSection(
      id: idCalendar,
      headline: 'Dates',
      type: WebworkSectionType.calendar,
      created: t0,
      modified: t0,
      content: {
        'appointments': [
          {
            'id': 'a1',
            'title': 'Meeting $side',
            'allDay': true,
            'start': '2026-10-05',
            'end': '2026-10-05',
          },
        ],
      },
    );

WebworkDocument document() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        created: t0,
        modified: t0,
        children: const [
          WebworkChild(ref: WebworkRef.section(idTodo)),
          WebworkChild(ref: WebworkRef.section(idSheet)),
          WebworkChild(ref: WebworkRef.section(idCalendar)),
        ],
      ),
      todo('ours'),
      sheet('ours', 1),
      calendar('ours'),
    ]);

/// Three triples, as a caller that is not a merge holds them.
WebworkDocumentConflicts triples() => WebworkDocumentConflicts(
      locator: locator,
      conflicts: [
        webworkSectionConflict(
          sectionId: idTodo,
          base: todo('base'),
          ours: todo('ours'),
          theirs: todo('theirs'),
        ),
        webworkSectionConflict(
          sectionId: idSheet,
          base: sheet('base', 0),
          ours: sheet('ours', 1),
          theirs: sheet('theirs', 2),
        ),
        webworkSectionConflict(
          sectionId: idCalendar,
          base: calendar('base'),
          ours: calendar('ours'),
          theirs: calendar('theirs'),
        ),
      ],
    );

Future<({WebworkAppState app, WebworkDocument doc})> open(
    WidgetTester tester) async {
  tester.view.physicalSize = const Size(1800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
  addTearDown(app.dispose);
  registerWebworkContentViews(app);
  final doc = document();
  app.workspace
      .openDocument(WebworkOpenDocument(locator: locator, document: doc));
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: Scaffold(body: WebworkMergeView(conflicts: triples())),
    ),
  ));
  await tester.pumpAndSettle();
  return (app: app, doc: doc);
}

Future<void> select(WidgetTester tester, String headline) async {
  await tester.tap(find.descendant(
    of: find.byKey(const Key('tom-merge-conflict-list')),
    matching: find.text(headline),
  ));
  await tester.pumpAndSettle();
}

/// Every pane of the selected conflict — base, ours, theirs and the result —
/// holds exactly one [type]-widget, and no pane holds another type's body.
///
/// Returns the version each pane's body was handed, in pane order.
List<WebworkSection> expectPanesIn(
  WidgetTester tester,
  Type type,
  WebworkSection Function(Widget body) sectionOf,
) {
  final panes = find.byType(WebworkMergeSectionBody);
  expect(panes, findsNWidgets(4), reason: 'base, ours, theirs, result');
  final shown = <WebworkSection>[];
  for (var i = 0; i < 4; i++) {
    final body = find.descendant(of: panes.at(i), matching: find.byType(type));
    expect(body, findsOneWidget,
        reason: 'pane $i is drawn by the type\'s own body');
    shown.add(sectionOf(tester.widget(body)));
  }
  for (final other in {
    WebworkTodoChecklist,
    WebworkSheetGrid,
    WebworkCalendarView,
  }..remove(type)) {
    expect(find.byType(other), findsNothing, reason: '$other');
  }
  expect(tester.takeException(), isNull, reason: 'every pane lays out');
  return shown;
}

void main() {
  testWidgets('WONEQR45-4a: a caller hands the view three triples directly; '
      'the workspace queue is never involved [1004]', (tester) async {
    final h = await open(tester);
    expect(h.app.sync.conflicts, isEmpty);
    expect(find.text('Resolve conflicts (3)'), findsOneWidget);
    for (final name in ['Tasks', 'Budget', 'Dates']) {
      expect(
        find.descendant(
          of: find.byKey(const Key('tom-merge-conflict-list')),
          matching: find.text(name),
        ),
        findsOneWidget,
      );
    }
    expect(find.byKey(const Key('tom-merge-take-base')), findsOneWidget,
        reason: 'a triple with a base has three panes');
  });

  testWidgets('WONEQR45-4b: a todo conflict is compared as checklists '
      '[1004]', (tester) async {
    await open(tester);
    await select(tester, 'Tasks');
    final shown = expectPanesIn(tester, WebworkTodoChecklist,
        (body) => (body as WebworkTodoChecklist).section);
    expect([
      for (final section in shown)
        const WebworkTodoCodec().listFromSection(section).items.single.title,
    ], ['Task base', 'Task ours', 'Task theirs', 'Task ours']);
  });

  testWidgets('WONEQR45-4c: a spreadsheet conflict is compared as grids '
      '[1004]', (tester) async {
    await open(tester);
    await select(tester, 'Budget');
    final shown = expectPanesIn(tester, WebworkSheetGrid,
        (body) => (body as WebworkSheetGrid).section);
    expect([
      for (final section in shown)
        const WebworkSheetCodec()
            .sheetFromSection(section)
            .cells[CellAddress.parse('A1')]!
            .value,
    ], ['Rent base', 'Rent ours', 'Rent theirs', 'Rent ours']);
  });

  testWidgets('WONEQR45-4d: a calendar conflict is compared as calendars '
      '[1004]', (tester) async {
    await open(tester);
    await select(tester, 'Dates');
    final shown = expectPanesIn(tester, WebworkCalendarView,
        (body) => (body as WebworkCalendarView).section);
    expect([
      for (final section in shown)
        const WebworkCalendarCodec()
            .appointmentsFromSection(section)
            .single
            .title,
    ], ['Meeting base', 'Meeting ours', 'Meeting theirs', 'Meeting ours']);
  });

  testWidgets('WONEQR45-4e: confirming a handed-over conflict writes it '
      'through the update operations and takes it off the list [1004]',
      (tester) async {
    final h = await open(tester);
    final live = h.doc.sections[idSheet]!;
    await select(tester, 'Budget');
    await tester.tap(find.byKey(const Key('tom-merge-take-theirs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tom-merge-confirm')));
    await tester.pumpAndSettle();

    expect(identical(h.doc.sections[idSheet], live), isTrue,
        reason: 'D5 §9: the section is updated, not replaced');
    final cells = const WebworkSheetCodec().sheetFromSection(live).cells;
    expect(cells[CellAddress.parse('A1')]!.value, 'Rent theirs');
    expect(find.text('Resolve conflicts (2)'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('tom-merge-conflict-list')),
        matching: find.text('Budget'),
      ),
      findsNothing,
    );
    expect(h.app.undoFor(locator)!.undoCount, 1,
        reason: 'one undo entry (D2 §7)');
  });
}
