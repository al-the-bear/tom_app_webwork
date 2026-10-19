/// wonetestb24 — D9 §4.1: a yearly rule whose single BYMONTH and single
/// BYMONTHDAY restate the start's date is plain `FREQ=YEARLY`. Calendar.app
/// writes every yearly event that way; anything else with BYMONTH stays
/// outside the subset.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _apple = 'FREQ=YEARLY;UNTIL=21000826;BYMONTH=8;BYMONTHDAY=26';
final _birthday = DateTime.utc(1990, 8, 26);

WebworkAppointment _appointment(String rule, DateTime start,
        {bool allDay = true}) =>
    WebworkAppointment(
      id: 'birthday',
      title: 'Birthday',
      allDay: allDay,
      start: start,
      end: start,
      recurrence: rule,
    );

void main() {
  group('WONETESTB24-R the rule', () {
    test('WONETESTB24-R1: restating the start, it parses to plain FREQ=YEARLY '
        'with its UNTIL [1019]', () {
      final rule = WebworkRecurrenceRule.tryParse(_apple, start: _birthday)!;
      expect(rule.freq, WebworkRecurrenceFreq.yearly);
      expect(rule.byMonthDay, isEmpty);
      expect(rule.byDay, isEmpty);
      expect(rule.until, DateTime.utc(2100, 8, 26, 23, 59, 59),
          reason: 'a date UNTIL includes its whole day');
      expect(rule.format(allDay: true), 'FREQ=YEARLY;UNTIL=21000826',
          reason: 'an edit writes the plain form');
    });

    test('WONETESTB24-R2: everything else with BYMONTH is still refused '
        '[1019]', () {
      final refused = {
        'another day': 'FREQ=YEARLY;BYMONTH=8;BYMONTHDAY=27',
        'another month': 'FREQ=YEARLY;BYMONTH=9;BYMONTHDAY=26',
        'two months': 'FREQ=YEARLY;BYMONTH=8,9;BYMONTHDAY=26',
        'two days': 'FREQ=YEARLY;BYMONTH=8;BYMONTHDAY=26,27',
        'no day': 'FREQ=YEARLY;BYMONTH=8',
        'a weekday as well': 'FREQ=YEARLY;BYMONTH=8;BYMONTHDAY=26;BYDAY=MO',
        'monthly': 'FREQ=MONTHLY;BYMONTH=8;BYMONTHDAY=26',
        'month 13': 'FREQ=YEARLY;BYMONTH=13;BYMONTHDAY=26',
        // BYMONTHDAY alone on YEARLY is that day of every month (RFC 5545),
        // not the start's date.
        'a day without a month': 'FREQ=YEARLY;BYMONTHDAY=26',
      };
      refused.forEach((why, rule) {
        expect(WebworkRecurrenceRule.tryParse(rule, start: _birthday), isNull,
            reason: why);
      });
      expect(WebworkRecurrenceRule.tryParse(_apple), isNull,
          reason: 'without the start the restatement cannot be confirmed');
    });

    test('WONETESTB24-R3: a timed start is compared in UTC, the frame it is '
        'stored in [1019]', () {
      final start = DateTime.utc(2026, 8, 26, 23, 30);
      expect(
          WebworkRecurrenceRule.tryParse(
              'FREQ=YEARLY;BYMONTH=8;BYMONTHDAY=26',
              start: start),
          isNotNull);
      expect(
          WebworkRecurrenceRule.tryParse(
              'FREQ=YEARLY;BYMONTH=8;BYMONTHDAY=27',
              start: start),
          isNull);
    });
  });

  group('WONETESTB24-A the appointment', () {
    test('WONETESTB24-A1: an Apple birthday recurs every year and keeps the '
        'rule as written [1019]', () {
      final a = _appointment(_apple, _birthday);
      expect(a.recurrence, _apple);
      expect(a.recurrenceRule, isNotNull);
      expect(a.occurrencesOn(DateTime.utc(2027, 8, 26)), isNotEmpty);
      expect(a.occurrencesOn(DateTime.utc(2027, 8, 27)), isEmpty);
      expect(a.occurrencesOn(DateTime.utc(2101, 8, 26)), isEmpty,
          reason: 'UNTIL still ends the series');
    });

    test('WONETESTB24-A2: moving the start away from the restated date '
        're-reads the rule, which then no longer fits [1019]', () {
      final a = _appointment(_apple, _birthday);
      a.start = DateTime.utc(1990, 8, 27);
      expect(a.recurrenceRule, isNull);
      a.start = _birthday;
      expect(a.recurrenceRule, isNotNull);
    });

    test('WONETESTB24-A3: the editor may present it [1019]', () {
      expect(WebworkRecurrenceEditing.isInterpretable(_apple, start: _birthday),
          isTrue);
      expect(WebworkRecurrenceEditing.isInterpretable(_apple), isFalse);
    });
  });
}
