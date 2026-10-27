/// woneqr47 — D9 correctness, calendar-editor half.
///
///  (2) §4.3 — a rule outside the §4.1 subset is never rewritten by the
///      repeat control, and the day list and the grid show the
///      custom-recurrence badge.
///  (5) §2.2 — an appointment the editor creates gets a UUID.
///  (6) §7 — tapping an empty day creates an appointment on it; tapping a
///      standalone event opens the appointment editor; tapping an occurrence
///      opens the four-action menu.
///
/// The model halves are in `tom_webwork_core`'s
/// `woneqr47_d9_recurrence_and_import_test.dart`.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/frame.dart';

const idCal = '11111111-4747-4111-8111-111111111111';
const mintedId = '99999999-4747-4999-8999-999999999999';

final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

/// The rules woneqr47 (1) refuses — each must take the §4.3 path in the
/// editor too.
const refusedRules = [
  'FREQ=DAILY;COUNT=3;UNTIL=20261231T000000Z',
  'FREQ=WEEKLY;BYDAY=MO;BYDAY=TU',
  'FREQ=DAILY;UNTIL=20261231T090000',
  'FREQ=MONTHLY;BYDAY=1MO,3MO',
  'FREQ=MONTHLY;BYMONTHDAY=1,15',
  'FREQ=MONTHLY;BYDAY=2TU;BYMONTHDAY=15',
  'FREQ=MONTHLY;BYDAY=TU',
  'FREQ=YEARLY;BYDAY=1MO',
  'FREQ=YEARLY;BYMONTHDAY=4',
  'FREQ=WEEKLY;BYMONTHDAY=3',
];

WebworkSection sectionWith(List<Map<String, Object?>> appointments) {
  final document = WebworkDocument(rootId: idCal);
  final section = WebworkSection(
    id: idCal,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
    content: {'appointments': appointments},
  );
  document.attachSection(section);
  return section;
}

/// One standalone event on the 22nd and one weekly series from the 22nd.
WebworkSection mixedSection() => sectionWith([
      {
        'id': 'solo',
        'title': 'Review',
        'start': wire(2026, 7, 22, 14),
        'end': wire(2026, 7, 22, 15),
      },
      {
        'id': 'weekly',
        'title': 'Weekly sync',
        'start': wire(2026, 7, 22, 9),
        'end': wire(2026, 7, 22, 10),
        'recurrence': 'FREQ=WEEKLY;COUNT=4',
      },
    ]);

WebworkSection customSection(String rule) => sectionWith([
      {
        'id': 'x1',
        'title': 'Board meeting',
        'start': wire(2026, 7, 14, 9),
        'end': wire(2026, 7, 14, 11),
        'recurrence': rule,
      },
    ]);

const _codec = WebworkCalendarCodec();

CalendarAppointment storedById(WebworkSection section, String id) =>
    _codec.appointmentsFromSection(section).firstWhere((a) => a.id == id);

WebworkRenderScope testScope(WebworkSection section) => WebworkRenderScope(
      document: WebworkDocument(rootId: 'host'),
      registry: WebworkContentViewRegistry(),
      resolver: (ref) => ref.sectionId == section.id ? section : null,
    );

Widget host(
  WebworkSection section, {
  DateTime? focusedDay,
  bool readOnly = false,
  bool pinIds = true,
}) =>
    MaterialApp(
      home: Scaffold(
        body: WebworkCalendarView(
          scope: testScope(section),
          section: section,
          readOnly: readOnly,
          newAppointmentId: pinIds ? () => mintedId : null,
          clock: deviceClockOn(focusedDay ?? day(2026, 7, 22)),
        ),
      ),
    );

Future<void> pump(WidgetTester tester, Widget widget) async {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(widget);
  await tester.pumpAndSettle();
}

Finder row(String appointmentId, DateTime start) =>
    find.byKey(webworkCalendarEventKey(appointmentId, start));

/// The grid square of a date.
Finder square(int year, int month, int day) =>
    find.byKey(ValueKey('CellContent-$year-$month-$day'));

Future<void> tapIn(WidgetTester tester, String key) async {
  await tester.pumpAndSettle();
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  group('WONEQR47-2 a refused rule degrades in the editor (§4.3)', () {
    for (final (index, rule) in refusedRules.indexed) {
      testWidgets(
          'WONEQR47-2a.$index: "$rule" is badged and survives an edit verbatim',
          (tester) async {
        final section = customSection(rule);
        await pump(tester, host(section, focusedDay: day(2026, 7, 14)));
        final key = webworkCalendarEventKey('x1', at(2026, 7, 14, 9)).value;

        expect(find.byKey(ValueKey('custom-recurrence-$key')), findsOneWidget,
            reason: 'the day list shows the badge');
        expect(find.byKey(ValueKey('grid-custom-recurrence-$key')),
            findsOneWidget,
            reason: 'the grid shows the badge');

        // Tapping an occurrence opens the menu; edit the series from it.
        await tester.tap(row('x1', at(2026, 7, 14, 9)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('occurrence-edit-series')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('recurrence-custom')), findsOneWidget);
        expect(find.byKey(const ValueKey('recurrence-freq')), findsNothing,
            reason: 'no control is offered that could re-emit the rule');
        await tester.enterText(
            find.byKey(const ValueKey('appointment-title')), 'Renamed');
        await tapIn(tester, 'appointment-save');

        final after = storedById(section, 'x1');
        expect(after.title, 'Renamed');
        expect(after.recurrence, rule, reason: 'byte-identical, not rewritten');
      });
    }

    testWidgets('WONEQR47-2b: a rule inside the subset shows no badge',
        (tester) async {
      await pump(tester, host(mixedSection()));
      expect(
        find.byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.contains('custom-recurrence')),
        findsNothing,
      );
    });
  });

  group('WONEQR47-6 the §7 taps', () {
    testWidgets('WONEQR47-6a: tapping an empty day creates an appointment on '
        'it', (tester) async {
      final section = mixedSection();
      await pump(tester, host(section));

      await tester.tap(square(2026, 7, 23));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appointment-dialog')), findsOneWidget);
      await tester.enterText(
          find.byKey(const ValueKey('appointment-title')), 'Planning');
      await tapIn(tester, 'appointment-save');

      final created = storedById(section, mintedId);
      expect(created.title, 'Planning');
      expect(created.start, at(2026, 7, 23, 9),
          reason: 'on the tapped day, at 09:00 where the user is');
      expect(created.end, at(2026, 7, 23, 10));
    });

    testWidgets('WONEQR47-6b: tapping a day with events only selects it',
        (tester) async {
      final section = mixedSection();
      await pump(tester, host(section, focusedDay: day(2026, 7, 23)));

      await tester.tap(square(2026, 7, 22));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appointment-dialog')), findsNothing);
      expect(find.text('Review'), findsOneWidget,
          reason: 'the day list now shows the tapped day');
      expect(_codec.appointmentsFromSection(section), hasLength(2));
    });

    testWidgets('WONEQR47-6c: tapping an empty day of a read-only view creates '
        'nothing', (tester) async {
      final section = mixedSection();
      await pump(tester, host(section, readOnly: true));
      await tester.tap(square(2026, 7, 23));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appointment-dialog')), findsNothing);
    });

    testWidgets('WONEQR47-6d: tapping a standalone event opens the appointment '
        'editor', (tester) async {
      final section = mixedSection();
      await pump(tester, host(section));

      await tester.tap(row('solo', at(2026, 7, 22, 14)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appointment-dialog')), findsOneWidget);
      expect(find.byKey(const ValueKey('occurrence-edit-one')), findsNothing,
          reason: 'a standalone event has no occurrence to choose');
      expect(
        tester
            .widget<TextFormField>(
                find.byKey(const ValueKey('appointment-title')))
            .controller!
            .text,
        'Review',
      );
      await tester.enterText(
          find.byKey(const ValueKey('appointment-title')), 'Design review');
      await tapIn(tester, 'appointment-save');
      expect(storedById(section, 'solo').title, 'Design review');
    });

    testWidgets('WONEQR47-6e: tapping an occurrence opens the four-action menu',
        (tester) async {
      final section = mixedSection();
      await pump(tester, host(section, focusedDay: day(2026, 7, 29)));

      await tester.tap(row('weekly', at(2026, 7, 29, 9)));
      await tester.pumpAndSettle();
      for (final key in const [
        'occurrence-edit-one',
        'occurrence-delete-one',
        'occurrence-edit-series',
        'occurrence-delete-series',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(find.byKey(const ValueKey('appointment-dialog')), findsNothing,
          reason: 'the menu asks first; nothing opens on a guess');

      await tester.tap(find.byKey(const ValueKey('occurrence-delete-one')));
      await tester.pumpAndSettle();
      expect(storedById(section, 'weekly').exceptions, [at(2026, 7, 29, 9)]);
    });

    testWidgets('WONEQR47-6f: in a read-only view a tap opens the section '
        'overlay', (tester) async {
      final section = mixedSection();
      await pump(tester, host(section, readOnly: true));
      await tester.tap(row('solo', at(2026, 7, 22, 14)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overlay-solo')), findsOneWidget);
      expect(find.byKey(const ValueKey('appointment-dialog')), findsNothing);
    });
  });

  group('WONEQR47-5 minted ids', () {
    testWidgets('WONEQR47-5d: an appointment the editor creates gets a UUID',
        (tester) async {
      final section = mixedSection();
      await pump(tester, host(section, pinIds: false));
      await tester.tap(square(2026, 7, 23));
      await tester.pumpAndSettle();
      await tapIn(tester, 'appointment-save');

      final created = _codec
          .appointmentsFromSection(section)
          .where((a) => a.id != 'solo' && a.id != 'weekly')
          .single;
      expect(created.id, matches(_uuid));
    });
  });
}
