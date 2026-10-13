/// woneprpc11 — the D9 §3.2 timezone boundary, in the two fields that are it.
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

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/frame.dart';

/// Whether this process can tell the two frames apart at all.
final bool _shifted = DateTime.now().timeZoneOffset != Duration.zero;

/// `testWidgets` takes a `bool?` rather than the `test` package's reason
/// string, so the reason lives here: these two cases compare the local frame
/// against the UTC one, and under UTC there is nothing to compare.
final bool _skipInUtc = !_shifted;

DateTime? emitted;

Widget dateHost(DateTime value, {bool local = true}) => MaterialApp(
      home: Scaffold(
        body: WebworkDateField(
          label: 'Starts',
          value: value,
          frame: local ? WebworkTimeFrame.device : WebworkTimeFrame.utc,
          onChanged: (v) => emitted = v,
        ),
      ),
    );

Widget timeHost(DateTime value) => MaterialApp(
      home: Scaffold(
        body: WebworkTimeField(
          label: 'Time',
          value: value,
          frame: WebworkTimeFrame.device,
          onChanged: (v) => emitted = v,
        ),
      ),
    );

String textOf(WidgetTester tester) =>
    tester.widget<TextFormField>(find.byType(TextFormField)).controller!.text;

void main() {
  setUp(() => emitted = null);

  group('WONEPRPC11 — the time field is the boundary', () {
    testWidgets('WONEPRPC11-9: a stored instant renders as its LOCAL time',
        (t) async {
      // 09:00 local, whatever that is in UTC here.
      final stored = DateTime(2026, 7, 22, 9).toUtc();
      await t.pumpWidget(timeHost(stored));

      expect(textOf(t), '09:00:00',
          reason: 'the user reads the hour they would have typed');
    });

    testWidgets('WONEPRPC11-10: and it is NOT the UTC wall clock', (t) async {
      final stored = DateTime(2026, 7, 22, 9).toUtc();
      await t.pumpWidget(timeHost(stored));

      final utcHour = stored.toUtc().hour.toString().padLeft(2, '0');
      expect(textOf(t), isNot('$utcHour:00:00'),
          reason: 'this is the whole defect: the field used to show the UTC '
              'wall clock, so a 17:00 meeting read as 09:00');
    }, skip: _skipInUtc);

    testWidgets('WONEPRPC11-11: typing a local time emits the matching UTC '
        'instant', (t) async {
      await t.pumpWidget(timeHost(DateTime(2026, 7, 22, 9).toUtc()));

      await t.enterText(find.byType(TextFormField), '17:30:00');
      await t.pump();

      expect(emitted, DateTime(2026, 7, 22, 17, 30).toUtc(),
          reason: 'the user types where they are; the document stores UTC');
      expect(emitted!.isUtc, isTrue,
          reason: 'the model is UTC-only and the field is what keeps it so');
    });

    testWidgets('WONEPRPC11-12: a typed time near midnight moves the stored '
        'DATE, not just the hour', (t) async {
      // The case a per-field conversion gets wrong: composing a typed local
      // time onto the *UTC* date keeps the instant on the wrong day.
      await t.pumpWidget(timeHost(DateTime(2026, 7, 22, 12).toUtc()));

      await t.enterText(find.byType(TextFormField), '23:30:00');
      await t.pump();

      expect(emitted, DateTime(2026, 7, 22, 23, 30).toUtc());
      expect(emitted!.toLocal().day, 22,
          reason: 'still the 22nd where the user is, whatever the UTC date is');
    });

    testWidgets('WONEPRPC11-13: the round trip is the identity', (t) async {
      await t.pumpWidget(timeHost(DateTime(2026, 7, 22, 9).toUtc()));
      await t.enterText(find.byType(TextFormField), '17:30:00');
      await t.pump();

      await t.pumpWidget(timeHost(emitted!));
      await t.pumpAndSettle();

      expect(textOf(t), '17:30:00',
          reason: 'reopening shows what was typed — the property the UTC-only '
              'field silently broke');
    });
  });

  group('WONEPRPC11 — the day list groups by the LOCAL day', () {
    const idCal = 'c0000000-0000-4000-8000-000000000001';

    WebworkSection sectionWith(List<WebworkAppointment> appointments) {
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
        WebworkAppointment(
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
        WebworkAppointment(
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
        WebworkAppointment(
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

      // The key is on the `WebworkDateField`, so the text field is its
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

  group('WONEPRPC11 — the date field, and the §3.3 exemption', () {
    testWidgets('WONEPRPC11-14: a timed value renders its LOCAL date',
        (t) async {
      // 23:00 local on the 22nd: in an eastern zone the stored UTC date is the
      // 22nd, in a western one the 23rd — and the field shows the 22nd in both.
      await t.pumpWidget(dateHost(DateTime(2026, 7, 22, 23).toUtc()));

      expect(textOf(t), '2026-07-22');
    });

    testWidgets('WONEPRPC11-15: typing a date keeps the LOCAL time of day',
        (t) async {
      await t.pumpWidget(dateHost(DateTime(2026, 7, 22, 9).toUtc()));

      await t.enterText(find.byType(TextFormField), '2026-08-03');
      await t.pump();

      expect(emitted, DateTime(2026, 8, 3, 9).toUtc(),
          reason: '"change the date, keep the time" means the time the user '
              'can see — composing a local date onto a UTC hour would shift '
              'the event by the offset on every date edit');
    });

    testWidgets('WONEPRPC11-16: an ALL-DAY date does not move (§3.3)',
        (t) async {
      // Timezone-free. The stored value is a date-only UTC midnight, and
      // converting it through local time moves the day at either end of the
      // world — which is the one conversion §3.3 forbids.
      await t.pumpWidget(
          dateHost(DateTime.utc(2026, 7, 22), local: false));

      expect(textOf(t), '2026-07-22');
    });

    testWidgets('WONEPRPC11-17: and editing an all-day date emits a date-only '
        'UTC instant', (t) async {
      await t.pumpWidget(
          dateHost(DateTime.utc(2026, 7, 22), local: false));

      await t.enterText(find.byType(TextFormField), '2026-08-03');
      await t.pump();

      expect(emitted, DateTime.utc(2026, 8, 3),
          reason: 'no offset is applied in either direction');
      expect(emitted!.hour, 0);
    });

    testWidgets('WONEPRPC11-18: the two modes genuinely differ on the same '
        'instant', (t) async {
      // The guard that makes `local` load-bearing rather than decorative: one
      // stored value, two frames, two dates.
      //
      // The instant is chosen on the side the running zone shifts *toward*.
      // A single literal cannot do it: 23:00Z is already tomorrow east of UTC
      // and still today west of it, so a fixed choice tests nothing in half
      // the world — which is the same one-frame assumption this todo is about,
      // made in a test instead of in a widget.
      final eastward = DateTime.now().timeZoneOffset > Duration.zero;
      final instant = eastward
          ? DateTime.utc(2026, 7, 22, 23)
          : DateTime.utc(2026, 7, 22, 1);
      await t.pumpWidget(dateHost(instant, local: false));
      final asStored = textOf(t);

      await t.pumpWidget(dateHost(instant));
      await t.pumpAndSettle();
      final asLocal = textOf(t);

      expect(asStored, '2026-07-22');
      expect(asLocal, isNot(asStored),
          reason: 'an instant an hour from a UTC day boundary lands on the '
              'other calendar day wherever the clock is shifted');
    }, skip: _skipInUtc);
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
