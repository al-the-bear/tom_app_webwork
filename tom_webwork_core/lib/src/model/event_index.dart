import '../collaboration/annotation_store.dart';
import '../ical/icalendar.dart';
import '../query/index_contract.dart';
import 'appointment.dart';
import 'calendar_editing.dart';
import 'change_event.dart';
import 'document.dart';
import 'section.dart';
import 'section_index_target.dart';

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
class WebworkEventIndex with WebworkIndexQuery<WebworkAppointment> {
  static const _codec = WebworkCalendarCodec();

  /// The sections this index covers, in the order they were given.
  final List<WebworkSection> _sections;

  /// Parsed §5.3 bodies, by section id. Only `calendar` sections appear.
  final Map<String, List<WebworkAppointment>> _stored;

  /// §6.1 sidecar appointments by the section they are anchored on, in the
  /// store's own `allSections()` order.
  final Map<String, List<WebworkAppointment>> _anchored;

  final WebworkAnnotationStore? _annotations;

  List<WebworkIndexEntry<WebworkAppointment>>? _events;

  late final WebworkIndexSections _sectionFacts = WebworkIndexSections(
    () => _sections,
  );

  WebworkEventIndex._(
    this._sections,
    this._stored,
    this._anchored,
    this._annotations,
  );

  /// Every event this index projects, sorted by start and then id.
  ///
  /// **Memoised, where `WebworkTodoIndex.entries` is not** — the two differ
  /// for one reason and it is worth stating, because otherwise the pair looks
  /// inconsistent. Materialising a todo list is a concatenation; materialising
  /// this one is a concatenation *and a sort*, and [eventsOn] is called once
  /// per day cell, so a month grid asks for this ~35 times in a frame. The
  /// memo is safe because both halves are cached and both have an explicit
  /// convergence point ([applyEvent], [refreshAnnotations]): there is no input
  /// that can change without passing through one of them that was not already
  /// able to go stale in the caches themselves.
  @override
  List<WebworkIndexEntry<WebworkAppointment>> get entries =>
      _events ??= _materialise();

  /// The appointment's own fields by their D9 §2.2 names, and the two section
  /// facets. An appointment has no status, priority or due date, so a
  /// condition naming one matches no event.
  @override
  Set<String> get properties => const {
    ...WebworkIndexSections.properties,
    'id',
    'title',
    'start',
    'end',
    'allDay',
    'description',
    'location',
    'recurrence',
  };

  @override
  Object? valueOf(WebworkIndexEntry<WebworkAppointment> entry, String key) {
    if (!_sectionFacts.answersFor(entry.sectionId)) return null;
    final appointment = entry.payload;
    return switch (key) {
      'id' => appointment.id,
      'title' => appointment.title,
      'start' => appointment.start,
      'end' => appointment.end,
      'allDay' => appointment.allDay,
      'description' => appointment.description,
      'location' => appointment.location,
      'recurrence' => appointment.recurrence,
      _ => _sectionFacts.valueOf(entry.sectionId, key),
    };
  }

  List<WebworkIndexEntry<WebworkAppointment>> _materialise() {
    final out = <WebworkIndexEntry<WebworkAppointment>>[];
    for (final section in _sections) {
      for (final appointment
          in _stored[section.id] ?? const <WebworkAppointment>[]) {
        out.add(
          WebworkIndexEntry<WebworkAppointment>(
            payload: appointment, id: appointment.id,

            sectionId: section.id,
            source: WebworkIndexSource.section,
          ),
        );
      }
    }
    for (final bucket in _anchored.entries) {
      for (final appointment in bucket.value) {
        out.add(
          WebworkIndexEntry<WebworkAppointment>(
            payload: appointment, id: appointment.id,

            sectionId: bucket.key,
            source: WebworkIndexSource.collaboration,
          ),
        );
      }
    }
    out.sort(_byStartThenId);
    return out;
  }

  /// A fresh index over the same origins, re-parsing every body.
  ///
  /// The **un-followed** path: an index nobody is feeding §8.2 events to has
  /// no other way to see a write. A held index converges through [applyEvent]
  /// instead and never needs this.
  WebworkEventIndex rebuild() =>
      WebworkEventIndex.build(sections: _sections, annotations: _annotations);

  // ── §8.2 convergence ────────────────────────────────────────────────────

  /// Folds one §8.2 event into this index, re-reading the affected section
  /// from [document]. Returns whether anything could have changed.
  ///
  /// Which events matter, and where to look, is
  /// [webworkSectionIndexTarget]'s — shared with `WebworkTodoIndex`.
  ///
  /// **Re-reads rather than patches**, for the reason `WebworkTodoIndex` does:
  /// the event says *which* section changed and nothing about what it now
  /// holds, so the section stays the authority and the awkward cases — a
  /// section retyped away from `calendar`, one retyped into it, a body
  /// rewritten wholesale — fall out instead of needing an enumeration.
  ///
  /// This converges the **stored series**, not occurrences. Recurrence is
  /// expanded live in [eventsOn] (D9 §4.2), so expansion is a property of the
  /// *query* and neither this nor [rebuild] performs any.
  bool applyEvent(WebworkChangeEvent event, WebworkDocument document) {
    final target = webworkSectionIndexTarget(event, document);
    if (target == null) return false;
    final id = target.id;
    final section = target.section;
    if (section == null) {
      // `_sections` is what [_materialise] walks, so it alone decides whether
      // this changed anything; dropping the parse is housekeeping that keeps a
      // long session from retaining the bodies of deleted sections.
      _stored.remove(id);
      final before = _sections.length;
      _sections.removeWhere((s) => s.id == id);
      if (_sections.length == before) return false;
      _events = null;
      return true;
    }

    if (!_sections.any((s) => s.id == id)) {
      // Appended, which is where `document.sections` puts a new section too —
      // it is insertion-ordered, so the two agree about order.
      _sections.add(section);
    }

    if (section.type != WebworkSectionType.calendar) {
      if (_stored.remove(id) == null) return false;
      _events = null;
      return true;
    }
    _stored[id] = _codec.appointmentsFromSection(section);
    _events = null;
    return true;
  }

  /// Re-reads the §6.1 sidecar half from the store.
  ///
  /// Wholesale where [applyEvent] is per-section, and for the same reason
  /// `WebworkTodoIndex.refreshAnnotations` is: `allSections()` is a
  /// read-through over buckets already in memory, so re-reading every bucket
  /// costs no parsing — which makes a per-change variant complexity with no
  /// payoff, and would oblige the holder to take a second subscription to a
  /// stream the D11 controller is already listening to.
  bool refreshAnnotations() {
    final annotations = _annotations;
    if (annotations == null) return false;
    _anchored
      ..clear()
      ..addEntries(
        annotations.allSections().map(
          (bucket) => MapEntry(bucket.key, [...bucket.value.appointments]),
        ),
      );
    _events = null;
    return true;
  }

  /// The D11 store this index reads its §6.1 half from, if any.
  ///
  /// Exposed because a folder's store arrives **after** its documents open, so
  /// a holder has to be able to notice that the store it built against is not
  /// the one now serving the folder, and rebuild rather than refresh.
  WebworkAnnotationStore? get annotationStore => _annotations;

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
    return WebworkEventIndex._(
      [...sections],
      {
        for (final section in sections)
          if (section.type == WebworkSectionType.calendar)
            section.id: _codec.appointmentsFromSection(section),
      },
      {
        if (annotations != null)
          for (final bucket in annotations.allSections())
            bucket.key: [...bucket.value.appointments],
      },
      annotations,
    );
  }

  /// The **stored** appointment behind [appointmentId] — the series, with its
  /// recurrence and exceptions, not the occurrence a day list paints.
  ///
  /// [eventsOn] materializes each occurrence as a standalone appointment
  /// (D9 §4.2), so a row alone cannot answer "does this repeat?". The §4.4
  /// occurrence actions all need the series, and this is where they get it.
  WebworkAppointment? seriesOf(String appointmentId) {
    for (final e in entries) {
      if (e.payload.id == appointmentId) return e.payload;
    }
    return null;
  }

  /// Events occurring on the UTC calendar day of [day].
  ///
  /// Recurring series are expanded live (D9 §4.2) and each occurrence is
  /// materialized as its own event carrying *that occurrence's* start and
  /// end — otherwise a weekly meeting would paint its first start on every
  /// day it recurs. Multi-day appointments appear on every day they span.
  List<WebworkIndexEntry<WebworkAppointment>> eventsOn(DateTime day) {
    final result = <WebworkIndexEntry<WebworkAppointment>>[
      for (final e in entries)
        for (final occurrence in e.payload.occurrencesOn(day))
          WebworkIndexEntry<WebworkAppointment>(
            payload: occurrence, id: occurrence.id,

            sectionId: e.sectionId,
            source: e.source,
          ),
    ];
    result.sort(_byStartThenId);
    return result;
  }

  /// Events occurring on the calendar day [date] **as read in [frame]** —
  /// the D9 §3.2 display form of [eventsOn].
  ///
  /// `eventsOn` answers in UTC days, which is the right answer for storage and
  /// the wrong one for a calendar grid: an event at 23:00 in UTC+8 is stored on
  /// the previous UTC day, so a month cell that asked `eventsOn` would paint
  /// its marker one square to the left. This asks the same question about the
  /// day the user is looking at. Only [date]'s year, month and day are read; an
  /// editor passes its clock's frame, which is the device's in the app.
  ///
  /// **All-day events are exempt (§3.3).** They are timezone-free, so they are
  /// matched against the date itself rather than against a window in
  /// [frame] — converting a date-only instant through an offset moves the day,
  /// which is exactly what §3.3 forbids.
  ///
  /// The §4.2 expander is untouched and stays UTC-only: this computes the UTC
  /// window the day occupies in [frame] and asks the expander about that.
  List<WebworkIndexEntry<WebworkAppointment>> eventsOnDayIn(
    DateTime date,
    WebworkTimeFrame frame,
  ) {
    final windowFrom = frame.instant(date.year, date.month, date.day);
    final windowTo = frame.instant(date.year, date.month, date.day + 1);
    final utcDay = DateTime.utc(date.year, date.month, date.day);

    final result = <WebworkIndexEntry<WebworkAppointment>>[];
    for (final e in entries) {
      if (e.payload.allDay) {
        for (final occurrence in e.payload.occurrencesOn(utcDay)) {
          result.add(
            WebworkIndexEntry<WebworkAppointment>(
              payload: occurrence, id: occurrence.id,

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
      final starts = e.payload.occurrencesIn(
        windowFrom.subtract(e.payload.duration),
        windowTo,
      );
      for (final start in starts) {
        final occurrence = e.payload.occurrenceAt(start);
        // Half-open interval overlap: `[start, end)` against `[from, to)`.
        // An occurrence that ends exactly at midnight belongs to the day it
        // ran in, not to the next one — so the end must be strictly after the
        // window opens. The second disjunct is for a **zero-duration**
        // appointment, whose end is its start: without it a 09:00–09:00 event
        // would fail its own day's test.
        final covers =
            occurrence.start.isBefore(windowTo) &&
            (occurrence.end.isAfter(windowFrom) ||
                !occurrence.start.isBefore(windowFrom));
        if (!covers) continue;
        result.add(
          WebworkIndexEntry<WebworkAppointment>(
            payload: occurrence, id: occurrence.id,

            sectionId: e.sectionId,
            source: e.source,
          ),
        );
      }
    }
    result.sort(_byStartThenId);
    return result;
  }

  static int _byStartThenId(
    WebworkIndexEntry<WebworkAppointment> a,
    WebworkIndexEntry<WebworkAppointment> b,
  ) {
    final byStart = a.payload.start.compareTo(b.payload.start);
    return byStart != 0 ? byStart : a.payload.id.compareTo(b.payload.id);
  }

  /// The events as iCalendar export entries (section anchor preserved).
  List<WebworkICalEvent> toICalEvents() => [
    for (final e in entries)
      WebworkICalEvent(appointment: e.payload, sectionId: e.sectionId),
  ];
}
