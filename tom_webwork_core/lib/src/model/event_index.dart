import '../collaboration/annotation_store.dart';
import '../ical/icalendar.dart';
import 'appointment.dart';
import 'section.dart';

/// Where a calendar event came from.
enum WebworkEventSource {
  /// An appointment stored in a calendar section's §5.3 body.
  section,

  /// A section-anchored appointment from the §6.1 sidecar collaboration file.
  collaboration,
}

/// One event on the calendar: an appointment plus the section it belongs to.
///
/// For [WebworkEventSource.section] events, [sectionId] is the calendar
/// section holding the appointment; for [WebworkEventSource.collaboration]
/// events it is the section the appointment is *anchored on* — in both cases
/// "open the event" means "open that section".
class WebworkCalendarEvent {
  final WebworkAppointment appointment;
  final String sectionId;
  final WebworkEventSource source;

  const WebworkCalendarEvent({
    required this.appointment,
    required this.sectionId,
    required this.source,
  });

  @override
  bool operator ==(Object other) =>
      other is WebworkCalendarEvent &&
      other.appointment == appointment &&
      other.sectionId == sectionId &&
      other.source == source;

  @override
  int get hashCode => Object.hash(appointment, sectionId, source);

  @override
  String toString() =>
      'WebworkCalendarEvent(${source.name} $sectionId ${appointment.id})';
}

/// Aggregates §5.3 calendar sections and the §6.1 collaboration sidecar into
/// one queryable event set.
///
/// **In core, not in `tom_webwork_calendars`, because two of its consumers have
/// no widget tree.** It is the calendar's cross-cutting index, and the rule the
/// product follows is that a type's model, codec and cross-cutting index live
/// here while only the Flutter-bearing editor lives in the type package
/// (D-WONEPRP2-1, which `WebworkTodoIndex` already obeys). The D9 §6.2 export
/// is what made the omission matter: `tom_webwork_ui` may not name a
/// content-type package (seam S26), so a shell-level export that needed the
/// aggregate could only have got it by computing it a second time.
///
/// The one thing that stayed behind is the widget key for an occurrence
/// (`webworkCalendarEventKey`), which is exactly the part that needs a widget
/// tree.
class WebworkEventIndex {
  static const _codec = WebworkCalendarCodec();

  final List<WebworkCalendarEvent> events;

  /// The inputs this index projects, kept so it can [rebuild].
  final List<WebworkSection> _sections;
  final WebworkAnnotationStore? _annotations;

  WebworkEventIndex._(this.events, this._sections, this._annotations);

  /// Re-projects the same inputs.
  ///
  /// Sections are mutable, so an edit that writes back through
  /// [WebworkCalendarCodec] changes what the inputs hold without changing
  /// *which* inputs they are. Re-projecting is therefore the whole refresh —
  /// the same recompute-don't-patch shape the D8 board projection uses, and the
  /// reason an edit and a reload cannot drift apart.
  WebworkEventIndex rebuild() =>
      WebworkEventIndex.build(sections: _sections, annotations: _annotations);

  /// Builds the index from the open documents' [sections] and the folder's
  /// [annotations] store (if present).
  ///
  /// **Takes a mixed section list and keeps the calendars**, exactly as
  /// `WebworkTodoIndex.build` takes one and keeps the todo lists. It used to
  /// require the caller to pre-filter — `WebworkCalendarCodec` throws when
  /// asked a container for its appointments, and that throw is right, because
  /// asking one is a caller error. Asking an *aggregator* for the events in a
  /// document is not: every caller had to remember the same filter, and
  /// `woneprpc64` tripped over the omission on its first use. The codec's
  /// contract is unchanged; what moved is who applies it.
  ///
  /// [annotations] is the D11 §3 interface, not a `WebworkCollaboration`: a
  /// GitHub-Issues-backed folder must aggregate exactly like a sidecar one
  /// (D11 §8), and the calendar has no business knowing which is in play. The
  /// store must already be loaded — `allSections()` is read-through and
  /// synchronous by contract.
  factory WebworkEventIndex.build({
    List<WebworkSection> sections = const [],
    WebworkAnnotationStore? annotations,
  }) {
    final events = <WebworkCalendarEvent>[
      for (final section in sections)
        if (section.type == WebworkSectionType.calendar)
          for (final appointment in _codec.appointmentsFromSection(section))
            WebworkCalendarEvent(
              appointment: appointment,
              sectionId: section.id,
              source: WebworkEventSource.section,
            ),
      if (annotations != null)
        for (final bucket in annotations.allSections())
          for (final appointment in bucket.value.appointments)
            WebworkCalendarEvent(
              appointment: appointment,
              sectionId: bucket.key,
              source: WebworkEventSource.collaboration,
            ),
    ];
    events.sort(_byStartThenId);
    return WebworkEventIndex._(events, sections, annotations);
  }

  /// The **stored** appointment behind [appointmentId] — the series, with its
  /// recurrence and exceptions, not the occurrence a day list paints.
  ///
  /// [eventsOn] materializes each occurrence as a standalone appointment
  /// (D9 §4.2), so a row alone cannot answer "does this repeat?". The §4.4
  /// occurrence actions all need the series, and this is where they get it.
  WebworkAppointment? seriesOf(String appointmentId) {
    for (final e in events) {
      if (e.appointment.id == appointmentId) return e.appointment;
    }
    return null;
  }

  /// Events occurring on the UTC calendar day of [day].
  ///
  /// Recurring series are expanded live (D9 §4.2) and each occurrence is
  /// materialized as its own event carrying *that occurrence's* start and
  /// end — otherwise a weekly meeting would paint its first start on every
  /// day it recurs. Multi-day appointments appear on every day they span.
  List<WebworkCalendarEvent> eventsOn(DateTime day) {
    final result = <WebworkCalendarEvent>[
      for (final e in events)
        for (final occurrence in e.appointment.occurrencesOn(day))
          WebworkCalendarEvent(
            appointment: occurrence,
            sectionId: e.sectionId,
            source: e.source,
          ),
    ];
    result.sort(_byStartThenId);
    return result;
  }

  /// Events occurring on the **local** calendar day of [day] — the D9 §3.2
  /// display form of [eventsOn].
  ///
  /// `eventsOn` answers in UTC days, which is the right answer for storage and
  /// the wrong one for a calendar grid: an event at 23:00 in UTC+8 is stored on
  /// the previous UTC day, so a month cell that asked `eventsOn` would paint
  /// its marker one square to the left. This asks the same question about the
  /// day the user is looking at.
  ///
  /// **All-day events are exempt (§3.3).** They are timezone-free, so they are
  /// matched against the *stored* date of [day] rather than against a local
  /// window — converting a date-only instant through an offset moves the day
  /// itself, which is exactly what §3.3 forbids.
  ///
  /// The §4.2 expander is untouched and stays UTC-only: this computes the UTC
  /// window the local day occupies and asks the expander about that.
  List<WebworkCalendarEvent> eventsOnLocalDay(DateTime day) {
    final local = day.isUtc ? day.toLocal() : day;
    final from = DateTime(local.year, local.month, local.day);
    final to = from.add(const Duration(days: 1));
    final utcDay = DateTime.utc(day.year, day.month, day.day);

    final result = <WebworkCalendarEvent>[];
    for (final e in events) {
      if (e.appointment.allDay) {
        for (final occurrence in e.appointment.occurrencesOn(utcDay)) {
          result.add(
            WebworkCalendarEvent(
              appointment: occurrence,
              sectionId: e.sectionId,
              source: e.source,
            ),
          );
        }
        continue;
      }
      // One duration of slack before the window, for the same reason
      // `occurrencesOn` opens early: a long occurrence can start before the day
      // and still cover it.
      final starts = e.appointment.occurrencesIn(
        from.toUtc().subtract(e.appointment.duration),
        to.toUtc(),
      );
      for (final start in starts) {
        final occurrence = e.appointment.occurrenceAt(start);
        // Half-open interval overlap: `[start, end)` against `[from, to)`.
        // An occurrence that ends exactly at local midnight belongs to the day
        // it ran in, not to the next one — so the end must be strictly after
        // the window opens. The second disjunct is for a **zero-duration**
        // appointment, whose end is its start: without it a 09:00–09:00 event
        // would fail its own day's test.
        final windowFrom = from.toUtc();
        final windowTo = to.toUtc();
        final covers =
            occurrence.start.isBefore(windowTo) &&
            (occurrence.end.isAfter(windowFrom) ||
                !occurrence.start.isBefore(windowFrom));
        if (!covers) continue;
        result.add(
          WebworkCalendarEvent(
            appointment: occurrence,
            sectionId: e.sectionId,
            source: e.source,
          ),
        );
      }
    }
    result.sort(_byStartThenId);
    return result;
  }

  static int _byStartThenId(WebworkCalendarEvent a, WebworkCalendarEvent b) {
    final byStart = a.appointment.start.compareTo(b.appointment.start);
    return byStart != 0
        ? byStart
        : a.appointment.id.compareTo(b.appointment.id);
  }

  /// The events as iCalendar export entries (section anchor preserved).
  List<WebworkICalEvent> toICalEvents() => [
    for (final e in events)
      WebworkICalEvent(appointment: e.appointment, sectionId: e.sectionId),
  ];
}
