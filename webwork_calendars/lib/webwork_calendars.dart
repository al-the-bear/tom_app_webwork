/// Webwork's **calendar content type** — `table_calendar` over Webwork's own
/// appointment model (strategy §2.3 C5, validated by the swb4 experiment):
///
/// - [WebworkEventIndex] / [WebworkCalendarEvent] — aggregates §5.3 calendar
///   sections and §6.1 sidecar-collaboration appointments (keyed by section
///   UUID) into one queryable event set.
/// - [WebworkCalendarView] — the `table_calendar` wiring: month / two-week /
///   week formats plus a selected-day event list, and the C4/o overlay
///   pattern (selecting an event opens its section over the calendar).
/// - iCalendar (RFC 5545) export/import lives in `webwork_core`
///   (`WebworkICalendarCodec`); [WebworkEventIndex.toICalEvents] bridges to
///   it with the section anchors preserved.
///
/// License: GPL-3.0-or-later.
library;

export 'src/calendar_view.dart';
export 'src/event_index.dart';
