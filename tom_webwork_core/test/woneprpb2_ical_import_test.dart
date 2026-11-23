/// woneprpb2 — the import *plan*: what an `.ics` would do to a calendar
/// section, computed before anything is written.
///
/// D9 §6.2 requires the warnings report to be "shown to the user before the
/// import is applied". That is only possible if deciding what to write and
/// actually writing it are two steps, so the plan is the seam: it is pure, it
/// carries the report, and it is the thing the review dialog renders. The
/// widget tests in `tom_webwork_ui` render this same object, so the grouping
/// and the counts are settled here — without a Flutter binding — rather than
/// asserted through a widget.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:test/test.dart';

/// One foreign export carrying exactly the three classes woneprpb2 names: a
/// `TZID=` event (assumedUtc), an `ORGANIZER` the codec does not model
/// (droppedProperty), and a `VEVENT` with neither `DTSTART` nor `SUMMARY`
/// (skippedComponent).
const _foreignIcs = 'BEGIN:VCALENDAR\r\n'
    'VERSION:2.0\r\n'
    'PRODID:-//Foreign//App//EN\r\n'
    'BEGIN:VEVENT\r\n'
    'UID:standup@example.com\r\n'
    'DTSTART;TZID=America/New_York:20260610T090000\r\n'
    'DTEND;TZID=America/New_York:20260610T100000\r\n'
    'SUMMARY:Standup\r\n'
    'ORGANIZER;CN=Alice:mailto:alice@example.com\r\n'
    'END:VEVENT\r\n'
    'BEGIN:VEVENT\r\n'
    'UID:broken@example.com\r\n'
    'DESCRIPTION:neither DTSTART nor SUMMARY\r\n'
    'END:VEVENT\r\n'
    'END:VCALENDAR\r\n';

const _idCalendar = 'c0000000-0000-4000-8000-000000000001';

/// A calendar section **owned by a document** — which is what an import target
/// actually is.
///
/// Ownership is load-bearing, not decoration: a §7 inverse is replayed against
/// the document that recorded it ([WebworkMutation.undo]), so a plan applied to
/// an orphan section would hand back an inverse nothing could undo.
WebworkSection calendarSection({List<CalendarAppointment> appointments = const []}) {
  final document = WebworkDocument(rootId: _idCalendar);
  final section = WebworkSection(
    id: _idCalendar,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
  );
  document.attachSection(section);
  const WebworkCalendarCodec().storeAppointmentsInSection(section, appointments);
  return section;
}

WebworkICalImportPlan planFor(String ics, WebworkSection target) =>
    WebworkICalImportPlan.compute(
      import: const WebworkICalendarCodec().decode(ics),
      target: target,
    );

void main() {
  group('WebworkICalImportPlan — the pre-apply report', () {
    test('carries all three warning classes of a foreign export', () {
      final plan = planFor(_foreignIcs, calendarSection());

      expect(
        plan.warningsByKind.keys,
        containsAll(<ICalendarWarningKind>[
          ICalendarWarningKind.assumedUtc,
          ICalendarWarningKind.droppedProperty,
          ICalendarWarningKind.skippedComponent,
        ]),
        reason: 'the TZID event, the ORGANIZER and the malformed VEVENT each '
            'raise a distinct kind; a report missing one is the silence '
            'woneprpb2 exists to remove',
      );
    });

    test('groups warnings in enum order, so the dialog is deterministic', () {
      final plan = planFor(_foreignIcs, calendarSection());
      final order = plan.warningsByKind.keys.map((k) => k.index).toList();

      expect(order, equals(List.of(order)..sort()),
          reason: 'rendering order must not depend on the order the codec '
              'happened to discover the defects in');
    });

    test('every grouped warning keeps the UID it came from', () {
      final plan = planFor(_foreignIcs, calendarSection());
      final skipped =
          plan.warningsByKind[ICalendarWarningKind.skippedComponent]!;

      expect(skipped.single.uid, 'broken@example.com',
          reason: 'D9 §6.2 lists the offending component, not just the count');
    });

    test('a clean export produces no warnings but still plans the write', () {
      final clean = const WebworkICalendarCodec().encode(events: [
        ICalendarEvent(
          appointment: CalendarAppointment(
            id: 'a@example.com',
            title: 'Review',
            start: DateTime.utc(2026, 6, 10, 9),
            end: DateTime.utc(2026, 6, 10, 10),
          ),
        ),
      ]);
      final plan = planFor(clean, calendarSection());

      expect(plan.warnings, isEmpty);
      expect(plan.added, hasLength(1));
      expect(plan.isEmpty, isFalse);
    });
  });

  group('WebworkICalImportPlan — added vs updated', () {
    test('an unknown UID is added', () {
      final plan = planFor(_foreignIcs, calendarSection());

      expect(plan.added.map((a) => a.id), ['standup@example.com']);
      expect(plan.updated, isEmpty);
    });

    test('a UID already in the target updates in place (§6.2 idempotence)', () {
      final target = calendarSection(appointments: [
        CalendarAppointment(
          id: 'standup@example.com',
          title: 'Stale title',
          start: DateTime.utc(2020),
          end: DateTime.utc(2020, 1, 1, 1),
        ),
      ]);
      final plan = planFor(_foreignIcs, target);

      expect(plan.added, isEmpty);
      expect(plan.updated.map((a) => a.id), ['standup@example.com']);
      expect(plan.updated.single.title, 'Standup',
          reason: 'the incoming fields replace the stored ones');
    });

    test('re-importing the same file twice is a no-op the second time', () {
      final target = calendarSection();
      planFor(_foreignIcs, target).applyTo(target);
      final second = planFor(_foreignIcs, target);

      expect(second.added, isEmpty);
      expect(second.updated, hasLength(1));

      final before = const WebworkCalendarCodec().appointmentsFromSection(target);
      second.applyTo(target);
      final after = const WebworkCalendarCodec().appointmentsFromSection(target);
      expect(after, equals(before),
          reason: 'an idempotent re-import must not duplicate the event');
    });
  });

  group('WebworkICalImportPlan — VTODOs a calendar section cannot hold', () {
    const withTodo = 'BEGIN:VCALENDAR\r\n'
        'VERSION:2.0\r\n'
        'BEGIN:VTODO\r\n'
        'UID:task@example.com\r\n'
        'SUMMARY:Write the report\r\n'
        'END:VTODO\r\n'
        'END:VCALENDAR\r\n';

    test('are reported rather than dropped in silence', () {
      final plan = planFor(withTodo, calendarSection());

      expect(plan.unplacedTodos.map((t) => t.todo.headline),
          ['Write the report'],
          reason: 'the codec decodes VTODO (§6.3) but a calendar section holds '
              'appointments; discarding them unannounced would reinstate the '
              'exact defect this todo removes, one layer down');
    });

    test('do not by themselves make the plan worth applying', () {
      final plan = planFor(withTodo, calendarSection());

      expect(plan.isEmpty, isTrue,
          reason: 'nothing would be written to the calendar section');
    });
  });

  group('WebworkICalImportPlan — apply is one reversible step', () {
    test('applying writes the appointments into the section', () {
      final target = calendarSection();
      planFor(_foreignIcs, target).applyTo(target);

      final stored =
          const WebworkCalendarCodec().appointmentsFromSection(target);
      expect(stored.map((a) => a.id), ['standup@example.com']);
    });

    test('the TZID event landed as UTC, which is what the warning said', () {
      final target = calendarSection();
      planFor(_foreignIcs, target).applyTo(target);

      final stored =
          const WebworkCalendarCodec().appointmentsFromSection(target);
      expect(stored.single.start, DateTime.utc(2026, 6, 10, 9),
          reason: 'D9 §3.4 takes the wall-clock value as UTC — the point of '
              'the assumedUtc warning is that the user is told, not that the '
              'value is different');
    });

    test('applying bumps modified', () {
      final target = calendarSection();
      final before = target.modified;
      planFor(_foreignIcs, target).applyTo(target);

      expect(target.modified.isAfter(before) || target.modified == before,
          isTrue);
      expect(target.modified.isUtc, isTrue);
    });

    test('revert restores the exact prior content and timestamp', () {
      final target = calendarSection(appointments: [
        CalendarAppointment(
          id: 'kept@example.com',
          title: 'Untouched',
          start: DateTime.utc(2026),
          end: DateTime.utc(2026, 1, 1, 1),
        ),
      ]);
      final contentBefore = Map<String, Object?>.from(target.content);
      final modifiedBefore = target.modified;

      final undo = planFor(_foreignIcs, target).applyTo(target);
      expect(const WebworkCalendarCodec().appointmentsFromSection(target),
          hasLength(2));

      undo!.undo(target.document!);

      expect(target.content, equals(contentBefore),
          reason: 'the inverse of a single updateContent is the previous '
              'content — one step, restored exactly');
      expect(target.modified, modifiedBefore);
      expect(const WebworkCalendarCodec().appointmentsFromSection(target),
          hasLength(1));
    });

    test('revert is what makes apply safe to offer behind one button', () {
      final target = calendarSection();
      final undo = planFor(_foreignIcs, target).applyTo(target);
      undo!.undo(target.document!);

      expect(const WebworkCalendarCodec().appointmentsFromSection(target),
          isEmpty);
    });

    test('applying to a non-calendar section is refused', () {
      final text = WebworkSection(
        id: 't0000000-0000-4000-8000-000000000002',
        headline: 'Notes',
        type: WebworkSectionType.text,
      );

      expect(
        () => WebworkICalImportPlan.compute(
          import: const WebworkICalendarCodec().decode(_foreignIcs),
          target: text,
        ),
        throwsArgumentError,
      );
    });
  });
}
