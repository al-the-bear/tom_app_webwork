/// woneprpc6 — the review dialog's destination for imported `VTODO`s.
///
/// The plan's arithmetic — which section can receive them, how the merge works,
/// that the two writes are one group — is settled in `tom_webwork_core`'s
/// `woneprpc6_ical_todo_destination_test.dart` without a Flutter binding. What
/// is left for a widget test is the three things the DONE WHEN clause names and
/// only a running shell can show: that a mixed `.ics` imports both halves in
/// one step, that one Undo restores both, and that declining still lists the
/// tasks as not imported.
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
const _locator = 'a.webwork';

/// One event and one task — the file the DONE WHEN clause is about.
const _mixedIcs = 'BEGIN:VCALENDAR\r\n'
    'VERSION:2.0\r\n'
    'BEGIN:VEVENT\r\n'
    'UID:standup@example.com\r\n'
    'DTSTART:20260610T090000Z\r\n'
    'DTEND:20260610T100000Z\r\n'
    'SUMMARY:Standup\r\n'
    'END:VEVENT\r\n'
    'BEGIN:VTODO\r\n'
    'UID:task@example.com\r\n'
    'SUMMARY:Write the report\r\n'
    'END:VTODO\r\n'
    'END:VCALENDAR\r\n';

class _ImportActions implements WebworkShellActions {
  final String ics;

  _ImportActions(this.ics);

  @override
  Future<void> importICalendar(BuildContext context) =>
      runWebworkICalendarImport(context, pickFile: () async => ics);

  @override
  Future<void> exportICalendar(BuildContext context) async {}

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

WebworkAppState buildState(WebworkShellActions actions) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    actions: actions,
  );
}

WebworkDocument doc({bool todoSection = false}) {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [
        const WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
        if (todoSection) const WebworkChild(ref: WebworkRef(sectionId: _idTodos)),
      ],
    ),
    WebworkSection(
      id: _idCalendar,
      headline: 'Team calendar',
      type: WebworkSectionType.calendar,
    ),
  ]);
  if (todoSection) {
    d.attachSection(WebworkSection(
      id: _idTodos,
      headline: 'Team tasks',
      type: WebworkSectionType.todo,
    ));
  }
  return d;
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

Future<WebworkAppState> openCalendar(
  WidgetTester tester, {
  bool todoSection = false,
  String ics = _mixedIcs,
}) async {
  final state = buildState(_ImportActions(ics));
  addTearDown(state.dispose);
  await tester.pumpWidget(host(state));
  state.workspace.openDocument(WebworkOpenDocument(
      locator: _locator, document: doc(todoSection: todoSection)));
  state.workspace.openSection(locator: _locator, sectionId: _idCalendar);
  await tester.pumpAndSettle();
  return state;
}

WebworkDocument documentOf(WebworkAppState state) =>
    state.workspace.documents[_locator]!;

List<CalendarAppointment> appointmentsIn(WebworkAppState state) =>
    const WebworkCalendarCodec()
        .appointmentsFromSection(documentOf(state).sections[_idCalendar]!);

List<TomItem> todosIn(WebworkAppState state, String sectionId) =>
    const WebworkTodoCodec()
        .listFromSection(documentOf(state).sections[sectionId]!)
        .items;

Future<void> reachReview(WidgetTester tester) async {
  // The bar scrolls, and this button sits after the formatting group.
  await tester.ensureVisible(find.byKey(const Key('webwork-action-import-ical')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('webwork-action-import-ical')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-ical-source-file')));
  await tester.pumpAndSettle();
}

/// Picks an entry of the destination dropdown by its label.
///
/// `.last` is the open menu's copy: the button keeps rendering the selected
/// item underneath it, so a bare `find.text` matches two widgets.
Future<void> chooseDestination(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('webwork-ical-todo-destination')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a mixed .ics imports events and tasks in one step', (t) async {
    final state = await openCalendar(t, todoSection: true);
    await reachReview(t);
    await chooseDestination(t, 'Team tasks');

    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(appointmentsIn(state).map((a) => a.id), ['standup@example.com']);
    expect(todosIn(state, _idTodos).map((i) => i.headline), ['Write the report']);
    expect(state.undoFor(_locator)!.undoCount, 1,
        reason: 'two sections written, one undo entry — "one step" is a claim '
            'about the history, and the history is where it is checked');
  });

  testWidgets('and one Undo restores both sections', (t) async {
    final state = await openCalendar(t, todoSection: true);
    final calendarBefore = Map<String, Object?>.from(
        documentOf(state).sections[_idCalendar]!.content);
    final todosBefore =
        Map<String, Object?>.from(documentOf(state).sections[_idTodos]!.content);
    await reachReview(t);
    await chooseDestination(t, 'Team tasks');
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    // The import scrolled the bar to its own button; bring this one back.
    await t.ensureVisible(find.byKey(const Key('webwork-action-undo')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-undo')));
    await t.pumpAndSettle();

    expect(documentOf(state).sections[_idCalendar]!.content,
        equals(calendarBefore));
    expect(documentOf(state).sections[_idTodos]!.content, equals(todosBefore),
        reason: 'a single Undo that left the tasks behind would leave the '
            'document in a state the import never produced');
  });

  testWidgets('declining a destination still lists the tasks as not imported',
      (t) async {
    final state = await openCalendar(t, todoSection: true);
    await reachReview(t);

    expect(find.text('• Write the report — not imported'), findsOneWidget,
        reason: 'the report is not conditional on the destination feature');

    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    expect(appointmentsIn(state).map((a) => a.id), ['standup@example.com']);
    expect(todosIn(state, _idTodos), isEmpty,
        reason: 'declining is the default and the import honours it');
  });

  testWidgets('choosing a destination changes what each task line says',
      (t) async {
    await openCalendar(t, todoSection: true);
    await reachReview(t);
    await chooseDestination(t, 'Team tasks');

    expect(find.text('• Write the report — not imported'), findsNothing);
    expect(find.text('• Write the report — into "Team tasks"'), findsOneWidget,
        reason: 'the line is the report AND the confirmation — a user reads '
            'where each task is going from the same place they read that it '
            'exists');
  });

  testWidgets('a document with no C3 section is offered one to create',
      (t) async {
    final state = await openCalendar(t);
    await reachReview(t);
    await chooseDestination(t, 'New "Imported tasks" section');
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();

    final created = documentOf(state)
        .sections
        .values
        .where((s) => s.type == WebworkSectionType.todo)
        .toList();
    expect(created, hasLength(1));
    expect(created.single.headline, 'Imported tasks');
    expect(todosIn(state, created.single.id).map((i) => i.headline),
        ['Write the report']);
    expect(documentOf(state).root.children.map((c) => c.ref.sectionId),
        [_idCalendar, created.single.id],
        reason: 'created beside the calendar section, which is where a user '
            'looking for it would look');
  });

  testWidgets('and one Undo removes the section the import created', (t) async {
    final state = await openCalendar(t);
    await reachReview(t);
    await chooseDestination(t, 'New "Imported tasks" section');
    await t.tap(find.byKey(const Key('webwork-ical-review-apply')));
    await t.pumpAndSettle();
    expect(state.undoFor(_locator)!.undoCount, 1);

    // The import scrolled the bar to its own button; bring this one back.
    await t.ensureVisible(find.byKey(const Key('webwork-action-undo')));
    await t.pump();
    await t.tap(find.byKey(const Key('webwork-action-undo')));
    await t.pumpAndSettle();

    expect(
      documentOf(state).sections.values.where(
          (s) => s.type == WebworkSectionType.todo),
      isEmpty,
      reason: 'the creation is a step of the import\'s group, so reversing the '
          'import reverses it',
    );
    expect(appointmentsIn(state), isEmpty);
  });

  testWidgets('an .ics of nothing but tasks is importable once they have a home',
      (t) async {
    const onlyTodos = 'BEGIN:VCALENDAR\r\n'
        'VERSION:2.0\r\n'
        'BEGIN:VTODO\r\n'
        'UID:task@example.com\r\n'
        'SUMMARY:Write the report\r\n'
        'END:VTODO\r\n'
        'END:VCALENDAR\r\n';
    final state = await openCalendar(t, todoSection: true, ics: onlyTodos);
    await reachReview(t);

    final apply = find.byKey(const Key('webwork-ical-review-apply'));
    expect(t.widget<FilledButton>(apply).onPressed, isNull,
        reason: 'nothing would be written while the tasks are declined');

    await chooseDestination(t, 'Team tasks');

    expect(t.widget<FilledButton>(apply).onPressed, isNotNull,
        reason: 'with a destination there is an import to confirm — the button '
            'asks "would this write anything", not "does the calendar get '
            'anything"');

    await t.tap(apply);
    await t.pumpAndSettle();
    expect(todosIn(state, _idTodos).map((i) => i.headline), ['Write the report']);
  });
}
