/// woneqr47 — D9 correctness, core half.
///
///  (1) §4.1 — `WebworkRecurrenceRule.tryParse` accepts exactly the six-part
///      subset; every rule outside it is refused and then takes the §4.3 path
///      (base occurrence only, kept verbatim through YAML and iCalendar).
///  (3) §6.2 — an import never aborts: a component the model cannot hold is
///      skipped and listed; an all-day `DURATION` takes the exclusive→inclusive
///      step `DTEND` takes.
///  (4) §6.2 — a `RECURRENCE-ID` override is imported the §4.4 way: the
///      occurrence joins the series' `EXDATE`, the override becomes a
///      standalone appointment with a fresh id, the report says so, and the
///      series is never replaced.
///  (5) §2.2 — an empty `id` and a non-boolean `allDay` are refused on read;
///      minted ids are UUIDs.
///  (7) §8.3 — a calendar adds no TOC entry per appointment, and `categories`
///      on an appointment is refused.
///  (8) §8.2 — print lists one line per occurrence inside the print window,
///      the description as an indented paragraph, the recurrence in words,
///      with no device frame.
///
/// The widget halves — (2) the badge and the untouched rule in the editor, (6)
/// the §7 taps — are in `tom_webwork_calendars`.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _ical = WebworkICalendarCodec();
const _calendars = WebworkCalendarCodec();
const _plain = WebworkPlainTextEmitter();

const _idRoot = '00000000-0000-4000-8000-000000004701';
const _idCal = '11111111-4747-4111-8111-111111111111';

final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

String _ics(String body) => 'BEGIN:VCALENDAR\r\n'
    'VERSION:2.0\r\n'
    'PRODID:-//Test//EN\r\n'
    '$body\r\n'
    'END:VCALENDAR\r\n';

WebworkAppointment _series(String rule, {bool allDay = false}) =>
    WebworkAppointment(
      id: 'series',
      title: 'Series',
      allDay: allDay,
      start: allDay
          ? DateTime.utc(2026, 7, 6)
          : DateTime.utc(2026, 7, 6, 9),
      end: allDay
          ? DateTime.utc(2026, 7, 6)
          : DateTime.utc(2026, 7, 6, 10),
      recurrence: rule,
    );

/// A calendar section inside a document, holding [appointments].
WebworkSection _calendarIn(List<WebworkAppointment> appointments) {
  final document = WebworkDocument(rootId: _idRoot);
  document.attachSection(WebworkSection(
    id: _idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: [WebworkChild(ref: const WebworkRef(sectionId: _idCal))],
  ));
  final section = WebworkSection(
    id: _idCal,
    headline: 'Team',
    type: WebworkSectionType.calendar,
    content: _calendars.contentFromAppointments(appointments),
  );
  document.attachSection(section);
  return section;
}

void main() {
  // -------------------------------------------------------------------------
  // (1) §4.1 — exactly the subset
  // -------------------------------------------------------------------------
  group('WONEQR47-1 tryParse accepts exactly the §4.1 subset', () {
    /// Asserts [rule] is refused and that a series carrying it takes the §4.3
    /// path: its base occurrence alone, and the rule kept byte-for-byte.
    void expectRefused(String rule, {bool allDay = false}) {
      expect(WebworkRecurrenceRule.tryParse(rule), isNull,
          reason: '"$rule" is outside the §4.1 subset');
      final a = _series(rule, allDay: allDay);
      expect(a.recurrenceRule, isNull);
      expect(
        a.occurrencesIn(DateTime.utc(2026), DateTime.utc(2028)),
        [a.start],
        reason: '§4.3: a refused rule renders its base occurrence only',
      );
      final reread = WebworkAppointment.fromMap(a.toMap());
      expect(reread.recurrence, rule, reason: '§4.3: kept verbatim in YAML');
      final decoded = _ical.decode(_ical.encode(events: [
        WebworkICalEvent(appointment: a),
      ]));
      expect(decoded.events.single.appointment.recurrence, rule,
          reason: '§4.3: kept verbatim through an iCalendar round-trip');
      expect(
        decoded.warnings.map((w) => w.kind),
        contains(WebworkICalWarningKind.unsupportedRecurrence),
      );
    }

    test('WONEQR47-1a: COUNT together with UNTIL is refused', () {
      expectRefused('FREQ=DAILY;COUNT=3;UNTIL=20261231T000000Z');
    });

    test('WONEQR47-1b: a repeated part is refused', () {
      expectRefused('FREQ=WEEKLY;BYDAY=MO;BYDAY=TU');
      expectRefused('FREQ=DAILY;FREQ=WEEKLY');
      expectRefused('FREQ=DAILY;INTERVAL=2;INTERVAL=3');
    });

    test('WONEQR47-1c: a timed UNTIL without Z is refused', () {
      expectRefused('FREQ=DAILY;UNTIL=20261231T090000');
    });

    test('WONEQR47-1d: MONTHLY with several BYDAY values is refused', () {
      expectRefused('FREQ=MONTHLY;BYDAY=1MO,3MO');
    });

    test('WONEQR47-1e: MONTHLY with several BYMONTHDAY values is refused', () {
      expectRefused('FREQ=MONTHLY;BYMONTHDAY=1,15');
    });

    test('WONEQR47-1f: MONTHLY with BYDAY and BYMONTHDAY together is refused',
        () {
      expectRefused('FREQ=MONTHLY;BYDAY=2TU;BYMONTHDAY=15');
    });

    test('WONEQR47-1g: a plain weekday on MONTHLY is refused', () {
      expectRefused('FREQ=MONTHLY;BYDAY=TU');
    });

    test('WONEQR47-1h: BYDAY on YEARLY is refused', () {
      expectRefused('FREQ=YEARLY;BYDAY=1MO');
      expectRefused('FREQ=YEARLY;BYDAY=MO');
    });

    test('WONEQR47-1i: BYMONTHDAY on YEARLY is refused', () {
      expectRefused('FREQ=YEARLY;BYMONTHDAY=4');
    });

    test('WONEQR47-1j: BYMONTHDAY on WEEKLY is refused', () {
      expectRefused('FREQ=WEEKLY;BYMONTHDAY=3');
    });

    test('WONEQR47-1k: the subset itself is still accepted and expanded', () {
      const accepted = [
        'FREQ=DAILY',
        'FREQ=DAILY;INTERVAL=2;COUNT=3',
        'FREQ=DAILY;UNTIL=20261231T235959Z',
        'FREQ=DAILY;UNTIL=20261231',
        'FREQ=WEEKLY;BYDAY=MO,WE,FR',
        'FREQ=WEEKLY;INTERVAL=2;COUNT=6;BYDAY=MO,WE',
        'FREQ=MONTHLY',
        'FREQ=MONTHLY;BYDAY=2TU',
        'FREQ=MONTHLY;BYDAY=-1FR',
        'FREQ=MONTHLY;BYMONTHDAY=15',
        'FREQ=MONTHLY;BYMONTHDAY=-1',
        'FREQ=YEARLY',
        'FREQ=YEARLY;INTERVAL=2;COUNT=4',
      ];
      for (final rule in accepted) {
        final parsed = WebworkRecurrenceRule.tryParse(rule);
        expect(parsed, isNotNull, reason: rule);
        expect(WebworkRecurrenceRule.tryParse(parsed!.format()), parsed,
            reason: '$rule: format is the inverse of tryParse');
      }
      final weekly = _series('FREQ=WEEKLY;COUNT=4;BYDAY=MO,WE');
      expect(weekly.occurrencesIn(DateTime.utc(2026), DateTime.utc(2028)), [
        DateTime.utc(2026, 7, 6, 9),
        DateTime.utc(2026, 7, 8, 9),
        DateTime.utc(2026, 7, 13, 9),
        DateTime.utc(2026, 7, 15, 9),
      ]);
    });

    test('WONEQR47-1l: a refused rule is not offered to the repeat control',
        () {
      // The §7 editor branches on this predicate: a refused rule is shown
      // read-only behind the badge instead of being loaded into controls that
      // would re-emit it as a different rule.
      expect(
          WebworkRecurrenceEditing.isInterpretable('FREQ=MONTHLY;BYDAY=TU'),
          isFalse);
      expect(
          WebworkRecurrenceEditing.isInterpretable('FREQ=MONTHLY;BYDAY=2TU'),
          isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // (3) §6.2 — an import never aborts
  // -------------------------------------------------------------------------
  group('WONEQR47-3 the import never aborts', () {
    const good = 'BEGIN:VEVENT\r\n'
        'UID:good\r\n'
        'DTSTART:20260722T090000Z\r\n'
        'DTEND:20260722T100000Z\r\n'
        'SUMMARY:Still imported\r\n'
        'END:VEVENT';

    void expectSkipped(String component, String uid, String names) {
      late WebworkICalImport result;
      expect(() => result = _ical.decode(_ics('$component\r\n$good')),
          returnsNormally);
      expect(result.events.map((e) => e.appointment.id), ['good'],
          reason: 'the rest of the file is imported');
      final skipped = result.warnings
          .where((w) => w.kind == WebworkICalWarningKind.skippedComponent)
          .toList();
      expect(skipped, hasLength(1));
      expect(skipped.single.uid, uid);
      expect(skipped.single.message, contains(names));
    }

    test('WONEQR47-3a: a timed EXDATE on an all-day event is skipped', () {
      expectSkipped(
        'BEGIN:VEVENT\r\n'
            'UID:ad-exdate\r\n'
            'DTSTART;VALUE=DATE:20260706\r\n'
            'DTEND;VALUE=DATE:20260707\r\n'
            'RRULE:FREQ=WEEKLY\r\n'
            'EXDATE:20260713T090000Z\r\n'
            'SUMMARY:All-day series\r\n'
            'END:VEVENT',
        'ad-exdate',
        'timed EXDATE',
      );
    });

    test('WONEQR47-3b: a timed DTEND on an all-day event is skipped', () {
      expectSkipped(
        'BEGIN:VEVENT\r\n'
            'UID:ad-dtend\r\n'
            'DTSTART;VALUE=DATE:20260706\r\n'
            'DTEND:20260706T170000Z\r\n'
            'SUMMARY:Mixed\r\n'
            'END:VEVENT',
        'ad-dtend',
        'timed DTEND',
      );
    });

    test('WONEQR47-3c: a timed DURATION on an all-day event is skipped', () {
      expectSkipped(
        'BEGIN:VEVENT\r\n'
            'UID:ad-duration\r\n'
            'DTSTART;VALUE=DATE:20260706\r\n'
            'DURATION:PT1H\r\n'
            'SUMMARY:Mixed\r\n'
            'END:VEVENT',
        'ad-duration',
        'timed DURATION',
      );
    });

    test('WONEQR47-3d: an all-day DURATION is exclusive like DTEND', () {
      WebworkAppointment decode(String duration) => _ical
          .decode(_ics('BEGIN:VEVENT\r\n'
              'UID:d\r\n'
              'DTSTART;VALUE=DATE:20260706\r\n'
              'DURATION:$duration\r\n'
              'SUMMARY:Days\r\n'
              'END:VEVENT'))
          .events
          .single
          .appointment;
      final one = decode('P1D');
      expect(one.allDay, isTrue);
      expect(one.end, one.start, reason: 'P1D is one day: the start day');
      expect(decode('P3D').end, DateTime.utc(2026, 7, 8));
      expect(decode('P1W').end, DateTime.utc(2026, 7, 12));
      // And it agrees with the DTEND spelling of the same event.
      final viaDtEnd = _ical
          .decode(_ics('BEGIN:VEVENT\r\n'
              'UID:d\r\n'
              'DTSTART;VALUE=DATE:20260706\r\n'
              'DTEND;VALUE=DATE:20260709\r\n'
              'SUMMARY:Days\r\n'
              'END:VEVENT'))
          .events
          .single
          .appointment;
      expect(decode('P3D'), viaDtEnd);
    });

    test('WONEQR47-3e: a multi-value all-day EXDATE without VALUE=DATE stays',
        () {
      final result = _ical.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:ad\r\n'
          'DTSTART;VALUE=DATE:20260706\r\n'
          'RRULE:FREQ=WEEKLY\r\n'
          'EXDATE:20260713,20260720\r\n'
          'SUMMARY:All-day series\r\n'
          'END:VEVENT'));
      expect(result.events.single.appointment.exceptions,
          [DateTime.utc(2026, 7, 13), DateTime.utc(2026, 7, 20)]);
    });
  });

  // -------------------------------------------------------------------------
  // (4) §6.2 — RECURRENCE-ID overrides, the §4.4 way
  // -------------------------------------------------------------------------
  group('WONEQR47-4 a RECURRENCE-ID override is a detached occurrence', () {
    const series = 'BEGIN:VEVENT\r\n'
        'UID:standup\r\n'
        'DTSTART:20260706T090000Z\r\n'
        'DTEND:20260706T091500Z\r\n'
        'RRULE:FREQ=WEEKLY;COUNT=4\r\n'
        'SUMMARY:Standup\r\n'
        'END:VEVENT';
    const override = 'BEGIN:VEVENT\r\n'
        'UID:standup\r\n'
        'RECURRENCE-ID:20260713T090000Z\r\n'
        'DTSTART:20260713T110000Z\r\n'
        'DTEND:20260713T113000Z\r\n'
        'SUMMARY:Standup (moved)\r\n'
        'LOCATION:Room 4\r\n'
        'END:VEVENT';

    test('WONEQR47-4a: the two-component file decodes to a series with an '
        'EXDATE and a standalone appointment', () {
      final result = _ical.decode(_ics('$series\r\n$override'));
      expect(result.events, hasLength(2));
      final stored = result.events.map((e) => e.appointment).toList();
      final seriesOut = stored.singleWhere((a) => a.id == 'standup');
      final detached = stored.singleWhere((a) => a.id != 'standup');

      expect(seriesOut.title, 'Standup', reason: 'the series is not replaced');
      expect(seriesOut.recurrence, 'FREQ=WEEKLY;COUNT=4');
      expect(seriesOut.exceptions, [DateTime.utc(2026, 7, 13, 9)]);

      expect(detached.id, matches(_uuid), reason: 'a fresh UUID');
      expect(detached.title, 'Standup (moved)');
      expect(detached.location, 'Room 4');
      expect(detached.start, DateTime.utc(2026, 7, 13, 11));
      expect(detached.recurrence, isNull);
      expect(detached.exceptions, isEmpty);

      final reported = result.warnings
          .where((w) => w.kind == WebworkICalWarningKind.detachedOccurrence)
          .single;
      expect(reported.uid, 'standup');
      expect(reported.message, contains('EXDATE'));
      expect(reported.message, contains(detached.id));
      expect(
        result.warnings.map((w) => w.kind),
        isNot(contains(WebworkICalWarningKind.droppedProperty)),
        reason: 'RECURRENCE-ID is mapped, not dropped',
      );
    });

    test('WONEQR47-4b: the order of the two components does not matter', () {
      final a = _ical.decode(_ics('$series\r\n$override')).events;
      final b = _ical.decode(_ics('$override\r\n$series')).events;
      expect(b.toSet(), a.toSet());
    });

    test('WONEQR47-4c: applied, the day shows the override, not the series',
        () {
      final section = _calendarIn([
        WebworkAppointment(
          id: 'standup',
          title: 'Standup (kept title)',
          start: DateTime.utc(2026, 7, 6, 9),
          end: DateTime.utc(2026, 7, 6, 9, 15),
          recurrence: 'FREQ=WEEKLY;COUNT=4',
        ),
      ]);
      final plan = WebworkICalImportPlan.compute(
        import: _ical.decode(_ics('$series\r\n$override')),
        target: section,
      );
      expect(plan.updated.map((a) => a.id), ['standup']);
      expect(plan.added, hasLength(1));
      expect(plan.warningsByKind.keys,
          contains(WebworkICalWarningKind.detachedOccurrence));
      plan.applyTo(section);

      final stored = _calendars.appointmentsFromSection(section);
      expect(stored, hasLength(2), reason: 'series + detached, nothing lost');
      final index =
          WebworkEventIndex.build(sections: [section]);
      final onThirteenth = index.eventsOn(DateTime.utc(2026, 7, 13));
      expect(onThirteenth.map((e) => e.payload.title), ['Standup (moved)']);
      final onTwentieth = index.eventsOn(DateTime.utc(2026, 7, 20));
      expect(onTwentieth.map((e) => e.payload.title), ['Standup']);
    });

    test('WONEQR47-4d: importing the same file twice adds nothing', () {
      final section = _calendarIn(const []);
      final decoded = _ical.decode(_ics('$series\r\n$override'));
      WebworkICalImportPlan.compute(import: decoded, target: section)
          .applyTo(section);
      final first = _calendars.appointmentsFromSection(section);
      WebworkICalImportPlan.compute(
        import: _ical.decode(_ics('$series\r\n$override')),
        target: section,
      ).applyTo(section);
      expect(_calendars.appointmentsFromSection(section), first);
    });

    test('WONEQR47-4e: an override alone updates the series the calendar '
        'holds', () {
      final section = _calendarIn([
        WebworkAppointment(
          id: 'standup',
          title: 'Standup',
          start: DateTime.utc(2026, 7, 6, 9),
          end: DateTime.utc(2026, 7, 6, 9, 15),
          recurrence: 'FREQ=WEEKLY;COUNT=4',
        ),
      ]);
      final decoded = _ical.decode(_ics(override));
      expect(decoded.detachedOccurrences.single.seriesId, 'standup');
      final plan =
          WebworkICalImportPlan.compute(import: decoded, target: section);
      plan.applyTo(section);
      final stored = _calendars.appointmentsFromSection(section);
      final kept = stored.singleWhere((a) => a.id == 'standup');
      expect(kept.title, 'Standup');
      expect(kept.recurrence, 'FREQ=WEEKLY;COUNT=4');
      expect(kept.exceptions, [DateTime.utc(2026, 7, 13, 9)]);
      expect(stored.where((a) => a.id != 'standup').single.title,
          'Standup (moved)');
      expect(
        plan.warnings
            .where((w) => w.kind == WebworkICalWarningKind.detachedOccurrence),
        isNotEmpty,
      );
    });

    test('WONEQR47-4f: an override whose series is nowhere is imported on its '
        'own and reported', () {
      final section = _calendarIn(const []);
      final plan = WebworkICalImportPlan.compute(
          import: _ical.decode(_ics(override)), target: section);
      expect(plan.added.single.title, 'Standup (moved)');
      expect(
        plan.warnings.where((w) =>
            w.kind == WebworkICalWarningKind.detachedOccurrence &&
            w.message.contains('not in this calendar')),
        hasLength(1),
      );
    });

    test('WONEQR47-4g: an override in the other form than its series is '
        'skipped and reported', () {
      final result = _ical.decode(_ics('BEGIN:VEVENT\r\n'
          'UID:days\r\n'
          'DTSTART;VALUE=DATE:20260706\r\n'
          'RRULE:FREQ=WEEKLY;COUNT=3\r\n'
          'SUMMARY:Days\r\n'
          'END:VEVENT\r\n'
          'BEGIN:VEVENT\r\n'
          'UID:days\r\n'
          'RECURRENCE-ID:20260713T000000Z\r\n'
          'DTSTART:20260713T100000Z\r\n'
          'SUMMARY:Timed override\r\n'
          'END:VEVENT'));
      expect(result.events.map((e) => e.appointment.id), ['days']);
      expect(result.events.single.appointment.exceptions, isEmpty);
      expect(
        result.warnings.map((w) => w.kind),
        contains(WebworkICalWarningKind.skippedComponent),
      );
    });
  });

  // -------------------------------------------------------------------------
  // (5) §2.2 — the schema on read, and minted ids
  // -------------------------------------------------------------------------
  group('WONEQR47-5 the §2.2 schema', () {
    Map<String, Object?> map({Object? id = 'a', Object? allDay}) => {
          'id': id,
          'title': 'T',
          'start': '2026-07-22',
          'end': '2026-07-22',
          'allDay': ?allDay,
        };

    test('WONEQR47-5a: an empty id is refused on read', () {
      expect(() => WebworkAppointment.fromMap(map(id: '', allDay: true)),
          throwsFormatException);
    });

    test('WONEQR47-5b: a non-boolean allDay is refused on read', () {
      for (final bad in ['true', 'yes', 1]) {
        expect(() => WebworkAppointment.fromMap(map(allDay: bad)),
            throwsFormatException,
            reason: 'allDay: $bad');
      }
      expect(WebworkAppointment.fromMap(map(allDay: true)).allDay, isTrue);
    });

    test('WONEQR47-5c: an id the import mints is a UUID', () {
      final result = _ical.decode(_ics('BEGIN:VEVENT\r\n'
          'DTSTART:20260722T090000Z\r\n'
          'SUMMARY:No UID\r\n'
          'END:VEVENT'));
      expect(result.events.single.appointment.id, matches(_uuid));
      expect(result.warnings.map((w) => w.kind),
          contains(WebworkICalWarningKind.mintedUid));
    });
  });

  // -------------------------------------------------------------------------
  // (7) §8.3 — no TOC entries, no per-appointment categories
  // -------------------------------------------------------------------------
  group('WONEQR47-7 TOC and categories', () {
    test('WONEQR47-7a: a calendar adds no TOC entry per appointment', () {
      final section = _calendarIn([
        for (var i = 0; i < 3; i++)
          WebworkAppointment(
            id: 'a$i',
            title: 'Appointment $i',
            start: DateTime.utc(2026, 7, 22 + i, 9),
            end: DateTime.utc(2026, 7, 22 + i, 10),
          ),
      ]);
      final toc = const WebworkTocVisitor().headlines(section.document!);
      expect(toc.map((e) => e.headline), ['Root', 'Team']);
    });

    test('WONEQR47-7b: categories on an appointment are refused', () {
      final bad = {
        'id': 'a',
        'title': 'T',
        'start': '2026-07-22T09:00:00Z',
        'end': '2026-07-22T10:00:00Z',
        'categories': ['work'],
      };
      expect(() => WebworkAppointment.fromMap(bad), throwsFormatException);
      expect(
        () => _calendars.appointmentsFromContent({
          'appointments': [bad],
        }),
        throwsFormatException,
      );
    });
  });

  // -------------------------------------------------------------------------
  // (8) §8.2 — print per occurrence
  // -------------------------------------------------------------------------
  group('WONEQR47-8 print lists occurrences', () {
    test('WONEQR47-8a: one line per occurrence, date-ordered, description '
        'indented, rule in words', () {
      final lines = _calendars.plainTextLines([
        WebworkAppointment(
          id: 'standup',
          title: 'Standup',
          start: DateTime.utc(2026, 7, 6, 9),
          end: DateTime.utc(2026, 7, 6, 9, 15),
          location: 'Room 2',
          description: 'Three questions.',
          createdIn: '+02:00',
          recurrence: 'FREQ=WEEKLY;COUNT=3;BYDAY=MO',
          exceptions: [DateTime.utc(2026, 7, 13, 9)],
        ),
        WebworkAppointment(
          id: 'review',
          title: 'Review',
          start: DateTime.utc(2026, 7, 8, 14),
          end: DateTime.utc(2026, 7, 8, 15),
        ),
      ]);
      expect(lines, [
        '- 2026-07-06 09:00–09:15 UTC · 2026-07-06 11:00–11:15 where created '
            '(UTC+02:00) — Standup (Room 2)',
        '  Three questions.',
        '  Repeats every week on Monday, 3 times; except 2026-07-13 09:00 UTC',
        '- 2026-07-08 14:00–15:00 UTC — Review',
        '- 2026-07-20 09:00–09:15 UTC · 2026-07-20 11:00–11:15 where created '
            '(UTC+02:00) — Standup (Room 2)',
        '  Three questions.',
      ]);
    });

    test('WONEQR47-8b: an unbounded series prints its first occurrence and '
        'its rule', () {
      final lines = _calendars.plainTextLines([
        WebworkAppointment(
          id: 'm',
          title: 'Board',
          start: DateTime.utc(2026, 7, 14, 16),
          end: DateTime.utc(2026, 7, 14, 17),
          recurrence: 'FREQ=MONTHLY;INTERVAL=2;BYDAY=2TU',
        ),
      ]);
      expect(lines, [
        '- 2026-07-14 16:00–17:00 UTC — Board',
        '  Repeats every 2 months on the second Tuesday',
      ]);
    });

    test('WONEQR47-8c: an all-day bounded series and a custom rule', () {
      final lines = _calendars.plainTextLines([
        WebworkAppointment(
          id: 'trip',
          title: 'Trip',
          allDay: true,
          start: DateTime.utc(2026, 9, 14),
          end: DateTime.utc(2026, 9, 15),
          recurrence: 'FREQ=YEARLY;UNTIL=20271231',
        ),
        WebworkAppointment(
          id: 'odd',
          title: 'Odd',
          start: DateTime.utc(2026, 9, 1, 8),
          end: DateTime.utc(2026, 9, 1, 9),
          recurrence: 'FREQ=MONTHLY;BYDAY=TU',
        ),
      ]);
      expect(lines, [
        '- 2026-09-01 08:00–09:00 UTC — Odd',
        '  Repeats by a custom rule: FREQ=MONTHLY;BYDAY=TU',
        '- 2026-09-14 – 2026-09-15 (all day) — Trip',
        '  Repeats every year, until 2027-12-31',
        '- 2027-09-14 – 2027-09-15 (all day) — Trip',
      ]);
    });

    test('WONEQR47-8d: a long bounded series is capped and says so', () {
      final lines = _calendars.plainTextLines([
        WebworkAppointment(
          id: 'daily',
          title: 'Daily',
          start: DateTime.utc(2026, 1, 1, 7),
          end: DateTime.utc(2026, 1, 1, 8),
          recurrence: 'FREQ=DAILY;COUNT=600',
        ),
      ]);
      expect(
        lines.where((l) => l.startsWith('- ')),
        hasLength(WebworkCalendarCodec.maxPrintedOccurrences),
      );
      expect(lines.last, '  … and 100 more occurrences');
    });

    test('WONEQR47-8e: print is headless — it names no device frame', () {
      final section = _calendarIn([
        WebworkAppointment(
          id: 'a',
          title: 'A',
          start: DateTime.utc(2026, 7, 22, 9),
          end: DateTime.utc(2026, 7, 22, 10),
          createdIn: '-05:00',
          recurrence: 'FREQ=DAILY;COUNT=2',
          description: 'Line one\nLine two',
        ),
      ]);
      final lines = _plain.emit(WebworkSerializeVisitor()
          .serialize(section.document!, _idCal)
          .blocks);
      expect(lines, [
        '# Team',
        '- 2026-07-22 09:00–10:00 UTC · 2026-07-22 04:00–05:00 where created '
            '(UTC-05:00) — A',
        '  Line one',
        '  Line two',
        '  Repeats every day, 2 times',
        '- 2026-07-23 09:00–10:00 UTC · 2026-07-23 04:00–05:00 where created '
            '(UTC-05:00) — A',
        '  Line one',
        '  Line two',
      ]);
      expect(lines.join('\n'), isNot(contains('local')));
    });
  });
}
