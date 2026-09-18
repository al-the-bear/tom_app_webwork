/// Webwork's **calendar content type** — `table_calendar` over Webwork's own
/// appointment model (strategy §2.3 C5):
///
/// - [webworkCalendarEventKey] — the widget key one occurrence of a series
///   carries. The index that produces the events (`WebworkEventIndex` /
///   `WebworkCalendarEvent`, aggregating §5.3 calendar sections and §6.1
///   sidecar-collaboration appointments keyed by section UUID) is in
///   `tom_webwork_core`: the D9 §6.2 export reads it from the shell, which may
///   not name this package. Only the key needs a widget tree.
/// - [WebworkCalendarView] — the `table_calendar` wiring: month / two-week /
///   week formats plus a selected-day event list, the C4/o overlay pattern
///   (selecting an event opens its section over the calendar), and the D9 §7
///   editing surface: an "add" action on the selected day and a per-row
///   occurrence menu carrying the §4.4 actions.
/// - [WebworkAppointmentEditor] / [showWebworkAppointmentEditor] — the §7
///   overlay: title, all-day toggle, start/end fields with `end >= start`,
///   location, description, and the repeat control.
/// - [WebworkRecurrenceField] — the §4.1 repeat control. It emits only rules
///   the expander can read back, and shows a rule outside the subset
///   read-only with a custom-recurrence badge (§4.3, degrade never delete).
/// - [WebworkDateField] / [WebworkTimeField] — the canonical-form instant
///   fields the overlay is built from.
/// - iCalendar (RFC 5545) export/import lives in `tom_webwork_core`
///   (`WebworkICalendarCodec`); `WebworkEventIndex.toICalEvents` bridges to
///   it with the section anchors preserved.
///
/// The **model** half of editing is in `tom_webwork_core`, not here:
/// `WebworkRecurrenceRule.format`, `WebworkOccurrenceEdit` and
/// `WebworkAppointmentEditing.setAllDay` are string and list transforms that
/// the plain-Dart D16 sync and D35 agent tools need without a widget binding
/// (D8 §3.3, D-WONEPRP2-1). This package is scoped to what needs a widget
/// tree.
///
/// License: GPL-3.0-or-later.
library;

export 'src/appointment_editor.dart';
export 'src/calendar_view.dart';
export 'src/datetime_fields.dart';
export 'src/event_key.dart';
export 'src/recurrence_field.dart';
