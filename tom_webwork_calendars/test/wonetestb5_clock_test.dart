/// wonetestb5 — the calendar reads "today" and the reader's frame from the
/// clock it is given, so a fixed clock draws the same grid and the same
/// "when" line on every machine, whatever its date and zone.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idCal = 'b5000000-0000-4000-8000-000000000001';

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

Future<void> pump(WidgetTester t, WebworkSection section, CalendarClock clock)
    async {
  t.view.physicalSize = const Size(1000, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: WebworkCalendarView(
        scope: WebworkRenderScope(
          document: section.document!,
          registry: WebworkContentViewRegistry(),
          resolver: (ref) => ref.sectionId == section.id ? section : null,
        ),
        section: section,
        clock: clock,
      ),
    ),
  ));
  await t.pumpAndSettle();
}

void main() {
  // 23:30Z on 17 March: the 18th at UTC+08:00, still the 17th at UTC.
  final late = CalendarAppointment(
    id: 'late',
    title: 'Late call',
    start: DateTime.utc(2026, 3, 17, 23, 30),
    end: DateTime.utc(2026, 3, 18, 0, 30),
    createdIn: '+08:00',
  );

  testWidgets('WONETESTB5-C1: the grid opens on the clock\'s today, in its '
      'frame — the same day on any machine [1013]', (t) async {
    await pump(
      t,
      sectionWith([late]),
      CalendarClock.fixed(DateTime.utc(2026, 3, 17, 20),
          offset: const Duration(hours: 8)),
    );
    // 20:00Z on the 17th is 04:00 on the 18th at UTC+08:00.
    expect(find.text('March 2026'), findsOneWidget);
    expect(find.text('Late call'), findsOneWidget,
        reason: 'the selected day is the 18th in the clock\'s frame, and the '
            'call is on the 18th there');
  });

  testWidgets('WONETESTB5-C2: the "when" line says the time in the clock\'s '
      'frame, not the device\'s [1013]', (t) async {
    await pump(
      t,
      sectionWith([late]),
      CalendarClock.fixed(DateTime.utc(2026, 3, 18, 1),
          offset: const Duration(hours: 8)),
    );
    expect(find.textContaining('07:30–08:30 local (UTC+08:00)'),
        findsOneWidget);
  });

  testWidgets('WONETESTB5-C3: in a UTC clock the same call is on the 17th '
      '[1013]', (t) async {
    await pump(t, sectionWith([late]),
        CalendarClock.fixed(DateTime.utc(2026, 3, 17, 12)));
    expect(find.text('Late call'), findsOneWidget);
  });

  test('WONETESTB5-C4: CalendarClock.system is the device\'s clock and zone '
      '[1013]', () {
    expect(CalendarClock.system.frame, same(CalendarTimeFrame.device));
    final before = DateTime.now();
    final now = CalendarClock.system.now();
    expect(now.isBefore(before), isFalse);
  });
}
