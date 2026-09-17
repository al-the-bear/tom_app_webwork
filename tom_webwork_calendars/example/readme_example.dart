/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

// ignore_for_file: avoid_print

import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  final section = WebworkSection(
    id: '11111111-1111-4111-8111-111111111111',
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
    content: {
      'appointments': [
        {
          'id': 'r1',
          'title': 'Weekly sync',
          'start': '2026-07-22T09:00:00Z',
          'end': '2026-07-22T10:00:00Z',
          'recurrence': 'FREQ=WEEKLY;COUNT=4',
          'exceptions': ['2026-07-29T09:00:00Z'],
        },
      ],
    },
  );

  final index = WebworkEventIndex.build(sections: [section]);
  print(index.events.length); // 1 — one stored appointment…

  // …expanded live into the occurrences of the day asked for.
  print(index.eventsOn(DateTime.utc(2026, 7, 22)).length); // 1
  print(index.eventsOn(DateTime.utc(2026, 7, 29)).length); // 0 — an exception
  print(index.eventsOn(DateTime.utc(2026, 8, 5)).single.appointment.start);
  // 2026-08-05 09:00:00.000Z
}
