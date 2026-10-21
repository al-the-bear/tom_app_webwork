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

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:tom_core_query/tom_core_query.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/frame.dart';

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
            // D9 §2.2 fixes the timed form at second precision — there is no
            // no-seconds shorthand, so that the §2.3 byte-identical
            // round-trip has exactly one input form.
            'start': wire(2026, 7, 22, 9),
            'end': wire(2026, 7, 22, 10),
          },
          {
            'id': 'a2',
            'title': 'Offsite',
            'start': wire(2026, 7, 23, 8),
            'end': wire(2026, 7, 24, 17),
            'location': 'Berlin',
          },
        ],
      },
    );

/// A weekly series whose second occurrence is cancelled (D9 §4.1 + §4.2).
WebworkSection recurringSection() => WebworkSection(
      id: idCal,
      headline: 'Team calendar',
      type: WebworkSectionType.calendar,
      content: {
        'appointments': [
          {
            'id': 'r1',
            'title': 'Weekly sync',
            'start': wire(2026, 7, 22, 9),
            'end': wire(2026, 7, 22, 10),
            'recurrence': 'FREQ=WEEKLY;COUNT=4',
            'exceptions': [wire(2026, 7, 29, 9)],
          },
        ],
      },
    );

WebworkSection allDaySection() => WebworkSection(
      id: idCal,
      headline: 'Team calendar',
      type: WebworkSectionType.calendar,
      content: {
        'appointments': [
          {
            'id': 'd1',
            'title': 'Company holiday',
            'start': '2026-07-22',
            'end': '2026-07-22',
            'allDay': true,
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
          {'id': 't1', 'title': 'Draft spec', 'status': 'not-started'},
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
  collab.bucketFor(idTodo).appointments.add(CalendarAppointment(
        id: 'c1',
        title: 'Launch review meeting',
        start: at(2026, 7, 22, 14),
        end: at(2026, 7, 22, 15),
      ));
  return collab;
}

/// The §6.1 sidecar as the calendar actually receives it: a loaded
/// [WebworkAnnotationStore], not a bare [WebworkCollaboration].
///
/// The index takes the D11 §3 interface so that a GitHub-Issues-backed folder
/// aggregates exactly like a sidecar one and the calendar never learns which is
/// in play; this fixture goes through the real sidecar store for the same
/// reason, rather than through a stand-in that would only prove the shape.
Future<WebworkAnnotationStore> annotationStore() async {
  final medium = TomMemoryBundleMedium();
  await medium.writeString(
    WebworkCollaborationFiles.yaml,
    const WebworkCollaborationCodec().encode(collaboration()),
  );
  final store = WebworkSidecarAnnotationStore(
    medium: medium,
    scope: WebworkAnnotationScope('memory:swb4'),
  );
  await store.load();
  return store;
}

WebworkSection? resolve(WebworkRef ref) => switch (ref.sectionId) {
      idCal => calendarSection(),
      idTodo => todoSection(),
      idText => textSection(),
      _ => null,
    };

Widget host(WebworkSection section,
    {WebworkAnnotationStore? annotations,
    void Function(WebworkSection, TomIndexEntry<CalendarAppointment>)? onOpenSection,
    DateTime? focusedDay}) {
  return MaterialApp(
    home: Scaffold(
      body: WebworkCalendarView(
        section: section,
        annotations: annotations,
        readOnly: true,
        scope: testScope(resolve),
        onOpenSection: onOpenSection,
        clock: deviceClockOn(focusedDay ?? day(2026, 7, 22)),
      ),
    ),
  );
}

/// The day-list row key for one *occurrence* — a recurring series can put
/// two rows on one day, so a row is named by (appointment, start).
Finder row(String appointmentId, DateTime occurrenceStart) =>
    find.byKey(webworkCalendarEventKey(appointmentId, occurrenceStart));

final a1Start = at(2026, 7, 22, 9);
final a2Start = at(2026, 7, 23, 8);
final c1Start = at(2026, 7, 22, 14);

void main() {
  const calendarCodec = WebworkCalendarCodec();
  const collabCodec = WebworkCollaborationCodec();
  const icalCodec = WebworkICalendarCodec();

  group('CAL-1 appointment model + §5.3 body', () {
    test('CAL-1.1: §5.3 calendar body parses at the §2.2 field forms', () {
      final appointments =
          calendarCodec.appointmentsFromSection(calendarSection());
      expect(appointments, hasLength(2));
      expect(appointments[0].id, 'a1');
      expect(appointments[0].start, at(2026, 7, 22, 9));
      expect(appointments[0].end, at(2026, 7, 22, 10));
      expect(appointments[1].location, 'Berlin');
    });

    test('CAL-1.2: body round-trip is lossless and deterministic', () {
      final appointments =
          calendarCodec.appointmentsFromSection(calendarSection());
      final content = calendarCodec.contentFromAppointments(appointments);
      final reparsed = calendarCodec.appointmentsFromContent(content);
      expect(reparsed, appointments);
      // Deterministic: encode → YAML → re-encode is byte-identical.
      final yaml1 = tomEmitYamlDocument(content);
      final yaml2 = tomEmitYamlDocument(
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
      expect(decoded.sections[idTodo]?.appointments,
          collab.sections[idTodo]?.appointments);
      expect(collabCodec.encode(decoded), encoded);
    });

    test('CAL-1.5: appointments canonicalize to UTC second precision', () {
      final a = CalendarAppointment(
        id: 'x',
        title: 'x',
        start: DateTime.parse('2026-07-22T11:00:00.123+02:00'),
        end: DateTime.parse('2026-07-22T12:00:00.456+02:00'),
      );
      // An instant and its wire form: nothing here is a day, so nothing here
      // has a frame.
      expect(a.start, DateTime.utc(2026, 7, 22, 9));
      expect(CalendarAppointment.encodeTime(a.end), '2026-07-22T10:00:00Z');
    });

    test('CAL-1.6: the §2.2 wire form is the canonical string, literally',
        () {
      // The day-grouping tests derive their fixtures from the device's clock,
      // so they cannot say what the bytes are. This one does, and touches no
      // day: literal in, literal out.
      const body = {
        'appointments': [
          // In the order the codec writes: by start, then id.
          {
            'id': 'w2',
            'title': 'All day',
            'start': '2026-07-22',
            'end': '2026-07-23',
            'allDay': true,
          },
          {
            'id': 'w1',
            'title': 'Timed',
            'start': '2026-07-22T09:00:00Z',
            'end': '2026-07-22T10:00:00Z',
            'recurrence': 'FREQ=WEEKLY;COUNT=4',
            'exceptions': ['2026-07-29T09:00:00Z'],
          },
        ],
      };
      final parsed = calendarCodec.appointmentsFromContent(body);
      expect(parsed.last.start, DateTime.utc(2026, 7, 22, 9));
      expect(parsed.last.exceptions, [DateTime.utc(2026, 7, 29, 9)]);
      expect(parsed.first.end, DateTime.utc(2026, 7, 23));
      expect(calendarCodec.contentFromAppointments(parsed), body);
    });

    test('CAL-1.7: a fixture in the suite\'s frame is still in canonical form',
        () {
      for (final a in (calendarSection().content['appointments']! as List)) {
        expect((a as Map)['start'], matches(canonicalTimestamp));
        expect(a['end'], matches(canonicalTimestamp));
      }
    });
  });

  group('CAL-2 calendar rendering + navigation', () {
    testWidgets('CAL-2.1: §5.3 appointments render as events on the calendar',
        (tester) async {
      final index =
          WebworkEventIndex.build(sections: [calendarSection()]);
      await tester.pumpWidget(host(calendarSection()));
      // The focused/selected day (2026-07-22) lists its section events.
      expect(row('a1', a1Start), findsOneWidget);
      expect(find.text('Review'), findsOneWidget);
      // Multi-day appointment spans onto the 22nd? No — a2 starts on the
      // 23rd; it must NOT be listed on the 22nd…
      expect(row('a2', a2Start), findsNothing);
      // …but occurs on every day it spans (23rd and 24th).
      expect(index.eventsOnDayIn(day(2026, 7, 23), CalendarTimeFrame.device).map((e) => e.payload.id),
          contains('a2'));
      expect(index.eventsOnDayIn(day(2026, 7, 24), CalendarTimeFrame.device).map((e) => e.payload.id),
          contains('a2'));
    });

    testWidgets(
        'CAL-2.2: §6.1 collaboration appointments surface on the same calendar',
        (tester) async {
      final store = await annotationStore();
      final index = WebworkEventIndex.build(
        sections: [calendarSection()],
        annotations: store,
      );
      await tester.pumpWidget(host(calendarSection(), annotations: store));
      // Section event and sidecar event appear side by side on the same day.
      expect(row('a1', a1Start), findsOneWidget);
      expect(row('c1', c1Start), findsOneWidget);
      final collabEvents = index
          .eventsOnDayIn(day(2026, 7, 22), CalendarTimeFrame.device)
          .where((e) => e.origin == WebworkIndexSource.collaboration);
      // The sidecar appointment is keyed by (anchored on) the todo section.
      expect(collabEvents.single.ownerId, idTodo);
    });

    testWidgets('CAL-2.3: month / two-week / week format navigation',
        (tester) async {
      await tester.pumpWidget(host(calendarSection()));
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
      await tester.pumpWidget(host(calendarSection()));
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
      expect(row('a2', a2Start), findsOneWidget);
      expect(row('a1', a1Start), findsNothing);
    });

    testWidgets(
        'CAL-2.5: a recurring series paints THAT day\'s occurrence (D9 §4.2)',
        (tester) async {
      final index = WebworkEventIndex.build(sections: [recurringSection()]);
      // Week 1: the series start itself.
      expect(index.eventsOnDayIn(day(2026, 7, 22), CalendarTimeFrame.device).single.payload.start,
          at(2026, 7, 22, 9));
      // Week 3: the occurrence carries its own start/end, not the series'.
      final third =
          index.eventsOnDayIn(day(2026, 8, 5), CalendarTimeFrame.device).single.payload;
      expect(third.start, at(2026, 8, 5, 9));
      expect(third.end, at(2026, 8, 5, 10));
      expect(third.id, 'r1', reason: 'occurrences keep the series identity');
      // Week 2 is an EXDATE — the series does not occur at all.
      expect(index.eventsOnDayIn(day(2026, 7, 29), CalendarTimeFrame.device), isEmpty);

      // And the day list shows the occurrence, keyed by its own start.
      await tester.pumpWidget(host(recurringSection(), focusedDay: day(2026, 8, 5)));
      expect(row('r1', at(2026, 8, 5, 9)), findsOneWidget);
      expect(row('r1', at(2026, 7, 22, 9)), findsNothing);
    });

    testWidgets('CAL-2.6: an all-day event reads as a date, not a timestamp',
        (tester) async {
      await tester.pumpWidget(host(allDaySection(), focusedDay: day(2026, 7, 22)));
      expect(find.text('2026-07-22 (all day)'), findsOneWidget);
      expect(find.textContaining('T00:00:00Z'), findsNothing);
    });
  });

  group('CAL-3 selecting an event opens the section (overlay pattern)', () {
    testWidgets('CAL-3.1: section event opens its calendar section',
        (tester) async {
      final opened = <(WebworkSection, TomIndexEntry<CalendarAppointment>)>[];
      await tester.pumpWidget(
          host(calendarSection(), onOpenSection: (s, e) => opened.add((s, e))));

      await tester.tap(row('a1', a1Start));
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      expect(opened.single.$1.id, idCal);
      expect(opened.single.$2.payload.id, 'a1');
      // The overlay renders the section over the calendar…
      expect(find.byKey(const ValueKey('overlay-a1')), findsOneWidget);
      expect(find.text('Team calendar'), findsOneWidget);
      // …and closing returns to the calendar.
      await tester.tap(find.byKey(const ValueKey('overlay-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overlay-a1')), findsNothing);
      expect(row('a1', a1Start), findsOneWidget);
    });

    testWidgets(
        'CAL-3.2: collaboration event opens the section it is anchored on',
        (tester) async {
      final opened = <WebworkSection>[];
      final store = await annotationStore();
      await tester.pumpWidget(host(calendarSection(),
          annotations: store, onOpenSection: (s, _) => opened.add(s)));

      await tester.tap(row('c1', c1Start));
      await tester.pumpAndSettle();

      // The anchored (todo) section opens, rendered by Webwork's renderer.
      expect(opened.single.id, idTodo);
      expect(find.byKey(const ValueKey('overlay-c1')), findsOneWidget);
      expect(find.text('Launch tasks'), findsOneWidget);
      expect(find.textContaining('Draft spec'), findsOneWidget);
    });
  });

  group('CAL-4 iCalendar (RFC 5545) export round-trip', () {
    test('CAL-4.1: export → import preserves appointments and anchors',
        () async {
      final index = WebworkEventIndex.build(
        sections: [calendarSection()],
        annotations: await annotationStore(),
      );
      final events = index.toICalEvents();
      final ics = icalCodec.encode(events: events);
      expect(ics, startsWith('BEGIN:VCALENDAR\r\n'));
      final decoded = icalCodec.decode(ics);
      expect(decoded.events, events);
      expect(decoded.warnings, isEmpty);
      // The section anchors survive the round-trip.
      expect(decoded.events.map((e) => e.anchor),
          containsAll([idCal, idTodo]));
    });

    test('CAL-4.2: TEXT escaping and 75-octet line folding round-trip', () {
      final tricky = CalendarAppointment(
        id: 'long1',
        title: 'Planning; part 1, part 2\nwith a second line '
            'and a title long enough that the SUMMARY property must be '
            'folded across several physical lines per RFC 5545 §3.1',
        start: at(2026, 7, 25, 9),
        end: at(2026, 7, 25, 10),
        description: r'Back\slash and, commas; semicolons',
      );
      final ics = icalCodec.encode(
          events: [ICalendarEvent(appointment: tricky, anchor: idCal)]);
      // Every physical line respects the 75-octet limit.
      for (final line in ics.split('\r\n')) {
        expect(line.length, lessThanOrEqualTo(75), reason: 'line: "$line"');
      }
      final decoded = icalCodec.decode(ics);
      expect(decoded.events.single.appointment, tricky);
    });

    test('CAL-4.3: deterministic export; foreign properties are REPORTED',
        () async {
      final index = WebworkEventIndex.build(
        sections: [calendarSection()],
        annotations: await annotationStore(),
      );
      final events = index.toICalEvents();
      expect(icalCodec.encode(events: events), icalCodec.encode(events: events));
      // A foreign file with parameters and unknown properties still decodes.
      const foreign = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n'
          'PRODID:-//Other//EN\r\nBEGIN:VEVENT\r\nUID:f1\r\n'
          'DTSTAMP:20260721T000000Z\r\n'
          'DTSTART;VALUE=DATE-TIME:20260726T090000Z\r\n'
          'DTEND:20260726T100000Z\r\nSUMMARY:Fore\r\n ign event\r\n'
          'SEQUENCE:0\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';
      final decoded = icalCodec.decode(foreign);
      expect(decoded.events.single.appointment.title, 'Foreign event');
      expect(decoded.events.single.appointment.start,
          DateTime.utc(2026, 7, 26, 9));
      expect(decoded.events.single.anchor, isNull);
      // D9 §6.2: unmapped material is never silently discarded.
      expect(
          decoded.warnings.where((w) =>
              w.kind == ICalendarWarningKind.droppedProperty &&
              w.message.contains('SEQUENCE')),
          hasLength(1));
    });
  });
}

/// A scope whose registry carries a stub body for the one type these tests
/// embed.
///
/// Stubs rather than the real editors: seam ARC5-CT forbids one content-type
/// package depending on another, so this package cannot reach the D6 text body
/// or the C3 checklist even in a test. What the overlay owes is that it draws
/// the section **through the one registry**; what the body looks like is the
/// composition root's answer, asserted where the root is.
WebworkRenderScope testScope(WebworkSectionResolver resolver) =>
    WebworkRenderScope(
      document: WebworkDocument(rootId: 'host'),
      registry: WebworkContentViewRegistry()
        ..register(
          WebworkSectionType.todo,
          (context, data) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in const WebworkTodoCodec()
                  .listFromContent(data.section.content)
                  .items)
                Text(item.title),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body: ${data.section.type.name} @${data.depth}]'),
      resolver: resolver,
    );
