import 'section.dart';

/// One appointment — the unit of the §5.3 calendar body and of the §6.1
/// sidecar-collaboration appointment annotations.
///
/// Times are **UTC at second precision**: iCalendar (RFC 5545) date-times
/// carry no milliseconds, and the deterministic YAML form must round-trip
/// byte-identically through the export path, so the model truncates on
/// construction rather than losing precision later.
class WebworkAppointment {
  /// Stable appointment id (unique within its containing body/annotation
  /// bucket; becomes the iCalendar `UID`).
  final String id;

  String title;
  DateTime start;
  DateTime end;
  String? description;
  String? location;

  WebworkAppointment({
    required this.id,
    required this.title,
    required DateTime start,
    required DateTime end,
    this.description,
    this.location,
  })  : start = _canonical(start),
        end = _canonical(end);

  static DateTime _canonical(DateTime t) {
    final utc = t.toUtc();
    return DateTime.utc(
        utc.year, utc.month, utc.day, utc.hour, utc.minute, utc.second);
  }

  /// Canonical `yyyy-MM-ddTHH:mm:ssZ` form used in the YAML bodies.
  static String encodeTime(DateTime t) {
    final u = _canonical(t);
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}-${p2(u.month)}-${p2(u.day)}'
        'T${p2(u.hour)}:${p2(u.minute)}:${p2(u.second)}Z';
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'start': encodeTime(start),
        'end': encodeTime(end),
        if (description != null) 'description': description,
        if (location != null) 'location': location,
      };

  static WebworkAppointment fromMap(Map<dynamic, dynamic> map) {
    final id = map['id'];
    final title = map['title'];
    final start = map['start'];
    final end = map['end'];
    if (id is! String || title is! String || start == null || end == null) {
      throw FormatException('Invalid appointment map: $map');
    }
    return WebworkAppointment(
      id: id,
      title: title,
      start: DateTime.parse(start.toString()),
      end: DateTime.parse(end.toString()),
      description: map['description'] as String?,
      location: map['location'] as String?,
    );
  }

  /// Whether this appointment touches the UTC calendar day of [day].
  bool occursOn(DateTime day) {
    final d = DateTime.utc(day.year, day.month, day.day);
    final firstDay = DateTime.utc(start.year, start.month, start.day);
    final lastDay = DateTime.utc(end.year, end.month, end.day);
    return !d.isBefore(firstDay) && !d.isAfter(lastDay);
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkAppointment &&
      other.id == id &&
      other.title == title &&
      other.start == start &&
      other.end == end &&
      other.description == description &&
      other.location == location;

  @override
  int get hashCode =>
      Object.hash(id, title, start, end, description, location);

  @override
  String toString() => 'WebworkAppointment($id "$title" '
      '${encodeTime(start)}..${encodeTime(end)})';
}

/// Codec between a calendar section's §5.3 body and [WebworkAppointment]s.
///
/// The body shape is `content: {appointments: [ {id, title, start, end,
/// description?, location?} ]}`. Serialization is deterministic: appointments
/// are sorted by (start, id) so every save path yields byte-identical YAML.
class WebworkCalendarCodec {
  const WebworkCalendarCodec();

  List<WebworkAppointment> appointmentsFromSection(WebworkSection section) {
    if (section.type != WebworkSectionType.calendar) {
      throw ArgumentError(
          'Section ${section.id} is ${section.type.name}, not calendar');
    }
    return appointmentsFromContent(section.content);
  }

  List<WebworkAppointment> appointmentsFromContent(
      Map<String, Object?> content) {
    final raw = content['appointments'];
    if (raw == null) return [];
    if (raw is! List) {
      throw FormatException('calendar body: "appointments" is not a list');
    }
    return [
      for (final item in raw)
        WebworkAppointment.fromMap(item as Map<dynamic, dynamic>),
    ];
  }

  Map<String, Object?> contentFromAppointments(
      List<WebworkAppointment> appointments) {
    final sorted = sortedAppointments(appointments);
    return {'appointments': [for (final a in sorted) a.toMap()]};
  }

  void storeAppointmentsInSection(
      WebworkSection section, List<WebworkAppointment> appointments) {
    if (section.type != WebworkSectionType.calendar) {
      throw ArgumentError(
          'Section ${section.id} is ${section.type.name}, not calendar');
    }
    section.content = contentFromAppointments(appointments);
  }

  /// Deterministic order: by start time, then id.
  static List<WebworkAppointment> sortedAppointments(
      List<WebworkAppointment> appointments) {
    final sorted = List.of(appointments);
    sorted.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.id.compareTo(b.id);
    });
    return sorted;
  }
}
