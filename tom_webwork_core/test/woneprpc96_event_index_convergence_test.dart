/// woneprpc96 — `WebworkEventIndex` converges from the §8.2 stream.
///
/// The second index to follow the pattern `woneprpc95` settled, and written
/// deliberately as its mirror so a reader comparing the two sees one design
/// rather than two. What differs is stated where it differs and nowhere else:
/// this index's projection is **sorted**, so the materialised list is memoised
/// where the todo index's is not.
///
/// **Equality is what the tests defend.** An incremental index is only worth
/// having if it cannot drift from the index you would get by building one now,
/// so every convergence case is checked against a from-scratch build of the
/// same document rather than a hand-written expectation — which would agree
/// with whatever the incremental path happened to do.
///
/// **Occurrences are checked too, and that is not the same assertion.** D9
/// §4.2 expands recurrence *live*, in [WebworkEventIndex.eventsOn], so a
/// converged index and a rebuilt one can agree about the stored series and
/// still disagree about a day. Both are asserted.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000000501';
const idCal = '00000000-0000-4000-8000-000000000502';
const idOther = '00000000-0000-4000-8000-000000000503';

/// A calendar section whose appointments start on consecutive days.
WebworkSection calendarSection(
  String id,
  List<String> titles, {
  String? recurrence,
  int firstDay = 2,
}) =>
    WebworkSection(
      id: id,
      headline: 'Calendar',
      type: WebworkSectionType.calendar,
      content: {
        'appointments': [
          for (var i = 0; i < titles.length; i++)
            {
              'id': '$id-appt-$i',
              'title': titles[i],
              'start': '2026-03-0${i + firstDay}T09:00:00Z',
              'end': '2026-03-0${i + firstDay}T10:00:00Z',
              'recurrence': ?recurrence,
            },
        ],
      },
    );

WebworkDocument documentWith(List<WebworkSection> sections) {
  final d = WebworkDocument(rootId: idRoot);
  d.adoptSection(WebworkSection(
      id: idRoot, headline: 'Root', type: WebworkSectionType.container));
  for (final section in sections) {
    d.adoptSection(section);
  }
  d.markClean();
  return d;
}

WebworkEventIndex indexOf(WebworkDocument document) =>
    WebworkEventIndex.build(sections: document.sections.values.toList());

List<String> shapeOf(WebworkEventIndex index) => index.events
    .map((e) => '${e.sectionId}/${e.appointment.title}')
    .toList();

/// What a from-scratch build reports — the oracle every case is measured
/// against.
List<String> fromScratch(WebworkDocument document) => shapeOf(indexOf(document));

/// The same question asked of a *day*, which goes through the §4.2 expander.
List<String> dayShape(WebworkEventIndex index, DateTime day) => index
    .eventsOn(day)
    .map((e) => '${e.sectionId}/${e.appointment.title}'
        '@${e.appointment.start.toIso8601String()}')
    .toList();

/// Drives [document]'s stream into [index], as the shell's one subscription
/// does.
void follow(WebworkEventIndex index, WebworkDocument document) {
  document.changes.listen((event) => index.applyEvent(event, document));
}

void main() {
  group('WONEPRPC96 the event index converges from the stream', () {
    test('WONEPRPC96-1: a body edit converges with no rebuild() [0922]',
        () async {
      final document = documentWith([calendarSection(idCal, ['Standup'])]);
      final index = indexOf(document);
      follow(index, document);
      expect(shapeOf(index), ['$idCal/Standup']);

      document.updateContent(idCal, {
        'appointments': [
          {
            'id': '$idCal-appt-0',
            'title': 'Renamed',
            'start': '2026-03-02T09:00:00Z',
            'end': '2026-03-02T10:00:00Z',
          },
          {
            'id': '$idCal-appt-1',
            'title': 'Added',
            'start': '2026-03-03T09:00:00Z',
            'end': '2026-03-03T10:00:00Z',
          },
        ],
      });
      await pumpEventQueue();

      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), ['$idCal/Renamed', '$idCal/Added']);
    });

    test('WONEPRPC96-2: adding and removing a calendar section converges '
        '[0922]', () async {
      final document = documentWith([calendarSection(idCal, ['Standup'])]);
      final index = indexOf(document);
      follow(index, document);

      document.attachSection(calendarSection(idOther, ['Review']));
      await pumpEventQueue();
      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), hasLength(2));

      document.deleteSection(idCal);
      await pumpEventQueue();
      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), ['$idOther/Review']);
    });

    test('WONEPRPC96-3: a type change in either direction converges [0922]',
        () async {
      final document = documentWith([calendarSection(idCal, ['Standup'])]);
      final index = indexOf(document);
      follow(index, document);
      expect(shapeOf(index), isNotEmpty);

      document.updateType(idCal, WebworkSectionType.text);
      await pumpEventQueue();
      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), isEmpty);

      document.updateType(idCal, WebworkSectionType.calendar);
      await pumpEventQueue();
      expect(shapeOf(index), fromScratch(document));
      expect(shapeOf(index), ['$idCal/Standup'],
          reason: 'the body never went away, so coming back as a calendar '
              'section must restore its appointments');
    });

    test('WONEPRPC96-4: events that cannot move an appointment are ignored '
        '[0922]', () {
      final document = documentWith([calendarSection(idCal, ['Standup'])]);
      final index = indexOf(document);

      expect(
        index.applyEvent(
          const WebworkChangeEvent(
            sectionId: idCal,
            kind: WebworkChangeKind.childrenChanged,
            origin: WebworkChangeOrigin.user,
          ),
          document,
        ),
        isFalse,
        reason: 'appointments live in content, not children (D1 §3.2)',
      );
      // The kind that needs the partition asked rather than the id tested:
      // document-scoped AND naming a section (D2 §8.2). A guard reading
      // `sectionId == null` would re-parse on every conflict record.
      expect(
        index.applyEvent(
          const WebworkChangeEvent(
            sectionId: idCal,
            kind: WebworkChangeKind.conflictsChanged,
            origin: WebworkChangeOrigin.merge,
          ),
          document,
        ),
        isFalse,
      );
      expect(
        index.applyEvent(
          const WebworkChangeEvent(
            kind: WebworkChangeKind.preferencesChanged,
            origin: WebworkChangeOrigin.user,
            group: 'scripting',
          ),
          document,
        ),
        isFalse,
      );
      expect(shapeOf(index), ['$idCal/Standup']);
    });

    test('WONEPRPC96-5: occurrences agree with a rebuild, not just the series '
        '[0922]', () async {
      // The assertion this index needs and the todo index did not. §4.2
      // expansion happens in `eventsOn`, so an index can be right about the
      // stored series and wrong about a day — and a stale *memo* of the sorted
      // list is exactly the defect that would show here first.
      final document = documentWith([
        calendarSection(idCal, ['Weekly'], recurrence: 'FREQ=WEEKLY;COUNT=4'),
      ]);
      final index = indexOf(document);
      follow(index, document);

      final third = DateTime.utc(2026, 3, 16);
      expect(dayShape(index, third), isNotEmpty,
          reason: 'the fixture must actually recur, or this test is about a '
              'single appointment');
      expect(dayShape(index, third), dayShape(indexOf(document), third));

      document.updateContent(idCal, {
        'appointments': [
          {
            'id': '$idCal-appt-0',
            'title': 'Weekly moved',
            'start': '2026-03-02T11:00:00Z',
            'end': '2026-03-02T12:00:00Z',
            'recurrence': 'FREQ=WEEKLY;COUNT=4',
          },
        ],
      });
      await pumpEventQueue();

      expect(shapeOf(index), fromScratch(document));
      expect(dayShape(index, third), dayShape(indexOf(document), third),
          reason: 'the converged index must expand the edited rule, not the '
              'one it was built with');
      expect(dayShape(index, third).single, contains('T11:00'));
    });

    test('WONEPRPC96-6: order follows start-then-id, not arrival [0922]', () {
      // The property that makes this index memoise where the todo index does
      // not: its projection is sorted, so a converged section takes its place
      // in the order rather than landing at the end.
      //
      // **Asserted explicitly, not only against the oracle.** `fromScratch`
      // materialises through the same code path, so if the sort were removed
      // both sides would be unsorted and equal — an oracle that shares the
      // defect agrees with it. The mutation run is what said so: dropping the
      // sort left this test green until the literal order went in.
      //
      // The fixture makes document order and start order **disagree**: the
      // section that comes first in the document starts second.
      final document = documentWith([
        calendarSection(idOther, ['Later'], firstDay: 5),
        calendarSection(idCal, ['Earlier'], firstDay: 3),
      ]);
      final index = indexOf(document);

      index.applyEvent(
        const WebworkChangeEvent(
          sectionId: idOther,
          kind: WebworkChangeKind.contentChanged,
          origin: WebworkChangeOrigin.user,
        ),
        document,
      );

      expect(shapeOf(index), ['$idCal/Earlier', '$idOther/Later'],
          reason: 'sorted by start, so the later-starting section that comes '
              'first in the document comes second here');
      expect(shapeOf(index), fromScratch(document));
    });
  });
}
