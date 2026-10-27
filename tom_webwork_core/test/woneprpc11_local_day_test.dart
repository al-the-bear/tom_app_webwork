/// woneprpc11 — `WebworkEventIndex.eventsOnDayIn`, the D9 §3.2 display
/// query, here in the device's frame (and, in WONEPRPC11-8, in fixed ones).
///
/// `eventsOn` answers in **UTC** days, which is right for storage and wrong for
/// a calendar grid: an event at 23:00 in UTC+8 is stored on the previous UTC
/// day, so a month cell asking `eventsOn` paints its marker one square left.
///
/// Every assertion here is written **relative to the running zone** rather than
/// as a UTC literal. That is not a convenience — asserting in UTC is exactly
/// the blind spot §3.2 exists to name, and a suite that does it cannot see the
/// defect it is meant to guard. The suite is additionally run under `TZ=UTC`,
/// `TZ=Asia/Tokyo` and `TZ=Pacific/Honolulu`; under UTC the two frames coincide
/// and the assertions degenerate to `eventsOn`'s, which is honest rather than
/// vacuous — they still hold, they just stop discriminating. The one test that
/// *requires* a shift says so and skips.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idCal = 'c0000000-0000-4000-8000-000000000001';

const _codec = WebworkCalendarCodec();

/// Whether this process can tell the two frames apart at all.
final bool _shifted = DateTime.now().timeZoneOffset != Duration.zero;

WebworkSection sectionWith(List<CalendarAppointment> appointments) {
  final document = WebworkDocument(rootId: idCal);
  final section = WebworkSection(
    id: idCal,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
  );
  document.attachSection(section);
  _codec.storeAppointmentsInSection(section, appointments);
  return section;
}

WebworkEventIndex indexOf(List<CalendarAppointment> appointments) =>
    WebworkEventIndex.build(sections: [sectionWith(appointments)]);

/// An appointment at [hour] **local** on 22 July 2026, stored in UTC.
CalendarAppointment localAt(String id, int hour, {int minutes = 60}) =>
    CalendarAppointment(
      id: id,
      title: id,
      start: DateTime(2026, 7, 22, hour).toUtc(),
      end: DateTime(2026, 7, 22, hour).add(Duration(minutes: minutes)).toUtc(),
    );

void main() {
  group('WONEPRPC11 — the local day is the day a user is looking at', () {
    test('WONEPRPC11-1: an event at 23:00 local is on the local day it was '
        'typed on', () {
      final index = indexOf([localAt('late', 23)]);

      expect(
        index.eventsOnDayIn(DateTime(2026, 7, 22), CalendarTimeFrame.device).map((e) => e.payload.id),
        ['late'],
        reason: 'D9 §3.2: the grid square the user reads is a local day',
      );
      expect(index.eventsOnDayIn(DateTime(2026, 7, 23), CalendarTimeFrame.device), isEmpty);
    });

    test('WONEPRPC11-2: and an event at 00:30 local is NOT on the day before',
        () {
      final index = indexOf([localAt('early', 0, minutes: 30)]);

      expect(index.eventsOnDayIn(DateTime(2026, 7, 21), CalendarTimeFrame.device), isEmpty);
      expect(
        index.eventsOnDayIn(DateTime(2026, 7, 22), CalendarTimeFrame.device).map((e) => e.payload.id),
        ['early'],
      );
    });

    test('WONEPRPC11-3: the UTC and local answers differ, which is the point',
        () {
      // Two events an hour either side of local midnight. `eventsOn` sorts them
      // by the UTC day, `eventsOnDayIn` by the day they were typed on — and
      // in a shifted zone those are different partitions.
      final index = indexOf([localAt('before', 23), localAt('after', 0)]);

      final local22 =
          index.eventsOnDayIn(DateTime(2026, 7, 22), CalendarTimeFrame.device).map((e) => e.payload.id);
      expect(local22, ['after', 'before'],
          reason: 'both were typed on the 22nd, in local hours 00 and 23');

      final utc22 = index
          .eventsOn(DateTime.utc(2026, 7, 22))
          .map((e) => e.payload.id)
          .toList();
      expect(utc22, isNot(local22.toList()),
          reason: 'the two frames genuinely disagree here, which is why the '
              'view needed the local one');
    }, skip: _shifted ? null : 'requires a non-UTC zone to discriminate');

    test('WONEPRPC11-4: an all-day event is matched by its STORED date (§3.3)',
        () {
      // Timezone-free: converting a date-only instant through an offset moves
      // the day itself, so the stored date is the answer in every zone.
      final index = indexOf([
        CalendarAppointment(
          id: 'holiday',
          title: 'Company holiday',
          allDay: true,
          start: DateTime.utc(2026, 7, 22),
          end: DateTime.utc(2026, 7, 22),
        ),
      ]);

      expect(
        index.eventsOnDayIn(DateTime(2026, 7, 22), CalendarTimeFrame.device).map((e) => e.payload.id),
        ['holiday'],
      );
      expect(index.eventsOnDayIn(DateTime(2026, 7, 21), CalendarTimeFrame.device), isEmpty,
          reason: 'an all-day event that moved a day at one end of the world '
              'is the defect §3.3 forbids');
      expect(index.eventsOnDayIn(DateTime(2026, 7, 23), CalendarTimeFrame.device), isEmpty);
    });

    test('WONEPRPC11-5: a multi-day timed event covers every local day it '
        'spans', () {
      final index = indexOf([
        CalendarAppointment(
          id: 'offsite',
          title: 'Offsite',
          start: DateTime(2026, 7, 22, 9).toUtc(),
          end: DateTime(2026, 7, 24, 17).toUtc(),
        ),
      ]);

      for (final day in [
        DateTime(2026, 7, 22),
        DateTime(2026, 7, 23),
        DateTime(2026, 7, 24),
      ]) {
        expect(index.eventsOnDayIn(day, CalendarTimeFrame.device), hasLength(1),
            reason: 'day ${day.day} is inside the span');
      }
      expect(index.eventsOnDayIn(DateTime(2026, 7, 21), CalendarTimeFrame.device), isEmpty);
      expect(index.eventsOnDayIn(DateTime(2026, 7, 25), CalendarTimeFrame.device), isEmpty);
    });

    test('WONEPRPC11-6: an event ending exactly at local midnight belongs to '
        'the day it ran in', () {
      final index = indexOf([
        CalendarAppointment(
          id: 'evening',
          title: 'Evening',
          start: DateTime(2026, 7, 22, 22).toUtc(),
          end: DateTime(2026, 7, 23).toUtc(),
        ),
      ]);

      expect(index.eventsOnDayIn(DateTime(2026, 7, 22), CalendarTimeFrame.device), hasLength(1));
      expect(index.eventsOnDayIn(DateTime(2026, 7, 23), CalendarTimeFrame.device), isEmpty,
          reason: 'half-open on the right — otherwise every evening event '
              'appears twice');
    });

    test('WONEPRPC11-7: a recurring series expands into local days too', () {
      final index = indexOf([
        CalendarAppointment(
          id: 'weekly',
          title: 'Weekly sync',
          start: DateTime(2026, 7, 22, 23).toUtc(),
          end: DateTime(2026, 7, 22, 23, 30).toUtc(),
          recurrence: 'FREQ=WEEKLY;COUNT=3',
        ),
      ]);

      for (final day in [
        DateTime(2026, 7, 22),
        DateTime(2026, 7, 29),
        DateTime(2026, 8, 5),
      ]) {
        expect(index.eventsOnDayIn(day, CalendarTimeFrame.device), hasLength(1),
            reason: 'the §4.2 expander is untouched and still UTC-only; this '
                'asks it about the window the local day occupies');
      }
      expect(index.eventsOnDayIn(DateTime(2026, 8, 12), CalendarTimeFrame.device), isEmpty,
          reason: 'COUNT=3 is still COUNT=3');
    });

    test('WONEPRPC11-8: the day is read in the frame given, not the '
        'machine\'s — a fixed frame answers the same anywhere', () {
      // 15:30Z on 22 July is 23:30 on the 22nd at UTC+8 and 01:30 on the
      // 23rd at UTC+10.
      final index = indexOf([
        CalendarAppointment(
          id: 'late',
          title: 'late',
          start: DateTime.utc(2026, 7, 22, 15, 30),
          end: DateTime.utc(2026, 7, 22, 16),
        ),
      ]);
      const plus8 = CalendarTimeFrame.fixed(Duration(hours: 8));
      const plus10 = CalendarTimeFrame.fixed(Duration(hours: 10));
      expect(index.eventsOnDayIn(DateTime(2026, 7, 22), plus8), hasLength(1));
      expect(index.eventsOnDayIn(DateTime(2026, 7, 23), plus8), isEmpty);
      expect(index.eventsOnDayIn(DateTime(2026, 7, 22), plus10), isEmpty);
      expect(index.eventsOnDayIn(DateTime(2026, 7, 23), plus10), hasLength(1));
    });
  });
}
