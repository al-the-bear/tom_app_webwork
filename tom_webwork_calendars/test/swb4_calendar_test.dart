/// swb4 — Validation experiment SP-CAL (strategy §2.3 C5, §9 item 4).
///
/// Asserts, over `table_calendar` + Webwork's own appointment model:
///  (1) appointment sections (§5.3 calendar body) render as events on the
///      calendar with day/week/month navigation;
///  (2) sidecar-collaboration appointments (§6.1, keyed by section UUID)
///      surface on the same calendar;
///  (3) selecting an event opens the section (overlay-editor pattern, C4/o);
///  (4) iCalendar (RFC 5545) export round-trip preserves the appointments.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idCal = '11111111-1111-4111-8111-111111111111';
const idTodo = '22222222-2222-4222-8222-222222222222';
const idText = '33333333-3333-4333-8333-333333333333';

WebworkSection calendarSection() => WebworkSection(
      id: idCal,
      headline: 'Team calendar',
      type: WebworkSectionType.calendar,
      content: {
        'appointments': [
          {
            'id': 'a1',
            'title': 'Review',
            // The §5.3 strategy-example shorthand (no seconds) must parse.
            'start': '2026-07-22T09:00Z',
            'end': '2026-07-22T10:00Z',
          },
          {
            'id': 'a2',
            'title': 'Offsite',
            'start': '2026-07-23T08:00:00Z',
            'end': '2026-07-24T17:00:00Z',
            'location': 'Berlin',
          },
        ],
      },
    );

WebworkSection todoSection() => WebworkSection(
      id: idTodo,
      headline: 'Launch tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 't1', 'text': 'Draft spec', 'status': 'open'},
        ],
      },
    );

WebworkSection textSection() => WebworkSection(
      id: idText,
      headline: 'Notes',
      type: WebworkSectionType.text,
      content: {'format': 'appflowy-doc/1', 'blocks': []},
    );

WebworkCollaboration collaboration() {
  final collab = WebworkCollaboration();
  collab.bucketFor(idTodo).appointments.add(WebworkAppointment(
        id: 'c1',
        title: 'Launch review meeting',
        start: DateTime.utc(2026, 7, 22, 14),
        end: DateTime.utc(2026, 7, 22, 15),
      ));
  return collab;
}

WebworkSection? resolve(WebworkRef ref) => switch (ref.sectionId) {
      idCal => calendarSection(),
      idTodo => todoSection(),
      idText => textSection(),
      _ => null,
    };

Widget host(WebworkEventIndex index,
    {void Function(WebworkSection, WebworkCalendarEvent)? onOpenSection}) {
  return MaterialApp(
    home: Scaffold(
      body: WebworkCalendarView(
        index: index,
        resolver: resolve,
        onOpenSection: onOpenSection,
        initialFocusedDay: DateTime.utc(2026, 7, 22),
      ),
    ),
  );
}

void main() {
  const calendarCodec = WebworkCalendarCodec();
  const collabCodec = WebworkCollaborationCodec();
  const icalCodec = WebworkICalendarCodec();

  group('CAL-1 appointment model + §5.3 body', () {
    test('CAL-1.1: §5.3 calendar body parses (incl. no-seconds shorthand)',
        () {
      final appointments =
          calendarCodec.appointmentsFromSection(calendarSection());
      expect(appointments, hasLength(2));
      expect(appointments[0].id, 'a1');
      expect(appointments[0].start, DateTime.utc(2026, 7, 22, 9));
      expect(appointments[0].end, DateTime.utc(2026, 7, 22, 10));
      expect(appointments[1].location, 'Berlin');
    });

    test('CAL-1.2: body round-trip is lossless and deterministic', () {
      final appointments =
          calendarCodec.appointmentsFromSection(calendarSection());
      final content = calendarCodec.contentFromAppointments(appointments);
      final reparsed = calendarCodec.appointmentsFromContent(content);
      expect(reparsed, appointments);
      // Deterministic: encode → YAML → re-encode is byte-identical.
      final yaml1 = emitYamlDocument(content);
      final yaml2 = emitYamlDocument(
          calendarCodec.contentFromAppointments(reparsed));
      expect(yaml2, yaml1);
    });

    test('CAL-1.3: non-calendar section is rejected', () {
      expect(() => calendarCodec.appointmentsFromSection(todoSection()),
          throwsArgumentError);
    });

    test('CAL-1.4: §6.1 collaboration store round-trips deterministically',
        () {
      final collab = collaboration();
      final encoded = collabCodec.encode(collab);
      final decoded = collabCodec.decode(encoded);
      expect(decoded.appointmentsFor(idTodo),
          collab.appointmentsFor(idTodo));
      expect(collabCodec.encode(decoded), encoded);
    });

    test('CAL-1.5: appointments canonicalize to UTC second precision', () {
      final a = WebworkAppointment(
        id: 'x',
        title: 'x',
        start: DateTime.parse('2026-07-22T11:00:00.123+02:00'),
        end: DateTime.parse('2026-07-22T12:00:00.456+02:00'),
      );
      expect(a.start, DateTime.utc(2026, 7, 22, 9));
      expect(WebworkAppointment.encodeTime(a.end), '2026-07-22T10:00:00Z');
    });
  });

  group('CAL-2 calendar rendering + navigation', () {
    testWidgets('CAL-2.1: §5.3 appointments render as events on the calendar',
        (tester) async {
      final index =
          WebworkEventIndex.build(sections: [calendarSection()]);
      await tester.pumpWidget(host(index));
      // The focused/selected day (2026-07-22) lists its section events.
      expect(find.byKey(const ValueKey('event-a1')), findsOneWidget);
      expect(find.text('Review'), findsOneWidget);
      // Multi-day appointment spans onto the 22nd? No — a2 starts on the
      // 23rd; it must NOT be listed on the 22nd…
      expect(find.byKey(const ValueKey('event-a2')), findsNothing);
      // …but occurs on every day it spans (23rd and 24th).
      expect(index.eventsOn(DateTime.utc(2026, 7, 23)).map((e) => e.appointment.id),
          contains('a2'));
      expect(index.eventsOn(DateTime.utc(2026, 7, 24)).map((e) => e.appointment.id),
          contains('a2'));
    });

    testWidgets(
        'CAL-2.2: §6.1 collaboration appointments surface on the same calendar',
        (tester) async {
      final index = WebworkEventIndex.build(
        sections: [calendarSection()],
        collaboration: collaboration(),
      );
      await tester.pumpWidget(host(index));
      // Section event and sidecar event appear side by side on the same day.
      expect(find.byKey(const ValueKey('event-a1')), findsOneWidget);
      expect(find.byKey(const ValueKey('event-c1')), findsOneWidget);
      final collabEvents = index
          .eventsOn(DateTime.utc(2026, 7, 22))
          .where((e) => e.source == WebworkEventSource.collaboration);
      // The sidecar appointment is keyed by (anchored on) the todo section.
      expect(collabEvents.single.sectionId, idTodo);
    });

    testWidgets('CAL-2.3: month / two-week / week format navigation',
        (tester) async {
      final index =
          WebworkEventIndex.build(sections: [calendarSection()]);
      await tester.pumpWidget(host(index));
      final state = tester.state<WebworkCalendarViewState>(
          find.byType(WebworkCalendarView));
      expect(state.calendarFormat, CalendarFormat.month);

      await tester.tap(find.byKey(const ValueKey('format-week')));
      await tester.pumpAndSettle();
      expect(state.calendarFormat, CalendarFormat.week);

      await tester.tap(find.byKey(const ValueKey('format-twoWeeks')));
      await tester.pumpAndSettle();
      expect(state.calendarFormat, CalendarFormat.twoWeeks);

      await tester.tap(find.byKey(const ValueKey('format-month')));
      await tester.pumpAndSettle();
      expect(state.calendarFormat, CalendarFormat.month);
    });

    testWidgets('CAL-2.4: page (month) and day navigation', (tester) async {
      final index =
          WebworkEventIndex.build(sections: [calendarSection()]);
      await tester.pumpWidget(host(index));
      final state = tester.state<WebworkCalendarViewState>(
          find.byType(WebworkCalendarView));

      // Month paging via the header chevron.
      expect(state.focusedDay.month, 7);
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      expect(state.focusedDay.month, 8);
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
      expect(state.focusedDay.month, 7);

      // Day navigation: selecting the 23rd switches the day list to it.
      await tester.tap(find.text('23'));
      await tester.pumpAndSettle();
      expect(state.selectedDay, DateTime.utc(2026, 7, 23));
      expect(find.byKey(const ValueKey('event-a2')), findsOneWidget);
      expect(find.byKey(const ValueKey('event-a1')), findsNothing);
    });
  });

  group('CAL-3 selecting an event opens the section (overlay pattern)', () {
    testWidgets('CAL-3.1: section event opens its calendar section',
        (tester) async {
      final opened = <(WebworkSection, WebworkCalendarEvent)>[];
      final index =
          WebworkEventIndex.build(sections: [calendarSection()]);
      await tester.pumpWidget(
          host(index, onOpenSection: (s, e) => opened.add((s, e))));

      await tester.tap(find.byKey(const ValueKey('event-a1')));
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      expect(opened.single.$1.id, idCal);
      expect(opened.single.$2.appointment.id, 'a1');
      // The overlay renders the section over the calendar…
      expect(find.byKey(const ValueKey('overlay-a1')), findsOneWidget);
      expect(find.text('Team calendar'), findsOneWidget);
      // …and closing returns to the calendar.
      await tester.tap(find.byKey(const ValueKey('overlay-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overlay-a1')), findsNothing);
      expect(find.byKey(const ValueKey('event-a1')), findsOneWidget);
    });

    testWidgets(
        'CAL-3.2: collaboration event opens the section it is anchored on',
        (tester) async {
      final opened = <WebworkSection>[];
      final index = WebworkEventIndex.build(
        sections: [calendarSection()],
        collaboration: collaboration(),
      );
      await tester.pumpWidget(
          host(index, onOpenSection: (s, _) => opened.add(s)));

      await tester.tap(find.byKey(const ValueKey('event-c1')));
      await tester.pumpAndSettle();

      // The anchored (todo) section opens, rendered by Webwork's renderer.
      expect(opened.single.id, idTodo);
      expect(find.byKey(const ValueKey('overlay-c1')), findsOneWidget);
      expect(find.text('Launch tasks'), findsOneWidget);
      expect(find.textContaining('Draft spec'), findsOneWidget);
    });
  });

  group('CAL-4 iCalendar (RFC 5545) export round-trip', () {
    test('CAL-4.1: export → import preserves appointments and anchors', () {
      final index = WebworkEventIndex.build(
        sections: [calendarSection()],
        collaboration: collaboration(),
      );
      final events = index.toICalEvents();
      final ics = icalCodec.encode(events);
      expect(ics, startsWith('BEGIN:VCALENDAR\r\n'));
      final decoded = icalCodec.decode(ics);
      expect(decoded, events);
      // The section anchors survive the round-trip.
      expect(
          decoded.map((e) => e.sectionId), containsAll([idCal, idTodo]));
    });

    test('CAL-4.2: TEXT escaping and 75-octet line folding round-trip', () {
      final tricky = WebworkAppointment(
        id: 'long1',
        title: 'Planning; part 1, part 2\nwith a second line '
            'and a title long enough that the SUMMARY property must be '
            'folded across several physical lines per RFC 5545 §3.1',
        start: DateTime.utc(2026, 7, 25, 9),
        end: DateTime.utc(2026, 7, 25, 10),
        description: r'Back\slash and, commas; semicolons',
      );
      final ics = icalCodec
          .encode([WebworkICalEvent(appointment: tricky, sectionId: idCal)]);
      // Every physical line respects the 75-octet limit.
      for (final line in ics.split('\r\n')) {
        expect(line.length, lessThanOrEqualTo(75), reason: 'line: "$line"');
      }
      final decoded = icalCodec.decode(ics);
      expect(decoded.single.appointment, tricky);
    });

    test('CAL-4.3: deterministic export; foreign properties are ignored', () {
      final index = WebworkEventIndex.build(
        sections: [calendarSection()],
        collaboration: collaboration(),
      );
      final events = index.toICalEvents();
      expect(icalCodec.encode(events), icalCodec.encode(events));
      // A foreign file with parameters and unknown properties still decodes.
      const foreign = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n'
          'PRODID:-//Other//EN\r\nBEGIN:VEVENT\r\nUID:f1\r\n'
          'DTSTAMP:20260721T000000Z\r\n'
          'DTSTART;VALUE=DATE-TIME:20260726T090000Z\r\n'
          'DTEND:20260726T100000Z\r\nSUMMARY:Fore\r\n ign event\r\n'
          'SEQUENCE:0\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';
      final decoded = icalCodec.decode(foreign);
      expect(decoded.single.appointment.title, 'Foreign event');
      expect(decoded.single.appointment.start,
          DateTime.utc(2026, 7, 26, 9));
      expect(decoded.single.sectionId, isNull);
    });
  });
}
