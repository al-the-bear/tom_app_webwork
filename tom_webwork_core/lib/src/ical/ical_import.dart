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

import '../model/appointment.dart';
import '../model/section.dart';
import 'icalendar.dart';

/// The inverse of one [WebworkICalImportPlan.applyTo] — a single step, undone.
///
/// D2 §7 builds composable undo on per-step inverses rather than on document
/// snapshots, because a snapshot does not survive the multi-thousand-step
/// sequences a script can produce. An import is not such a sequence: it is
/// **one** field mutation on **one** section, so its per-step inverse simply
/// *is* the section's previous body. That is why applying an `.ics` is a single
/// undo step and not a group — there is nothing to group.
class WebworkICalImportUndo {
  final WebworkSection _section;
  final Map<String, Object?> _content;
  final DateTime _modified;

  WebworkICalImportUndo._(this._section, this._content, this._modified);

  /// Restores the section to its exact pre-apply body and timestamp.
  void revert() {
    _section.content = _content;
    _section.modified = _modified;
  }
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
  /// They are surfaced rather than discarded: dropping them unannounced would
  /// reinstate one layer down the exact silence this whole flow removes.
  final List<WebworkICalTodo> unplacedTodos;

  const WebworkICalImportPlan._({
    required this.import,
    required this.targetId,
    required this.added,
    required this.updated,
    required this.unplacedTodos,
  });

  /// Everything the decode reinterpreted or discarded (D9 §6.2).
  List<WebworkICalWarning> get warnings => import.warnings;

  /// Whether applying would write anything at all. A file of nothing but
  /// `VTODO`s is *not* empty of interest — [unplacedTodos] still has something
  /// to say — but there is nothing to write to a calendar section.
  bool get isEmpty => added.isEmpty && updated.isEmpty;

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
    );
  }

  /// Writes the plan into [target] and returns the inverse.
  ///
  /// One `content` replacement, one `modified` bump — the single mutation that
  /// makes the whole import one undo step.
  WebworkICalImportUndo applyTo(WebworkSection target) {
    if (target.id != targetId) {
      throw ArgumentError(
          'plan was computed for section $targetId, not ${target.id}');
    }
    const codec = WebworkCalendarCodec();
    final undo =
        WebworkICalImportUndo._(target, target.content, target.modified);

    final incoming = {for (final a in [...updated, ...added]) a.id: a};
    final merged = <WebworkAppointment>[
      for (final stored in codec.appointmentsFromSection(target))
        incoming.remove(stored.id) ?? stored,
      ...incoming.values,
    ];

    codec.storeAppointmentsInSection(target, merged);
    target.modified = DateTime.now().toUtc();
    return undo;
  }
}
