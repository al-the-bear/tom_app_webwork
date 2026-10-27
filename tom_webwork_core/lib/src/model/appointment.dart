import 'package:meta/meta.dart';
import 'package:tom_calendar_model/tom_calendar_model.dart';

import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'document.dart';
import 'mutation.dart';
import 'section.dart';

/// Codec between a calendar section's §5.3 body and [CalendarAppointment]s.
///
/// The body shape is `content: {appointments: [ {id, title, start, end,
/// allDay?, description?, location?, recurrence?, exceptions?} ]}`.
/// Serialization is deterministic: appointments are sorted by (start, id) so
/// every save path yields byte-identical YAML.
class WebworkCalendarCodec {
  const WebworkCalendarCodec();

  List<CalendarAppointment> appointmentsFromSection(WebworkSection section) {
    if (section.type != WebworkSectionType.calendar) {
      throw ArgumentError(
          'Section ${section.id} is ${section.type.name}, not calendar');
    }
    return appointmentsFromContent(section.content);
  }

  List<CalendarAppointment> appointmentsFromContent(
      Map<String, Object?> content) {
    final raw = content['appointments'];
    if (raw == null) return [];
    if (raw is! List) {
      throw FormatException('calendar body: "appointments" is not a list');
    }
    return [
      for (final item in raw)
        CalendarAppointment.fromMap(item as Map<dynamic, dynamic>),
    ];
  }

  Map<String, Object?> contentFromAppointments(
      List<CalendarAppointment> appointments) {
    final sorted = sortedAppointments(appointments);
    return {'appointments': [for (final a in sorted) a.toMap()]};
  }

  /// Replaces [section]'s body with [appointments], through the D2 §2.3
  /// mutation API. Returns the inverse, or null when nothing changed.
  WebworkSectionEdit? storeAppointmentsInSection(
    WebworkSection section,
    List<CalendarAppointment> appointments, {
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
  List<WebworkSerializedBlock> project(List<CalendarAppointment> appointments) {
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
              WebworkParagraphBlock(calendarDescribeRecurrence(a), indent: 1),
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
      CalendarAppointment a) {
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
  List<String> plainTextLines(List<CalendarAppointment> appointments) =>
      const WebworkPlainTextEmitter().emit(project(appointments));

  /// `<when> — <title> (<location>)` (D9 §8.2).
  static String _line(CalendarAppointment a) {
    // No device frame: a projection is read by whoever receives the document,
    // so it states the two times that are true for every reader (D5 §7).
    final when = calendarDescribeTimes(a);
    return a.location == null
        ? '$when — ${a.title}'
        : '$when — ${a.title} (${a.location})';
  }

  /// Deterministic order: by start time, then id.
  static List<CalendarAppointment> sortedAppointments(
      List<CalendarAppointment> appointments) {
    final sorted = List.of(appointments);
    sorted.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.id.compareTo(b.id);
    });
    return sorted;
  }
}
