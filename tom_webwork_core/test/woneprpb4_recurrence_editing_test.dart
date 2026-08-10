/// woneprpb4 — the model half of recurrence/all-day **editing** (D9 §4).
///
/// The recurrence rule could be parsed and expanded since `woneprp1`, but
/// nothing could *write* one: there was no inverse of `tryParse`, and the §4.4
/// occurrence actions had no implementation anywhere. Both are model concerns —
/// a rule is a string transform and an occurrence action is a list transform —
/// so both live here rather than in the Flutter editor, which keeps them
/// testable without a widget binding and reachable by the plain-Dart D16 sync
/// and D35 agent tools.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idCal = '11111111-1111-4111-8111-111111111111';

WebworkAppointment standup({
  String id = 'a1',
  String? recurrence = 'FREQ=WEEKLY;BYDAY=MO,WE',
  List<DateTime> exceptions = const [],
}) =>
    WebworkAppointment(
      id: id,
      title: 'Standup',
      start: DateTime.utc(2026, 7, 20, 8, 30),
      end: DateTime.utc(2026, 7, 20, 8, 45),
      recurrence: recurrence,
      exceptions: exceptions,
    );

void main() {
  group('§4.1 rule formatting — the inverse of tryParse', () {
    test('emits the canonical part order [0803]', () {
      const rule = WebworkRecurrenceRule(
        freq: WebworkRecurrenceFreq.weekly,
        interval: 2,
        count: 10,
        byDay: [
          WebworkByDay(DateTime.monday),
          WebworkByDay(DateTime.wednesday),
        ],
      );
      expect(rule.format(), 'FREQ=WEEKLY;INTERVAL=2;COUNT=10;BYDAY=MO,WE');
    });

    test('omits INTERVAL=1 — the RFC default is not written [0803]', () {
      const rule = WebworkRecurrenceRule(freq: WebworkRecurrenceFreq.daily);
      expect(rule.format(), 'FREQ=DAILY');
    });

    test('UNTIL is emitted as a UTC timestamp [0803]', () {
      final rule = WebworkRecurrenceRule(
        freq: WebworkRecurrenceFreq.monthly,
        until: DateTime.utc(2026, 12, 31, 23, 59, 59),
        byMonthDay: const [15],
      );
      expect(rule.format(),
          'FREQ=MONTHLY;UNTIL=20261231T235959Z;BYMONTHDAY=15');
    });

    test('an all-day UNTIL is emitted as a date [0803]', () {
      final rule = WebworkRecurrenceRule(
        freq: WebworkRecurrenceFreq.daily,
        until: DateTime.utc(2026, 12, 31),
      );
      expect(rule.format(allDay: true), 'FREQ=DAILY;UNTIL=20261231');
    });

    test('a monthly ordinal weekday keeps its ordinal [0803]', () {
      const rule = WebworkRecurrenceRule(
        freq: WebworkRecurrenceFreq.monthly,
        byDay: [WebworkByDay(DateTime.friday, -1)],
      );
      expect(rule.format(), 'FREQ=MONTHLY;BYDAY=-1FR');
    });

    // The property that matters: anything the editor can *emit* must be
    // something the expander can read back identically, or the rule the user
    // sees on reopening is not the rule they built.
    test('format→parse is an identity over the whole subset [0803]', () {
      final rules = <WebworkRecurrenceRule>[
        const WebworkRecurrenceRule(freq: WebworkRecurrenceFreq.daily),
        const WebworkRecurrenceRule(
            freq: WebworkRecurrenceFreq.daily, interval: 3),
        const WebworkRecurrenceRule(
            freq: WebworkRecurrenceFreq.weekly,
            byDay: [
              WebworkByDay(DateTime.monday),
              WebworkByDay(DateTime.friday),
            ]),
        const WebworkRecurrenceRule(
            freq: WebworkRecurrenceFreq.weekly, count: 4),
        WebworkRecurrenceRule(
            freq: WebworkRecurrenceFreq.weekly,
            until: DateTime.utc(2027, 1, 1, 0, 0, 0)),
        const WebworkRecurrenceRule(
            freq: WebworkRecurrenceFreq.monthly, byMonthDay: [1]),
        const WebworkRecurrenceRule(
            freq: WebworkRecurrenceFreq.monthly,
            byDay: [WebworkByDay(DateTime.tuesday, 2)]),
        const WebworkRecurrenceRule(freq: WebworkRecurrenceFreq.yearly),
      ];
      for (final rule in rules) {
        expect(WebworkRecurrenceRule.tryParse(rule.format()), rule,
            reason: rule.format());
      }
    });

    test('a formatted rule drives the expander [0803]', () {
      const rule = WebworkRecurrenceRule(
        freq: WebworkRecurrenceFreq.weekly,
        byDay: [WebworkByDay(DateTime.monday)],
        count: 3,
      );
      final a = WebworkAppointment(
        id: 'a1',
        title: 'Standup',
        start: DateTime.utc(2026, 7, 20, 8, 30),
        end: DateTime.utc(2026, 7, 20, 8, 45),
        recurrence: rule.format(),
      );
      expect(
        a.occurrencesIn(DateTime.utc(2026, 7, 1), DateTime.utc(2026, 9, 1)),
        [
          DateTime.utc(2026, 7, 20, 8, 30),
          DateTime.utc(2026, 7, 27, 8, 30),
          DateTime.utc(2026, 8, 3, 8, 30),
        ],
      );
    });
  });

  group('§4.3 degrade, never delete', () {
    test('an uninterpretable rule survives an unrelated edit byte-identically'
        ' [0803]', () {
      const exotic = 'FREQ=WEEKLY;BYSETPOS=2;WKST=SU';
      final a = standup(recurrence: exotic);
      expect(a.recurrenceRule, isNull, reason: 'outside the §4.1 subset');

      // The unrelated edit: rename it. Nothing may touch the rule.
      a.title = 'Daily sync';
      final encoded = const WebworkCalendarCodec().contentFromAppointments([a]);
      final reread = const WebworkCalendarCodec()
          .appointmentsFromContent(encoded)
          .single;
      expect(reread.recurrence, exotic);
      expect(WebworkRecurrenceEditing.isInterpretable(exotic), isFalse);
    });

    test('an interpretable rule reports itself editable [0803]', () {
      expect(WebworkRecurrenceEditing.isInterpretable('FREQ=WEEKLY;BYDAY=MO'),
          isTrue);
      expect(WebworkRecurrenceEditing.isInterpretable(null), isTrue,
          reason: 'no rule is editable — the user can add one');
    });
  });

  group('§4.4 occurrence actions', () {
    test('delete this occurrence appends an EXDATE and nothing else [0803]',
        () {
      final list = [standup()];
      final out = WebworkOccurrenceEdit.deleteOccurrence(
        list,
        appointmentId: 'a1',
        occurrenceStart: DateTime.utc(2026, 7, 27, 8, 30),
      );
      expect(out, hasLength(1));
      expect(out.single.exceptions, [DateTime.utc(2026, 7, 27, 8, 30)]);
      expect(out.single.recurrence, 'FREQ=WEEKLY;BYDAY=MO,WE');
      // The occurrence is gone from the expansion — which is the whole point
      // of writing the EXDATE rather than a "cancelled" flag.
      expect(
        out.single
            .occurrencesIn(DateTime.utc(2026, 7, 20), DateTime.utc(2026, 8, 1)),
        isNot(contains(DateTime.utc(2026, 7, 27, 8, 30))),
      );
    });

    test('deleting the same occurrence twice is idempotent [0803]', () {
      var list = [standup()];
      for (var i = 0; i < 2; i++) {
        list = WebworkOccurrenceEdit.deleteOccurrence(
          list,
          appointmentId: 'a1',
          occurrenceStart: DateTime.utc(2026, 7, 27, 8, 30),
        );
      }
      expect(list.single.exceptions, hasLength(1));
    });

    test('deleting an occurrence that is not one is refused [0803]', () {
      expect(
        () => WebworkOccurrenceEdit.deleteOccurrence(
          [standup()],
          appointmentId: 'a1',
          // A Tuesday; the series is MO,WE.
          occurrenceStart: DateTime.utc(2026, 7, 21, 8, 30),
        ),
        throwsArgumentError,
      );
    });

    test('detaching an occurrence writes both halves at once [0803]', () {
      final edited = WebworkAppointment(
        id: 'ignored',
        title: 'Standup (long)',
        start: DateTime.utc(2026, 7, 27, 9, 0),
        end: DateTime.utc(2026, 7, 27, 10, 0),
        location: 'Room 2',
      );
      final out = WebworkOccurrenceEdit.detachOccurrence(
        [standup()],
        appointmentId: 'a1',
        occurrenceStart: DateTime.utc(2026, 7, 27, 8, 30),
        edited: edited,
        newId: 'detached-1',
      );
      expect(out, hasLength(2));
      final series = out.firstWhere((a) => a.id == 'a1');
      final detached = out.firstWhere((a) => a.id == 'detached-1');

      // Half one: the series now excludes the detached start.
      expect(series.exceptions, [DateTime.utc(2026, 7, 27, 8, 30)]);
      // Half two: a standalone appointment with the edited values and *no*
      // recurrence — an occurrence that still recurred would be two events.
      expect(detached.recurrence, isNull);
      expect(detached.exceptions, isEmpty);
      expect(detached.title, 'Standup (long)');
      expect(detached.location, 'Room 2');
      expect(detached.start, DateTime.utc(2026, 7, 27, 9, 0));
    });

    test('a detached occurrence keeps the id it was minted with [0803]', () {
      final out = WebworkOccurrenceEdit.detachOccurrence(
        [standup()],
        appointmentId: 'a1',
        occurrenceStart: DateTime.utc(2026, 7, 27, 8, 30),
        edited: standup(id: 'ignored', recurrence: null),
        newId: 'fresh-uuid',
      );
      expect(out.map((a) => a.id), containsAll(['a1', 'fresh-uuid']));
    });

    test('delete the series removes the entry entirely [0803]', () {
      final out = WebworkOccurrenceEdit.deleteSeries(
        [standup(), standup(id: 'a2', recurrence: null)],
        appointmentId: 'a1',
      );
      expect(out.map((a) => a.id), ['a2']);
    });

    test('editing the series re-anchors and keeps the exceptions [0803]', () {
      final list = [
        standup(exceptions: [DateTime.utc(2026, 7, 27, 8, 30)]),
      ];
      final edited = WebworkAppointment(
        id: 'a1',
        title: 'Standup',
        start: DateTime.utc(2026, 7, 20, 9, 0),
        end: DateTime.utc(2026, 7, 20, 9, 15),
        recurrence: 'FREQ=WEEKLY;BYDAY=MO,WE',
      );
      final out = WebworkOccurrenceEdit.replaceSeries(
        list,
        appointmentId: 'a1',
        edited: edited,
      );
      expect(out.single.start, DateTime.utc(2026, 7, 20, 9, 0));
      expect(out.single.exceptions, [DateTime.utc(2026, 7, 27, 8, 30)],
          reason: '§4.4: exceptions are kept as-is');
    });

    test('an all-day series takes date-only exceptions [0803]', () {
      final conference = WebworkAppointment(
        id: 'c1',
        title: 'Conference',
        allDay: true,
        start: DateTime.utc(2026, 9, 14),
        end: DateTime.utc(2026, 9, 14),
        recurrence: 'FREQ=YEARLY',
      );
      final out = WebworkOccurrenceEdit.deleteOccurrence(
        [conference],
        appointmentId: 'c1',
        occurrenceStart: DateTime.utc(2027, 9, 14),
      );
      expect(out.single.toMap()['exceptions'], ['2027-09-14']);
    });
  });

  group('all-day conversion (D9 §2.2)', () {
    test('to all-day truncates the wall clock on both ends [0803]', () {
      final a = WebworkAppointment(
        id: 'a1',
        title: 'Workshop',
        start: DateTime.utc(2026, 7, 20, 9, 30),
        end: DateTime.utc(2026, 7, 21, 17, 0),
      );
      final out = WebworkAppointmentEditing.setAllDay(a, true);
      expect(out.allDay, isTrue);
      expect(out.toMap()['start'], '2026-07-20');
      // The inclusive last day (§2.2) is the day the timed event ended on.
      expect(out.toMap()['end'], '2026-07-21');
    });

    test('a same-day timed event becomes a one-day all-day event [0803]', () {
      final a = WebworkAppointment(
        id: 'a1',
        title: 'Review',
        start: DateTime.utc(2026, 7, 22, 9, 0),
        end: DateTime.utc(2026, 7, 22, 10, 30),
      );
      final out = WebworkAppointmentEditing.setAllDay(a, true);
      expect(out.toMap()['start'], '2026-07-22');
      expect(out.toMap()['end'], '2026-07-22');
    });

    test('back to timed gives the day a default working window [0803]', () {
      final a = WebworkAppointment(
        id: 'a1',
        title: 'Conference',
        allDay: true,
        start: DateTime.utc(2026, 9, 14),
        end: DateTime.utc(2026, 9, 16),
      );
      final out = WebworkAppointmentEditing.setAllDay(a, false);
      expect(out.allDay, isFalse);
      expect(out.toMap()['start'], '2026-09-14T09:00:00Z');
      // The last *included* day becomes an end on that day, not the midnight
      // that starts it — otherwise a 3-day event silently loses its last day.
      expect(out.toMap()['end'], '2026-09-16T17:00:00Z');
    });

    test('the exceptions change form with the event [0803]', () {
      final a = WebworkAppointment(
        id: 'a1',
        title: 'Standup',
        start: DateTime.utc(2026, 7, 20, 8, 30),
        end: DateTime.utc(2026, 7, 20, 8, 45),
        recurrence: 'FREQ=DAILY',
        exceptions: [DateTime.utc(2026, 7, 22, 8, 30)],
      );
      final out = WebworkAppointmentEditing.setAllDay(a, true);
      expect(out.toMap()['exceptions'], ['2026-07-22']);
    });

    test('toggling all-day is a no-op when it is already set [0803]', () {
      final a = standup();
      expect(WebworkAppointmentEditing.setAllDay(a, false), a);
    });
  });

  group('WebworkSectionEdit — one inverse type, three call sites', () {
    test('restores content and the modified stamp together [0803]', () {
      final document = WebworkDocument(rootId: idCal);
      final section = WebworkSection(
        id: idCal,
        headline: 'Team calendar',
        type: WebworkSectionType.calendar,
        content: {'appointments': <Object?>[]},
        modified: DateTime.utc(2026, 7, 1),
      );
      document.adoptSection(section);
      final edit = WebworkSectionEdit.capture(
          section: section, label: 'Add appointment');

      const WebworkCalendarCodec()
          .storeAppointmentsInSection(section, [standup()]);
      // The write bumps the stamp itself — that is the §2.3 mutation doing its
      // job, and it is what makes the restore below worth asserting. The old
      // shape of this test set the stamp by hand, so it proved only that a
      // capture round-trips a value it was handed.
      expect(section.modified.isAfter(DateTime.utc(2026, 7, 1)), isTrue);

      edit.undo(document);
      expect(section.content, {'appointments': <Object?>[]});
      // A restored body with a bumped stamp is a section that still looks
      // edited — the two are one fact and are restored as one.
      expect(section.modified, DateTime.utc(2026, 7, 1));
    });

    test('refuses to undo against a document that lacks the section [0803]',
        () {
      const idOther = '22222222-2222-4222-8222-222222222222';
      final orphan = WebworkSection(
          id: idCal, headline: 'A', type: WebworkSectionType.calendar);
      final other = WebworkDocument(rootId: idOther);
      other.adoptSection(WebworkSection(
          id: idOther, headline: 'B', type: WebworkSectionType.calendar));
      final edit = WebworkSectionEdit.capture(section: orphan, label: 'x');
      // An inverse names its section by id, so replaying it against a document
      // that has no such section is not a silent no-op — it is the one case
      // where the undo stack and the document have got out of step, and it has
      // to say so rather than restore nothing.
      expect(() => edit.undo(other), throwsA(isA<WebworkFormatException>()));
    });
  });
}
