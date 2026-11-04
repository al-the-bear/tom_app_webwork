# tom_webwork_calendars

Webwork's **calendar content type** — `table_calendar` over the
`tom_calendar_model` appointment model (D9, strategy §2.3 C5):

- **The timezone boundary (D9 §3.2)** — every surface reads "now" and the
  reader's frame from one `CalendarClock`: `WebworkCalendarView.clock`, which
  the content-view registration sets to the app state's clock — the device's
  clock and zone (`CalendarClock.system`) unless a host or a test supplies
  another. `tom_reusable_ui`'s `TomDateField` and `TomTimeField` are where UTC storage
  becomes the reader's display and back, through the `frame` they are given:
  `frame.wall` for what is shown, `frame.instant` for what is emitted. They
  are the **only** place it happens — the model, the codec and the §4.2
  expander stay UTC-only, which is what keeps a sync job and an agent
  deterministic. The exception is §3.3: an all-day value is timezone-free, so
  `TomDateField` is given `CalendarTimeFrame.utc` for it, because putting a
  date-only instant through an offset moves the day itself. The grid follows:
  `WebworkCalendarView` opens on the clock's today, holds its focused and
  selected days as dates in the clock's frame and asks
  `WebworkEventIndex.eventsOnDayIn(date, frame)`, since a month cell asking
  the UTC question paints a 23:00 event one square to the left. A square is a
  **date**: the grid names it by year, month and day, and those fields are
  taken as they are rather than read as a moment, which west of UTC would be
  the evening before.

  Where the editor turns an instant into a day it passes the clock's frame
  to the core transform — the all-day toggle, a series replaced in the other
  form — so the day produced is the day its own date field was showing. The
  repeat control does the same for the days a rule names: a timed series is
  stored against its UTC start, so `BYDAY` is a UTC weekday, and the control
  shows and takes the reader's, converting by the day the two differ at the
  series start. "Until" is a day, and a timed series ends when that day ends
  in the frame.

  The day list and the editor say a time with
  `calendarDescribeTimes(…, local: clock.frame)`: in UTC, in the reader's
  frame, and where the appointment was created when that is a third place.
  An appointment made here records the frame's offset as its `createdIn`.

  **The suite asserts in the device's frame and says so.** A test that says
  "these events are on the 22nd" is speaking of the day a user reads, so its
  fixtures are wall-clock times on this machine — `at(2026, 7, 22, 9)` in
  `test/support/frame.dart` — and everything compared with them is derived
  from the same expression. The wire form is tested apart from any day, on
  literal strings. `tool/test_in_zones.sh` runs the suite once per zone from
  UTC-11 to UTC+14; a machine has one zone, and a day read in the wrong frame
  shows only in the others.
- **`webworkCalendarEventKey`** — the widget key one *occurrence* carries.
  Per-occurrence rather than per-appointment, because a weekly series paints
  several rows in a month and they cannot share a key. It is the only part of
  the event index that needs a widget tree, which is why it is the only part
  that lives here.
- **`WebworkEventIndex` and its entries are in `tom_webwork_core`** —
  the aggregation of the two places an appointment can live (a calendar
  section's §5.3 body, and the §6.1 sidecar collaboration file keyed by section
  UUID) plus the §4.2 live recurrence expansion. They moved there for the same
  reason the model did: the D9 §6.2 export is driven from `tom_webwork_ui`,
  which may not name a content-type package, so a shell that needed the
  aggregate could only have computed it a second time. In both cases "open the
  event" means "open that section".
- **`WebworkCalendarView`** — the `table_calendar` wiring: month / two-week /
  week formats plus a selected-day event list. A tap does what D9 §7 says:
  on an **empty day** it creates an appointment there (the editor opens on
  that day at 09:00 local, with a fresh UUID); on a **standalone** appointment
  it opens the appointment editor (`tom_reusable_ui`'s `showTomAppointmentEditor`); on an **occurrence of a series** it opens
  the §4.4 four-action menu at the row — edit or delete this occurrence, edit
  or delete the series — because which of the two the user means is theirs to
  say. The same menu is the row's trailing button. The add button is the
  D12 §3.3 table's `webwork.calendar.addAppointment` (its label and icon), and
  the view hands that action to the table through `onActionFocus`, performed
  on the selected day — so the frame's overflow menu and Forge's command
  reach the same editor. An event the view cannot
  write — a §6.1 sidecar appointment, or anything in a `readOnly` view — opens
  its section over the calendar instead (the overlay pattern), rendered by
  Webwork's own scope-aware renderer. A series whose rule is outside the §4.1
  subset carries the **custom-recurrence badge** on its day-list row and its
  grid marker, as in the editor, where the rule is shown read-only and saved
  back byte-for-byte (§4.3). It is given the calendar `section` and
  the folder's D11 store, and **owns** its index: built once per section and
  store, then followed from the document's change stream (filtered to this
  section) and the store's, so an edit, an undo or a sidecar appointment
  reaches the day list with no rebuild and a parent rebuild keeps it.
  It fills a height it is given when there is room for the format row, the
  grid and a line of the day list (`WebworkCalendarView.minimumFillHeight`);
  below that, and where nothing bounds it, it takes its natural height and
  scrolls — a D5 §5 merge pane bounds a body far shorter than a month grid —
  and its format controls wrap rather than run off a narrow pane.
  The grid's header, weekday row, day numbers, today, the selection and the
  markers take their colours from the theme's colour scheme rather than
  `table_calendar`'s fixed light-theme palette, so the grid reads in both
  themes.
- **iCalendar (RFC 5545)** export/import is `tom_calendar_model`'s
  `ICalendarCodec`, with Webwork's dialect (`WebworkICalendarCodec`) in
  `tom_webwork_core`, because the codec is needed with no Flutter in scope; `WebworkEventIndex.toICalEvents` (also core) bridges to it with the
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

  // The index itself is `tom_webwork_core`'s — the D9 §6.2 export reads it
  // from the shell, which may not name this package.
  final index = WebworkEventIndex.build(sections: [section]);
  print(index.entries.length); // 1 — one stored appointment…

  // …expanded live into the occurrences of the day asked for.
  print(index.eventsOn(DateTime.utc(2026, 7, 22)).length); // 1
  print(index.eventsOn(DateTime.utc(2026, 7, 29)).length); // 0 — an exception
  final occurrence = index.eventsOn(DateTime.utc(2026, 8, 5)).single;
  print(occurrence.payload.start); // 2026-08-05 09:00:00.000Z

  // What this package adds: the widget key that occurrence carries, which is
  // per-occurrence rather than per-appointment — a weekly series paints four
  // rows and they cannot share one key.
  print(occurrence.key.value); // event-r1@2026-08-05T09:00:00.000Z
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
