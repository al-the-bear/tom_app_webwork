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

import 'package:uuid/uuid.dart';

import '../model/appointment.dart';
import '../model/document.dart';
import '../model/mutation.dart';
import '../model/section.dart';
import '../model/todo.dart';
import '../model/todo_list.dart';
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

  const WebworkICalTodoTarget({required this.sectionId, required this.headline});

  @override
  bool operator ==(Object other) =>
      other is WebworkICalTodoTarget &&
      other.sectionId == sectionId &&
      other.headline == headline;

  @override
  int get hashCode => Object.hash(sectionId, headline);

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
  final List<WebworkAppointment> added;

  /// Incoming appointments whose `UID` already names a stored one, which they
  /// replace field-for-field (§6.2's idempotent re-import).
  final List<WebworkAppointment> updated;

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
  });

  /// Everything the decode reinterpreted or discarded (D9 §6.2).
  List<WebworkICalWarning> get warnings => import.warnings;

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
      (unplacedTodos.isNotEmpty && destination is! WebworkICalTodoDeclined);

  /// Appointments the apply would end up storing (new plus replaced).
  int get appointmentCount => added.length + updated.length;

  /// [warnings] grouped by kind, kinds in enum-declaration order.
  ///
  /// Ordered here rather than in the dialog so that what a user sees does not
  /// depend on the order the codec happened to discover the defects in — and
  /// so the ordering is testable without a widget.
  Map<WebworkICalWarningKind, List<WebworkICalWarning>> get warningsByKind {
    final byKind = <WebworkICalWarningKind, List<WebworkICalWarning>>{};
    for (final kind in WebworkICalWarningKind.values) {
      final of = warnings.where((w) => w.kind == kind).toList();
      if (of.isNotEmpty) byKind[kind] = of;
    }
    return byKind;
  }

  /// Works out what [import] would do to [target], writing nothing.
  ///
  /// Throws [ArgumentError] when [target] is not a calendar section — the
  /// caller picked the wrong destination, which is a bug and not a warning.
  static WebworkICalImportPlan compute({
    required WebworkICalImport import,
    required WebworkSection target,
  }) {
    const codec = WebworkCalendarCodec();
    final storedIds = {
      for (final a in codec.appointmentsFromSection(target)) a.id,
    };

    final added = <WebworkAppointment>[];
    final updated = <WebworkAppointment>[];
    // Last occurrence of a repeated UID wins, so a file that names the same
    // event twice plans one write rather than an order-dependent two.
    final seen = <String, int>{};
    for (final event in import.events) {
      final appointment = event.appointment;
      final bucket = storedIds.contains(appointment.id) ? updated : added;
      final at = seen[appointment.id];
      if (at != null) {
        bucket[at] = appointment;
        continue;
      }
      seen[appointment.id] = bucket.length;
      bucket.add(appointment);
    }

    return WebworkICalImportPlan._(
      import: import,
      targetId: target.id,
      added: List.unmodifiable(added),
      updated: List.unmodifiable(updated),
      unplacedTodos: List.unmodifiable(import.todos),
      todoTargets: List.unmodifiable(_todoTargetsOf(target)),
    );
  }

  /// Every C3 section of [target]'s document, in `sections` iteration order.
  ///
  /// A draft section (no owner) has no document to search, so the list is
  /// empty and only [WebworkICalNewTodoSection] — which a draft also cannot
  /// honour — would remain. That is the right shape: an unowned section is not
  /// a place an import happens.
  static List<WebworkICalTodoTarget> _todoTargetsOf(WebworkSection target) {
    final document = target.document;
    if (document == null) return const [];
    return [
      for (final section in document.sections.values)
        if (section.type == WebworkSectionType.todo)
          WebworkICalTodoTarget(
            sectionId: section.id,
            headline: section.headline.isEmpty ? section.id : section.headline,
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
  WebworkMutation? applyTo(
    WebworkSection target, {
    WebworkICalTodoDestination destination = const WebworkICalTodoDeclined(),
  }) {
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
      _writeTodos(document, target, destination);
    } finally {
      group = document.endGroup();
    }
    return group.isEmpty ? null : group;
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
    final merged = <WebworkAppointment>[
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
          parentId: _parentOf(document, target.id) ?? document.rootId,
          index: null,
          label: 'Import calendar',
        ),
    };
    if (section == null) return;

    const codec = WebworkTodoCodec();
    final incoming = {for (final t in unplacedTodos) t.todo.id: t.todo};
    final merged = <WebworkTodo>[
      for (final stored in codec.listFromSection(section).items)
        incoming.remove(stored.id) ?? stored,
      ...incoming.values,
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

  /// The section holding an internal child slot for [childId], or null.
  ///
  /// Null is the root's answer and also an unreachable section's, and the
  /// caller treats both the same way — a new todo section goes under the root.
  /// Distinguishing them would buy a branch and no behaviour: an import into a
  /// section nothing references is already a document nobody can navigate.
  static String? _parentOf(WebworkDocument document, String childId) {
    for (final section in document.sections.values) {
      for (final child in section.children) {
        if (child.ref.isInternal && child.ref.sectionId == childId) {
          return section.id;
        }
      }
    }
    return null;
  }
}
