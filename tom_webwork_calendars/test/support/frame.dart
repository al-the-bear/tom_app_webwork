/// The frame these suites assert in: **the device's wall clock**.
///
/// The calendar groups events by the day the user reads (D9 §3.2), so a test
/// that says "these events are on the 22nd" is speaking in that frame whether
/// it says so or not. A fixture written as a UTC literal is on the 22nd only
/// where the machine's offset happens to leave it there. These helpers state
/// the frame once: a fixture is a wall-clock time here, and everything a test
/// compares it with is derived from the same expression.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';

/// The instant at which this machine's clock reads the given wall time.
DateTime at(int year, int month, int day,
        [int hour = 0, int minute = 0, int second = 0]) =>
    DateTime(year, month, day, hour, minute, second).toUtc();

/// [at] in the D9 §2.2 wire form, for a fixture written as stored content.
String wire(int year, int month, int day,
        [int hour = 0, int minute = 0, int second = 0]) =>
    CalendarAppointment.encodeTime(at(year, month, day, hour, minute, second));

/// A calendar day as the grid names it: a date, with no moment in it.
DateTime day(int year, int month, int day) => DateTime(year, month, day);

/// The rule the editor stores for the rule a user built as [shown], for a
/// timed series starting at [start]: the days it names, moved from the
/// device's days to the UTC days a rule is evaluated on.
String storedRule(String shown, DateTime start) =>
    CalendarRecurrenceEditing.shiftDays(
      CalendarRecurrenceRule.tryParse(shown)!,
      -CalendarTimeFrame.device.dayShift(start),
    ).format();

/// The D9 §2.2 canonical form of a timed value.
final RegExp canonicalTimestamp =
    RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$');

/// A clock stopped at noon on [date] on this machine's wall clock, reading
/// days in the device's frame — what the calendar opens on in these suites.
CalendarClock deviceClockOn(DateTime date) => CalendarClock(
      now: () => DateTime(date.year, date.month, date.day, 12),
      frame: CalendarTimeFrame.device,
    );
