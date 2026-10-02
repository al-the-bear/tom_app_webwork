/// woneprpd16 — how an appointment's time is said.
///
/// Every surface gives a time in UTC, beside the wall clock of the place the
/// appointment was created in; a screen adds the device's. An export is given
/// no device, so what it writes is the same on every machine — which is the
/// property the serialize visitor exists to keep.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const tokyo = WebworkTimeFrame.fixed(Duration(hours: 9));
const berlin = WebworkTimeFrame.fixed(Duration(hours: 2));

WebworkAppointment meeting({String? createdIn = '+02:00'}) =>
    WebworkAppointment(
      id: 'a',
      title: 'Review',
      start: DateTime.utc(2026, 7, 22, 9),
      end: DateTime.utc(2026, 7, 22, 10),
      createdIn: createdIn,
    );

void main() {
  group('WONEPRPD16 — the created-in offset', () {
    test('WONEPRPD16-1: it is stored, in its place in the field order, and '
        'read back', () {
      final map = meeting().toMap();
      expect(map.keys.toList(),
          ['id', 'title', 'start', 'end', 'createdIn']);
      expect(map['createdIn'], '+02:00');
      expect(WebworkAppointment.fromMap(map), meeting());
      expect(WebworkAppointment.fromMap(map).createdIn, '+02:00');
    });

    test('WONEPRPD16-2: an appointment without one says nothing about it',
        () {
      expect(meeting(createdIn: null).toMap().containsKey('createdIn'),
          isFalse);
    });

    test('WONEPRPD16-3: only an offset a place keeps is accepted', () {
      for (final good in ['+00:00', '-12:00', '+14:00', '+05:30', '-03:30']) {
        expect(
            WebworkAppointment.encodeOffset(
                WebworkAppointment.parseOffset(good)),
            good);
      }
      for (final bad in ['02:00', '+2:00', '+15:00', '-13:00', 'Europe/Berlin',
          '+02:60', '']) {
        expect(() => meeting(createdIn: bad), throwsFormatException,
            reason: bad);
      }
    });

    test('WONEPRPD16-4: it travels with the appointment through every '
        'editing transform', () {
      final series = WebworkAppointment(
        id: 'a',
        title: 'Review',
        start: DateTime.utc(2026, 7, 22, 9),
        end: DateTime.utc(2026, 7, 22, 10),
        createdIn: '+02:00',
        recurrence: 'FREQ=DAILY;COUNT=3',
      );
      expect(series.copy().createdIn, '+02:00');
      expect(series.occurrenceAt(DateTime.utc(2026, 7, 23, 9)).createdIn,
          '+02:00');
      expect(
          WebworkAppointmentEditing.setAllDay(series, true).createdIn, '+02:00');
      expect(
        WebworkOccurrenceEdit.deleteOccurrence(
          [series],
          appointmentId: 'a',
          occurrenceStart: DateTime.utc(2026, 7, 23, 9),
        ).single.createdIn,
        '+02:00',
      );
      final detached = WebworkOccurrenceEdit.detachOccurrence(
        [series],
        appointmentId: 'a',
        occurrenceStart: DateTime.utc(2026, 7, 23, 9),
        edited: series.occurrenceAt(DateTime.utc(2026, 7, 23, 9)),
        newId: 'b',
      );
      expect(detached.map((a) => a.createdIn), everyElement('+02:00'));
    });

    test('WONEPRPD16-5: it round-trips through iCalendar, and the instants '
        'stay UTC', () {
      const codec = WebworkICalendarCodec();
      final ics = codec.encode(
          events: [WebworkICalEvent(appointment: meeting())]);
      expect(ics, contains('X-WEBWORK-CREATED-IN:+02:00'));
      expect(ics, contains('DTSTART:20260722T090000Z'));
      final decoded = codec.decode(ics);
      expect(decoded.events.single.appointment, meeting());
      expect(decoded.warnings, isEmpty);
    });

    test('WONEPRPD16-6: an offset that is not one is reported and dropped, '
        'and the event is still imported', () {
      const codec = WebworkICalendarCodec();
      final ics = codec
          .encode(events: [WebworkICalEvent(appointment: meeting())])
          .replaceFirst('X-WEBWORK-CREATED-IN:+02:00',
              'X-WEBWORK-CREATED-IN:Europe/Berlin');
      final decoded = codec.decode(ics);
      expect(decoded.events.single.appointment.createdIn, isNull);
      expect(decoded.events.single.appointment.start,
          DateTime.utc(2026, 7, 22, 9));
      expect(decoded.warnings.single.message, contains('not an offset'));
    });
  });

  group('WONEPRPD16 — what is said', () {
    test('WONEPRPD16-7: with no device, UTC and where it was created', () {
      expect(webworkDescribeTimes(meeting()),
          '2026-07-22 09:00–10:00 UTC · '
          '2026-07-22 11:00–12:00 where created (UTC+02:00)');
    });

    test('WONEPRPD16-8: on a device elsewhere, all three', () {
      expect(
        webworkDescribeTimes(meeting(), local: tokyo),
        '2026-07-22 09:00–10:00 UTC · '
        '2026-07-22 18:00–19:00 local (UTC+09:00) · '
        '2026-07-22 11:00–12:00 where created (UTC+02:00)',
      );
    });

    test('WONEPRPD16-9: a device where it was created is one frame, not two',
        () {
      expect(
        webworkDescribeTimes(meeting(), local: berlin),
        '2026-07-22 09:00–10:00 UTC · '
        '2026-07-22 11:00–12:00 local (UTC+02:00)',
      );
    });

    test('WONEPRPD16-10: a device at UTC adds nothing to UTC, and says that '
        'UTC is local', () {
      expect(
        webworkDescribeTimes(meeting(createdIn: null),
            local: WebworkTimeFrame.utc),
        '2026-07-22 09:00–10:00 UTC (local)',
      );
      expect(webworkDescribeTimes(meeting(createdIn: '+00:00')),
          '2026-07-22 09:00–10:00 UTC');
    });

    test('WONEPRPD16-11: nothing recorded, nothing claimed', () {
      expect(webworkDescribeTimes(meeting(createdIn: null)),
          '2026-07-22 09:00–10:00 UTC');
    });

    test('WONEPRPD16-12: a frame in which it crosses midnight shows both '
        'dates', () {
      final late = WebworkAppointment(
        id: 'a',
        title: 'Late',
        start: DateTime.utc(2026, 7, 22, 14),
        end: DateTime.utc(2026, 7, 22, 16),
      );
      expect(
        webworkDescribeTimes(late, local: tokyo),
        '2026-07-22 14:00–16:00 UTC · '
        '2026-07-22 23:00 – 2026-07-23 01:00 local (UTC+09:00)',
      );
    });

    test('WONEPRPD16-13: an all-day appointment is a date, in no frame', () {
      final day = WebworkAppointment(
        id: 'd',
        title: 'Holiday',
        allDay: true,
        start: DateTime.utc(2026, 7, 22),
        end: DateTime.utc(2026, 7, 23),
        createdIn: '+02:00',
      );
      expect(webworkDescribeTimes(day, local: tokyo),
          '2026-07-22 – 2026-07-23 (all day)');
    });
  });

  group('WONEPRPD16 — an export is the same on every machine', () {
    WebworkDocument document() => WebworkDocument(rootId: 'c')
      ..attachSection(WebworkSection(
        id: 'c',
        headline: 'Team calendar',
        type: WebworkSectionType.calendar,
        content: const WebworkCalendarCodec()
            .contentFromAppointments([meeting()]),
      ));

    test('WONEPRPD16-14: print and copy state UTC and where it was created',
        () {
      final text = webworkRenderClipboard(document: document(), rootId: 'c')
          .text;
      expect(text, contains('2026-07-22 09:00–10:00 UTC'));
      expect(text, contains('11:00–12:00 where created (UTC+02:00)'));
      expect(text, isNot(contains('local')),
          reason: 'an export has no device to be local to');

      final html = webworkRenderPrint(
        document: document(),
        rootId: 'c',
        request: const WebworkPrintRequest(),
        printedAt: DateTime.utc(2026, 9, 29),
      ).html;
      expect(html, contains('09:00–10:00 UTC'));
      expect(html, isNot(contains('local (UTC')));
    });
  });
}
