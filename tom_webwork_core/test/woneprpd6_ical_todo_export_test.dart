/// woneprpd6 — todos leave Webwork the way they come in.
///
/// The codec has always encoded `VTODO`s, with the full D8 facet set. Nothing
/// handed it any: the export passed events only, so a file could bring todos
/// in and no file this product wrote could take them out. `WebworkTodoIndex`
/// now offers its entries as export components, exactly as
/// `WebworkEventIndex` does.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'support/memory_annotation_store.dart';

const idRoot = 'a0000000-0000-4000-8000-000000000001';
const idCalendar = 'c0000000-0000-4000-8000-000000000001';
const idTodos = 'd0000000-0000-4000-8000-000000000001';
const idOtherTodos = 'd0000000-0000-4000-8000-000000000002';
const idText = 'f0000000-0000-4000-8000-000000000001';

final now = DateTime.utc(2026, 9, 29, 12);

WebworkDocument document({bool filled = true}) {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: idCalendar)),
      WebworkChild(ref: WebworkRef(sectionId: idTodos)),
      WebworkChild(ref: WebworkRef(sectionId: idOtherTodos)),
      WebworkChild(ref: WebworkRef(sectionId: idText)),
    ],
  ));
  for (final (id, type) in [
    (idCalendar, WebworkSectionType.calendar),
    (idTodos, WebworkSectionType.todo),
    (idOtherTodos, WebworkSectionType.todo),
    (idText, WebworkSectionType.text),
  ]) {
    doc.attachSection(WebworkSection(id: id, headline: id, type: type));
  }
  if (!filled) return doc;
  const WebworkTodoCodec().storeListInSection(
    doc.sections[idTodos]!,
    WebworkTodoList(items: [
      TomItem(
        id: 'one',
        headline: 'Write the report',
        description: 'Two pages, no more',
        status: TomTodoStatus.inProgress,
        priority: TomTodoPriority.high,
        due: DateTime.utc(2026, 10, 5),
        estimate: 'PT2H',
        tags: const ['release', 'docs'],
      ),
      TomItem(
        id: 'two',
        headline: 'Book the room',
        dependencies: ['one'],
      ),
    ]),
  );
  const WebworkTodoCodec().storeListInSection(
    doc.sections[idOtherTodos]!,
    WebworkTodoList(items: [TomItem(id: 'three', headline: 'Elsewhere')]),
  );
  return doc;
}

void main() {
  test('WONEPRPD6-1: an entry exports with the section it belongs to', () {
    final doc = document();
    final exported = WebworkTodoIndex.build(
      sections: [doc.sections[idTodos]!],
    ).toICalTodos();

    expect(exported.map((t) => t.todo.id), ['one', 'two']);
    expect(exported.map((t) => t.sectionId).toSet(), {idTodos});
  });

  test('WONEPRPD6-2: an anchored todo exports with the section it is '
      'anchored on', () async {
    final doc = document();
    final store = InMemoryAnnotationStore(const WebworkAnnotationScope('/d'));
    await store.load();
    await store.addTodo(
        idText,
        WebworkAnnotatedTodo(
          todo: TomItem(id: 'note', headline: 'Fix the wording'),
          envelope: WebworkAnnotationEnvelope(created: now, author: 'ada'),
        ));

    final exported = WebworkTodoIndex.build(
      sections: doc.sections.values.toList(),
      annotations: store,
    ).toICalTodos();

    expect(exported.map((t) => t.todo.id), ['one', 'two', 'three', 'note']);
    expect(exported.last.sectionId, idText);
  });

  test('WONEPRPD6-3: a task list exported and imported into an empty copy '
      'of the document comes back equal', () async {
    final doc = document();
    final ics = const WebworkICalendarCodec().encode(
      todos: WebworkTodoIndex.build(sections: [doc.sections[idTodos]!])
          .toICalTodos(),
    );
    expect('BEGIN:VTODO'.allMatches(ics), hasLength(2));

    final fresh = document(filled: false);
    final plan = WebworkICalImportPlan.compute(
      import: const WebworkICalendarCodec().decode(ics),
      target: fresh.sections[idCalendar]!,
    );
    expect(plan.unplacedTodos, isEmpty,
        reason: 'each names the list it came from, so none asks the picker');
    plan.applyTo(fresh.sections[idCalendar]!);

    expect(
      const WebworkTodoCodec().listFromSection(fresh.sections[idTodos]!).items,
      const WebworkTodoCodec().listFromSection(doc.sections[idTodos]!).items,
    );
    expect(
      const WebworkTodoCodec()
          .listFromSection(fresh.sections[idOtherTodos]!)
          .items,
      isEmpty,
    );
  });

  test('WONEPRPD6-4: the whole document — appointments and tasks, body and '
      'annotation — round-trips through one file', () async {
    final doc = document();
    const WebworkCalendarCodec().storeAppointmentsInSection(
      doc.sections[idCalendar]!,
      [
        CalendarAppointment(
          id: 'standup',
          title: 'Standup',
          start: DateTime.utc(2026, 6, 10, 9),
          end: DateTime.utc(2026, 6, 10, 10),
        ),
      ],
    );
    final store = InMemoryAnnotationStore(const WebworkAnnotationScope('/d'));
    await store.load();
    await store.addTodo(
        idText,
        WebworkAnnotatedTodo(
          todo: TomItem(id: 'note', headline: 'Fix the wording'),
          envelope: WebworkAnnotationEnvelope(created: now, author: 'ada'),
        ));
    final sections = doc.sections.values.toList();
    final ics = const WebworkICalendarCodec().encode(
      events: WebworkEventIndex.build(sections: sections, annotations: store)
          .toICalEvents(),
      todos: WebworkTodoIndex.build(sections: sections, annotations: store)
          .toICalTodos(),
    );

    final fresh = document(filled: false);
    final freshStore =
        InMemoryAnnotationStore(const WebworkAnnotationScope('/e'));
    await freshStore.load();
    final plan = WebworkICalImportPlan.compute(
      import: const WebworkICalendarCodec().decode(ics),
      target: fresh.sections[idCalendar]!,
      annotations: freshStore,
    );
    await plan.apply(fresh.sections[idCalendar]!,
        annotations: freshStore,
        author: 'grace',
        now: now,
        history: WebworkUndoStack(fresh));

    List<String> todoIds(String id) => [
          for (final t in const WebworkTodoCodec()
              .listFromSection(fresh.sections[id]!)
              .items)
            t.id,
        ];
    expect(plan.warnings, isEmpty);
    expect(todoIds(idTodos), ['one', 'two']);
    expect(todoIds(idOtherTodos), ['three']);
    expect(freshStore.annotationsFor(idText).todos.single.todo.headline,
        'Fix the wording');
    expect(
        const WebworkCalendarCodec()
            .appointmentsFromSection(fresh.sections[idCalendar]!)
            .single
            .id,
        'standup');
  });
}
