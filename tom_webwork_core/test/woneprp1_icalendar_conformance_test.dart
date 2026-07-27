/// woneprp1 — `WebworkICalendarCodec` + `WebworkAppointment` conformance to
/// D9 §2.2 (appointment schema), §3 (time policy), §4 (recurrence) and
/// §6.1/§6.2 (iCalendar export/import).
///
/// This is the promoted swg4 conformance corpus. swg4 measured the shipped
/// codec against six real-provider-shaped constructs and found **one** of them
/// handled; the five failures are the five groups below. Each group therefore
/// pins a construct that used to throw, silently corrupt, or silently drop
/// data — the corpus is the regression barrier, not a demonstration.
///
/// The real-`.ics` half of swg4 §5 item 7 (exports from Google, Graph, iCloud
/// and a generic CalDAV server) is live-gated: see
/// `test/fixtures/provider_ics/README.md` and the final group.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _codec = WebworkICalendarCodec();

/// Wraps VEVENT/VTODO body lines in a foreign VCALENDAR envelope — the shape
/// an import actually arrives in.
String _ics(String body) => 'BEGIN:VCALENDAR\r\n'
    'VERSION:2.0\r\n'
    'PRODID:-//Test//EN\r\n'
    '$body\r\n'
    'END:VCALENDAR\r\n';

/// The same body inside Webwork's own envelope — what [
/// WebworkICalendarCodec.encode] must produce. Only the PRODID differs, so a
/// decode→encode round-trip is a fixed point on the component bodies.
String _out(String body) => 'BEGIN:VCALENDAR\r\n'
    'VERSION:2.0\r\n'
    'PRODID:${WebworkICalendarCodec.prodId}\r\n'
    '$body\r\n'
    'END:VCALENDAR\r\n';

void main() {
  // ---------------------------------------------------------------------
  // Construct 1 — the subset that always worked. Kept so the extension
  // cannot regress it.
  // ---------------------------------------------------------------------
  group('construct 1 — UTC VEVENT baseline', () {
    const ics = 'BEGIN:VEVENT\r\n'
        'UID:9b1c6c1e-6f7a-4d9c-9a1b-2f3e4d5c6b7a\r\n'
        'DTSTAMP:19700101T000000Z\r\n'
        'DTSTART:20260722T090000Z\r\n'
        'DTEND:20260722T103000Z\r\n'
        'SUMMARY:Sprint review\r\n'
        'DESCRIPTION:Bring the demo build.\r\n'
        'LOCATION:Room 2\r\n'
        'X-WEBWORK-SECTION:7f3c9e21-1111-4a5b-8c6d-000000000001\r\n'
        'END:VEVENT';

    test('decodes every mapped field and the section anchor', () {
      final result = _codec.decode(_ics(ics));
      expect(result.events, hasLength(1));
      final e = result.events.single;
      expect(e.appointment.id, '9b1c6c1e-6f7a-4d9c-9a1b-2f3e4d5c6b7a');
      expect(e.appointment.title, 'Sprint review');
      expect(e.appointment.start, DateTime.utc(2026, 7, 22, 9));
      expect(e.appointment.end, DateTime.utc(2026, 7, 22, 10, 30));
      expect(e.appointment.description, 'Bring the demo build.');
      expect(e.appointment.location, 'Room 2');
      expect(e.appointment.allDay, isFalse);
      expect(e.sectionId, '7f3c9e21-1111-4a5b-8c6d-000000000001');
      expect(result.warnings, isEmpty);
    });

    test('re-encodes to the same document (round-trip is a fixed point)', () {
      final result = _codec.decode(_ics(ics));
      expect(_codec.encode(events: result.events), _out(ics));
    });
  });

  // ---------------------------------------------------------------------
  // Construct 2 — all-day. swg4: threw FormatException (decode broke).
  // ---------------------------------------------------------------------
  group('construct 2 — all-day VALUE=DATE (D9 §6.1/§6.2)', () {
    const ics = 'BEGIN:VEVENT\r\n'
        'UID:4f8e2d3c-1a2b-4c5d-8e9f-0a1b2c3d4e5f\r\n'
        'DTSTAMP:19700101T000000Z\r\n'
        'DTSTART;VALUE=DATE:20260914\r\n'
        'DTEND;VALUE=DATE:20260917\r\n'
        'SUMMARY:Conference\r\n'
        'END:VEVENT';

    test('decodes as all-day with an INCLUSIVE end (wire end is exclusive)',
        () {
      final a = _codec.decode(_ics(ics)).events.single.appointment;
      expect(a.allDay, isTrue);
      expect(a.start, DateTime.utc(2026, 9, 14));
      // Wire DTEND 20260917 is exclusive → the last included day is the 16th.
      expect(a.end, DateTime.utc(2026, 9, 16));
    });

    test('encodes back to the exclusive wire form', () {
      final result = _codec.decode(_ics(ics));
      expect(_codec.encode(events: result.events), _out(ics));
    });

    test('a missing DTEND is a single-day event', () {
      final a = _codec
          .decode(_ics('BEGIN:VEVENT\r\n'
              'UID:u1\r\n'
              'DTSTART;VALUE=DATE:20260914\r\n'
              'SUMMARY:One day\r\n'
              'END:VEVENT'))
          .events
          .single
          .appointment;
      expect(a.allDay, isTrue);
      expect(a.start, DateTime.utc(2026, 9, 14));
      expect(a.end, DateTime.utc(2026, 9, 14));
    });

    test('an all-day appointment serializes to date-only YAML', () {
      final a = WebworkAppointment(
        id: 'u1',
        title: 'Conference',
        allDay: true,
        start: DateTime.utc(2026, 9, 14),
        end: DateTime.utc(2026, 9, 16),
      );
      expect(a.toMap(), {
        'id': 'u1',
        'title': 'Conference',
        'start': '2026-09-14',
        'end': '2026-09-16',
        'allDay': true,
      });
      expect(WebworkAppointment.fromMap(a.toMap()), a);
    });
  });

  // ---------------------------------------------------------------------
  // Construct 3 — TZID / floating time. swg4's most dangerous finding: a
  // local wall-clock was silently reinterpreted as UTC, wrong by the zone
  // offset, with no warning (D-SWG4-5, the highest-priority bug).
  // ---------------------------------------------------------------------
  group('construct 3 — TZID and floating times (D9 §3.4 / §6.2)', () {
    test('a TZID value is taken as UTC but ALWAYS warns — never silent', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:tz1\r\n'
          'DTSTART;TZID=America/New_York:20260101T090000\r\n'
          'DTEND;TZID=America/New_York:20260101T100000\r\n'
          'SUMMARY:Kickoff\r\n'
          'END:VEVENT'));
      final a = result.events.single.appointment;
      expect(a.start, DateTime.utc(2026, 1, 1, 9));
      final warnings = result.warnings
          .where((w) => w.kind == WebworkICalWarningKind.assumedUtc);
      expect(warnings, isNotEmpty,
          reason: 'D9 §3.4 permits treating TZID as UTC, but §6.2 requires a '
              'per-event warning; the shipped bug was the SILENCE');
      expect(warnings.first.uid, 'tz1');
      expect(warnings.first.message, contains('America/New_York'));
    });

    test('a floating time (no Z, no TZID) is taken as UTC and warns', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:float1\r\n'
          'DTSTART:20260101T090000\r\n'
          'DTEND:20260101T100000\r\n'
          'SUMMARY:Floating\r\n'
          'END:VEVENT'));
      expect(result.events.single.appointment.start, DateTime.utc(2026, 1, 1, 9));
      expect(
          result.warnings
              .where((w) => w.kind == WebworkICalWarningKind.assumedUtc),
          isNotEmpty);
    });

    test('a UTC "Z" value produces no timezone warning', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:z1\r\n'
          'DTSTART:20260101T090000Z\r\n'
          'DTEND:20260101T100000Z\r\n'
          'SUMMARY:Clean\r\n'
          'END:VEVENT'));
      expect(
          result.warnings
              .where((w) => w.kind == WebworkICalWarningKind.assumedUtc),
          isEmpty);
    });

    test('DURATION substitutes for a missing DTEND (D9 §6.2)', () {
      final a = _codec
          .decode(_ics('BEGIN:VEVENT\r\n'
              'UID:d1\r\n'
              'DTSTART:20260101T090000Z\r\n'
              'DURATION:PT1H30M\r\n'
              'SUMMARY:Timed by duration\r\n'
              'END:VEVENT'))
          .events
          .single
          .appointment;
      expect(a.end, DateTime.utc(2026, 1, 1, 10, 30));
    });
  });

  // ---------------------------------------------------------------------
  // Construct 4 — RRULE + EXDATE + VALARM + ATTENDEE. swg4: the event
  // decoded but the series collapsed to a single occurrence and VALARM /
  // ATTENDEE vanished with no warning.
  // ---------------------------------------------------------------------
  group('construct 4 — recurrence and dropped properties (D9 §4 / §6.2)', () {
    const ics = 'BEGIN:VEVENT\r\n'
        'UID:7d6e5f4a-3b2c-4d1e-9f8a-7b6c5d4e3f2a\r\n'
        'DTSTAMP:19700101T000000Z\r\n'
        'DTSTART:20260720T083000Z\r\n'
        'DTEND:20260720T084500Z\r\n'
        'SUMMARY:Standup\r\n'
        'RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR\r\n'
        'EXDATE:20260724T083000Z\r\n'
        'ATTENDEE;CN=Ann:mailto:ann@example.com\r\n'
        'BEGIN:VALARM\r\n'
        'TRIGGER:-PT15M\r\n'
        'ACTION:DISPLAY\r\n'
        'END:VALARM\r\n'
        'END:VEVENT';

    test('RRULE and EXDATE survive verbatim on the model', () {
      final a = _codec.decode(_ics(ics)).events.single.appointment;
      expect(a.recurrence, 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR');
      expect(a.exceptions, [DateTime.utc(2026, 7, 24, 8, 30)]);
    });

    test('ATTENDEE and the VALARM component are dropped WITH a warning', () {
      final dropped = _codec
          .decode(_ics(ics))
          .warnings
          .where((w) => w.kind == WebworkICalWarningKind.droppedProperty)
          .map((w) => w.message)
          .join('\n');
      expect(dropped, contains('ATTENDEE'));
      expect(dropped, contains('VALARM'));
    });

    test('a dropped property warns once per NAME per import (D9 §6.2)', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:m1\r\n'
          'DTSTART:20260101T090000Z\r\n'
          'DTEND:20260101T100000Z\r\n'
          'SUMMARY:A\r\n'
          'CATEGORIES:work\r\n'
          'END:VEVENT\r\n'
          'BEGIN:VEVENT\r\n'
          'UID:m2\r\n'
          'DTSTART:20260102T090000Z\r\n'
          'DTEND:20260102T100000Z\r\n'
          'SUMMARY:B\r\n'
          'CATEGORIES:home\r\n'
          'END:VEVENT'));
      final categories = result.warnings.where((w) =>
          w.kind == WebworkICalWarningKind.droppedProperty &&
          w.message.contains('CATEGORIES'));
      expect(categories, hasLength(1),
          reason: 'two events drop CATEGORIES; the report carries one entry');
    });

    test('RRULE and EXDATE are re-emitted', () {
      final result = _codec.decode(_ics(ics));
      final out = _codec.encode(events: result.events);
      expect(out, contains('RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR\r\n'));
      expect(out, contains('EXDATE:20260724T083000Z\r\n'));
    });

    test('an all-day series emits EXDATE with VALUE=DATE', () {
      final out = _codec.encode(events: [
        WebworkICalEvent(
          appointment: WebworkAppointment(
            id: 'ad1',
            title: 'Holiday',
            allDay: true,
            start: DateTime.utc(2026, 1, 1),
            end: DateTime.utc(2026, 1, 1),
            recurrence: 'FREQ=YEARLY',
            exceptions: [DateTime.utc(2027, 1, 1)],
          ),
        )
      ]);
      expect(out, contains('EXDATE;VALUE=DATE:20270101\r\n'));
    });

    test('an RRULE outside the §4.1 subset is preserved and warns (§4.3)', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:odd1\r\n'
          'DTSTART:20260101T090000Z\r\n'
          'DTEND:20260101T100000Z\r\n'
          'SUMMARY:Odd\r\n'
          'RRULE:FREQ=MINUTELY;INTERVAL=20\r\n'
          'END:VEVENT'));
      final a = result.events.single.appointment;
      expect(a.recurrence, 'FREQ=MINUTELY;INTERVAL=20',
          reason: 'D9 §4.3: never rewrite or discard a rule we cannot read');
      expect(a.recurrenceRule, isNull, reason: 'not interpretable → degrades');
      expect(
          result.warnings.where(
              (w) => w.kind == WebworkICalWarningKind.unsupportedRecurrence),
          isNotEmpty);
      expect(_codec.encode(events: result.events),
          contains('RRULE:FREQ=MINUTELY;INTERVAL=20\r\n'));
    });
  });

  // ---------------------------------------------------------------------
  // Recurrence expansion (D9 §4.2). The model gained `recurrence`, so
  // `occursOn` must answer in occurrences — otherwise adding the field
  // would introduce the very silent-loss class this todo exists to remove.
  // ---------------------------------------------------------------------
  group('recurrence expansion (D9 §4.1/§4.2)', () {
    WebworkAppointment weekdayStandup() => WebworkAppointment(
          id: 's1',
          title: 'Standup',
          start: DateTime.utc(2026, 7, 20, 8, 30), // a Monday
          end: DateTime.utc(2026, 7, 20, 8, 45),
          recurrence: 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
          exceptions: [DateTime.utc(2026, 7, 24, 8, 30)], // that Friday
        );

    test('WEEKLY;BYDAY expands to each listed weekday', () {
      final starts = weekdayStandup().occurrencesIn(
        DateTime.utc(2026, 7, 20),
        DateTime.utc(2026, 7, 26, 23, 59, 59),
      );
      expect(starts, [
        DateTime.utc(2026, 7, 20, 8, 30),
        DateTime.utc(2026, 7, 21, 8, 30),
        DateTime.utc(2026, 7, 22, 8, 30),
        DateTime.utc(2026, 7, 23, 8, 30),
        // the 24th is excluded by EXDATE
      ]);
    });

    test('occursOn answers per occurrence, not per series entry', () {
      final s = weekdayStandup();
      expect(s.occursOn(DateTime.utc(2026, 7, 22)), isTrue);
      expect(s.occursOn(DateTime.utc(2026, 7, 24)), isFalse,
          reason: 'excluded by EXDATE');
      expect(s.occursOn(DateTime.utc(2026, 7, 25)), isFalse,
          reason: 'Saturday is not in BYDAY');
      expect(s.occursOn(DateTime.utc(2026, 7, 27)), isTrue,
          reason: 'the series is unbounded — the next Monday recurs');
    });

    test('DAILY;INTERVAL;COUNT is bounded by COUNT', () {
      final a = WebworkAppointment(
        id: 'd1',
        title: 'Every other day',
        start: DateTime.utc(2026, 3, 1, 12),
        end: DateTime.utc(2026, 3, 1, 13),
        recurrence: 'FREQ=DAILY;INTERVAL=2;COUNT=3',
      );
      expect(
        a.occurrencesIn(DateTime.utc(2026, 3), DateTime.utc(2026, 4)),
        [
          DateTime.utc(2026, 3, 1, 12),
          DateTime.utc(2026, 3, 3, 12),
          DateTime.utc(2026, 3, 5, 12),
        ],
      );
    });

    test('UNTIL is inclusive', () {
      final a = WebworkAppointment(
        id: 'u1',
        title: 'Weekly',
        start: DateTime.utc(2026, 3, 2, 9),
        end: DateTime.utc(2026, 3, 2, 10),
        recurrence: 'FREQ=WEEKLY;UNTIL=20260316T090000Z',
      );
      expect(
        a.occurrencesIn(DateTime.utc(2026, 3), DateTime.utc(2026, 4)),
        [
          DateTime.utc(2026, 3, 2, 9),
          DateTime.utc(2026, 3, 9, 9),
          DateTime.utc(2026, 3, 16, 9),
        ],
      );
    });

    test('MONTHLY;BYDAY=2TU picks the second Tuesday', () {
      final a = WebworkAppointment(
        id: 'm1',
        title: 'Board',
        start: DateTime.utc(2026, 1, 13, 15),
        end: DateTime.utc(2026, 1, 13, 16),
        recurrence: 'FREQ=MONTHLY;BYDAY=2TU',
      );
      expect(
        a.occurrencesIn(DateTime.utc(2026), DateTime.utc(2026, 4)),
        [
          DateTime.utc(2026, 1, 13, 15),
          DateTime.utc(2026, 2, 10, 15),
          DateTime.utc(2026, 3, 10, 15),
        ],
      );
    });

    test('MONTHLY;BYDAY=-1FR picks the last Friday', () {
      final a = WebworkAppointment(
        id: 'm2',
        title: 'Retro',
        start: DateTime.utc(2026, 1, 30, 16),
        end: DateTime.utc(2026, 1, 30, 17),
        recurrence: 'FREQ=MONTHLY;BYDAY=-1FR',
      );
      expect(
        a.occurrencesIn(DateTime.utc(2026), DateTime.utc(2026, 3)),
        [DateTime.utc(2026, 1, 30, 16), DateTime.utc(2026, 2, 27, 16)],
      );
    });

    test('MONTHLY;BYMONTHDAY=31 skips months that have no 31st', () {
      final a = WebworkAppointment(
        id: 'm3',
        title: 'Month end',
        start: DateTime.utc(2026, 1, 31, 9),
        end: DateTime.utc(2026, 1, 31, 10),
        recurrence: 'FREQ=MONTHLY;BYMONTHDAY=31',
      );
      expect(
        a.occurrencesIn(DateTime.utc(2026), DateTime.utc(2026, 5)),
        [
          DateTime.utc(2026, 1, 31, 9),
          DateTime.utc(2026, 3, 31, 9),
          // no 31 February or April
        ],
      );
    });

    test('YEARLY on Feb 29 only recurs in leap years', () {
      final a = WebworkAppointment(
        id: 'y1',
        title: 'Leap day',
        start: DateTime.utc(2024, 2, 29, 12),
        end: DateTime.utc(2024, 2, 29, 13),
        recurrence: 'FREQ=YEARLY',
      );
      expect(
        a.occurrencesIn(DateTime.utc(2024), DateTime.utc(2029)),
        [DateTime.utc(2024, 2, 29, 12), DateTime.utc(2028, 2, 29, 12)],
      );
    });

    test('an uninterpretable rule renders as its base occurrence only', () {
      final a = WebworkAppointment(
        id: 'x1',
        title: 'Odd',
        start: DateTime.utc(2026, 5, 4, 9),
        end: DateTime.utc(2026, 5, 4, 10),
        recurrence: 'FREQ=MINUTELY;INTERVAL=20',
      );
      expect(a.recurrenceRule, isNull);
      expect(a.occurrencesIn(DateTime.utc(2026, 5), DateTime.utc(2026, 6)),
          [DateTime.utc(2026, 5, 4, 9)]);
    });

    test('an occurrence keeps the series duration and drops the rule', () {
      final occurrence =
          weekdayStandup().occurrenceAt(DateTime.utc(2026, 7, 22, 8, 30));
      expect(occurrence.id, 's1');
      expect(occurrence.start, DateTime.utc(2026, 7, 22, 8, 30));
      expect(occurrence.end, DateTime.utc(2026, 7, 22, 8, 45));
      expect(occurrence.recurrence, isNull);
      expect(occurrence.exceptions, isEmpty);
    });
  });

  // ---------------------------------------------------------------------
  // Construct 5 — VTODO. swg4: 0 events, the whole component silently lost.
  // ---------------------------------------------------------------------
  group('construct 5 — VTODO ↔ D8 todo (D16 §4.2)', () {
    const ics = 'BEGIN:VTODO\r\n'
        'UID:t-1\r\n'
        'DTSTAMP:19700101T000000Z\r\n'
        'SUMMARY:Write the report\r\n'
        'DESCRIPTION:Two pages.\r\n'
        'STATUS:IN-PROCESS\r\n'
        'DUE;VALUE=DATE:20260801\r\n'
        'PRIORITY:3\r\n'
        'X-WEBWORK-SECTION:7f3c9e21-1111-4a5b-8c6d-000000000001\r\n'
        'END:VTODO';

    test('maps SUMMARY/DESCRIPTION/STATUS/DUE/PRIORITY onto the model', () {
      final result = _codec.decode(_ics(ics));
      expect(result.events, isEmpty);
      expect(result.todos, hasLength(1));
      final t = result.todos.single.todo;
      expect(t.id, 't-1');
      expect(t.title, 'Write the report');
      expect(t.description, 'Two pages.');
      expect(t.status, WebworkTodoStatus.inProgress);
      expect(t.due, DateTime.utc(2026, 8, 1));
      expect(t.priority, WebworkTodoPriority.high);
      expect(result.todos.single.sectionId,
          '7f3c9e21-1111-4a5b-8c6d-000000000001');
    });

    test('round-trips back to an equal VTODO', () {
      final result = _codec.decode(_ics(ics));
      expect(_codec.encode(todos: result.todos), _out(ics));
    });

    test('every status maps both ways', () {
      const wire = {
        'NEEDS-ACTION': WebworkTodoStatus.notStarted,
        'IN-PROCESS': WebworkTodoStatus.inProgress,
        'COMPLETED': WebworkTodoStatus.completed,
        'CANCELLED': WebworkTodoStatus.cancelled,
      };
      wire.forEach((value, expected) {
        final t = _codec
            .decode(_ics('BEGIN:VTODO\r\nUID:s\r\nSUMMARY:S\r\n'
                'STATUS:$value\r\nEND:VTODO'))
            .todos
            .single
            .todo;
        expect(t.status, expected);
      });
    });

    test('blocked has no wire form: it projects to NEEDS-ACTION', () {
      // D16 §4.2 — the exact level is restored from the correspondence
      // facet, which is a wave-3 connector concern; the codec must project
      // to a legal VTODO value rather than emit a non-standard one.
      final out = _codec.encode(todos: [
        WebworkICalTodo(
            todo: WebworkTodo(
                id: 'b1',
                title: 'Blocked',
                status: WebworkTodoStatus.blocked)),
      ]);
      expect(out, contains('STATUS:NEEDS-ACTION\r\n'));
    });

    test('PERCENT-COMPLETE=100 implies completed even without STATUS', () {
      final t = _codec
          .decode(_ics('BEGIN:VTODO\r\nUID:p\r\nSUMMARY:S\r\n'
              'PERCENT-COMPLETE:100\r\nEND:VTODO'))
          .todos
          .single
          .todo;
      expect(t.status, WebworkTodoStatus.completed);
    });

    test('PERCENT-COMPLETE between 0 and 100 implies in-progress', () {
      final t = _codec
          .decode(_ics('BEGIN:VTODO\r\nUID:p\r\nSUMMARY:S\r\n'
              'PERCENT-COMPLETE:40\r\nEND:VTODO'))
          .todos
          .single
          .todo;
      expect(t.status, WebworkTodoStatus.inProgress);
    });

    test('every priority level round-trips through the 1–9 bands', () {
      for (final level in WebworkTodoPriority.values) {
        final out = _codec.encode(todos: [
          WebworkICalTodo(
              todo: WebworkTodo(
                  id: 'p',
                  title: 'P',
                  status: WebworkTodoStatus.notStarted,
                  priority: level)),
        ]);
        final back = _codec.decode(out).todos.single.todo;
        expect(back.priority, level,
            reason: 'the band projection must be its own inverse');
      }
    });

    test('PRIORITY:0 is "undefined" and leaves the level unset', () {
      final t = _codec
          .decode(_ics('BEGIN:VTODO\r\nUID:p0\r\nSUMMARY:S\r\n'
              'PRIORITY:0\r\nEND:VTODO'))
          .todos
          .single
          .todo;
      expect(t.priority, isNull);
    });

    test('DUE is date-only: a timed DUE keeps only the date (D8 §2.1)', () {
      final t = _codec
          .decode(_ics('BEGIN:VTODO\r\nUID:d\r\nSUMMARY:S\r\n'
              'DUE:20260801T133000Z\r\nEND:VTODO'))
          .todos
          .single
          .todo;
      expect(t.due, DateTime.utc(2026, 8, 1));
    });

    test('a VEVENT and a VTODO in one file are both decoded', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:e\r\nDTSTART:20260101T090000Z\r\nDTEND:20260101T100000Z\r\n'
          'SUMMARY:E\r\nEND:VEVENT\r\n'
          'BEGIN:VTODO\r\nUID:t\r\nSUMMARY:T\r\nEND:VTODO'));
      expect(result.events, hasLength(1));
      expect(result.todos, hasLength(1));
    });
  });

  // ---------------------------------------------------------------------
  // Construct 6 — foreign preservation. swg4: no warnings report at all.
  // ---------------------------------------------------------------------
  group('construct 6 — foreign material and the warnings report (D9 §6.2)',
      () {
    test('a foreign UID is preserved verbatim (re-import is idempotent)', () {
      const foreign =
          '040000008200E00074C5B7101A82E00800000000B0D1C7A6E5D9DA01000000000000000'
          '0100000009F2B3C4D5E6F7A8B9C0D1E2F3A4B5C6D';
      final a = _codec
          .decode(_ics('BEGIN:VEVENT\r\n'
              'UID:$foreign\r\n'
              'DTSTART:20260101T090000Z\r\n'
              'DTEND:20260101T100000Z\r\n'
              'SUMMARY:From Outlook\r\n'
              'END:VEVENT'))
          .events
          .single
          .appointment;
      expect(a.id, foreign);
      // The UID is 79 octets, so RFC 5545 §3.1 requires the encoder to fold it
      // — the verbatim guarantee is about the *unfolded content*, not the wire
      // bytes, so re-import (not substring search) is what proves it.
      final reencoded = _codec.encode(events: [WebworkICalEvent(appointment: a)]);
      expect(reencoded, contains('UID:'));
      expect(_codec.decode(reencoded).events.single.appointment.id, foreign);
    });

    test('a missing UID is minted and warned about', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'DTSTART:20260101T090000Z\r\n'
          'DTEND:20260101T100000Z\r\n'
          'SUMMARY:Anonymous\r\n'
          'END:VEVENT'));
      expect(result.events, hasLength(1));
      expect(result.events.single.appointment.id, isNotEmpty);
      expect(
          result.warnings
              .where((w) => w.kind == WebworkICalWarningKind.mintedUid),
          hasLength(1));
    });

    test('a component missing DTSTART/SUMMARY is skipped and REPORTED', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:broken\r\n'
          'DESCRIPTION:no start, no summary\r\n'
          'END:VEVENT'));
      expect(result.events, isEmpty);
      expect(
          result.warnings
              .where((w) => w.kind == WebworkICalWarningKind.skippedComponent),
          hasLength(1),
          reason: 'D9 §6.2: import never silently loses a whole event');
    });

    test('ORGANIZER and CATEGORIES are reported as dropped', () {
      final dropped = _codec
          .decode(_ics('BEGIN:VEVENT\r\n'
              'UID:f1\r\n'
              'DTSTART:20260101T090000Z\r\n'
              'DTEND:20260101T100000Z\r\n'
              'SUMMARY:Foreign\r\n'
              'ORGANIZER:mailto:boss@example.com\r\n'
              'CATEGORIES:work,urgent\r\n'
              'END:VEVENT'))
          .warnings
          .where((w) => w.kind == WebworkICalWarningKind.droppedProperty)
          .map((w) => w.message)
          .join('\n');
      expect(dropped, contains('ORGANIZER'));
      expect(dropped, contains('CATEGORIES'));
    });

    test('properties the codec DOES map are not reported as dropped', () {
      final result = _codec.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:clean\r\n'
          'DTSTAMP:19700101T000000Z\r\n'
          'DTSTART:20260101T090000Z\r\n'
          'DTEND:20260101T100000Z\r\n'
          'SUMMARY:Clean\r\n'
          'DESCRIPTION:d\r\n'
          'LOCATION:l\r\n'
          'END:VEVENT'));
      expect(result.warnings, isEmpty);
    });
  });

  // ---------------------------------------------------------------------
  // Determinism (D9 §2.3 / §6.1) — the property the whole export path and
  // the history/merge machinery rest on.
  // ---------------------------------------------------------------------
  group('determinism (D9 §2.3, §6.1)', () {
    test('encode sorts events by (start, id) regardless of input order', () {
      WebworkICalEvent ev(String id, int day) => WebworkICalEvent(
          appointment: WebworkAppointment(
              id: id,
              title: id,
              start: DateTime.utc(2026, 1, day, 9),
              end: DateTime.utc(2026, 1, day, 10)));
      final a = _codec.encode(events: [ev('b', 2), ev('a', 1), ev('c', 1)]);
      final b = _codec.encode(events: [ev('c', 1), ev('b', 2), ev('a', 1)]);
      expect(a, b);
      expect(a.indexOf('UID:a'), lessThan(a.indexOf('UID:c')));
      expect(a.indexOf('UID:c'), lessThan(a.indexOf('UID:b')));
    });

    test('exceptions are stored sorted ascending', () {
      final a = WebworkAppointment(
        id: 'e1',
        title: 'E',
        start: DateTime.utc(2026, 1, 1, 9),
        end: DateTime.utc(2026, 1, 1, 10),
        recurrence: 'FREQ=DAILY',
        exceptions: [
          DateTime.utc(2026, 1, 5, 9),
          DateTime.utc(2026, 1, 3, 9),
        ],
      );
      expect(a.exceptions,
          [DateTime.utc(2026, 1, 3, 9), DateTime.utc(2026, 1, 5, 9)]);
    });

    test('the YAML body field order is fixed as in D9 §2.2', () {
      final a = WebworkAppointment(
        id: 'x',
        title: 'X',
        start: DateTime.utc(2026, 1, 1, 9),
        end: DateTime.utc(2026, 1, 1, 10),
        description: 'd',
        location: 'l',
        recurrence: 'FREQ=DAILY',
        exceptions: [DateTime.utc(2026, 1, 3, 9)],
      );
      expect(a.toMap().keys.toList(), [
        'id',
        'title',
        'start',
        'end',
        'description',
        'location',
        'recurrence',
        'exceptions',
      ]);
    });

    test('a full body round-trips through the calendar codec', () {
      const codec = WebworkCalendarCodec();
      final appointments = [
        WebworkAppointment(
          id: 'a2',
          title: 'Conference',
          allDay: true,
          start: DateTime.utc(2026, 9, 14),
          end: DateTime.utc(2026, 9, 16),
        ),
        WebworkAppointment(
          id: 'a1',
          title: 'Standup',
          start: DateTime.utc(2026, 7, 21, 8, 30),
          end: DateTime.utc(2026, 7, 21, 8, 45),
          recurrence: 'FREQ=WEEKLY;BYDAY=MO',
          exceptions: [DateTime.utc(2026, 7, 28, 8, 30)],
        ),
      ];
      final content = codec.contentFromAppointments(appointments);
      final back = codec.appointmentsFromContent(content);
      expect(back, [appointments[1], appointments[0]],
          reason: 'sorted by (start, id)');
      expect(codec.contentFromAppointments(back), content);
    });
  });

  // ---------------------------------------------------------------------
  // Schema validation — the model rejects contradictory input rather than
  // guessing, which is the same class of defect as the TZID silent parse.
  // ---------------------------------------------------------------------
  group('appointment schema validation (D9 §2.2)', () {
    test('allDay with a timestamp start is rejected', () {
      expect(
          () => WebworkAppointment.fromMap({
                'id': 'x',
                'title': 'X',
                'start': '2026-01-01T09:00:00Z',
                'end': '2026-01-02',
                'allDay': true,
              }),
          throwsFormatException);
    });

    test('a timed appointment with a date-only start is rejected', () {
      expect(
          () => WebworkAppointment.fromMap({
                'id': 'x',
                'title': 'X',
                'start': '2026-01-01',
                'end': '2026-01-02',
              }),
          throwsFormatException);
    });

    test('end before start is rejected', () {
      expect(
          () => WebworkAppointment(
                id: 'x',
                title: 'X',
                start: DateTime.utc(2026, 1, 2),
                end: DateTime.utc(2026, 1, 1),
              ),
          throwsA(isA<ArgumentError>()));
    });

    test('exceptions must use the same form as start', () {
      expect(
          () => WebworkAppointment(
                id: 'x',
                title: 'X',
                allDay: true,
                start: DateTime.utc(2026, 1, 1),
                end: DateTime.utc(2026, 1, 2),
                recurrence: 'FREQ=DAILY',
                exceptions: [DateTime.utc(2026, 1, 3, 9, 30)],
              ),
          throwsA(isA<ArgumentError>()));
    });

    test('an unknown body field is rejected (§2.2 has no extension fields)',
        () {
      expect(
          () => WebworkAppointment.fromMap({
                'id': 'x',
                'title': 'X',
                'start': '2026-01-01T09:00:00Z',
                'end': '2026-01-01T10:00:00Z',
                'colour': 'red',
              }),
          throwsFormatException);
    });
  });

  // ---------------------------------------------------------------------
  // swg4 §5 item 7 — the real-provider corpus. Offline by construction:
  // the fixtures are absent until someone exports them from a live account,
  // and the suite then decodes every one of them.
  // ---------------------------------------------------------------------
  group('real-provider .ics corpus (swg4 §5 item 7)', () {
    final dir = Directory('test/fixtures/provider_ics');
    final files = dir.existsSync()
        ? (dir.listSync().whereType<File>().where((f) => f.path.endsWith('.ics')).toList()
          ..sort((a, b) => a.path.compareTo(b.path)))
        : <File>[];

    test('the corpus directory and its instructions are committed', () {
      expect(dir.existsSync(), isTrue);
      expect(File('${dir.path}/README.md').existsSync(), isTrue,
          reason: 'the README states which export produces which fixture');
    });

    if (files.isEmpty) {
      test('corpus fixtures present', () {}, skip: 'No .ics fixtures yet — '
          'drop real exports into test/fixtures/provider_ics/ (see its '
          'README). Gated on live Google/Graph/iCloud/CalDAV accounts.');
    }

    for (final file in files) {
      final name = file.uri.pathSegments.last;
      test('$name decodes without loss', () {
        final result = _codec.decode(file.readAsStringSync());
        expect(result.events.isNotEmpty || result.todos.isNotEmpty, isTrue,
            reason: 'a real export must yield at least one component');
        for (final e in result.events) {
          expect(e.appointment.id, isNotEmpty);
          expect(e.appointment.title, isNotEmpty);
          expect(e.appointment.end.isBefore(e.appointment.start), isFalse);
        }
        // Re-encoding what we decoded must be a fixed point: the second pass
        // may not drift, whatever the provider sent.
        final once = _codec.encode(events: result.events, todos: result.todos);
        final twice = _codec.encode(
            events: _codec.decode(once).events,
            todos: _codec.decode(once).todos);
        expect(twice, once);
      });
    }
  });
}
