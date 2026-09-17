# tom_webwork_calendars

Webwork's **calendar content type** — `table_calendar` over Webwork's own
appointment model (D9, strategy §2.3 C5):

- **`WebworkEventIndex` / `WebworkCalendarEvent`** — aggregates the two places
  an appointment can live into one queryable set: a calendar section's §5.3
  body, and the §6.1 sidecar collaboration file (section-anchored appointments,
  keyed by section UUID). It reads the D11 §3 `WebworkAnnotationStore`
  interface rather than a concrete sidecar, so a GitHub-Issues-backed folder
  aggregates identically. In both cases "open the event" means "open that
  section".
- **Live recurrence expansion (§4.2)** — `eventsOn` expands a series into
  occurrences carrying *that occurrence's* start and end, honouring
  `exceptions`; a multi-day appointment appears on every day it spans. Nothing
  is materialized into storage.
- **`WebworkCalendarView`** — the `table_calendar` wiring: month / two-week /
  week formats plus a selected-day event list, and the overlay pattern —
  selecting an event opens its section over the calendar, rendered by
  Webwork's own scope-aware renderer.
- **iCalendar (RFC 5545)** export/import lives in `tom_webwork_core`
  (`WebworkICalendarCodec`), because the codec is needed with no Flutter in
  scope; `WebworkEventIndex.toICalEvents` bridges to it with the
  `X-WEBWORK-SECTION` anchors preserved.

## Entry point

`package:tom_webwork_calendars/tom_webwork_calendars.dart` — the only one. It
pulls in `table_calendar` and Flutter; the appointment model, the codec and the
iCalendar codec are all in `tom_webwork_core` and need neither.

## Example

```dart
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
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D9; strategy §2.3 C5, §5.3, §6.1).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
