import 'package:tom_webwork_core/tom_webwork_core.dart';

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
/// one queryable event set — the model behind [WebworkCalendarView].
class WebworkEventIndex {
  static const _codec = WebworkCalendarCodec();

  final List<WebworkCalendarEvent> events;

  WebworkEventIndex._(this.events);

  /// Builds the index from the open documents' calendar [sections] and the
  /// folder's [collaboration] store (if present).
  factory WebworkEventIndex.build({
    List<WebworkSection> sections = const [],
    WebworkCollaboration? collaboration,
  }) {
    final events = <WebworkCalendarEvent>[
      for (final section in sections)
        for (final appointment in _codec.appointmentsFromSection(section))
          WebworkCalendarEvent(
            appointment: appointment,
            sectionId: section.id,
            source: WebworkEventSource.section,
          ),
      if (collaboration != null)
        for (final (sectionId, appointment) in collaboration.allAppointments)
          WebworkCalendarEvent(
            appointment: appointment,
            sectionId: sectionId,
            source: WebworkEventSource.collaboration,
          ),
    ];
    events.sort((a, b) {
      final byStart = a.appointment.start.compareTo(b.appointment.start);
      if (byStart != 0) return byStart;
      return a.appointment.id.compareTo(b.appointment.id);
    });
    return WebworkEventIndex._(events);
  }

  /// Events touching the UTC calendar day of [day] (multi-day appointments
  /// appear on every day they span).
  List<WebworkCalendarEvent> eventsOn(DateTime day) =>
      [for (final e in events) if (e.appointment.occursOn(day)) e];

  /// The events as iCalendar export entries (section anchor preserved).
  List<WebworkICalEvent> toICalEvents() => [
        for (final e in events)
          WebworkICalEvent(
            appointment: e.appointment,
            sectionId: e.sectionId,
          ),
      ];
}
