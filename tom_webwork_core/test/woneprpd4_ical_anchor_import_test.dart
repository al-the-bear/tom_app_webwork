/// woneprpd4 — an imported component goes back to the section it names.
///
/// The exporter writes `X-WEBWORK-SECTION` on every component: the UUID of the
/// section that owns it, or that it is anchored on (D9 §6.1). The decoder read
/// it and the import threw it away, so a document's annotations exported to
/// `.ics` and imported again were all re-homed into whatever section the user
/// picked, and nothing in the report said so.
///
/// The decision was to honour it. An anchor names a section; the component
/// goes to that section's **body** when the section can hold it — a calendar
/// an appointment, a todo list a todo — and to the folder's **annotation
/// store**, anchored on that section, when it cannot. An anchor that cannot be
/// honoured is reported, never dropped quietly.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/memory_annotation_store.dart';

const idRoot = 'a0000000-0000-4000-8000-000000000001';
const idCalendar = 'c0000000-0000-4000-8000-000000000001';
const idOtherCalendar = 'c0000000-0000-4000-8000-000000000002';
const idTodos = 'd0000000-0000-4000-8000-000000000001';
const idText = 'f0000000-0000-4000-8000-000000000001';
const idGone = '90000000-0000-4000-8000-000000000009';

final now = DateTime.utc(2026, 9, 29, 12);

String event(String uid, String summary, {String? anchor}) =>
    'BEGIN:VEVENT\r\nUID:$uid\r\nDTSTART:20260610T090000Z\r\n'
    'DTEND:20260610T100000Z\r\nSUMMARY:$summary\r\n'
    '${anchor == null ? '' : 'X-WEBWORK-SECTION:$anchor\r\n'}END:VEVENT\r\n';

String todo(String uid, String summary, {String? anchor}) =>
    'BEGIN:VTODO\r\nUID:$uid\r\nSUMMARY:$summary\r\n'
    '${anchor == null ? '' : 'X-WEBWORK-SECTION:$anchor\r\n'}END:VTODO\r\n';

String ics(List<String> components) =>
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n${components.join()}END:VCALENDAR\r\n';

WebworkDocument document() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: idCalendar)),
      WebworkChild(ref: WebworkRef(sectionId: idOtherCalendar)),
      WebworkChild(ref: WebworkRef(sectionId: idTodos)),
      WebworkChild(ref: WebworkRef(sectionId: idText)),
    ],
  ));
  for (final (id, type) in [
    (idCalendar, WebworkSectionType.calendar),
    (idOtherCalendar, WebworkSectionType.calendar),
    (idTodos, WebworkSectionType.todo),
    (idText, WebworkSectionType.text),
  ]) {
    doc.attachSection(WebworkSection(id: id, headline: id, type: type));
  }
  return doc;
}

WebworkICalImportPlan plan(
  WebworkDocument doc,
  List<String> components, {
  WebworkAnnotationStore? annotations,
}) =>
    WebworkICalImportPlan.compute(
      import: const WebworkICalendarCodec().decode(ics(components)),
      target: doc.sections[idCalendar]!,
      annotations: annotations,
    );

List<String> appointmentIds(WebworkDocument doc, String sectionId) => [
      for (final a in const WebworkCalendarCodec()
          .appointmentsFromSection(doc.sections[sectionId]!))
        a.id,
    ];

List<String> todoIds(WebworkDocument doc, String sectionId) => [
      for (final t in const WebworkTodoCodec()
          .listFromSection(doc.sections[sectionId]!)
          .items)
        t.id,
    ];

Iterable<ICalendarWarning> lost(WebworkICalImportPlan p) => p.warnings
    .where((w) => w.message.contains('X-WEBWORK-SECTION'));

void main() {
  late WebworkDocument doc;
  late InMemoryAnnotationStore store;
  late WebworkUndoStack history;

  setUp(() async {
    doc = document();
    store = InMemoryAnnotationStore(const WebworkAnnotationScope('/docs'));
    await store.load();
    history = WebworkUndoStack(doc);
  });

  group('woneprpd4 where an anchored component goes', () {
    test('WONEPRPD4-1: an appointment anchored on a section that cannot hold '
        'one becomes an annotation on that section', () async {
      final p = plan(doc, [event('a@x', 'Review', anchor: idText)],
          annotations: store);

      expect(p.added, isEmpty, reason: 'it is not the target\'s');
      expect(p.annotatedAppointments.single.anchor, idText);
      expect(lost(p), isEmpty);

      await p.apply(doc.sections[idCalendar]!,
          annotations: store, author: 'ada', now: now, history: history);

      expect(appointmentIds(doc, idCalendar), isEmpty);
      expect(store.annotationsFor(idText).appointments.single.id, 'a@x');
    });

    test('WONEPRPD4-2: a todo anchored on a section that cannot hold one '
        'becomes an annotation, under the importing author', () async {
      final p = plan(doc, [todo('t@x', 'Fix the wording', anchor: idText)],
          annotations: store);

      expect(p.unplacedTodos, isEmpty,
          reason: 'it has a place, so the picker is not asked about it');
      expect(p.annotatedTodos.single.sectionId, idText);

      await p.apply(doc.sections[idCalendar]!,
          annotations: store, author: 'ada', now: now, history: history);

      final landed = store.annotationsFor(idText).todos.single;
      expect(landed.todo.headline, 'Fix the wording');
      expect(landed.envelope.author, 'ada');
      expect(landed.envelope.created, now);
      expect(todoIds(doc, idTodos), isEmpty);
    });

    test('WONEPRPD4-3: anchored on a section that CAN hold it, the component '
        'goes to that section\'s body', () async {
      final p = plan(doc, [
        event('b@x', 'Offsite', anchor: idOtherCalendar),
        todo('u@x', 'Book the room', anchor: idTodos),
      ], annotations: store);

      expect(p.annotatedAppointments, isEmpty);
      expect(p.annotatedTodos, isEmpty);
      expect(p.unplacedTodos, isEmpty);

      await p.apply(doc.sections[idCalendar]!,
          annotations: store, author: 'ada', now: now, history: history);

      expect(appointmentIds(doc, idOtherCalendar), ['b@x']);
      expect(appointmentIds(doc, idCalendar), isEmpty);
      expect(todoIds(doc, idTodos), ['u@x']);
      expect(store.allSections(), isEmpty);
    });

    test('WONEPRPD4-4: an id the store already holds on that section is '
        'updated there, even where the body could hold it', () async {
      await store.addAppointment(
          idOtherCalendar,
          CalendarAppointment(
            id: 'b@x',
            title: 'Old title',
            start: DateTime.utc(2026, 6, 1, 9),
            end: DateTime.utc(2026, 6, 1, 10),
          ));

      final p = plan(doc, [event('b@x', 'Offsite', anchor: idOtherCalendar)],
          annotations: store);
      expect(p.annotatedAppointments.single.appointment.id, 'b@x');

      await p.apply(doc.sections[idCalendar]!,
          annotations: store, author: 'ada', now: now, history: history);

      expect(store.annotationsFor(idOtherCalendar).appointments.single.title,
          'Offsite');
      expect(appointmentIds(doc, idOtherCalendar), isEmpty);
    });

    test('WONEPRPD4-5: anchored on the target, and unanchored, behave as they '
        'did', () {
      final p = plan(doc, [
        event('c@x', 'Standup', anchor: idCalendar),
        event('d@x', 'Retro'),
        todo('v@x', 'Loose task'),
      ], annotations: store);

      expect(p.added.map((a) => a.id), ['c@x', 'd@x']);
      expect(p.unplacedTodos.single.todo.id, 'v@x');
      expect(lost(p), isEmpty);
    });
  });

  group('woneprpd4 an anchor that cannot be honoured is reported', () {
    test('WONEPRPD4-6: a section that is not in this document', () {
      final p = plan(doc, [
        event('e@x', 'Elsewhere', anchor: idGone),
        todo('w@x', 'Elsewhere too', anchor: idGone),
      ], annotations: store);

      expect(p.added.single.id, 'e@x', reason: 're-homed into the target');
      expect(p.unplacedTodos.single.todo.id, 'w@x');
      expect(lost(p), hasLength(2));
      expect(lost(p).first.kind, ICalendarWarningKind.droppedProperty);
      expect(lost(p).first.uid, 'e@x');
      expect(lost(p).first.message, contains(idGone));
      expect(lost(p).first.message, contains('not in this document'));
    });

    test('WONEPRPD4-7: no collaboration store to write an annotation to', () {
      final p = plan(doc, [
        event('a@x', 'Review', anchor: idText),
        todo('t@x', 'Fix the wording', anchor: idText),
      ]);

      expect(p.annotatedAppointments, isEmpty);
      expect(p.added.single.id, 'a@x');
      expect(p.unplacedTodos.single.todo.id, 't@x');
      expect(lost(p), hasLength(2));
      expect(lost(p).first.message, contains('no collaboration store'));
    });

    test('WONEPRPD4-8: the report is in the plan, so it is shown before '
        'anything is written', () {
      final p = plan(doc, [event('e@x', 'Elsewhere', anchor: idGone)],
          annotations: store);
      expect(p.warningsByKind[ICalendarWarningKind.droppedProperty],
          isNotEmpty);
      expect(appointmentIds(doc, idCalendar), isEmpty);
    });
  });

  group('woneprpd4 one import, one undo', () {
    test('WONEPRPD4-9: the document half and the store half are one history '
        'entry, and undo reverses both', () async {
      final p = plan(doc, [
        event('d@x', 'Retro'),
        event('b@x', 'Offsite', anchor: idOtherCalendar),
        event('a@x', 'Review', anchor: idText),
        todo('t@x', 'Fix the wording', anchor: idText),
      ], annotations: store);

      await p.apply(doc.sections[idCalendar]!,
          annotations: store, author: 'ada', now: now, history: history);

      expect(history.undoCount, 1);
      expect(appointmentIds(doc, idCalendar), ['d@x']);
      expect(appointmentIds(doc, idOtherCalendar), ['b@x']);
      expect(store.annotationsFor(idText).appointments, hasLength(1));
      expect(store.annotationsFor(idText).todos, hasLength(1));

      await history.undo();

      expect(appointmentIds(doc, idCalendar), isEmpty);
      expect(appointmentIds(doc, idOtherCalendar), isEmpty);
      expect(store.annotationsFor(idText).appointments, isEmpty);
      expect(store.annotationsFor(idText).todos, isEmpty);
      expect(history.undoCount, 0);

      await history.redo();

      expect(appointmentIds(doc, idCalendar), ['d@x']);
      expect(store.annotationsFor(idText).todos.single.id, 't@x');
    });

    test('WONEPRPD4-10: importing the same file twice changes nothing the '
        'second time, in either half', () async {
      final components = [
        event('a@x', 'Review', anchor: idText),
        todo('t@x', 'Fix the wording', anchor: idText),
        event('d@x', 'Retro'),
      ];
      await plan(doc, components, annotations: store).apply(
          doc.sections[idCalendar]!,
          annotations: store, author: 'ada', now: now, history: history);
      final stamped = store.annotationsFor(idText).todos.single.envelope;

      await plan(doc, components, annotations: store).apply(
          doc.sections[idCalendar]!,
          annotations: store,
          author: 'grace',
          now: now.add(const Duration(hours: 1)),
          history: history);

      expect(history.undoCount, 1, reason: 'a no-op import leaves no entry');
      expect(store.annotationsFor(idText).todos.single.envelope, stamped,
          reason: 'an unchanged annotation is not re-stamped');
    });

    test('WONEPRPD4-11: a file of nothing but anchored annotations is worth '
        'importing', () {
      final p = plan(doc, [todo('t@x', 'Fix the wording', anchor: idText)],
          annotations: store);
      expect(p.isEmpty, isTrue, reason: 'the target itself is untouched');
      expect(p.wouldWrite(const WebworkICalTodoDeclined()), isTrue);
    });
  });

  group('woneprpd4 the round trip', () {
    test('WONEPRPD4-12: what the exporter wrote comes back where it was',
        () async {
      // A calendar with one body appointment, and one appointment annotated
      // on a text section — exported as the document's whole view.
      const WebworkCalendarCodec().storeAppointmentsInSection(
        doc.sections[idCalendar]!,
        [
          CalendarAppointment(
            id: 'body@x',
            title: 'Standup',
            start: DateTime.utc(2026, 6, 10, 9),
            end: DateTime.utc(2026, 6, 10, 10),
          ),
        ],
      );
      await store.addAppointment(
          idText,
          CalendarAppointment(
            id: 'note@x',
            title: 'Review this paragraph',
            start: DateTime.utc(2026, 6, 11, 9),
            end: DateTime.utc(2026, 6, 11, 10),
          ));
      final exported = const WebworkICalendarCodec().encode(
        events: WebworkEventIndex.build(
          sections: doc.sections.values.toList(),
          annotations: store,
        ).toICalEvents(),
      );

      // Into an empty copy of the same document and an empty store.
      final fresh = document();
      final freshStore = InMemoryAnnotationStore(const WebworkAnnotationScope('/docs'));
      await freshStore.load();
      final p = WebworkICalImportPlan.compute(
        import: const WebworkICalendarCodec().decode(exported),
        target: fresh.sections[idCalendar]!,
        annotations: freshStore,
      );
      await p.apply(fresh.sections[idCalendar]!,
          annotations: freshStore,
          author: 'ada',
          now: now,
          history: WebworkUndoStack(fresh));

      expect(appointmentIds(fresh, idCalendar), ['body@x']);
      expect(freshStore.annotationsFor(idText).appointments.single.id,
          'note@x');
      expect(lost(p), isEmpty);
    });
  });
}
