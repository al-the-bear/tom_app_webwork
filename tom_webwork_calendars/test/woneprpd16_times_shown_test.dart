/// woneprpd16 — what the calendar's screens say about a time.
///
/// The words are settled in `tom_webwork_core`'s test of the same name, on
/// fixed offsets. What is checked here is that the screens use them with the
/// device's frame, and that an appointment made here records where "here" is.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import 'support/frame.dart';

const idCal = '11111111-1111-4111-8111-111111111111';

WebworkSection sectionWith(List<CalendarAppointment> appointments) {
  final document = WebworkDocument(rootId: idCal);
  final section = WebworkSection(
    id: idCal,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
    content:
        const WebworkCalendarCodec().contentFromAppointments(appointments),
  );
  document.attachSection(section);
  return section;
}

Widget host(WebworkSection section) => MaterialApp(
      home: Scaffold(
        body: WebworkCalendarView(
          scope: WebworkRenderScope(
            document: section.document!,
            registry: WebworkContentViewRegistry(),
            resolver: (ref) => ref.sectionId == section.id ? section : null,
          ),
          section: section,
          newAppointmentId: () => 'minted',
          clock: deviceClockOn(day(2026, 7, 22)),
        ),
      ),
    );

void main() {
  testWidgets('WONEPRPD16-V1: the day list says the time in UTC and on the '
      'device, and where it was created when that is a third place',
      (t) async {
    final start = at(2026, 7, 22, 9);
    final deviceOffset = CalendarTimeFrame.device.offsetAt(start);
    // Created somewhere that is neither here nor UTC, whatever "here" is.
    final elsewhere = deviceOffset == const Duration(hours: 5, minutes: 30)
        ? '+08:00'
        : '+05:30';
    final appointment = CalendarAppointment(
      id: 'a1',
      title: 'Review',
      start: start,
      end: at(2026, 7, 22, 10),
      createdIn: elsewhere,
    );
    await t.pumpWidget(host(sectionWith([appointment])));
    await t.pumpAndSettle();

    final expected =
        calendarDescribeTimes(appointment, local: CalendarTimeFrame.device);
    expect(find.text(expected), findsOneWidget);
    expect(expected, contains(' UTC'));
    expect(expected, contains('where created (UTC$elsewhere)'));
    if (deviceOffset != Duration.zero) {
      expect(expected, contains('2026-07-22 09:00–10:00 local'));
    }
  });

  testWidgets('WONEPRPD16-V2: an appointment made here records where here is',
      (t) async {
    final section = sectionWith(const []);
    await t.pumpWidget(host(section));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('calendar-add')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('appointment-times')), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('appointment-save')));
    await t.tap(find.byKey(const ValueKey('appointment-save')));
    await t.pumpAndSettle();

    final stored =
        const WebworkCalendarCodec().appointmentsFromSection(section).single;
    expect(
      stored.createdIn,
      CalendarAppointment.encodeOffset(
          CalendarTimeFrame.device.offsetAt(stored.start)),
    );
    expect(stored.start, at(2026, 7, 22, 9));
  });

  testWidgets('WONEPRPD16-V3: editing keeps where it was created, and the '
      'editor\'s line follows the fields', (t) async {
    CalendarAppointment? saved;
    final initial = CalendarAppointment(
      id: 'a1',
      title: 'Review',
      start: at(2026, 7, 22, 9),
      end: at(2026, 7, 22, 10),
      createdIn: '-03:30',
    );
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: TomAppointmentEditor(
            initial: initial,
            frame: CalendarTimeFrame.device,
            onSubmit: (value) => saved = value,
          ),
        ),
      ),
    ));
    Text line() =>
        t.widget<Text>(find.byKey(const ValueKey('appointment-times')));
    expect(line().data,
        calendarDescribeTimes(initial, local: CalendarTimeFrame.device));

    await t.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('appointment-title')),
        matching: find.byType(EditableText),
      ),
      'Review, moved',
    );
    await t.tap(find.byKey(const ValueKey('appointment-allday')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('appointment-times')), findsNothing,
        reason: 'an all-day appointment is a date and has no frame');

    await t.ensureVisible(find.byKey(const ValueKey('appointment-save')));
    await t.tap(find.byKey(const ValueKey('appointment-save')));
    await t.pumpAndSettle();
    expect(saved!.createdIn, '-03:30');
  });
}
