/// woneprpd14 — the editor converts in the frame it displays in.
///
/// The transforms are settled in `tom_webwork_core`'s test of the same name,
/// against fixed offsets. What is checked here is the wiring: the day the
/// editor produces is the day its own date field was showing, on whatever
/// machine this runs. Two events are used, half an hour either side of local
/// midnight, so that in any zone that is not UTC one of them falls on a
/// different UTC day than the one displayed.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';

Future<CalendarAppointment> edit(
  WidgetTester t,
  CalendarAppointment initial,
  Future<void> Function() act,
) async {
  CalendarAppointment? saved;
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: WebworkAppointmentEditor(
          initial: initial,
          frame: CalendarTimeFrame.device,
          onSubmit: (value) => saved = value,
        ),
      ),
    ),
  ));
  await act();
  await t.ensureVisible(find.byKey(const ValueKey('appointment-save')));
  await t.tap(find.byKey(const ValueKey('appointment-save')));
  await t.pumpAndSettle();
  return saved!;
}

String shownDate(WidgetTester t, String key) => t
    .widget<TextFormField>(find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(TextFormField),
    ))
    .controller!
    .text;

void main() {
  for (final (name, local) in [
    ('just after local midnight', DateTime(2026, 7, 22, 0, 30)),
    ('just before local midnight', DateTime(2026, 7, 22, 23, 30)),
  ]) {
    testWidgets('WONEPRPD14-E1 $name: all-day is the date that was shown',
        (t) async {
      final initial = CalendarAppointment(
        id: 'a',
        title: 'Dinner',
        start: local.toUtc(),
        end: local.add(const Duration(minutes: 15)).toUtc(),
      );
      late String shown;
      final saved = await edit(t, initial, () async {
        shown = shownDate(t, 'appointment-start-date');
        await t.tap(find.byKey(const ValueKey('appointment-allday')));
        await t.pumpAndSettle();
        expect(shownDate(t, 'appointment-start-date'), shown,
            reason: 'flipping the form does not move the day');
      });

      expect(shown, '2026-07-22');
      expect(saved.allDay, isTrue);
      expect(saved.start, DateTime.utc(2026, 7, 22));
    });
  }

  testWidgets('WONEPRPD14-E2: back to timed is nine o\'clock on the device',
      (t) async {
    final initial = CalendarAppointment(
      id: 'a',
      title: 'Offsite',
      allDay: true,
      start: DateTime.utc(2026, 7, 22),
      end: DateTime.utc(2026, 7, 22),
    );
    final saved = await edit(t, initial, () async {
      await t.tap(find.byKey(const ValueKey('appointment-allday')));
      await t.pumpAndSettle();
    });

    expect(saved.allDay, isFalse);
    expect(saved.start.toLocal().hour,
        CalendarAppointmentEditing.defaultStartHour);
    expect(saved.start.toLocal().day, 22);
  });

  testWidgets('WONEPRPD14-E3: the weekday a user picks is the weekday the '
      'series falls on for them', (t) async {
    // Wednesday 22 July 2026, either side of local midnight.
    for (final local in [
      DateTime(2026, 7, 22, 0, 30),
      DateTime(2026, 7, 22, 23, 30),
    ]) {
      final initial = CalendarAppointment(
        id: 'a',
        title: 'Class',
        start: local.toUtc(),
        end: local.add(const Duration(minutes: 15)).toUtc(),
      );
      final saved = await edit(t, initial, () async {
        await t.ensureVisible(find.byKey(const ValueKey('recurrence-freq')));
        await t.tap(find.byKey(const ValueKey('recurrence-freq')));
        await t.pumpAndSettle();
        await t.tap(find.text('Weekly').last);
        await t.pumpAndSettle();
        await t.ensureVisible(
            find.byKey(const ValueKey('recurrence-weekday-WE')));
        await t.tap(find.byKey(const ValueKey('recurrence-weekday-WE')));
        await t.pumpAndSettle();
      });

      final starts = saved.occurrencesIn(
        DateTime.utc(2026, 7, 20),
        DateTime.utc(2026, 8, 20),
      );
      expect(starts, isNotEmpty);
      for (final start in starts) {
        expect(start.toLocal().weekday, DateTime.wednesday,
            reason: 'start $local, rule ${saved.recurrence}');
      }
    }
  });

  testWidgets('WONEPRPD14-E4: a stored rule is shown in the device\'s days '
      'and saved back unchanged', (t) async {
    final local = DateTime(2026, 7, 22, 23, 30);
    final start = local.toUtc();
    final stored = CalendarRecurrenceEditing.shiftDays(
      CalendarRecurrenceRule.tryParse('FREQ=WEEKLY;BYDAY=WE')!,
      -CalendarTimeFrame.device.dayShift(start),
    ).format();
    final initial = CalendarAppointment(
      id: 'a',
      title: 'Class',
      start: start,
      end: start.add(const Duration(minutes: 15)),
      recurrence: stored,
    );
    final saved = await edit(t, initial, () async {
      final chip = t.widget<FilterChip>(
          find.byKey(const ValueKey('recurrence-weekday-WE')));
      expect(chip.selected, isTrue);
    });
    expect(saved.recurrence, stored);
  });

  testWidgets('WONEPRPD14-E5: "until" is a day, and a timed series ends when '
      'that day ends on the device', (t) async {
    final local = DateTime(2026, 7, 22, 23, 30);
    final initial = CalendarAppointment(
      id: 'a',
      title: 'Class',
      start: local.toUtc(),
      end: local.add(const Duration(minutes: 15)).toUtc(),
      recurrence: 'FREQ=DAILY;UNTIL='
          '${_stamp(DateTime(2026, 7, 25, 23, 59, 59).toUtc())}',
    );
    late String shown;
    final saved = await edit(t, initial, () async {
      await t.ensureVisible(find.byKey(const ValueKey('recurrence-until')));
      shown = shownDate(t, 'recurrence-until');
      // Touch the rule so the control emits.
      await t.ensureVisible(
          find.byKey(const ValueKey('recurrence-interval')));
      await t.enterText(
          find.byKey(const ValueKey('recurrence-interval')), '1');
      await t.pumpAndSettle();
    });

    expect(shown, '2026-07-25');
    expect(saved.recurrence, initial.recurrence);
    final last = saved
        .occurrencesIn(DateTime.utc(2026, 7, 20), DateTime.utc(2026, 8, 20))
        .last;
    expect(last.toLocal().day, 25,
        reason: 'the occurrence on the last day is included');
  });
}

String _stamp(DateTime utc) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${utc.year}${two(utc.month)}${two(utc.day)}T'
      '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
}
