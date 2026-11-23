/// woneprpc11 — the D9 §3.2 timezone boundary in the calendar view: the day
/// list groups by the local day. The two fields that convert are
/// `tom_calendar_ui`'s and tested there.
///
/// §3 makes UTC the *canonical storage* form and local the *display* form:
/// "the editor converts to the device's local timezone for rendering and
/// converts user input back to UTC on save". Before this, both fields worked
/// entirely in UTC — a user in UTC+8 who typed 17:00 stored 17:00Z and the
/// event landed eight hours from the meeting. It is a data-entry defect, not a
/// rendering one.
///
/// Every assertion is **relative to the running zone**. Asserting in UTC
/// literals is the blind spot §3.2 exists to name, and the suite that had it
/// could not see the defect. The suite is additionally run under `TZ=UTC`,
/// `TZ=Asia/Tokyo` and `TZ=Pacific/Honolulu`; under UTC the two frames coincide
/// so the assertions stop discriminating, and the tests that need a shift to
/// mean anything say so and skip.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/frame.dart';

void main() {
  group('WONEPRPC11 — the day list groups by the LOCAL day', () {
    const idCal = 'c0000000-0000-4000-8000-000000000001';

    WebworkSection sectionWith(List<CalendarAppointment> appointments) {
      final document = WebworkDocument(rootId: idCal);
      final section = WebworkSection(
        id: idCal,
        headline: 'Team calendar',
        type: WebworkSectionType.calendar,
      );
      document.attachSection(section);
      const WebworkCalendarCodec()
          .storeAppointmentsInSection(section, appointments);
      return section;
    }

    // Keyed on the focused day: `initialFocusedDay` is read in `initState`, so
    // re-pumping the same widget type would keep the previous selection and
    // the second half of each case would assert against the first day again.
    Widget calendarHost(WebworkSection section, DateTime focused) => MaterialApp(
          home: Scaffold(
            body: WebworkCalendarView(
              key: ValueKey(focused),
              scope: testScope((ref) => ref.sectionId == section.id ? section : null),
              section: section,
              clock: deviceClockOn(focused),
            ),
          ),
        );

    testWidgets('WONEPRPC11-19: a 23:00-local event is listed under the day it '
        'was typed on', (t) async {
      final section = sectionWith([
        CalendarAppointment(
          id: 'late',
          title: 'Late review',
          start: DateTime(2026, 7, 22, 23).toUtc(),
          end: DateTime(2026, 7, 22, 23, 30).toUtc(),
        ),
      ]);

      await t.pumpWidget(calendarHost(section, DateTime(2026, 7, 22)));
      await t.pumpAndSettle();
      expect(find.text('Late review'), findsOneWidget);

      await t.pumpWidget(calendarHost(section, DateTime(2026, 7, 23)));
      await t.pumpAndSettle();
      expect(find.text('Late review'), findsNothing,
          reason: 'a month cell asking the UTC question paints its marker one '
              'square to the left');
    });

    testWidgets('WONEPRPC11-20: an all-day event is listed under its STORED '
        'date', (t) async {
      final section = sectionWith([
        CalendarAppointment(
          id: 'holiday',
          title: 'Company holiday',
          allDay: true,
          start: DateTime.utc(2026, 7, 22),
          end: DateTime.utc(2026, 7, 22),
        ),
      ]);

      await t.pumpWidget(calendarHost(section, DateTime(2026, 7, 22)));
      await t.pumpAndSettle();
      expect(find.text('Company holiday'), findsOneWidget);

      for (final day in [DateTime(2026, 7, 21), DateTime(2026, 7, 23)]) {
        await t.pumpWidget(calendarHost(section, day));
        await t.pumpAndSettle();
        expect(find.text('Company holiday'), findsNothing,
            reason: '§3.3: timezone-free, so it does not move a day at either '
                'end of the world');
      }
    });

    testWidgets('WONEPRPC11-20a: the EDITOR does not shift an all-day date '
        'either', (t) async {
      // WONEPRPC11-16 tests the field with `local: false` handed to it; this
      // tests that the editor is the thing that hands it, which is the wiring
      // a plausible change drops.
      //
      // **Only a negative-offset zone can see this fail.** UTC midnight plus a
      // positive offset is the same calendar day, so east of UTC the wrong
      // wiring produces the right date. The suite is run under
      // `TZ=Pacific/Honolulu` for exactly this case; the assertion is written
      // to hold everywhere so it is honest rather than vacuous.
      final section = sectionWith([
        CalendarAppointment(
          id: 'holiday',
          title: 'Company holiday',
          allDay: true,
          start: DateTime.utc(2026, 7, 22),
          end: DateTime.utc(2026, 7, 22),
        ),
      ]);
      await t.pumpWidget(calendarHost(section, DateTime(2026, 7, 22)));
      await t.pumpAndSettle();

      await t.tap(find.byKey(
          ValueKey('occurrence-menu-'
              '${webworkCalendarEventKey('holiday', DateTime.utc(2026, 7, 22)).value}')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('occurrence-edit-series')));
      await t.pumpAndSettle();

      // The key is on the `TomDateField`, so the text field is its
      // descendant rather than the keyed widget itself.
      final dateField = find.descendant(
        of: find.byKey(const ValueKey('appointment-start-date')),
        matching: find.byType(TextFormField),
      );
      expect(dateField, findsOneWidget);
      expect(
        t.widget<TextFormField>(dateField).controller!.text,
        '2026-07-22',
        reason: '§3.3: the stored date, shown as stored — a date-only instant '
            'put through an offset moves the day itself',
      );
    });

    testWidgets('WONEPRPC11-21: "tap an empty day" defaults to 09:00 LOCAL',
        (t) async {
      final section = sectionWith(const []);
      await t.pumpWidget(calendarHost(section, DateTime(2026, 7, 22)));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('calendar-add')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('appointment-save')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('appointment-save')));
      await t.pumpAndSettle();

      final created = const WebworkCalendarCodec()
          .appointmentsFromSection(section)
          .single;
      expect(created.start, DateTime(2026, 7, 22, 9).toUtc(),
          reason: 'D9 §7 means 09:00 where the user is, not 09:00Z');
      expect(created.start.toLocal().hour, 9);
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
                Text(item.headline),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body: ${data.section.type.name} @${data.depth}]'),
      resolver: resolver,
    );
