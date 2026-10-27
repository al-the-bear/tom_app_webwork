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

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idCal = '11111111-1111-4111-8111-111111111111';

CalendarAppointment standup({
  String id = 'a1',
  String? recurrence = 'FREQ=WEEKLY;BYDAY=MO,WE',
  List<DateTime> exceptions = const [],
}) =>
    CalendarAppointment(
      id: id,
      title: 'Standup',
      start: DateTime.utc(2026, 7, 20, 8, 30),
      end: DateTime.utc(2026, 7, 20, 8, 45),
      recurrence: recurrence,
      exceptions: exceptions,
    );

void main() {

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
      expect(CalendarRecurrenceEditing.isInterpretable(exotic), isFalse);
    });

    test('an interpretable rule reports itself editable [0803]', () {
      expect(CalendarRecurrenceEditing.isInterpretable('FREQ=WEEKLY;BYDAY=MO'),
          isTrue);
      expect(CalendarRecurrenceEditing.isInterpretable(null), isTrue,
          reason: 'no rule is editable — the user can add one');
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
      document.attachSection(section);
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
      other.attachSection(WebworkSection(
          id: idOther, headline: 'B', type: WebworkSectionType.calendar));
      final edit = WebworkSectionEdit.capture(section: orphan, label: 'x');
      // An inverse names its section by id, so replaying it against a document
      // that has no such section is not a silent no-op — it is the one case
      // where the undo stack and the document have got out of step, and it has
      // to say so rather than restore nothing.
      expect(() => edit.undo(other), throwsArgumentError);
    });
  });
}
