/// Minimal iCalendar (RFC 5545) codec for Webwork appointments.
///
/// Own implementation for the same reason as the YAML emitter: output must be
/// **deterministic** (events sorted, stable property order) so exports can be
/// compared byte-wise, and the surface Webwork needs (VEVENT with
/// UID/DTSTART/DTEND/SUMMARY/DESCRIPTION/LOCATION plus the section anchor) is
/// a fraction of any general-purpose package.
///
/// The section anchor travels as the non-standard `X-WEBWORK-SECTION`
/// property (RFC 5545 §3.8.8.2 explicitly reserves `X-` names for this), so
/// an export→import round-trip preserves which section an appointment
/// belongs to while any standard calendar app still reads the events.
library;

import 'dart:convert';

import '../model/appointment.dart';

/// One exported/imported event: an appointment plus its section anchor.
class WebworkICalEvent {
  final WebworkAppointment appointment;

  /// UUID of the section the appointment belongs to (the calendar section
  /// for §5.3 appointments, the anchored section for §6.1 sidecar ones).
  final String? sectionId;

  const WebworkICalEvent({required this.appointment, this.sectionId});

  @override
  bool operator ==(Object other) =>
      other is WebworkICalEvent &&
      other.appointment == appointment &&
      other.sectionId == sectionId;

  @override
  int get hashCode => Object.hash(appointment, sectionId);
}

/// Encoder/decoder between [WebworkICalEvent]s and an `.ics` document.
class WebworkICalendarCodec {
  const WebworkICalendarCodec();

  static const String _prodId = '-//Webwork//tom_webwork_core//EN';

  /// Encodes [events] as a VCALENDAR document.
  ///
  /// [dtStamp] becomes every VEVENT's required `DTSTAMP`. It defaults to the
  /// Unix epoch so output is deterministic; pass `DateTime.now()` when
  /// exporting for real interchange.
  String encode(List<WebworkICalEvent> events, {DateTime? dtStamp}) {
    final stamp = _encodeTime(dtStamp ?? DateTime.utc(1970));
    final sorted = List.of(events)
      ..sort((a, b) {
        final byStart = a.appointment.start.compareTo(b.appointment.start);
        if (byStart != 0) return byStart;
        return a.appointment.id.compareTo(b.appointment.id);
      });
    final lines = <String>[
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:$_prodId',
      for (final event in sorted) ..._eventLines(event, stamp),
      'END:VCALENDAR',
    ];
    return lines.map(_fold).map((l) => '$l\r\n').join();
  }

  List<String> _eventLines(WebworkICalEvent event, String stamp) {
    final a = event.appointment;
    return [
      'BEGIN:VEVENT',
      'UID:${_escape(a.id)}',
      'DTSTAMP:$stamp',
      'DTSTART:${_encodeTime(a.start)}',
      'DTEND:${_encodeTime(a.end)}',
      'SUMMARY:${_escape(a.title)}',
      if (a.description != null) 'DESCRIPTION:${_escape(a.description!)}',
      if (a.location != null) 'LOCATION:${_escape(a.location!)}',
      if (event.sectionId != null)
        'X-WEBWORK-SECTION:${_escape(event.sectionId!)}',
      'END:VEVENT',
    ];
  }

  /// Decodes the VEVENTs of an `.ics` document.
  List<WebworkICalEvent> decode(String ics) {
    final lines = _unfold(ics);
    final events = <WebworkICalEvent>[];
    Map<String, String>? current;
    for (final line in lines) {
      if (line == 'BEGIN:VEVENT') {
        current = {};
        continue;
      }
      if (line == 'END:VEVENT') {
        if (current != null) events.add(_eventFromProps(current));
        current = null;
        continue;
      }
      if (current == null) continue;
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      var name = line.substring(0, colon);
      // Strip property parameters (e.g. `DTSTART;TZID=...`); Webwork emits
      // none, but foreign files may.
      final semi = name.indexOf(';');
      if (semi >= 0) name = name.substring(0, semi);
      current[name.toUpperCase()] = line.substring(colon + 1);
    }
    return events;
  }

  WebworkICalEvent _eventFromProps(Map<String, String> props) {
    final uid = props['UID'];
    final start = props['DTSTART'];
    final end = props['DTEND'];
    final summary = props['SUMMARY'];
    if (uid == null || start == null || end == null || summary == null) {
      throw FormatException(
          'VEVENT missing UID/DTSTART/DTEND/SUMMARY: $props');
    }
    final description = props['DESCRIPTION'];
    final location = props['LOCATION'];
    final sectionId = props['X-WEBWORK-SECTION'];
    return WebworkICalEvent(
      appointment: WebworkAppointment(
        id: _unescape(uid),
        title: _unescape(summary),
        start: _decodeTime(start),
        end: _decodeTime(end),
        description: description == null ? null : _unescape(description),
        location: location == null ? null : _unescape(location),
      ),
      sectionId: sectionId == null ? null : _unescape(sectionId),
    );
  }

  // --- date-time (RFC 5545 §3.3.5, UTC form) -------------------------------

  static String _encodeTime(DateTime t) {
    final u = t.toUtc();
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}${p2(u.month)}${p2(u.day)}'
        'T${p2(u.hour)}${p2(u.minute)}${p2(u.second)}Z';
  }

  static DateTime _decodeTime(String s) {
    final match =
        RegExp(r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z?$').firstMatch(s);
    if (match == null) {
      throw FormatException('Invalid iCalendar date-time: "$s"');
    }
    int g(int i) => int.parse(match.group(i)!);
    return DateTime.utc(g(1), g(2), g(3), g(4), g(5), g(6));
  }

  // --- TEXT escaping (RFC 5545 §3.3.11) ------------------------------------

  static String _escape(String s) => s
      .replaceAll(r'\', r'\\')
      .replaceAll(';', r'\;')
      .replaceAll(',', r'\,')
      .replaceAll('\n', r'\n');

  static String _unescape(String s) {
    final out = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (c == r'\' && i + 1 < s.length) {
        i++;
        final next = s[i];
        out.write(switch (next) {
          'n' || 'N' => '\n',
          _ => next,
        });
      } else {
        out.write(c);
      }
    }
    return out.toString();
  }

  // --- line folding (RFC 5545 §3.1, 75-octet limit) ------------------------

  static String _fold(String line) {
    if (utf8.encode(line).length <= 75) return line;
    final out = StringBuffer();
    var octets = 0;
    var first = true;
    for (final rune in line.runes) {
      final char = String.fromCharCode(rune);
      final size = utf8.encode(char).length;
      // Continuation lines start with one space, which counts as an octet.
      final limit = first ? 75 : 74;
      if (octets + size > limit) {
        out.write('\r\n ');
        octets = 0;
        first = false;
      }
      out.write(char);
      octets += size;
    }
    return out.toString();
  }

  static List<String> _unfold(String ics) {
    final raw = ics.replaceAll('\r\n', '\n').split('\n');
    final lines = <String>[];
    for (final line in raw) {
      if (line.isEmpty) continue;
      if ((line.startsWith(' ') || line.startsWith('\t')) &&
          lines.isNotEmpty) {
        lines[lines.length - 1] = lines.last + line.substring(1);
      } else {
        lines.add(line);
      }
    }
    return lines;
  }
}
