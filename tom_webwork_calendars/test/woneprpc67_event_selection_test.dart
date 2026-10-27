/// woneprpc67 — the calendar reports the tapped appointment as a D2 §4.1 block
/// anchor, and reports **nothing** for the ones that are not its own.
///
/// This view is the one of the four whose contents are not a projection of a
/// single body. `WebworkEventIndex` aggregates the calendar section's own §5.3
/// appointments *and* the folder's §6.1 sidecar appointments, which are
/// anchored on other sections entirely and live in the collaboration store
/// rather than in any `content.appointments`. A reporter that forwarded
/// whatever row was tapped would therefore hand the shell an id belonging to a
/// different section — an anchor that resolves nowhere, on a section that
/// never held it.
///
/// So both halves are checked before reporting: the event must come from this
/// section, and its id must resolve in this section's body.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/frame.dart';

const idCal = '11111111-6767-4111-8111-111111111111';
const idTodo = '22222222-6767-4222-8222-222222222222';

WebworkSection calendarSection() => WebworkSection(
  id: idCal,
  headline: 'Team calendar',
  type: WebworkSectionType.calendar,
  content: {
    'appointments': [
      {
        'id': 'a1',
        'title': 'Review',
        'start': wire(2026, 7, 22, 9),
        'end': wire(2026, 7, 22, 10),
      },
    ],
  },
);

WebworkSection todoSection() => WebworkSection(
  id: idTodo,
  headline: 'Launch',
  type: WebworkSectionType.todo,
  content: const {'items': []},
);

/// A §6.1 sidecar appointment, anchored on the **todo** section — the case a
/// naive reporter gets wrong, because it shows up in this calendar's day list.
Future<WebworkAnnotationStore> annotationStore() async {
  final collab = WebworkCollaboration();
  collab
      .bucketFor(idTodo)
      .appointments
      .add(
        CalendarAppointment(
          id: 'c1',
          title: 'Launch review meeting',
          start: at(2026, 7, 22, 14),
          end: at(2026, 7, 22, 15),
        ),
      );
  // Carries the id `a1`, which this calendar's own body also uses. Nothing
  // forbids that: a sidecar appointment's id is minted in the collaboration
  // store and has never been coordinated with any section body. It is what
  // separates the two halves of the reporter's guard — "does this id resolve
  // here" alone says yes about an appointment belonging to another section
  // entirely, and would anchor a comment on the wrong one.
  collab
      .bucketFor(idTodo)
      .appointments
      .add(
        CalendarAppointment(
          id: 'a1',
          title: 'Collides with the body',
          start: at(2026, 7, 22, 12),
          end: at(2026, 7, 22, 13),
        ),
      );
  final medium = TomMemoryBundleMedium();
  await medium.writeString(
    WebworkCollaborationFiles.yaml,
    const WebworkCollaborationCodec().encode(collab),
  );
  final store = WebworkSidecarAnnotationStore(
    medium: medium,
    scope: WebworkAnnotationScope('memory:c67'),
  );
  await store.load();
  return store;
}

WebworkSection? resolve(WebworkRef ref) => switch (ref.sectionId) {
  idCal => calendarSection(),
  idTodo => todoSection(),
  _ => null,
};

WebworkRenderScope testScope() => WebworkRenderScope(
  document: WebworkDocument(rootId: 'host'),
  registry: WebworkContentViewRegistry(),
  resolver: resolve,
);

Finder row(String appointmentId, DateTime start) =>
    find.byKey(webworkCalendarEventKey(appointmentId, start));

void main() {
  group('woneprpc67 the calendar reports the tapped appointment', () {
    late List<String?> reports;
    late WebworkSection section;

    Future<void> pumpCalendar(
      WidgetTester tester, {
      bool readOnly = false,
    }) async {
      // Tall enough for the month grid *and* the whole day list: three of
      // these cases turn on a specific row being tappable, and a row below
      // the fold fails them for a reason that has nothing to do with the
      // reporting under test.
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      reports = <String?>[];
      section = calendarSection();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WebworkCalendarView(
              annotations: await annotationStore(),
              section: section,
              scope: testScope(),
              clock: deviceClockOn(day(2026, 7, 22)),
              onBlockSelected: reports.add,
              readOnly: readOnly,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('C67-26: this section\'s own appointment quotes [0921]', (
      tester,
    ) async {
      await pumpCalendar(tester);
      await tester.tap(row('a1', at(2026, 7, 22, 9)));
      await tester.pumpAndSettle();

      expect(reports.last, 'a1');
      expect(
        webworkSectionPlainText(section, blockId: 'a1'),
        contains('Review'),
      );
    });

    testWidgets(
      'C67-27: a sidecar appointment reports null, not its id [0921]',
      (tester) async {
        await pumpCalendar(tester);
        // It is on the same day list and looks identical to the user — and it
        // belongs to the todo section, whose body this calendar is not.
        expect(
          find.text('Launch review meeting'),
          findsOneWidget,
          reason: 'the premise: the aggregated row is actually shown here',
        );

        await tester.tap(row('c1', at(2026, 7, 22, 14)));
        await tester.pumpAndSettle();

        expect(
          reports.where((id) => id != null),
          isEmpty,
          reason:
              'reporting it would anchor an annotation on this section '
              'with an id only another section could resolve',
        );
      },
    );

    testWidgets('C67-27b: a colliding sidecar id is still not ours [0921]', (
      tester,
    ) async {
      await pumpCalendar(tester);
      final colliding = row('a1', at(2026, 7, 22, 12));
      expect(
        colliding,
        findsOneWidget,
        reason:
            'the premise: an appointment with this section\'s own id, '
            'from another section, is on this day list',
      );
      expect(find.text('Collides with the body'), findsOneWidget);

      await tester.tap(colliding);
      await tester.pumpAndSettle();

      expect(
        reports.where((id) => id != null),
        isEmpty,
        reason:
            'the id resolves in this body, and the appointment tapped is '
            'not the one it resolves to — so resolvability alone is not '
            'enough and the event\'s own section has to be checked',
      );
    });

    testWidgets('C67-28: tapping the same event twice reports once [0921]', (
      tester,
    ) async {
      await pumpCalendar(tester);
      await tester.tap(row('a1', at(2026, 7, 22, 9)));
      await tester.pumpAndSettle();
      final after = reports.length;
      // Close the editor the first tap opened, then tap the same row again.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(row('a1', at(2026, 7, 22, 9)));
      await tester.pumpAndSettle();
      expect(reports.length, after);
    });

    testWidgets('C67-29b: a calendar renders where nothing bounds it [0921]', (
      tester,
    ) async {
      // The §3.7 section frame lays a body out inside a `Column`, which gives
      // every non-flex child an unbounded height. A body built around
      // `Expanded` does not merely look wrong there — it asserts during
      // layout, so the section renders as a red box wherever it is embedded,
      // and no ancestor can fix it because the frame's own `Column`
      // re-unbounds whatever an ancestor decided.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WebworkCalendarView(
                section: calendarSection(),
                scope: testScope(),
                clock: deviceClockOn(day(2026, 7, 22)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text('Review'),
        findsOneWidget,
        reason: 'it has to actually render, not merely avoid throwing',
      );
    });

    testWidgets('C67-29c: the overlay opens on a calendar section [0921]', (
      tester,
    ) async {
      // An event on a calendar section resolves to *that same section*, so
      // the overlay routinely contains a calendar. This is the case the
      // unbounded-height defect was reachable from in the running app.
      //
      // Read-only, because in a view that can write, tapping its own
      // appointment opens the appointment editor (D9 §7) instead.
      await pumpCalendar(tester, readOnly: true);
      await tester.tap(row('a1', at(2026, 7, 22, 9)));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('overlay-close')), findsOneWidget);
    });

    testWidgets('C67-29: disposing clears the anchor [0921]', (tester) async {
      await pumpCalendar(tester);
      await tester.tap(row('a1', at(2026, 7, 22, 9)));
      await tester.pumpAndSettle();
      expect(reports.last, 'a1');

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      expect(reports.last, isNull);
    });
  });
}
