/// woneprpc6 — where an import's `VTODO`s go, and why that is one operation.
///
/// D9 §6.3 decodes a VTODO into a real `TomTodo`, and D8's C3 section is
/// the only body that can hold one. Before this todo the import stopped at
/// reporting them, because no todo editor existed to offer as a destination.
/// Now it can offer one — and the requirement that came with it is the part
/// worth testing: applying writes **two** sections as **one** undoable
/// operation. Two independently reversible writes would let a user undo the
/// appointments and keep the tasks, which is a document state the import never
/// produced.
///
/// The widget half — that the picker exists, that declining still reports —
/// is in `tom_webwork_ui`'s `woneprpc6_ical_todo_destination_test.dart`. The
/// arithmetic is here, without a Flutter binding.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _idRoot = 'a0000000-0000-4000-8000-000000000001';
const _idCalendar = 'c0000000-0000-4000-8000-000000000001';
const _idTodos = 'd0000000-0000-4000-8000-000000000001';
const _idNew = 'e0000000-0000-4000-8000-000000000001';

/// One `.ics` carrying both kinds — the file the DONE WHEN clause names.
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
    'BEGIN:VTODO\r\n'
    'UID:other@example.com\r\n'
    'SUMMARY:Book the room\r\n'
    'END:VTODO\r\n'
    'END:VCALENDAR\r\n';

/// A document shaped like the one the shell opens: a container root with a
/// calendar child, and optionally a C3 sibling beside it.
WebworkDocument documentWith({
  bool todoSection = false,
  List<TomItem> stored = const [],
}) {
  final document = WebworkDocument(rootId: _idRoot);
  document.attachSection(WebworkSection(
    id: _idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: [
      const WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
      if (todoSection) const WebworkChild(ref: WebworkRef(sectionId: _idTodos)),
    ],
  ));
  document.attachSection(WebworkSection(
    id: _idCalendar,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
  ));
  if (todoSection) {
    final section = WebworkSection(
      id: _idTodos,
      headline: 'Team tasks',
      type: WebworkSectionType.todo,
    );
    document.attachSection(section);
    const WebworkTodoCodec()
        .storeListInSection(section, WebworkTodoList(items: stored));
  }
  return document;
}

WebworkICalImportPlan planFor(WebworkDocument document, [String ics = _mixedIcs]) =>
    WebworkICalImportPlan.compute(
      import: const WebworkICalendarCodec().decode(ics),
      target: document.sections[_idCalendar]!,
    );

List<CalendarAppointment> appointmentsOf(WebworkDocument d) =>
    const WebworkCalendarCodec()
        .appointmentsFromSection(d.sections[_idCalendar]!);

List<TomItem> todosOf(WebworkDocument d, String sectionId) =>
    const WebworkTodoCodec().listFromSection(d.sections[sectionId]!).items;

void main() {
  group('the destinations a plan can offer', () {
    test('lists the document\'s C3 sections, headline and all', () {
      final plan = planFor(documentWith(todoSection: true));

      expect(plan.todoTargets,
          [const WebworkICalTodoTarget(sectionId: _idTodos, headline: 'Team tasks')],
          reason: 'the dialog labels the choice with the headline, so the '
              'headline travels with the id rather than being looked up by a '
              'widget walking the document');
    });

    test('and is empty when there are none, which is not a dead end', () {
      final plan = planFor(documentWith());

      expect(plan.todoTargets, isEmpty);
      expect(
        plan.wouldWrite(const WebworkICalNewTodoSection()),
        isTrue,
        reason: 'a document with no C3 section can still receive the tasks — '
            'the import creates one',
      );
    });

    test('declining is a decision, and it writes nothing extra', () {
      final plan = planFor(documentWith(todoSection: true));

      expect(plan.wouldWrite(const WebworkICalTodoDeclined()), isTrue,
          reason: 'there are appointments to write regardless');
    });

    test('a file of only VTODOs is worth applying only once they have a home',
        () {
      const onlyTodos = 'BEGIN:VCALENDAR\r\n'
          'VERSION:2.0\r\n'
          'BEGIN:VTODO\r\n'
          'UID:task@example.com\r\n'
          'SUMMARY:Write the report\r\n'
          'END:VTODO\r\n'
          'END:VCALENDAR\r\n';
      final plan = planFor(documentWith(todoSection: true), onlyTodos);

      expect(plan.isEmpty, isTrue,
          reason: 'nothing goes into the calendar section');
      expect(plan.wouldWrite(const WebworkICalTodoDeclined()), isFalse);
      expect(plan.wouldWrite(const WebworkICalTodoSection(_idTodos)), isTrue,
          reason: 'the Import button is live exactly when a write would '
              'happen — and with a destination, one would');
    });
  });

  group('applying into an existing C3 section', () {
    test('writes the events to the calendar and the tasks to the section', () {
      final document = documentWith(todoSection: true);
      planFor(document).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalTodoSection(_idTodos),
      );

      expect(appointmentsOf(document).map((a) => a.id),
          ['standup@example.com']);
      expect(todosOf(document, _idTodos).map((t) => t.headline),
          ['Write the report', 'Book the room']);
    });

    test('keeps what the section already held, in its order', () {
      final document = documentWith(todoSection: true, stored: [
        TomItem(id: 'kept@example.com', headline: 'Untouched'),
      ]);
      planFor(document).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalTodoSection(_idTodos),
      );

      expect(todosOf(document, _idTodos).map((t) => t.id), [
        'kept@example.com',
        'task@example.com',
        'other@example.com',
      ]);
    });

    test('replaces a stored item of the same UID rather than duplicating it',
        () {
      final document = documentWith(todoSection: true, stored: [
        TomItem(id: 'task@example.com', headline: 'Stale title'),
      ]);
      planFor(document).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalTodoSection(_idTodos),
      );

      expect(todosOf(document, _idTodos).map((t) => t.headline),
          ['Write the report', 'Book the room'],
          reason: '§6.2 idempotence is a property of the whole import, not of '
              'its appointment half');
    });

    test('so re-importing the same file twice changes nothing the second time',
        () {
      final document = documentWith(todoSection: true);
      planFor(document).applyTo(document.sections[_idCalendar]!,
          destination: const WebworkICalTodoSection(_idTodos));
      final after = document.sections[_idTodos]!.content;

      planFor(document).applyTo(document.sections[_idCalendar]!,
          destination: const WebworkICalTodoSection(_idTodos));

      expect(document.sections[_idTodos]!.content, equals(after));
    });

    test('a destination that is not a todo section is refused', () {
      final document = documentWith(todoSection: true);

      expect(
        () => planFor(document).applyTo(
          document.sections[_idCalendar]!,
          destination: const WebworkICalTodoSection(_idRoot),
        ),
        throwsArgumentError,
        reason: 'a container cannot hold todo items; picking one is a bug in '
            'the caller, not a warning for the user',
      );
    });
  });

  group('applying into a section the import creates', () {
    test('puts it beside the calendar section, not inside it', () {
      final document = documentWith();
      planFor(document).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalNewTodoSection(sectionId: _idNew),
      );

      expect(document.sections[_idNew]!.type, WebworkSectionType.todo);
      expect(
        document.root.children.map((c) => c.ref.sectionId),
        [_idCalendar, _idNew],
        reason: 'the calendar section\'s parent is the new section\'s parent — '
            'that is what makes it a sibling',
      );
      expect(todosOf(document, _idNew).map((t) => t.headline),
          ['Write the report', 'Book the room']);
    });

    test('and carries the headline it was asked for', () {
      final document = documentWith();
      planFor(document).applyTo(
        document.sections[_idCalendar]!,
        destination:
            const WebworkICalNewTodoSection(headline: 'From Outlook', sectionId: _idNew),
      );

      expect(document.sections[_idNew]!.headline, 'From Outlook');
    });

    test('a draft target cannot receive one, and says so', () {
      final draft = WebworkSection(
        id: _idCalendar,
        headline: 'Detached',
        type: WebworkSectionType.calendar,
      );
      final plan = WebworkICalImportPlan.compute(
        import: const WebworkICalendarCodec().decode(_mixedIcs),
        target: draft,
      );

      expect(
        () => plan.applyTo(draft,
            destination: const WebworkICalNewTodoSection()),
        throwsStateError,
        reason: 'there is no document to create a section in — failing is '
            'better than inventing an owner',
      );
      expect(plan.applyTo(draft), isNotNull,
          reason: 'declining still works on a draft: its one write is the '
              'whole operation');
    });
  });

  group('applying is ONE operation across both sections', () {
    test('the recorder receives a single entry', () {
      final document = documentWith(todoSection: true);
      final recorder = _Recorder();
      document.recorder = recorder;

      planFor(document).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalTodoSection(_idTodos),
      );

      expect(recorder.recorded, hasLength(1),
          reason: 'two writes, one undo entry — the whole point of the group');
    });

    test('and undoing it restores both sections', () {
      final document = documentWith(todoSection: true);
      final calendarBefore =
          Map<String, Object?>.from(document.sections[_idCalendar]!.content);
      final todosBefore =
          Map<String, Object?>.from(document.sections[_idTodos]!.content);

      final undo = planFor(document).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalTodoSection(_idTodos),
      );
      expect(appointmentsOf(document), hasLength(1));
      expect(todosOf(document, _idTodos), hasLength(2));

      undo!.undo(document);

      expect(document.sections[_idCalendar]!.content, equals(calendarBefore));
      expect(document.sections[_idTodos]!.content, equals(todosBefore),
          reason: 'one Undo cannot leave the tasks behind — that is a state '
              'the import never produced');
    });

    test('including the section it created, which the undo removes', () {
      final document = documentWith();
      final undo = planFor(document).applyTo(
        document.sections[_idCalendar]!,
        destination: const WebworkICalNewTodoSection(sectionId: _idNew),
      );

      undo!.undo(document);

      expect(document.sections.containsKey(_idNew), isFalse,
          reason: 'the creation is a step of the same group, so reversing the '
              'import reverses it too');
      expect(document.root.children.map((c) => c.ref.sectionId), [_idCalendar]);
      expect(appointmentsOf(document), isEmpty);
    });

    test('an import that would write nothing leaves no entry at all', () {
      final document = documentWith(todoSection: true);
      const empty = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nEND:VCALENDAR\r\n';

      expect(planFor(document, empty).applyTo(document.sections[_idCalendar]!),
          isNull,
          reason: 'an undo entry that undoes nothing costs the user a keypress '
              'to discover');
    });
  });

  group('declining keeps the todos out of the document', () {
    test('the appointments land and the tasks do not', () {
      final document = documentWith(todoSection: true);
      planFor(document).applyTo(document.sections[_idCalendar]!);

      expect(appointmentsOf(document), hasLength(1));
      expect(todosOf(document, _idTodos), isEmpty,
          reason: 'declining is a decision the import honours, not a default '
              'it works around');
    });

    test('and the report still names them', () {
      final plan = planFor(documentWith(todoSection: true));

      expect(plan.unplacedTodos.map((t) => t.todo.headline),
          ['Write the report', 'Book the room'],
          reason: 'the report is not conditional on the destination feature');
    });
  });
}

/// The seam the shell's undo stack occupies (D2 §7), reduced to a counter.
class _Recorder implements WebworkMutationRecorder {
  final List<WebworkMutation> recorded = [];

  @override
  void record(WebworkMutation mutation) => recorded.add(mutation);

  @override
  void recordAnnotation(WebworkAnnotationEdit edit) =>
      throw UnsupportedError('no annotation is recorded in this test');

  @override
  Future<T> group<T>(String label, Future<T> Function() body) => body();
}
