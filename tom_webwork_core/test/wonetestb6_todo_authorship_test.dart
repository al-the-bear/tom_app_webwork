/// wonetestb6 — who wrote a todo and who completed it (D8 §2.1): `author` and
/// `created` on creation, `completed_by` and `completed_date` on completion,
/// both cleared when a todo is reopened. The rule lives on `WebworkTodo`, so
/// the checklist, the board, the details editor, the annotation panel, the
/// todo-file editor, an iCalendar import and a script all apply the same one.
library;

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _idRoot = 'b6000000-0000-4000-8000-000000000001';
const _idCalendar = 'b6000000-0000-4000-8000-000000000002';
const _idTodos = 'b6000000-0000-4000-8000-000000000003';

final DateTime _monday = DateTime.utc(2026, 10, 12);
final DateTime _tuesday = DateTime.utc(2026, 10, 13);

const _ics = 'BEGIN:VCALENDAR\r\n'
    'VERSION:2.0\r\n'
    'BEGIN:VTODO\r\n'
    'UID:new@example.com\r\n'
    'SUMMARY:Write the report\r\n'
    'END:VTODO\r\n'
    'BEGIN:VTODO\r\n'
    'UID:kept@example.com\r\n'
    'SUMMARY:Book the room\r\n'
    'END:VTODO\r\n'
    'END:VCALENDAR\r\n';

WebworkDocument _document({List<WebworkTodo> stored = const []}) {
  final document = WebworkDocument(rootId: _idRoot);
  document.attachSection(WebworkSection(
    id: _idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
      WebworkChild(ref: WebworkRef(sectionId: _idTodos)),
    ],
  ));
  document.attachSection(WebworkSection(
    id: _idCalendar,
    headline: 'Calendar',
    type: WebworkSectionType.calendar,
  ));
  final todos = WebworkSection(
    id: _idTodos,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
  );
  document.attachSection(todos);
  const WebworkTodoCodec()
      .storeListInSection(todos, WebworkTodoList(items: stored));
  return document;
}

List<WebworkTodo> _todos(WebworkDocument d) =>
    const WebworkTodoCodec().listFromSection(d.sections[_idTodos]!).items;

void main() {
  group('WebworkTodo.recordCreation', () {
    test('WONETESTB6-M1: stamps created and author [1013]', () {
      final todo = WebworkTodo(id: 't', title: 'T')
        ..recordCreation(on: _monday, author: 'alexis');
      expect(todo.created, _monday);
      expect(todo.author, 'alexis');
      expect(todo.toMap(), containsPair('author', 'alexis'));
      expect(todo.toMap(), containsPair('created', '2026-10-12'));
    });

    test('WONETESTB6-M2: with no identity the author stays absent [1013]', () {
      final todo = WebworkTodo(id: 't', title: 'T')
        ..recordCreation(on: _monday);
      expect(todo.author, isNull);
      expect(todo.toMap().containsKey('author'), isFalse);
    });
  });

  group('WebworkTodo.changeStatus', () {
    test('WONETESTB6-M3: completing records the date and the completer '
        '[1013]', () {
      final todo = WebworkTodo(id: 't', title: 'T')
        ..changeStatus(WebworkTodoStatus.completed, on: _tuesday, by: 'kim');
      expect(todo.status, WebworkTodoStatus.completed);
      expect(todo.completedDate, _tuesday);
      expect(todo.completedBy, 'kim');
      expect(todo.updated, _tuesday);
    });

    test('WONETESTB6-M4: reopening clears both [1013]', () {
      final todo = WebworkTodo(id: 't', title: 'T')
        ..changeStatus(WebworkTodoStatus.completed, on: _monday, by: 'kim')
        ..changeStatus(WebworkTodoStatus.inProgress, on: _tuesday, by: 'lee');
      expect(todo.completedDate, isNull);
      expect(todo.completedBy, isNull);
      expect(todo.updated, _tuesday);
    });

    test('WONETESTB6-M5: the same status changes nothing — not even '
        '`updated` [1013]', () {
      final todo = WebworkTodo(
        id: 't',
        title: 'T',
        status: WebworkTodoStatus.completed,
        completedDate: _monday,
        completedBy: 'kim',
      )..changeStatus(WebworkTodoStatus.completed, on: _tuesday, by: 'lee');
      expect(todo.completedDate, _monday);
      expect(todo.completedBy, 'kim');
      expect(todo.updated, isNull);
    });

    test('WONETESTB6-M6: cancelling is done but not completed — no '
        'completer [1013]', () {
      final todo = WebworkTodo(id: 't', title: 'T')
        ..changeStatus(WebworkTodoStatus.cancelled, on: _tuesday, by: 'kim');
      expect(todo.isDone, isTrue);
      expect(todo.completedBy, isNull);
      expect(todo.completedDate, isNull);
    });
  });

  test('WONETESTB6-M7: the identity sentinel is no author [1013]', () {
    expect(TomIdentity.attributionOf(TomIdentity.unknownAuthorId),
        isNull);
    expect(TomIdentity.attributionOf('alexis'), 'alexis');
  });

  test('WONETESTB6-M8: a drop into a completed column completes the todo as '
      'the dropper [1013]', () {
    final section = WebworkSection(
      id: _idTodos,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
    );
    final item = WebworkTodo(id: 't', title: 'T');
    final plan = WebworkBoardDrop.plan(
      column: WebworkBoardColumn.condition(
        name: 'Done',
        match: WebworkMatchCondition.fromMap(const {'status': 'completed'}),
      ),
      item: item,
      section: section,
      categories: const {},
      today: _tuesday,
    );
    plan.applyTo(item, on: _tuesday, by: 'kim');
    expect(item.completedBy, 'kim');
    expect(item.completedDate, _tuesday);
  });

  test('WONETESTB6-M9: the write-through completes as the given author '
      '[1013]', () async {
    final document = _document(stored: [WebworkTodo(id: 't', title: 'T')]);
    final index =
        WebworkTodoIndex.build(sections: [document.sections[_idTodos]!]);
    await index.setStatus('t', WebworkTodoStatus.completed,
        on: _tuesday, by: 'kim');
    expect(_todos(document).single.completedBy, 'kim');
  });

  group('iCalendar import', () {
    test('WONETESTB6-M10: a todo the import adds is created today by the '
        'importer; one it replaces keeps what the file says [1013]', () {
      final document = _document(stored: [
        WebworkTodo(id: 'kept@example.com', title: 'Old'),
      ]);
      WebworkICalImportPlan.compute(
        import: const WebworkICalendarCodec().decode(_ics),
        target: document.sections[_idCalendar]!,
      ).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalTodoSection(_idTodos),
        now: _tuesday,
        author: 'alexis',
      );
      final byId = {for (final t in _todos(document)) t.id: t};
      expect(byId['new@example.com']!.author, 'alexis');
      expect(byId['new@example.com']!.created, _tuesday);
      expect(byId['kept@example.com']!.author, isNull,
          reason: 'a replacement is the file\'s todo, not a new one');
      expect(byId['kept@example.com']!.title, 'Book the room');
    });

    test('WONETESTB6-M11: a file that says who wrote a todo is believed '
        '[1013]', () {
      final source = WebworkTodo(id: 'x@example.com', title: 'X')
        ..recordCreation(on: _monday, author: 'kim');
      final ics = const WebworkICalendarCodec().encode(
        todos: [WebworkICalTodo(todo: source)],
      );
      final document = _document();
      WebworkICalImportPlan.compute(
        import: const WebworkICalendarCodec().decode(ics),
        target: document.sections[_idCalendar]!,
      ).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalTodoSection(_idTodos),
        now: _tuesday,
        author: 'alexis',
      );
      final imported = _todos(document).single;
      expect(imported.author, 'kim');
      expect(imported.created, _monday);
    });

    test('WONETESTB6-M12: a file Webwork wrote is taken as it is — a todo with '
        'no creation facts gains none [1013]', () {
      final ics = const WebworkICalendarCodec().encode(
        todos: [WebworkICalTodo(todo: WebworkTodo(id: 'y@x', title: 'Y'))],
      );
      final import = const WebworkICalendarCodec().decode(ics);
      expect(import.writtenByWebwork, isTrue);
      final document = _document();
      WebworkICalImportPlan.compute(
        import: import,
        target: document.sections[_idCalendar]!,
      ).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalTodoSection(_idTodos),
        now: _tuesday,
        author: 'alexis',
      );
      expect(_todos(document).single.created, isNull);
      expect(_todos(document).single.author, isNull);
    });

    test('WONETESTB6-M13: importing a foreign file twice keeps the first '
        'import\'s creation facts [1013]', () {
      final document = _document();
      void importOnce(DateTime on, String author) =>
          WebworkICalImportPlan.compute(
            import: const WebworkICalendarCodec().decode(_ics),
            target: document.sections[_idCalendar]!,
          ).applyTo(
            document.sections[_idCalendar]!,
            destination: const WebworkICalTodoSection(_idTodos),
            now: on,
            author: author,
          );
      importOnce(_monday, 'alexis');
      final first = _todos(document).map((t) => t.toMap()).toList();
      importOnce(_tuesday, 'kim');
      expect(_todos(document).map((t) => t.toMap()).toList(), first);
    });
  });
}
