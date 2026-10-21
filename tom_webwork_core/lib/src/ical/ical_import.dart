/// Applying a decoded `.ics` to a calendar section — as two steps, not one.
///
/// D9 §6.2 requires an import's warnings report to be "shown to the user
/// before the import is applied". A single `import(ics, section)` call cannot
/// honour that: by the time it could return the report it has already written.
/// So deciding *what* would change ([WebworkICalImportPlan.compute]) is
/// separated from doing it ([WebworkICalImportPlan.applyTo]), and the plan —
/// pure, inspectable, carrying the report — is what the review dialog renders.
///
/// The plan lives here rather than in the shell because none of it is a UI
/// concern: which UIDs are new, which replace a stored appointment, and which
/// decoded components a calendar section cannot hold are all facts about the
/// document. The shell only chooses whether to go ahead.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:meta/meta.dart';
import 'package:uuid/uuid.dart';

import '../collaboration/annotation_edit.dart';
import '../collaboration/annotation_store.dart';
import '../model/annotation.dart';
import '../model/appointment.dart';
import '../model/collaboration.dart';
import '../model/document.dart';
import '../model/mutation.dart';
import '../model/section.dart';
import '../model/todo.dart';
import '../model/todo_list.dart';
import '../model/undo.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'icalendar.dart';

/// Where an import puts the `VTODO`s it decoded (woneprpc6).
///
/// The destination is chosen at **apply** time, not at compute time: the plan
/// is what the review dialog renders, and the whole point of the review is
/// that the user decides after seeing it. So the plan carries the candidates
/// ([WebworkICalImportPlan.todoTargets]) and the choice arrives as an argument
/// to [WebworkICalImportPlan.applyTo].
sealed class WebworkICalTodoDestination {
  const WebworkICalTodoDestination();
}

/// No destination: the todos are reported and not written (§6.2's "not
/// imported" line).
///
/// This is the default, and it is a *choice* rather than a fallback — the
/// report exists whether or not a destination is available, so declining must
/// remain expressible even once every document has a C3 section in it.
final class WebworkICalTodoDeclined extends WebworkICalTodoDestination {
  const WebworkICalTodoDeclined();
}

/// An existing C3 section in the same document.
final class WebworkICalTodoSection extends WebworkICalTodoDestination {
  final String sectionId;

  const WebworkICalTodoSection(this.sectionId);
}

/// A C3 section the import creates next to the calendar section.
final class WebworkICalNewTodoSection extends WebworkICalTodoDestination {
  /// Headline of the section to create.
  final String headline;

  /// UUID to create it under. Supplied rather than minted so that a test can
  /// name the section it is about to assert on; production passes null and
  /// gets a v4.
  final String? sectionId;

  const WebworkICalNewTodoSection({
    this.headline = 'Imported tasks',
    this.sectionId,
  });
}

/// A C3 section [WebworkICalImportPlan.unplacedTodos] could be written into.
///
/// The headline travels with the id because the review dialog labels the
/// choice with it, and a widget that looked the headline up would be a widget
/// walking the document — which is the thing this whole split keeps out of the
/// UI.
class WebworkICalTodoTarget {
  final String sectionId;
  final String headline;

  /// What a picker shows for this target: [headline], made distinguishable.
  ///
  /// The headline alone wherever that names one section. Where two targets
  /// share a headline the label adds where the section sits — the headlines of
  /// its ancestors — and, for two that share a parent as well, the start of
  /// the UUID. Computed across the whole list, because whether a headline is
  /// ambiguous is a fact about the list and not about the entry.
  final String label;

  const WebworkICalTodoTarget({
    required this.sectionId,
    required this.headline,
    String? label,
  }) : label = label ?? headline;

  @override
  bool operator ==(Object other) =>
      other is WebworkICalTodoTarget &&
      other.sectionId == sectionId &&
      other.headline == headline &&
      other.label == label;

  @override
  int get hashCode => Object.hash(sectionId, headline, label);

  @override
  String toString() => 'WebworkICalTodoTarget($headline @$sectionId)';
}

/// What importing a decoded `.ics` would do to one calendar section.
///
/// Computed from a [WebworkICalImport] and the target's current contents, so
/// the counts a user is shown are the counts they get.
class WebworkICalImportPlan {
  /// The decode result this plan was computed from — the source of [warnings].
  final WebworkICalImport import;

  /// UUID of the section [applyTo] may be called with. A plan is computed
  /// against one section's contents and is meaningless against another's.
  final String targetId;

  /// Incoming appointments whose `UID` is not yet in the target.
  final List<CalendarAppointment> added;

  /// Incoming appointments whose `UID` already names a stored one, which they
  /// replace field-for-field (§6.2's idempotent re-import).
  final List<CalendarAppointment> updated;

  /// `VTODO`s the codec decoded (§6.3) that a *calendar* section cannot hold.
  ///
  /// The name says what is true at compute time and stays true after: a
  /// calendar body holds appointments, so these have no place in the target
  /// whatever the user decides. Whether they are written *somewhere else* is
  /// the [WebworkICalTodoDestination] handed to [applyTo] — and declining one
  /// is a supported answer, which is why they are surfaced here rather than
  /// discarded. Dropping them unannounced would reinstate one layer down the
  /// exact silence this whole flow removes.
  final List<WebworkICalTodo> unplacedTodos;

  /// Appointments anchored on a calendar section **other than the target**,
  /// by that section's id. They go into that section's body.
  final Map<String, List<CalendarAppointment>> _appointmentsElsewhere;

  /// Todos anchored on a C3 section, by that section's id. They go into that
  /// section's body, and the destination picker is not asked about them.
  final Map<String, List<WebworkTodo>> _todosElsewhere;

  /// Appointments that go to the folder's annotation store, each anchored on
  /// the section its [ICalendarEvent.sectionId] names.
  @visibleForTesting
  final List<ICalendarEvent> annotatedAppointments;

  /// Todos that go to the folder's annotation store, anchored likewise.
  @visibleForTesting
  final List<WebworkICalTodo> annotatedTodos;

  /// One entry per `X-WEBWORK-SECTION` anchor that could not be honoured,
  /// and one per `RECURRENCE-ID` override whose series this calendar does not
  /// hold.
  ///
  /// The component is still imported — into the target, or offered to the
  /// destination picker — so what is lost is where it belonged, and §6.2's
  /// premise is that a reinterpretation is announced.
  final List<ICalendarWarning> _lostAnchors;

  /// C3 sections in the same document that [unplacedTodos] could be written
  /// into, in document order.
  ///
  /// Empty when the document has none — which is not a dead end, because
  /// [WebworkICalNewTodoSection] creates one.
  final List<WebworkICalTodoTarget> todoTargets;

  const WebworkICalImportPlan._({
    required this.import,
    required this.targetId,
    required this.added,
    required this.updated,
    required this.unplacedTodos,
    required this.todoTargets,
    required Map<String, List<CalendarAppointment>> appointmentsElsewhere,
    required Map<String, List<WebworkTodo>> todosElsewhere,
    required this.annotatedAppointments,
    required this.annotatedTodos,
    required List<ICalendarWarning> lostAnchors,
  })  : _appointmentsElsewhere = appointmentsElsewhere,
        _todosElsewhere = todosElsewhere,
        _lostAnchors = lostAnchors;

  /// Everything the decode reinterpreted or discarded (D9 §6.2), followed by
  /// the anchors this document could not honour.
  List<ICalendarWarning> get warnings => [...import.warnings, ..._lostAnchors];

  /// How many components go back to a section their anchor names, rather than
  /// to the target or the picker.
  int get anchoredCount =>
      _appointmentsElsewhere.values.fold<int>(0, (n, l) => n + l.length) +
      _todosElsewhere.values.fold<int>(0, (n, l) => n + l.length) +
      annotatedAppointments.length +
      annotatedTodos.length;

  /// Whether the *calendar* section would be written. A file of nothing but
  /// `VTODO`s is empty by this measure and still worth importing, because a
  /// destination can take the todos — see [wouldWrite].
  bool get isEmpty => added.isEmpty && updated.isEmpty;

  /// Whether applying with [destination] would write anything at all.
  ///
  /// This is the question the review dialog's Import button asks, and it is
  /// not [isEmpty]: a file of nothing but `VTODO`s writes nothing into the
  /// calendar section and everything into the destination.
  bool wouldWrite(WebworkICalTodoDestination destination) =>
      !isEmpty ||
      anchoredCount > 0 ||
      (unplacedTodos.isNotEmpty && destination is! WebworkICalTodoDeclined);

  /// Appointments the apply would end up storing (new plus replaced).
  int get appointmentCount => added.length + updated.length;

  /// [warnings] grouped by kind, kinds in enum-declaration order.
  ///
  /// Ordered here rather than in the dialog so that what a user sees does not
  /// depend on the order the codec happened to discover the defects in — and
  /// so the ordering is testable without a widget.
  Map<ICalendarWarningKind, List<ICalendarWarning>> get warningsByKind {
    final byKind = <ICalendarWarningKind, List<ICalendarWarning>>{};
    for (final kind in ICalendarWarningKind.values) {
      final of = warnings.where((w) => w.kind == kind).toList();
      if (of.isNotEmpty) byKind[kind] = of;
    }
    return byKind;
  }

  /// Works out what [import] would do to [target], writing nothing.
  ///
  /// Throws [ArgumentError] when [target] is not a calendar section — the
  /// caller picked the wrong destination, which is a bug and not a warning.
  ///
  /// **Where an anchored component goes.** `X-WEBWORK-SECTION` names the
  /// section a component is owned by or anchored on (D9 §6.1), and the file
  /// does not say which of the two. So the section decides: a component goes
  /// into the named section's **body** when that section can hold it — a
  /// calendar an appointment, a todo list a todo — and to [annotations],
  /// anchored on that section, when it cannot. One exception: an id the store
  /// already holds on that section is updated there, since that is what it is.
  ///
  /// [annotations] is the folder's collaboration store, **already loaded**;
  /// this reads it and writes nothing. Null means the folder has none open.
  /// An anchor naming a section that is not in the document, or needing a
  /// store that is absent, cannot be honoured: the component is imported as
  /// if unanchored and the anchor is listed in [warnings].
  static WebworkICalImportPlan compute({
    required WebworkICalImport import,
    required WebworkSection target,
    WebworkAnnotationStore? annotations,
  }) {
    const codec = WebworkCalendarCodec();
    final storedById = {
      for (final a in codec.appointmentsFromSection(target)) a.id: a,
    };
    final storedIds = storedById.keys.toSet();
    final document = target.document;
    final lostAnchors = <ICalendarWarning>[];

    /// Where [anchor] sends a component of [bodyType], or null to treat it as
    /// unanchored.
    _Route? route(
      String? anchor,
      String uid,
      WebworkSectionType bodyType,
      bool Function(WebworkSectionAnnotations bucket) held,
    ) {
      if (anchor == null || anchor == target.id) return null;
      final section = document?.sections[anchor];
      if (section == null) {
        lostAnchors.add(_lostAnchor(uid, anchor,
            'which is not in this document'));
        return null;
      }
      final inStore =
          annotations != null && held(annotations.annotationsFor(anchor));
      if (section.type == bodyType && !inStore) return _Route.body;
      if (annotations == null) {
        lostAnchors.add(_lostAnchor(uid, anchor,
            'and no collaboration store is open for this folder to hold an '
            'annotation on it'));
        return null;
      }
      return _Route.annotation;
    }

    final added = <CalendarAppointment>[];
    final updated = <CalendarAppointment>[];
    final appointmentsElsewhere = <String, List<CalendarAppointment>>{};
    final annotatedAppointments = <ICalendarEvent>[];
    // Last occurrence of a repeated UID wins, so a file that names the same
    // event twice plans one write rather than an order-dependent two.
    final seen = <String, int>{};
    for (final event in import.events) {
      final appointment = event.appointment;
      final anchor = event.anchor;
      switch (route(anchor, appointment.id, WebworkSectionType.calendar,
          (b) => b.appointments.any((a) => a.id == appointment.id))) {
        case _Route.body:
          final list = appointmentsElsewhere.putIfAbsent(anchor!, () => []);
          list.removeWhere((a) => a.id == appointment.id);
          list.add(appointment);
          continue;
        case _Route.annotation:
          annotatedAppointments
              .removeWhere((e) => e.appointment.id == appointment.id);
          annotatedAppointments.add(event);
          continue;
        case null:
          break;
      }
      final bucket = storedIds.contains(appointment.id) ? updated : added;
      final at = seen[appointment.id];
      if (at != null) {
        bucket[at] = appointment;
        continue;
      }
      seen[appointment.id] = bucket.length;
      bucket.add(appointment);
    }

    // RECURRENCE-ID overrides whose series the file did not carry: the codec
    // already imported each override as a standalone appointment, and the
    // occurrence it replaces joins the EXDATE of the series this section
    // holds (D9 §4.4). The series is updated, never replaced.
    final orphanedOverrides = <ICalendarWarning>[];
    final exdated = <String, CalendarAppointment>{};
    for (final d in import.detachedOccurrences) {
      final stored = exdated[d.seriesId] ?? storedById[d.seriesId];
      if (stored == null || stored.allDay != d.isDate) {
        orphanedOverrides.add(
          ICalendarWarning(
            kind: ICalendarWarningKind.detachedOccurrence,
            uid: d.seriesId,
            message: stored == null
                ? 'the overridden series ${d.seriesId} is not in this calendar; '
                      'the override is imported as ${d.detachedId} on its own'
                : 'the overridden series ${d.seriesId} is '
                      '${stored.allDay ? 'all-day' : 'timed'} and the override '
                      'names its occurrence in the other form; no EXDATE was '
                      'added',
          ),
        );
        continue;
      }
      if (stored.exceptions.contains(d.occurrenceStart)) continue;
      exdated[d.seriesId] = stored.copy()
        ..exceptions = [...stored.exceptions, d.occurrenceStart];
    }
    for (final series in exdated.values) {
      seen[series.id] = updated.length;
      updated.add(series);
    }

    final unplaced = <WebworkICalTodo>[];
    final todosElsewhere = <String, List<WebworkTodo>>{};
    final annotatedTodos = <WebworkICalTodo>[];
    for (final entry in import.todos) {
      final anchor = entry.sectionId;
      switch (route(anchor, entry.todo.id, WebworkSectionType.todo,
          (b) => b.todos.any((t) => t.id == entry.todo.id))) {
        case _Route.body:
          final list = todosElsewhere.putIfAbsent(anchor!, () => []);
          list.removeWhere((t) => t.id == entry.todo.id);
          list.add(entry.todo);
        case _Route.annotation:
          annotatedTodos.removeWhere((t) => t.todo.id == entry.todo.id);
          annotatedTodos.add(entry);
        case null:
          unplaced.add(entry);
      }
    }

    return WebworkICalImportPlan._(
      import: import,
      targetId: target.id,
      added: List.unmodifiable(added),
      updated: List.unmodifiable(updated),
      unplacedTodos: List.unmodifiable(unplaced),
      todoTargets: List.unmodifiable(_todoTargetsOf(target)),
      appointmentsElsewhere: Map.unmodifiable(appointmentsElsewhere),
      todosElsewhere: Map.unmodifiable(todosElsewhere),
      annotatedAppointments: List.unmodifiable(annotatedAppointments),
      annotatedTodos: List.unmodifiable(annotatedTodos),
      lostAnchors: List.unmodifiable([...lostAnchors, ...orphanedOverrides]),
    );
  }

  static ICalendarWarning _lostAnchor(
          String uid, String anchor, String why) =>
      ICalendarWarning(
        kind: ICalendarWarningKind.droppedProperty,
        uid: uid,
        message: 'X-WEBWORK-SECTION anchors this on section $anchor, $why; '
            'it is imported without the anchor',
      );

  /// Every C3 section of [target]'s document, in `sections` iteration order.
  ///
  /// A draft section (no owner) has no document to search, so the list is
  /// empty and only [WebworkICalNewTodoSection] — which a draft also cannot
  /// honour — would remain. That is the right shape: an unowned section is not
  /// a place an import happens.
  static List<WebworkICalTodoTarget> _todoTargetsOf(WebworkSection target) {
    final document = target.document;
    if (document == null) return const [];
    final sections = [
      for (final section in document.sections.values)
        if (section.type == WebworkSectionType.todo) section,
    ];
    String headlineOf(WebworkSection s) =>
        s.headline.isEmpty ? s.id : s.headline;

    /// Ancestor headlines from the root down, joined for display.
    String pathOf(WebworkSection section) {
      final path = <String>[];
      final seen = <String>{section.id};
      var slot = document.slotOf(section.id);
      while (slot != null && seen.add(slot.parentId)) {
        final parent = document.sections[slot.parentId];
        if (parent == null) break;
        path.insert(0, headlineOf(parent));
        slot = document.slotOf(parent.id);
      }
      return path.join(' / ');
    }

    final byHeadline = <String, int>{};
    for (final s in sections) {
      byHeadline.update(headlineOf(s), (n) => n + 1, ifAbsent: () => 1);
    }
    final withPath = {
      for (final s in sections)
        s.id: byHeadline[headlineOf(s)] == 1
            ? headlineOf(s)
            : pathOf(s).isEmpty
                ? headlineOf(s)
                : '${headlineOf(s)} — ${pathOf(s)}',
    };
    final byLabel = <String, int>{};
    for (final label in withPath.values) {
      byLabel.update(label, (n) => n + 1, ifAbsent: () => 1);
    }
    return [
      for (final s in sections)
        WebworkICalTodoTarget(
          sectionId: s.id,
          headline: headlineOf(s),
          label: byLabel[withPath[s.id]] == 1
              ? withPath[s.id]
              : '${withPath[s.id]} (${s.id.substring(0, 8)})',
        ),
    ];
  }

  /// Writes the plan into [target] — and, when [destination] names one, the
  /// decoded `VTODO`s into a C3 section — returning the inverse of the whole
  /// import, or null when it would change nothing.
  ///
  /// **One operation, not two.** The two writes land in one
  /// [WebworkDocument.beginGroup], so the recorder receives a single entry and
  /// one Undo reverses both. Two independently reversible writes would let a
  /// user undo the appointments and keep the todos, which is a state the
  /// import never produced and nobody asked for.
  ///
  /// The group is opened unconditionally rather than only when two sections
  /// are written, so the entry the user sees is labelled *the import* whatever
  /// it turned out to contain. An empty group records nothing
  /// ([WebworkDocument.endGroup]), so a no-op import still leaves no entry.
  ///
  /// A todo the import **adds** from a file another calendar wrote — one no
  /// section already holds — is recorded as created on [now] (today when null)
  /// by [author], unless the file says who and when (D8 §2.1,
  /// [WebworkTodo.recordCreation]); a null [author] leaves `author` absent. A
  /// file Webwork wrote ([WebworkICalImport.writtenByWebwork]) is taken as it
  /// is, so an export imported again comes back equal. A todo that replaces a
  /// stored one keeps the stored `created` and `author` where the file has
  /// none, so importing the same file twice changes nothing.
  WebworkMutation? applyTo(
    WebworkSection target, {
    WebworkICalTodoDestination destination = const WebworkICalTodoDeclined(),
    DateTime? now,
    String? author,
  }) {
    final stamp = _Stamp(
      now ?? DateTime.now().toUtc(),
      author,
      foreign: !import.writtenByWebwork,
    );
    if (target.id != targetId) {
      throw ArgumentError(
          'plan was computed for section $targetId, not ${target.id}');
    }
    final document = target.document;
    if (document == null) {
      if (destination is! WebworkICalTodoDeclined) {
        throw StateError(
            'a todo destination needs a document; section $targetId has no '
            'owner');
      }
      // A draft has no group to open and no recorder to hand one to, so its
      // single write *is* the operation and its own inverse is the handle.
      return _writeAppointments(target);
    }

    document.beginGroup('Import calendar');
    WebworkMutationGroup? group;
    try {
      _writeAppointments(target);
      _writeElsewhere(document, stamp);
      _writeTodos(document, target, destination, stamp);
    } finally {
      group = document.endGroup();
    }
    return group.isEmpty ? null : group;
  }

  /// The whole import: the document half of [applyTo] and the annotation half
  /// of [_applyAnnotations], as **one** history entry.
  ///
  /// A document group cannot hold a collaboration write, so the two halves
  /// meet in [history]'s manager, where both are recorded
  /// ([WebworkUndoStack.group]). [history] is the stack of [target]'s own
  /// document — the one its recorder already is.
  ///
  /// The store is flushed after the entry is recorded, and a flush that fails
  /// is reported through the stack rather than thrown: the annotations were
  /// applied, and only their delivery was not (D11 §7.3).
  Future<void> apply(
    WebworkSection target, {
    WebworkICalTodoDestination destination = const WebworkICalTodoDeclined(),
    WebworkAnnotationStore? annotations,
    required String author,
    required DateTime now,
    required WebworkUndoStack history,
  }) async {
    final edits = await history.group('Import calendar', () async {
      applyTo(
        target,
        destination: destination,
        now: now,
        author: TomIdentity.attributionOf(author),
      );
      if (annotations == null) return const <WebworkAnnotationEdit>[];
      final edits =
          await _applyAnnotations(annotations, author: author, now: now);
      edits.forEach(history.recordAnnotation);
      return edits;
    });
    if (edits.isEmpty) return;
    try {
      await annotations!.flush();
    } catch (error) {
      history.onFailure(webworkAnnotationDeliveryNotice(
        scope: annotations!.scope.folder,
        sectionId: edits.first.sectionId,
        label: 'Import calendar',
        error: error,
      ));
    }
  }

  /// Writes [annotatedAppointments] and [annotatedTodos] to [annotations],
  /// returning one reversal per annotation that changed.
  ///
  /// Through [WebworkAnnotationEdit], the one authoring path (D11 §3.5). An
  /// annotation the store already holds is updated and one it does not is
  /// added; one that is already equal to what the file says produces no edit
  /// and is **not re-stamped**, so re-importing a file moves nothing.
  ///
  /// An imported todo has no envelope of its own — the file carries none — so
  /// a new one is created by [author] at [now], and an updated one keeps its
  /// creation and is stamped as edited by [author].
  Future<List<WebworkAnnotationEdit>> _applyAnnotations(
    WebworkAnnotationStore annotations, {
    required String author,
    required DateTime now,
  }) async {
    const label = 'Import calendar';
    final edits = <WebworkAnnotationEdit>[];
    for (final event in annotatedAppointments) {
      final section = event.anchor!;
      final held = annotations
          .annotationsFor(section)
          .appointments
          .any((a) => a.id == event.appointment.id);
      final edit = held
          ? await WebworkAppointmentAnnotationEdit.update(
              annotations, section, event.appointment,
              label: label)
          : await WebworkAppointmentAnnotationEdit.add(
              annotations, section, event.appointment,
              label: label);
      if (edit != null) edits.add(edit);
    }
    for (final entry in annotatedTodos) {
      final section = entry.sectionId!;
      final held = annotations
          .annotationsFor(section)
          .todos
          .where((t) => t.id == entry.todo.id)
          .firstOrNull;
      final edit = held == null
          ? await WebworkTodoAnnotationEdit.add(
              annotations,
              section,
              WebworkAnnotatedTodo(
                todo: _Stamp(
                  now,
                  TomIdentity.attributionOf(author),
                  foreign: !import.writtenByWebwork,
                ).created(entry.todo),
                envelope:
                    WebworkAnnotationEnvelope(created: now, author: author),
              ),
              label: label)
          : await WebworkTodoAnnotationEdit.update(
              annotations, section,
              held.withTodo(_Stamp.replacing(held.todo, entry.todo)),
              label: label, editedAt: now, editor: author);
      if (edit != null) edits.add(edit);
    }
    return edits;
  }

  /// Merges the components anchored on other sections into those sections'
  /// bodies, by the rule the target's own merge uses.
  void _writeElsewhere(WebworkDocument document, _Stamp stamp) {
    const calendars = WebworkCalendarCodec();
    for (final entry in _appointmentsElsewhere.entries) {
      final section = document.sections[entry.key]!;
      final incoming = {for (final a in entry.value) a.id: a};
      calendars.storeAppointmentsInSection(
        section,
        [
          for (final stored in calendars.appointmentsFromSection(section))
            incoming.remove(stored.id) ?? stored,
          ...incoming.values,
        ],
        label: 'Import calendar',
      );
    }
    const todos = WebworkTodoCodec();
    for (final entry in _todosElsewhere.entries) {
      final section = document.sections[entry.key]!;
      final incoming = {for (final t in entry.value) t.id: t};
      todos.storeListInSection(
        section,
        WebworkTodoList(items: [
          for (final stored in todos.listFromSection(section).items)
            switch (incoming.remove(stored.id)) {
              final replacement? => _Stamp.replacing(stored, replacement),
              null => stored,
            },
          for (final added in incoming.values) stamp.created(added),
        ]),
        label: 'Import calendar',
      );
    }
  }

  WebworkSectionEdit? _writeAppointments(WebworkSection target) {
    // Nothing incoming means nothing to merge, and the merge is not free: a
    // calendar section whose body has never been written has no `appointments`
    // key at all, so re-storing its (empty) list would normalize `{}` into
    // `{'appointments': []}` — a real edit, a dirty document and an undo entry,
    // all produced by an import that imported nothing.
    if (isEmpty) return null;
    const codec = WebworkCalendarCodec();
    final incoming = {for (final a in [...updated, ...added]) a.id: a};
    final merged = <CalendarAppointment>[
      for (final stored in codec.appointmentsFromSection(target))
        incoming.remove(stored.id) ?? stored,
      ...incoming.values,
    ];

    return codec.storeAppointmentsInSection(
      target,
      merged,
      label: 'Import calendar',
    );
  }

  /// Resolves [destination] to a C3 section and merges [unplacedTodos] into it.
  ///
  /// The merge is the same rule the appointments use — incoming replaces a
  /// stored item of the same id, everything else is appended in file order —
  /// so re-importing the same `.ics` into the same section is idempotent for
  /// both halves rather than for one of them.
  void _writeTodos(
    WebworkDocument document,
    WebworkSection target,
    WebworkICalTodoDestination destination,
    _Stamp stamp,
  ) {
    if (unplacedTodos.isEmpty) return;
    final section = switch (destination) {
      WebworkICalTodoDeclined() => null,
      WebworkICalTodoSection(:final sectionId) =>
        _existingTodoSection(document, sectionId),
      WebworkICalNewTodoSection(:final headline, :final sectionId) =>
        document.createSection(
          id: sectionId ?? const Uuid().v4(),
          type: WebworkSectionType.todo,
          headline: headline,
          parentId: document.slotOf(target.id)?.parentId ?? document.rootId,
          index: null,
          label: 'Import calendar',
        ),
    };
    if (section == null) return;

    const codec = WebworkTodoCodec();
    final incoming = {for (final t in unplacedTodos) t.todo.id: t.todo};
    final merged = <WebworkTodo>[
      for (final stored in codec.listFromSection(section).items)
        switch (incoming.remove(stored.id)) {
          final replacement? => _Stamp.replacing(stored, replacement),
          null => stored,
        },
      for (final added in incoming.values) stamp.created(added),
    ];

    codec.storeListInSection(
      section,
      WebworkTodoList(items: merged),
      label: 'Import calendar',
    );
  }

  static WebworkSection _existingTodoSection(
      WebworkDocument document, String sectionId) {
    final section = document.sections[sectionId];
    if (section == null) {
      throw ArgumentError('no section $sectionId in this document');
    }
    if (section.type != WebworkSectionType.todo) {
      throw ArgumentError(
          'Section $sectionId is ${section.type.name}, not todo');
    }
    return section;
  }

}

/// Where an anchor sends a component.
enum _Route { body, annotation }

/// When, and by whom, the todos an import adds were made.
class _Stamp {
  const _Stamp(this.on, this.author, {required this.foreign});

  final DateTime on;
  final String? author;

  /// Whether the file came from another calendar; a Webwork file is taken as
  /// it is.
  final bool foreign;

  /// [todo] as added: from a foreign file, recorded as created, keeping what
  /// the file says.
  WebworkTodo created(WebworkTodo todo) => foreign
      ? (todo.copy()
        ..recordCreation(
            on: todo.created ?? on, author: todo.author ?? author))
      : todo;

  /// [incoming] replacing [stored]: the stored creation facts survive where
  /// the file states none.
  static WebworkTodo replacing(WebworkTodo stored, WebworkTodo incoming) {
    if (incoming.created != null && incoming.author != null) return incoming;
    return incoming.copy()
      ..created = incoming.created ?? stored.created
      ..author = incoming.author ?? stored.author;
  }
}
