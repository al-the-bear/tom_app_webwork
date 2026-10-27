/// woneprpd120 — the calendar section editor follows its index instead of
/// rebuilding it.
///
/// The view builds its index once per (section, store) and converges it from
/// the document's §8.2 stream and the D11 store's change stream. What is
/// observable: an appointment written through the §2.3 API reaches the day
/// list with the **same** index object; a sidecar appointment added through
/// the store reaches the same list; a parent rebuild keeps the index; and
/// dispose stops following.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/frame.dart';

const idRoot = '00000000-0000-4000-8000-000000001201';
const idCal = '00000000-0000-4000-8000-000000001202';
const idOther = '00000000-0000-4000-8000-000000001203';

/// [h] o'clock on the 22nd **on this machine's clock** — the day the view
/// opens on is a local day (D9 §3.2), so a UTC literal would land on the 23rd
/// in UTC+14 and the list under test would be empty there.
DateTime at(int h) => DateTime(2026, 7, 22, h).toUtc();

WebworkDocument _document() => WebworkDocument.of(rootId: idRoot, sections: [
  WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: idCal)),
      WebworkChild(ref: WebworkRef(sectionId: idOther)),
    ],
  ),
  WebworkSection(
    id: idCal,
    headline: 'Calendar',
    type: WebworkSectionType.calendar,
    content: const {'appointments': <Object?>[]},
  ),
  WebworkSection(
    id: idOther,
    headline: 'Another calendar',
    type: WebworkSectionType.calendar,
    content: const {'appointments': <Object?>[]},
  ),
]);

CalendarAppointment _appointment(String id, String title) =>
    CalendarAppointment(id: id, title: title, start: at(12), end: at(13));

Future<WebworkAnnotationStore> _store() async {
  final store = WebworkSidecarAnnotationStore(
    medium: TomMemoryBundleMedium(),
    scope: WebworkAnnotationScope('memory:woneprpd120'),
  );
  await store.load();
  return store;
}

Widget _host(WebworkSection section, {WebworkAnnotationStore? store}) =>
    MaterialApp(
      home: Scaffold(
        body: WebworkCalendarView(
          section: section,
          annotations: store,
          scope: WebworkRenderScope(
            document: section.document!,
            registry: WebworkContentViewRegistry(),
            resolver: (ref) => section.document!.resolveRef(ref),
          ),
          clock: deviceClockOn(DateTime(2026, 7, 22)),
        ),
      ),
    );

WebworkCalendarViewState _state(WidgetTester tester) =>
    tester.state<WebworkCalendarViewState>(find.byType(WebworkCalendarView));

void main() {
  const codec = WebworkCalendarCodec();

  group('WONEPRPD120 the calendar editor follows its index', () {
    testWidgets(
      'WONEPRPD120-1: an appointment written through the mutation API '
      'reaches the day list with the same index [0930]',
      (tester) async {
        final doc = _document();
        final section = doc.sections[idCal]!;
        await tester.pumpWidget(_host(section));
        final before = _state(tester).index;

        codec.storeAppointmentsInSection(section, [
          _appointment('a1', 'Standup'),
        ], label: 'Add appointment');
        await tester.pump();

        expect(find.text('Standup'), findsOneWidget);
        expect(
          identical(_state(tester).index, before),
          isTrue,
          reason: 'converged, not rebuilt',
        );

        // An undo is a write too, and must be followed the same way.
        final stack = WebworkUndoStack(doc);
        addTearDown(stack.dispose);
        codec.storeAppointmentsInSection(section, [
          _appointment('a1', 'Standup'),
          _appointment('a2', 'Lunch'),
        ], label: 'Add appointment');
        await tester.pump();
        expect(find.text('Lunch'), findsOneWidget);
        await stack.undo();
        await tester.pump();
        expect(find.text('Lunch'), findsNothing);
      },
    );

    testWidgets(
      'WONEPRPD120-2: another calendar section of the document stays out '
      '[0930]',
      (tester) async {
        final doc = _document();
        await tester.pumpWidget(_host(doc.sections[idCal]!));
        codec.storeAppointmentsInSection(doc.sections[idOther]!, [
          _appointment('o1', 'Elsewhere'),
        ], label: 'Add appointment');
        await tester.pump();
        expect(
          find.text('Elsewhere'),
          findsNothing,
          reason: 'this editor shows its own section, not the document',
        );
      },
    );

    testWidgets(
      'WONEPRPD120-3: a sidecar appointment added through the store reaches '
      'the list [0930]',
      (tester) async {
        final doc = _document();
        final store = await tester.runAsync(_store);
        await tester.pumpWidget(_host(doc.sections[idCal]!, store: store));

        await tester.runAsync(
          () => store!.addAppointment(
            idOther,
            _appointment('s1', 'Anchored review'),
          ),
        );
        await tester.pump();
        expect(find.text('Anchored review'), findsOneWidget);
      },
    );

    testWidgets(
      'WONEPRPD120-4: a parent rebuild keeps the followed index [0930]',
      (tester) async {
        final doc = _document();
        final section = doc.sections[idCal]!;
        await tester.pumpWidget(_host(section));
        final before = _state(tester).index;
        await tester.pumpWidget(_host(section));
        expect(identical(_state(tester).index, before), isTrue);
      },
    );

    testWidgets('WONEPRPD120-5: dispose stops following [0930]', (
      tester,
    ) async {
      final doc = _document();
      await tester.pumpWidget(_host(doc.sections[idCal]!));
      final state = _state(tester);
      expect(state.isFollowing, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(state.isFollowing, isFalse);
    });
  });
}
