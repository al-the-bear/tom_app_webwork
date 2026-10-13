/// woneqr45 item 4 — a calendar drawn where there is little room.
///
/// The D5 §5 merge view divides its dialog between three sides and a result,
/// so a calendar conflict handed to it (seam S13) is drawn four times in
/// panes far shorter and narrower than the calendar's own month grid. The
/// view filled any bound it was given and overflowed both ways: the column
/// below the grid, and the row of format buttons beside it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/frame.dart';

const idCal = '45450000-0000-4000-8000-000000000001';

WebworkSection calendarSection() => WebworkSection(
      id: idCal,
      headline: 'Team calendar',
      type: WebworkSectionType.calendar,
      content: {
        'appointments': [
          {
            'id': 'a1',
            'title': 'Review',
            'allDay': true,
            'start': '2026-10-05',
            'end': '2026-10-05',
          },
        ],
      },
    );

Future<void> pumpIn(WidgetTester tester, Size box) async {
  final section = calendarSection();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(
          size: box,
          child: WebworkCalendarView(
            section: section,
            scope: WebworkRenderScope(
              document: WebworkDocument(rootId: 'host'),
              registry: WebworkContentViewRegistry(),
              resolver: (ref) => ref.sectionId == idCal ? section : null,
            ),
            clock: deviceClockOn(DateTime(2026, 10, 5)),
            readOnly: true,
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEQR45-4f: under a bound shorter than the month grid the '
      'calendar scrolls instead of overflowing [1004]', (tester) async {
    await pumpIn(tester, const Size(700, 150));
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(WebworkCalendarView),
        matching: find.byType(SingleChildScrollView),
      ),
      findsOneWidget,
    );
  });

  testWidgets('WONEQR45-4g: in a pane narrower than its controls they wrap '
      '[1004]', (tester) async {
    await pumpIn(tester, const Size(240, 700));
    expect(tester.takeException(), isNull);
  });

  testWidgets('WONEQR45-4h: with room to fill it fills, and does not scroll '
      '[1004]', (tester) async {
    await pumpIn(
        tester, const Size(700, WebworkCalendarView.minimumFillHeight + 20));
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(WebworkCalendarView),
        matching: find.byType(SingleChildScrollView),
      ),
      findsNothing,
    );
    expect(tester.getSize(find.byType(WebworkCalendarView)).height,
        WebworkCalendarView.minimumFillHeight + 20);
  });
}
