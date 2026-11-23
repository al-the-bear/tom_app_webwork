/// woneprpd6 — the export, for tasks and for the whole document.
///
/// The round trips are settled in `tom_webwork_core`'s test of the same name.
/// What a running shell shows is the scope rule: which sections the action
/// appears with, which scopes each is offered, and what each writes.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idCalendar = '00000000-0000-4000-8000-000000000002';
const _idTodos = '00000000-0000-4000-8000-000000000003';
const _idOtherTodos = '00000000-0000-4000-8000-000000000004';
const _idText = '00000000-0000-4000-8000-000000000005';
const _locator = 'a.webwork';

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

class _Actions implements WebworkShellActions {
  String? fileName;
  String? ics;

  @override
  Future<void> exportICalendar(BuildContext context) =>
      runWebworkICalendarExport(
        context,
        saveFile: (name, contents) async {
          fileName = name;
          ics = contents;
          return name;
        },
      );

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> newDocument(BuildContext context) async {}

  @override
  Future<void> openDocument(BuildContext context) async {}

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) async {}
}

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
        WebworkChild(ref: WebworkRef(sectionId: _idTodos)),
        WebworkChild(ref: WebworkRef(sectionId: _idOtherTodos)),
        WebworkChild(ref: WebworkRef(sectionId: _idText)),
      ],
    ),
  ]);
  for (final (id, headline, type) in [
    (_idCalendar, 'Team calendar', WebworkSectionType.calendar),
    (_idTodos, 'Team tasks', WebworkSectionType.todo),
    (_idOtherTodos, 'Release tasks', WebworkSectionType.todo),
    (_idText, 'Chapter 1', WebworkSectionType.text),
  ]) {
    d.attachSection(WebworkSection(id: id, headline: headline, type: type));
  }
  const WebworkCalendarCodec().storeAppointmentsInSection(
    d.sections[_idCalendar]!,
    [
      CalendarAppointment(
        id: 'standup',
        title: 'Standup',
        start: DateTime.utc(2026, 6, 10, 9),
        end: DateTime.utc(2026, 6, 10, 10),
      ),
    ],
  );
  const WebworkTodoCodec().storeListInSection(
    d.sections[_idTodos]!,
    WebworkTodoList(items: [
      TomItem(id: 'one', headline: 'Write the report'),
      TomItem(id: 'two', headline: 'Book the room'),
    ]),
  );
  const WebworkTodoCodec().storeListInSection(
    d.sections[_idOtherTodos]!,
    WebworkTodoList(items: [TomItem(id: 'three', headline: 'Tag the build')]),
  );
  return d;
}

Future<({WebworkAppState app, _Actions actions})> open(
  WidgetTester tester,
  String sectionId,
) async {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final actions = _Actions();
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    actions: actions,
    annotations: WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) =>
          WebworkAnnotationStoreResult(_MemoryStore(scope)),
    ),
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  app.workspace
      .openDocument(WebworkOpenDocument(locator: _locator, document: _doc()));
  app.workspace.openSection(locator: _locator, sectionId: sectionId);
  await tester.pumpAndSettle();
  await app.annotationsFor(_locator)!.addTodo(
      _idText,
      WebworkAnnotatedTodo(
        todo: TomItem(id: 'note', headline: 'Fix the wording'),
        envelope: WebworkAnnotationEnvelope(
            created: DateTime.utc(2026, 9, 29), author: 'ada'),
      ));
  await tester.pumpAndSettle();
  return (app: app, actions: actions);
}

Future<void> exportWith(WidgetTester t, WebworkICalExportScope scope) async {
  // The bar scrolls, and this button sits after the formatting group.
  await t.ensureVisible(find.byKey(const Key('webwork-action-export-ical')));
  await t.pump();
  await t.tap(find.byKey(const Key('webwork-action-export-ical')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key('webwork-ical-export-scope-${scope.name}')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('webwork-ical-export-confirm')));
  await t.pumpAndSettle();
}

Finder scopeTile(WebworkICalExportScope scope) =>
    find.byKey(Key('webwork-ical-export-scope-${scope.name}'));

WebworkICalImport decoded(String ics) =>
    const WebworkICalendarCodec().decode(ics);

void main() {
  testWidgets('the export appears with a task list, and the import does not',
      (t) async {
    await open(t, _idTodos);

    expect(find.byKey(const Key('webwork-action-export-ical')), findsOneWidget);
    expect(find.byKey(const Key('webwork-action-import-ical')), findsNothing,
        reason: 'a task list has no calendar to import into');
  });

  testWidgets('a task list is offered its own scope and the document, and '
      'neither calendar scope', (t) async {
    await open(t, _idTodos);
    // The bar scrolls, and this button sits after the formatting group.
    await t.ensureVisible(find.byKey(const Key('webwork-action-export-ical')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-export-ical')));
    await t.pumpAndSettle();

    expect(scopeTile(WebworkICalExportScope.tasks), findsOneWidget);
    expect(scopeTile(WebworkICalExportScope.document), findsOneWidget);
    expect(scopeTile(WebworkICalExportScope.section), findsNothing);
    expect(scopeTile(WebworkICalExportScope.aggregate), findsNothing);
  });

  testWidgets('a calendar is offered the document too, and not the task '
      'scope', (t) async {
    await open(t, _idCalendar);
    // The bar scrolls, and this button sits after the formatting group.
    await t.ensureVisible(find.byKey(const Key('webwork-action-export-ical')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-export-ical')));
    await t.pumpAndSettle();

    expect(scopeTile(WebworkICalExportScope.section), findsOneWidget);
    expect(scopeTile(WebworkICalExportScope.aggregate), findsOneWidget);
    expect(scopeTile(WebworkICalExportScope.document), findsOneWidget);
    expect(scopeTile(WebworkICalExportScope.tasks), findsNothing);
  });

  testWidgets('the task scope writes that list\'s items and nothing else',
      (t) async {
    final built = await open(t, _idTodos);

    await exportWith(t, WebworkICalExportScope.tasks);

    final file = decoded(built.actions.ics!);
    expect(file.todos.map((e) => e.todo.id), ['one', 'two']);
    expect(file.todos.map((e) => e.sectionId).toSet(), {_idTodos});
    expect(file.events, isEmpty);
    expect(built.actions.fileName, 'Team-tasks.ics');
    expect(find.textContaining('2 tasks exported'), findsOneWidget);
    expect(find.textContaining('appointment'), findsNothing,
        reason: 'a task-list export does not report appointments it could '
            'not have held');
  });

  testWidgets('the document scope writes every appointment and every task, '
      'annotations included, from either kind of section', (t) async {
    for (final start in [_idTodos, _idCalendar]) {
      final built = await open(t, start);

      await exportWith(t, WebworkICalExportScope.document);

      final file = decoded(built.actions.ics!);
      expect(file.events.map((e) => e.appointment.id), ['standup'],
          reason: 'started on $start');
      expect(file.todos.map((e) => e.todo.id).toSet(),
          {'one', 'two', 'three', 'note'});
      expect(
          file.todos.singleWhere((e) => e.todo.id == 'note').sectionId, _idText,
          reason: 'an annotation leaves with the section it is anchored on');
      expect(built.actions.fileName, 'Handbook-document.ics',
          reason: 'the same file whichever section it was started on');
      expect(find.textContaining('1 appointment and 4 tasks exported'),
          findsOneWidget);
    }
  });

  testWidgets('the two calendar scopes write no tasks', (t) async {
    final built = await open(t, _idCalendar);

    await exportWith(t, WebworkICalExportScope.aggregate);

    expect(decoded(built.actions.ics!).todos, isEmpty);
    expect(decoded(built.actions.ics!).events, hasLength(1));
  });
}
