import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:flutter/widgets.dart';
import 'package:tom_core_query/tom_core_query.dart';

/// The widget key an occurrence of [appointmentId] starting at
/// [occurrenceStart] carries — the one definition, shared by the view and by
/// anything looking a row up.
///
/// Two occurrences of one recurring series can land on the same day, so the
/// appointment id alone does not identify a row in a day list.
///
/// It lives here rather than on the index entry because a widget key is
/// the one part of the event index that genuinely needs a widget tree — the
/// index itself is in `tom_webwork_core`, where the D9 §6.2 export and the
/// plain-Dart consumers can reach it.
ValueKey<String> webworkCalendarEventKey(
        String appointmentId, DateTime occurrenceStart) =>
    ValueKey('event-$appointmentId@'
        '${occurrenceStart.toUtc().toIso8601String()}');

/// [webworkCalendarEventKey] for this event's own occurrence.
extension WebworkCalendarEventKey on TomIndexEntry<CalendarAppointment> {
  ValueKey<String> get key =>
      webworkCalendarEventKey(payload.id, payload.start);
}
