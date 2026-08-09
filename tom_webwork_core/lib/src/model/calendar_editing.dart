/// The model half of D9 §4.4 occurrence actions and §2.2 all-day conversion.
///
/// The rule could be parsed and expanded since the calendar type landed, but
/// nothing could *write* one. Both halves of that gap are model concerns — a
/// rule is a string transform ([WebworkRecurrenceRule.format]) and an
/// occurrence action is a list transform — so they live here rather than in
/// the Flutter editor. That keeps them testable without a widget binding and
/// reachable by the plain-Dart D16 sync and D35 agent tools, which need to
/// cancel an occurrence for reasons that have nothing to do with a dialog.
///
/// Every operation here is **pure**: it takes the appointment list a calendar
/// body holds and returns a new one. The caller writes the result back through
/// [WebworkCalendarCodec] and keeps a [WebworkSectionEdit] as its inverse.
library;

import 'appointment.dart';
import 'recurrence.dart';

/// Whether the recurrence editor can present [rrule] as a set of controls.
///
/// D9 §4.3 is "degrade, never delete": a rule outside the §4.1 subset stays on
/// the appointment byte-for-byte and is shown as read-only text. This is the
/// predicate the editor branches on — and `null` is *interpretable*, because
/// "no rule" is exactly the state the controls start in when the user adds one.
class WebworkRecurrenceEditing {
  const WebworkRecurrenceEditing._();

  static bool isInterpretable(String? rrule) =>
      rrule == null || WebworkRecurrenceRule.tryParse(rrule) != null;
}

/// The D9 §4.4 occurrence actions over a calendar body's appointment list.
class WebworkOccurrenceEdit {
  const WebworkOccurrenceEdit._();

  /// Removes one occurrence of [appointmentId] by appending its start to the
  /// series' `EXDATE`s.
  ///
  /// An EXDATE rather than a "cancelled" flag, because the exclusion has to
  /// survive an iCalendar export: RFC 5545 has no way to say "this occurrence
  /// exists but is hidden", and a flag Webwork invented would vanish the first
  /// time the series was read by anything else.
  ///
  /// Idempotent — cancelling an already-cancelled occurrence is a no-op rather
  /// than a duplicate EXDATE, since the exception list is a set in all but
  /// spelling.
  ///
  /// Throws [ArgumentError] when [occurrenceStart] is not an occurrence of the
  /// series. A caller that computed the start from the rendered calendar
  /// always passes a real one; one that did not has a bug that an EXDATE
  /// matching nothing would hide.
  static List<WebworkAppointment> deleteOccurrence(
    List<WebworkAppointment> appointments, {
    required String appointmentId,
    required DateTime occurrenceStart,
  }) {
    final series = _require(appointments, appointmentId);
    final start = _requireOccurrence(series, occurrenceStart);
    if (series.exceptions.contains(start)) return List.of(appointments);
    return [
      for (final a in appointments)
        if (a.id != appointmentId)
          a
        else
          _respawn(a, exceptions: [...a.exceptions, start]),
    ];
  }

  /// Splits one occurrence out of a series as a standalone appointment.
  ///
  /// This is D9 §4.4's "edit this occurrence only", and it writes **both
  /// halves at once**: the series gains an EXDATE for [occurrenceStart] and a
  /// new non-recurring appointment carries the edited values. Two separate
  /// operations would let a save land between them and leave the day showing
  /// the occurrence twice — or not at all.
  ///
  /// The detached appointment gets [newId] (the caller mints the UUID, so the
  /// model stays free of an id generator) and keeps **no** recurrence and no
  /// exceptions of its own: an occurrence that still recurred would be a
  /// second series, not an exception to the first.
  static List<WebworkAppointment> detachOccurrence(
    List<WebworkAppointment> appointments, {
    required String appointmentId,
    required DateTime occurrenceStart,
    required WebworkAppointment edited,
    required String newId,
  }) {
    final withExdate = deleteOccurrence(
      appointments,
      appointmentId: appointmentId,
      occurrenceStart: occurrenceStart,
    );
    return [
      ...withExdate,
      WebworkAppointment(
        id: newId,
        title: edited.title,
        allDay: edited.allDay,
        start: edited.start,
        end: edited.end,
        description: edited.description,
        location: edited.location,
      ),
    ];
  }

  /// Removes the whole series — D9 §4.4's "delete all occurrences".
  static List<WebworkAppointment> deleteSeries(
    List<WebworkAppointment> appointments, {
    required String appointmentId,
  }) {
    _require(appointments, appointmentId);
    return [
      for (final a in appointments)
        if (a.id != appointmentId) a,
    ];
  }

  /// Replaces the series with [edited] — D9 §4.4's "edit all occurrences".
  ///
  /// The existing exceptions are **kept**. Re-anchoring a series does not
  /// un-cancel the occurrences the user already cancelled; §4.4 treats the
  /// exception list as belonging to the series identity, not to its timing.
  /// Exceptions that no longer name an occurrence simply stop matching, which
  /// is what RFC 5545 says a stale EXDATE does.
  static List<WebworkAppointment> replaceSeries(
    List<WebworkAppointment> appointments, {
    required String appointmentId,
    required WebworkAppointment edited,
  }) {
    final existing = _require(appointments, appointmentId);
    return [
      for (final a in appointments)
        if (a.id != appointmentId)
          a
        else
          WebworkAppointment(
            id: appointmentId,
            title: edited.title,
            allDay: edited.allDay,
            start: edited.start,
            end: edited.end,
            description: edited.description,
            location: edited.location,
            recurrence: edited.recurrence,
            exceptions: _carryOver(existing.exceptions, edited.allDay),
          ),
    ];
  }

  static WebworkAppointment _require(
      List<WebworkAppointment> appointments, String id) {
    for (final a in appointments) {
      if (a.id == id) return a;
    }
    throw ArgumentError.value(id, 'appointmentId', 'No such appointment');
  }

  /// The exceptions of a series whose all-day form may have changed, put into
  /// the form the new one requires (the constructor rejects a mismatch).
  static List<DateTime> _carryOver(List<DateTime> exceptions, bool allDay) => [
        for (final e in exceptions)
          if (allDay) DateTime.utc(e.year, e.month, e.day) else e,
      ];

  static DateTime _requireOccurrence(
      WebworkAppointment series, DateTime occurrenceStart) {
    final start = occurrenceStart.toUtc();
    // The window is the day itself: an occurrence starts at one instant, and
    // asking for a day is enough to find it without expanding a whole series.
    final day = DateTime.utc(start.year, start.month, start.day);
    final candidates = <DateTime>{
      ...series.occurrencesIn(day, day.add(const Duration(days: 1))),
      ...series.exceptions,
    };
    for (final c in candidates) {
      if (c == start) return c;
    }
    throw ArgumentError.value(occurrenceStart, 'occurrenceStart',
        'Not an occurrence of appointment ${series.id}');
  }

  static WebworkAppointment _respawn(
    WebworkAppointment a, {
    required List<DateTime> exceptions,
  }) =>
      WebworkAppointment(
        id: a.id,
        title: a.title,
        allDay: a.allDay,
        start: a.start,
        end: a.end,
        description: a.description,
        location: a.location,
        recurrence: a.recurrence,
        exceptions: exceptions,
      );
}

/// D9 §2.2 form conversion for a single appointment.
class WebworkAppointmentEditing {
  const WebworkAppointmentEditing._();

  /// The window a former all-day event is given when it becomes timed.
  ///
  /// A conversion has to choose *something*: an all-day event carries no wall
  /// clock to restore. Midnight-to-midnight would be a zero-length event on
  /// the first day, so the choice is a working day, and the user adjusts the
  /// pickers that are already open in front of them.
  static const int defaultStartHour = 9;
  static const int defaultEndHour = 17;

  /// Returns [appointment] in the requested form, or the same instance when it
  /// is already in it.
  ///
  /// **To all-day**: both ends truncate to their date, so the D9 §2.2
  /// inclusive-last-day end is the day the timed event ended on.
  ///
  /// **To timed**: the first day gets [defaultStartHour] and the **last
  /// included** day gets [defaultEndHour] — not the midnight that starts the
  /// day after, and not the midnight that starts the last day, either of which
  /// would silently shorten a multi-day event by a day.
  ///
  /// Exceptions change form alongside the event: an EXDATE has to equal an
  /// occurrence start to match one, and the occurrence starts have just moved.
  static WebworkAppointment setAllDay(
      WebworkAppointment appointment, bool allDay) {
    if (appointment.allDay == allDay) return appointment;
    DateTime convert(DateTime t, int hour) {
      final u = t.toUtc();
      return allDay
          ? DateTime.utc(u.year, u.month, u.day)
          : DateTime.utc(u.year, u.month, u.day, hour);
    }

    return WebworkAppointment(
      id: appointment.id,
      title: appointment.title,
      allDay: allDay,
      start: convert(appointment.start, defaultStartHour),
      end: convert(appointment.end, defaultEndHour),
      description: appointment.description,
      location: appointment.location,
      recurrence: appointment.recurrence,
      exceptions: [
        for (final e in appointment.exceptions) convert(e, defaultStartHour),
      ],
    );
  }
}
