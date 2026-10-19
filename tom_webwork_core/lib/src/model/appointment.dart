import 'package:meta/meta.dart';

import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'document.dart';
import 'mutation.dart';
import 'appointment_times.dart';
import 'recurrence.dart';
import 'section.dart';

/// One appointment — the unit of the §5.3 calendar body and of the §6.1
/// sidecar-collaboration appointment annotations (D9 §2.2).
///
/// **Time policy (D9 §3).** Timed appointments are **UTC at second
/// precision**: iCalendar (RFC 5545) date-times carry no milliseconds and the
/// deterministic YAML form must round-trip byte-identically through the export
/// path, so the model truncates on construction rather than losing precision
/// later. All-day appointments are **date-only**, stored as UTC midnight, and
/// their [end] is the **last included day** — the exclusive `DTEND` of the
/// wire form is converted on both sides of the codec, never leaked into the
/// model.
///
/// **Recurrence (D9 §4).** [recurrence] holds the RRULE **verbatim** so a rule
/// Webwork cannot interpret still survives an export→import round-trip
/// (§4.3, degrade never delete). [recurrenceRule] is the parsed form, `null`
/// when the rule falls outside the §4.1 subset; the series then renders as its
/// base occurrence alone.
class WebworkAppointment {
  /// Stable appointment id (unique within its containing body/annotation
  /// bucket; becomes the iCalendar `UID`).
  final String id;

  String title;
  String? description;
  String? location;

  /// The UTC offset of the place this appointment was created in, as
  /// `+02:00` (D9 §2.2) — or null when nothing recorded one.
  ///
  /// An **offset, not a zone**: §3 keeps timezone identifiers out of 1.0, and
  /// an offset is what the creating device knew for certain. It changes
  /// nothing about when the appointment is; it is what lets a reader
  /// elsewhere see the wall clock its author meant.
  final String? createdIn;

  final bool _allDay;
  DateTime _start;
  DateTime _end;
  String? _recurrence;
  WebworkRecurrenceRule? _recurrenceRule;
  List<DateTime> _exceptions;

  WebworkAppointment({
    required this.id,
    required this.title,
    required DateTime start,
    required DateTime end,
    bool allDay = false,
    this.description,
    this.location,
    this.createdIn,
    String? recurrence,
    List<DateTime> exceptions = const [],
  })  : _allDay = allDay,
        _start = _canonical(start, allDay),
        _end = _canonical(end, allDay),
        _recurrence = recurrence,
        _recurrenceRule = recurrence == null
            ? null
            : WebworkRecurrenceRule.tryParse(recurrence,
                start: _canonical(start, allDay)),
        _exceptions = const [] {
    _requireForm(start, 'start');
    _requireForm(end, 'end');
    if (_end.isBefore(_start)) {
      throw ArgumentError.value(end, 'end',
          'Appointment $id ends before it starts (${encodeTime(_start)})');
    }
    _exceptions = _sortedExceptions(exceptions);
    if (createdIn != null) parseOffset(createdIn!);
  }

  static final RegExp _offset = RegExp(r'^([+-])(\d{2}):(\d{2})$');

  /// The offset `+02:00` names. Throws [FormatException] for anything that is
  /// not an offset a place on Earth keeps (−12:00 … +14:00).
  static Duration parseOffset(String value) {
    final match = _offset.firstMatch(value);
    final minutes = match == null
        ? null
        : int.parse(match.group(2)!) * 60 + int.parse(match.group(3)!);
    if (match == null ||
        int.parse(match.group(3)!) > 59 ||
        minutes! > (match.group(1) == '-' ? 12 * 60 : 14 * 60)) {
      throw FormatException(
          'An offset is written "+hh:mm" between -12:00 and +14:00: "$value"');
    }
    return Duration(minutes: match.group(1) == '-' ? -minutes : minutes);
  }

  /// [offset] as `+02:00`. Zero is `+00:00`.
  static String encodeOffset(Duration offset) {
    final minutes = offset.inMinutes.abs();
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${offset.isNegative ? '-' : '+'}'
        '${p2(minutes ~/ 60)}:${p2(minutes % 60)}';
  }

  /// Whether this is an all-day appointment (date-only start/end).
  ///
  /// The form is fixed at construction. Flipping it is not a canonicalization
  /// — the timed direction has to *invent* a wall clock — so it belongs to
  /// [WebworkAppointmentEditing.setAllDay], which makes that choice once and
  /// visibly. A setter here would have had to pick midnight, quietly turning a
  /// three-day event into a zero-length one.
  bool get allDay => _allDay;

  /// First occurrence start (UTC midnight when [allDay]).
  DateTime get start => _start;

  set start(DateTime value) {
    _requireForm(value, 'start');
    _start = _canonical(value, _allDay);
    _reparseRecurrence();
  }

  /// End of the base occurrence; when [allDay], the **last included day**.
  DateTime get end => _end;

  set end(DateTime value) {
    _requireForm(value, 'end');
    _end = _canonical(value, _allDay);
  }

  /// The RRULE value, verbatim as authored or imported (D9 §4.3).
  String? get recurrence => _recurrence;

  set recurrence(String? value) {
    _recurrence = value;
    _reparseRecurrence();
  }

  /// Parses [recurrence] against the current start: whether a rule is inside
  /// the §4.1 subset can depend on the start's date (a yearly rule restating
  /// it, wonetestb24), so a new start or a new rule re-reads it.
  void _reparseRecurrence() {
    final value = _recurrence;
    _recurrenceRule = value == null
        ? null
        : WebworkRecurrenceRule.tryParse(value, start: _start);
  }

  /// The parsed [recurrence], or `null` when it is outside the §4.1 subset.
  WebworkRecurrenceRule? get recurrenceRule => _recurrenceRule;

  /// `EXDATE` starts removed from the series, sorted ascending (D9 §2.3).
  List<DateTime> get exceptions => List.unmodifiable(_exceptions);

  set exceptions(List<DateTime> value) {
    _exceptions = _sortedExceptions(value);
  }

  List<DateTime> _sortedExceptions(List<DateTime> value) {
    final canonical = <DateTime>[];
    for (final e in value) {
      _requireForm(e, 'exception');
      canonical.add(_canonical(e, _allDay));
    }
    canonical.sort();
    return canonical;
  }

  /// A detached clone — same id, same values, no shared mutable state.
  ///
  /// Every surface that hands an appointment to an editor needs this, because
  /// the model is mutable and the id is the store's update key: passing the
  /// live instance means a cancelled edit has already been applied. The
  /// D9 §7 editor and the D11 §8 annotation panel are two such surfaces, which
  /// is why it lives on the model rather than privately in either.
  WebworkAppointment copy() => WebworkAppointment(
        id: id,
        title: title,
        allDay: _allDay,
        start: _start,
        end: _end,
        description: description,
        location: location,
        createdIn: createdIn,
        recurrence: _recurrence,
        exceptions: _exceptions,
      );

  /// An all-day appointment may only carry date-only values: silently
  /// truncating a wall-clock here is exactly the class of quiet corruption
  /// D9 §3.4 exists to prevent.
  void _requireForm(DateTime value, String field) {
    if (!_allDay) return;
    final u = value.toUtc();
    if (u.hour != 0 || u.minute != 0 || u.second != 0 || u.millisecond != 0) {
      throw ArgumentError.value(value, field,
          'Appointment $id is all-day; $field must be a date, not a timestamp');
    }
  }

  static DateTime _canonical(DateTime t, bool allDay) {
    final utc = t.toUtc();
    return allDay
        ? DateTime.utc(utc.year, utc.month, utc.day)
        : DateTime.utc(
            utc.year, utc.month, utc.day, utc.hour, utc.minute, utc.second);
  }

  /// Canonical `yyyy-MM-ddTHH:mm:ssZ` form used in the YAML bodies.
  static String encodeTime(DateTime t) {
    final u = _canonical(t, false);
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}-${p2(u.month)}-${p2(u.day)}'
        'T${p2(u.hour)}:${p2(u.minute)}:${p2(u.second)}Z';
  }

  /// Canonical `yyyy-MM-dd` form used for all-day values.
  static String encodeDate(DateTime t) {
    final u = t.toUtc();
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}-${p2(u.month)}-${p2(u.day)}';
  }

  String _encode(DateTime t) => _allDay ? encodeDate(t) : encodeTime(t);

  /// Field order is fixed (D9 §2.3) so every save path yields identical YAML.
  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'start': _encode(_start),
        'end': _encode(_end),
        if (_allDay) 'allDay': true,
        if (description != null) 'description': description,
        if (location != null) 'location': location,
        if (createdIn != null) 'createdIn': createdIn,
        if (_recurrence != null) 'recurrence': _recurrence,
        if (_exceptions.isNotEmpty)
          'exceptions': [for (final e in _exceptions) _encode(e)],
      };

  /// D9 §2.2 is a closed field set — an unknown key is a format error, not an
  /// extension point.
  static const Set<String> _fields = {
    'id',
    'title',
    'start',
    'end',
    'allDay',
    'description',
    'location',
    'createdIn',
    'recurrence',
    'exceptions',
  };

  static final RegExp _dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final RegExp _timestamp =
      RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$');

  static WebworkAppointment fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!_fields.contains(key)) {
        throw FormatException('Unknown appointment field: "$key"');
      }
    }
    final id = map['id'];
    final title = map['title'];
    final start = map['start'];
    final end = map['end'];
    if (id is! String || title is! String || start == null || end == null) {
      throw FormatException('Invalid appointment map: $map');
    }
    // §2.2: the id is the UID and the anchor `blockId`; an empty one names
    // nothing and could not be told apart from a second empty one.
    if (id.isEmpty) {
      throw FormatException('Appointment id must not be empty: $map');
    }
    // §2.2: `allDay` is a boolean. Reading `"yes"` or `1` as timed would
    // reparse the dates of an event its author marked all-day.
    final rawAllDay = map['allDay'];
    if (rawAllDay != null && rawAllDay is! bool) {
      throw FormatException(
          'Appointment $id: allDay must be a boolean, not "$rawAllDay"');
    }
    final allDay = rawAllDay == true;
    return WebworkAppointment(
      id: id,
      title: title,
      allDay: allDay,
      start: _parseInstant(start.toString(), allDay, 'start'),
      end: _parseInstant(end.toString(), allDay, 'end'),
      description: map['description'] as String?,
      location: map['location'] as String?,
      createdIn: map['createdIn'] as String?,
      recurrence: map['recurrence'] as String?,
      exceptions: [
        for (final e in (map['exceptions'] as List? ?? const []))
          _parseInstant(e.toString(), allDay, 'exception'),
      ],
    );
  }

  static DateTime _parseInstant(String value, bool allDay, String field) {
    if (allDay) {
      if (!_dateOnly.hasMatch(value)) {
        throw FormatException(
            'All-day appointment $field must be "yyyy-MM-dd": "$value"');
      }
      return DateTime.parse('${value}T00:00:00Z');
    }
    if (!_timestamp.hasMatch(value)) {
      throw FormatException(
          'Timed appointment $field must be "yyyy-MM-ddTHH:mm:ssZ": "$value"');
    }
    return DateTime.parse(value);
  }

  /// Duration of one occurrence.
  Duration get duration => _end.difference(_start);

  /// Every occurrence start in `[from, to]`, inclusive, with [exceptions]
  /// removed (D9 §4.2 — expanded on demand, never materialized).
  ///
  /// A rule outside the §4.1 subset degrades to the base occurrence (§4.3).
  List<DateTime> occurrencesIn(DateTime from, DateTime to) {
    final rule = _recurrenceRule;
    final starts = rule == null ? [_start] : rule.expandUpTo(_start, to);
    return [
      for (final s in starts)
        if (!s.isBefore(from) && !s.isAfter(to) && !_exceptions.contains(s)) s,
    ];
  }

  /// Every occurrence touching the UTC calendar day of [day], each
  /// materialized as its own single, non-recurring appointment.
  ///
  /// This is what a day list paints: a weekly series shows *that day's*
  /// start and end, not the series' first ones. Multi-day occurrences appear
  /// on every day they span.
  List<WebworkAppointment> occurrencesOn(DateTime day) => [
        for (final s in _occurrenceStartsOn(day)) occurrenceAt(s),
      ];

  List<DateTime> _occurrenceStartsOn(DateTime day) {
    final dayStart = DateTime.utc(day.year, day.month, day.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    // A long occurrence can start before the day and still cover it, so the
    // window opens one full duration early.
    final from = dayStart.subtract(duration + const Duration(days: 1));
    return [
      for (final s in occurrencesIn(from, dayEnd))
        if (_covers(dayStart, s)) s,
    ];
  }

  /// Whether the occurrence starting at [occurrenceStart] spans [dayStart].
  bool _covers(DateTime dayStart, DateTime occurrenceStart) {
    final e = occurrenceStart.add(duration);
    final firstDay = DateTime.utc(
        occurrenceStart.year, occurrenceStart.month, occurrenceStart.day);
    final lastDay = DateTime.utc(e.year, e.month, e.day);
    return !dayStart.isBefore(firstDay) && !dayStart.isAfter(lastDay);
  }

  /// This appointment as a single, non-recurring occurrence starting at
  /// [occurrenceStart] — what a calendar view paints and what the D9 §4.4
  /// occurrence actions edit.
  WebworkAppointment occurrenceAt(DateTime occurrenceStart) {
    final s = _canonical(occurrenceStart, _allDay);
    return WebworkAppointment(
      id: id,
      title: title,
      allDay: _allDay,
      start: s,
      end: s.add(duration),
      description: description,
      location: location,
      createdIn: createdIn,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkAppointment &&
      other.id == id &&
      other.title == title &&
      other._allDay == _allDay &&
      other._start == _start &&
      other._end == _end &&
      other.description == description &&
      other.location == location &&
      other.createdIn == createdIn &&
      other._recurrence == _recurrence &&
      _sameInstants(other._exceptions, _exceptions);

  @override
  int get hashCode => Object.hash(id, title, _allDay, _start, _end, description,
      location, createdIn, _recurrence, Object.hashAll(_exceptions));

  @override
  String toString() => 'WebworkAppointment($id "$title" '
      '${_encode(_start)}..${_encode(_end)}'
      '${_recurrence == null ? '' : ' RRULE:$_recurrence'})';

  static bool _sameInstants(List<DateTime> a, List<DateTime> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Codec between a calendar section's §5.3 body and [WebworkAppointment]s.
///
/// The body shape is `content: {appointments: [ {id, title, start, end,
/// allDay?, description?, location?, recurrence?, exceptions?} ]}`.
/// Serialization is deterministic: appointments are sorted by (start, id) so
/// every save path yields byte-identical YAML.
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

  /// Replaces [section]'s body with [appointments], through the D2 §2.3
  /// mutation API. Returns the inverse, or null when nothing changed.
  WebworkSectionEdit? storeAppointmentsInSection(
    WebworkSection section,
    List<WebworkAppointment> appointments, {
    String label = 'Edit appointments',
  }) {
    if (section.type != WebworkSectionType.calendar) {
      throw ArgumentError(
          'Section ${section.id} is ${section.type.name}, not calendar');
    }
    return webworkWriteContent(
      section,
      contentFromAppointments(appointments),
      label: label,
    );
  }

  /// The D5 §7 projection (D9 §8.2): a **date-ordered list with one line per
  /// occurrence inside the print window**, each
  /// `<when> — <title> (<location>)`, the description under it as an indented
  /// paragraph, and a series' rule in words under its first printed
  /// occurrence.
  ///
  /// **The print window** is §8.2's default, and the only one: every base
  /// occurrence, plus every occurrence of a **bounded** series (`COUNT` or
  /// `UNTIL`). An unbounded series prints its first occurrence and its rule in
  /// words, since listing it would make the length of a printout a choice
  /// nobody made. The window is a property of the document, not of a screen —
  /// no visible range, no "today" — so the same document prints the same text
  /// on every machine. A bounded series longer than [maxPrintedOccurrences]
  /// prints that many and says how many more follow.
  ///
  /// `<when>` is the §3.5 form with **no device frame**: UTC, and the wall
  /// clock of the place the appointment was created in.
  List<WebworkSerializedBlock> project(List<WebworkAppointment> appointments) {
    final entries = <(DateTime, String, int, List<WebworkSerializedBlock>)>[];
    for (final a in sortedAppointments(appointments)) {
      final starts = _printedStarts(a);
      for (var i = 0; i < starts.shown.length; i++) {
        final occurrence =
            a.recurrence == null ? a : a.occurrenceAt(starts.shown[i]);
        entries.add((
          starts.shown[i],
          a.id,
          i,
          [
            WebworkListItemBlock(_line(occurrence)),
            if (a.description != null)
              WebworkParagraphBlock(a.description!, indent: 1),
            if (i == 0 && a.recurrence != null)
              WebworkParagraphBlock(webworkDescribeRecurrence(a), indent: 1),
            if (i == starts.shown.length - 1 && starts.more > 0)
              WebworkParagraphBlock(
                  '… and ${starts.more} more occurrence'
                  '${starts.more == 1 ? '' : 's'}',
                  indent: 1),
          ],
        ));
      }
    }
    entries.sort((x, y) {
      final byStart = x.$1.compareTo(y.$1);
      if (byStart != 0) return byStart;
      final byId = x.$2.compareTo(y.$2);
      return byId != 0 ? byId : x.$3.compareTo(y.$3);
    });
    return [for (final e in entries) ...e.$4];
  }

  /// The most occurrences of one bounded series a printout lists.
  @visibleForTesting
  static const int maxPrintedOccurrences = 500;

  /// The occurrence starts [a] prints, and how many of its bounded series
  /// were left out past [maxPrintedOccurrences].
  static ({List<DateTime> shown, int more}) _printedStarts(
      WebworkAppointment a) {
    final rule = a.recurrenceRule;
    if (rule == null) return (shown: [a.start], more: 0);
    if (rule.count == null && rule.until == null) {
      // Unbounded: the first occurrence the exceptions leave, within a
      // horizon that any rule of the subset reaches its next occurrence in.
      final first = a.occurrencesIn(
          a.start, a.start.add(const Duration(days: 366 * 8)));
      return (shown: [first.isEmpty ? a.start : first.first], more: 0);
    }
    final all = a.occurrencesIn(a.start, rule.until ?? _farFuture);
    if (all.length <= maxPrintedOccurrences) return (shown: all, more: 0);
    return (
      shown: all.sublist(0, maxPrintedOccurrences),
      more: all.length - maxPrintedOccurrences,
    );
  }

  static final DateTime _farFuture = DateTime.utc(9999, 12, 31);

  /// [project] over a `calendar` section's stored body — the
  /// `WebworkSectionProjection` the §7 registry binds.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) =>
      project(appointmentsFromSection(context.section));

  /// The plain-text flavor of [project] — derived, never written twice.
  List<String> plainTextLines(List<WebworkAppointment> appointments) =>
      const WebworkPlainTextEmitter().emit(project(appointments));

  /// `<when> — <title> (<location>)` (D9 §8.2).
  static String _line(WebworkAppointment a) {
    // No device frame: a projection is read by whoever receives the document,
    // so it states the two times that are true for every reader (D5 §7).
    final when = webworkDescribeTimes(a);
    return a.location == null
        ? '$when — ${a.title}'
        : '$when — ${a.title} (${a.location})';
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
