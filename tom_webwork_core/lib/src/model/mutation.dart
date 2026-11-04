import 'package:tom_core_sync/tom_core_sync.dart';

import '../collaboration/annotation_edit.dart';
import 'change_event.dart';
import 'document.dart';
import 'section.dart';

/// The inverse of one applied step of the D2 §2.3 mutation API.
///
/// §7 builds composable undo on **per-step inverses**, not on document
/// snapshots, and says so for a concrete reason: a D32 script run and a D35
/// agent run are each one group, and those produce sequences a snapshot per
/// step could not survive. So every mutation computes its inverse at the
/// moment it has the information, and a group is undone by replaying its
/// steps' inverses newest-first.
///
/// The family is `sealed` because it is closed by construction: an inverse
/// exists for a §2.3 operation, and §2.3 is a table. A new variant means a new
/// row in that table, which is a spec change — and a `switch` over these that
/// stops being exhaustive is exactly the notice such a change should get.
sealed class WebworkMutation {
  const WebworkMutation();

  /// A short, user-facing label ("Rename column") — the undo entry's name.
  String get label;

  /// Restores the state this mutation replaced, against [document].
  ///
  /// Emits the ordinary §8.2 events with [WebworkChangeOrigin.undo], because an
  /// undo *is* a mutation: an index that had to know the difference would be
  /// an index with two code paths, and the second is always the untested one.
  ///
  /// It **records nothing**, and that is the half an index cannot see. A
  /// restoration is performed by calling the §2.3 API, so each of its steps
  /// computes an inverse of its own — the inverse of the inverse, which is the
  /// *redo*. §7 gives redo to the undo stack, which is already holding this
  /// mutation; letting the document push it too would mean the first undo
  /// deposits an entry whose undo re-applies the edit, and the stack stops
  /// being a history and becomes a two-cycle.
  ///
  /// The same suppression is what makes [WebworkDocument.runGroup]'s rollback
  /// honest: a failed run leaves no entry, and the rollback that achieves it
  /// must not leave one either.
  ///
  /// Not overridable: it is the wrapper, and [_applyInverse] is the part a
  /// variant supplies.
  void undo(WebworkDocument document) =>
      document.withoutRecording(() => _applyInverse(document));

  /// The restoration itself, expressed in §2.3 calls.
  void _applyInverse(WebworkDocument document);
}

/// The inverse of one write to a section's own fields — "this section, before".
///
/// The whole field set is captured, not a per-field delta. A checklist row
/// edit, a headline rename and an appointment's recurrence change are all
/// "this section, before" versus "after", and a section's fields are small; a
/// per-field delta would be a second encoding of the same thing, with a second
/// set of bugs. What is deliberately **not** here is structure — [children],
/// and existence itself — which have their own variants below, because
/// "this section, before" cannot express a section that did not exist.
///
/// [previousModified] is part of the capture because a restored body with a
/// bumped stamp is a section that still looks edited: the state and the stamp
/// are one fact and are restored as one.
class WebworkSectionEdit extends WebworkMutation {
  /// The section that was written.
  final String sectionId;

  @override
  final String label;

  final String previousHeadline;
  final WebworkSectionType previousType;
  final List<String> previousCategories;
  final Map<String, Object?> previousContent;
  final WebworkPresentation? previousPresentation;
  final bool previousTemplate;
  final String? previousSource;
  final DateTime previousModified;

  WebworkSectionEdit({
    required this.sectionId,
    required this.label,
    required this.previousHeadline,
    required this.previousType,
    required List<String> previousCategories,
    required Map<String, Object?> previousContent,
    required this.previousPresentation,
    required this.previousTemplate,
    this.previousSource,
    required DateTime previousModified,
  })  : previousCategories = webworkFreezeList(previousCategories),
        previousContent = webworkFreezeMap(previousContent),
        previousModified = previousModified.toUtc();

  /// Captures [section]'s current field state, to be taken *before* a write.
  factory WebworkSectionEdit.capture({
    required WebworkSection section,
    required String label,
  }) =>
      WebworkSectionEdit(
        sectionId: section.id,
        label: label,
        previousHeadline: section.headline,
        previousType: section.type,
        // Already frozen — the freeze in the constructor is a no-op copy of an
        // unmodifiable view, not a second deep walk.
        previousCategories: section.categories,
        previousContent: section.content,
        previousPresentation: section.presentation,
        previousTemplate: section.template,
        previousSource: section.source,
        previousModified: section.modified,
      );

  /// True when nothing actually differs — the mutation API drops these rather
  /// than pushing an undo entry that would undo nothing.
  bool matches(WebworkSection section) =>
      metaMatches(section) && contentMatches(section);

  /// True when none of the §3 fields a `metaChanged` event reports differ —
  /// headline, type, categories, presentation, template, source (D2 §8.2).
  bool metaMatches(WebworkSection section) =>
      section.headline == previousHeadline &&
      section.type == previousType &&
      _sameStrings(section.categories, previousCategories) &&
      section.presentation == previousPresentation &&
      section.template == previousTemplate &&
      section.source == previousSource;

  /// True when the body a `contentChanged` event reports does not differ.
  bool contentMatches(WebworkSection section) =>
      _sameContent(section.content, previousContent);

  @override
  void _applyInverse(WebworkDocument document) =>
      document.restoreSectionFields(this, origin: WebworkChangeOrigin.undo);

  @override
  String toString() => 'WebworkSectionEdit($label on $sectionId)';
}

/// The inverse of a child-slot edit — "this parent's slot list, before".
///
/// Whole-list for the same reason [WebworkSectionEdit] is whole-field: a slot
/// list is short, order is significant, and an index-based delta would have to
/// re-derive positions that the list already states.
class WebworkChildrenEdit extends WebworkMutation {
  final String parentId;

  @override
  final String label;

  final List<WebworkChild> previousChildren;
  final DateTime previousModified;

  WebworkChildrenEdit({
    required this.parentId,
    required this.label,
    required List<WebworkChild> previousChildren,
    required DateTime previousModified,
  })  : previousChildren = List.unmodifiable(previousChildren),
        previousModified = previousModified.toUtc();

  factory WebworkChildrenEdit.capture({
    required WebworkSection parent,
    required String label,
  }) =>
      WebworkChildrenEdit(
        parentId: parent.id,
        label: label,
        previousChildren: parent.children,
        previousModified: parent.modified,
      );

  /// True when nothing actually differs — see [WebworkSectionEdit.matches].
  bool matches(WebworkSection parent) {
    if (parent.children.length != previousChildren.length) return false;
    for (var i = 0; i < previousChildren.length; i++) {
      if (parent.children[i] != previousChildren[i]) return false;
    }
    return true;
  }

  @override
  void _applyInverse(WebworkDocument document) =>
      document.restoreChildren(this, origin: WebworkChangeOrigin.undo);

  @override
  String toString() => 'WebworkChildrenEdit($label on $parentId)';
}

/// The inverse of "a section came into existence": remove it again.
///
/// Carries only the id, because undoing a creation destroys the section rather
/// than restoring one — the state to restore is its *absence*.
class WebworkSectionAdded extends WebworkMutation {
  final String sectionId;

  @override
  final String label;

  const WebworkSectionAdded({required this.sectionId, required this.label});

  @override
  void _applyInverse(WebworkDocument document) =>
      document.detachSection(sectionId, origin: WebworkChangeOrigin.undo);

  @override
  String toString() => 'WebworkSectionAdded($label: $sectionId)';
}

/// The inverse of "a section left": put it back.
///
/// Holds the section object itself. That is safe precisely because a removed
/// section is **detached** — its owner is cleared, nothing else can reach it,
/// and every mutable part of it is deeply frozen — so this is a reference to
/// an immutable island rather than a snapshot that can go stale.
class WebworkSectionRemoved extends WebworkMutation {
  final WebworkSection section;

  @override
  final String label;

  const WebworkSectionRemoved({required this.section, required this.label});

  @override
  void _applyInverse(WebworkDocument document) =>
      document.attachSection(section, origin: WebworkChangeOrigin.undo);

  @override
  String toString() => 'WebworkSectionRemoved($label: ${section.id})';
}

/// The inverse of `updatePreferences` — the previous mapping of one group, or
/// its absence (`null`).
///
/// Group-scoped rather than whole-block because §2.3 makes the *group* the
/// unit of replacement and forbids removing groups this build does not know:
/// an unknown group can therefore never have been touched, so restoring one
/// group restores everything the call could have changed.
class WebworkPreferencesEdit extends WebworkMutation {
  final String group;

  @override
  final String label;

  final Map<String, Object?>? previousMapping;

  WebworkPreferencesEdit({
    required this.group,
    required this.label,
    required Map<String, Object?>? previousMapping,
  }) : previousMapping =
            previousMapping == null ? null : webworkFreezeMap(previousMapping);

  /// Through the restore path rather than `updatePreferences`: the group
  /// being put back may be one this build does not know, which a merge may
  /// write and which `updatePreferences` refuses.
  @override
  void _applyInverse(WebworkDocument document) =>
      document.restorePreferenceGroup(
        group,
        previousMapping,
        label: label,
        origin: WebworkChangeOrigin.undo,
      );

  @override
  String toString() => 'WebworkPreferencesEdit($label: $group)';
}

/// The inverse of a change to a section's §8.4 conflict record — the record
/// as it stood before, or its absence (`null`).
///
/// A record is document state like any other field, and D5 §5's confirm is
/// **one** gesture that does two things: swaps the live section for the chosen
/// version and retires the record. Without this variant the second half had no
/// inverse, so undoing a resolution put the old section back while the
/// document went on claiming it was settled — the one combination §8.4 exists
/// to prevent, reachable with two keystrokes. Restoring the record restores the
/// document's memory that nobody has confirmed this section.
///
/// [previousRecord] is carried whole (loser locator and retained state) because
/// a re-recorded conflict has to be as resolvable as the original: a record
/// without its retained side would send the merge view back to a two-pane
/// degradation the user never saw the first time.
class WebworkConflictEdit extends WebworkMutation {
  final String sectionId;

  @override
  final String label;

  final TomConflictRecord<WebworkSection>? previousRecord;

  WebworkConflictEdit({
    required this.sectionId,
    required this.label,
    required TomConflictRecord<WebworkSection>? previousRecord,
  }) : previousRecord = previousRecord?.copyWith((s) => s.clone());

  @override
  void _applyInverse(WebworkDocument document) {
    final record = previousRecord;
    if (record == null) {
      document.resolveConflict(sectionId, origin: WebworkChangeOrigin.undo);
    } else {
      document.recordConflict(record.copyWith((s) => s.clone()), origin: WebworkChangeOrigin.undo);
    }
  }

  @override
  String toString() =>
      'WebworkConflictEdit($label on $sectionId, '
      '${previousRecord == null ? "none" : "record"} before)';
}

/// A composite of steps applied in order and undone **newest-first** (§7).
///
/// Groups nest. One user gesture is one group; a whole D32 script run or D35
/// agent run is one group that may contain thousands of steps and other
/// groups. Undoing it is one act for the user and a reverse replay for the
/// document, which is the property that lets a failed run be rolled back to
/// the exact pre-run state without a snapshot.
///
/// **A group keeps one field edit per section — the first** (woneprpd123). A
/// [WebworkSectionEdit] restores every field of its section, and the steps are
/// undone newest-first, so of all the edits a group holds for one section the
/// one applied *last* — the first recorded — alone decides the result; the
/// others are overwritten before anything reads them. Nothing else in a group
/// reads a section's fields: structure steps carry `children`, and a removal
/// snapshots the section itself. So dropping the later ones changes no
/// outcome — of an undo, of the redo captured from it, or of a failed run's
/// rollback — and it is what bounds the group. Measured
/// (`tool/measure_group_retention.dart`), a script loop at the §6.2 budget
/// rewriting a 4 KB body held +451 MB of previous bodies in one entry, and a
/// loop appending to one grew with the square of its length (+1.8 GB at
/// 10 000 writes); with this rule both hold one previous body per section.
class WebworkMutationGroup extends WebworkMutation {
  @override
  final String label;

  final List<WebworkMutation> _steps = [];

  /// Sections that already have their field edit in [_steps].
  final Set<String> _editedSections = {};

  WebworkMutationGroup(this.label);

  List<WebworkMutation> get steps => List.unmodifiable(_steps);

  bool get isEmpty => _steps.isEmpty;
  bool get isNotEmpty => _steps.isNotEmpty;

  void add(WebworkMutation step) {
    if (step is WebworkSectionEdit && !_editedSections.add(step.sectionId)) {
      return;
    }
    _steps.add(step);
  }

  @override
  void _applyInverse(WebworkDocument document) {
    for (var i = _steps.length - 1; i >= 0; i--) {
      _steps[i]._applyInverse(document);
    }
  }

  @override
  String toString() => 'WebworkMutationGroup($label, ${_steps.length} steps)';
}

/// The label of the one history entry a confirmed conflict resolution makes
/// (D5 §5). Named, because it is read back: the history is asked whether an
/// entry with this label is among the unsaved changes.
const webworkResolveConflictLabel = 'Resolve conflict';

/// The label of the one history entry applying a merge makes (D2 §7) — a
/// lost save race or a sync pull, folded into the open document.
const webworkMergeLabel = 'Merge changes';

/// Where completed top-level mutations go.
///
/// The document records inverses; it does not keep a stack. That separation is
/// deliberate: `WebworkDocument` is the write path, and an undo *stack* is a
/// session-scoped, listenable thing that D2 §7 assigns to `tom_forge_core`'s
/// `ForgeUndoManager`. Binding one here would mean two answers to "what is
/// undoable", and the shell would have to pick.
///
/// It is also the document's **history sink** for what a surface writes
/// outside the document: an annotation edit ([recordAnnotation]) and a
/// gesture spanning both ([group]). A surface asks the recorder, never the
/// concrete history behind it.
abstract interface class WebworkMutationRecorder {
  /// Records a completed top-level mutation (its inverse).
  void record(WebworkMutation mutation);

  /// Records an annotation write a surface made through the folder's store,
  /// which the document does not see on its own, so that it is undone with
  /// the document's other edits (D2 §7, D11 §3.5).
  void recordAnnotation(WebworkAnnotationEdit edit);

  /// Runs [body] so that everything it records — mutations and annotation
  /// writes — is one entry labelled [label].
  Future<T> group<T>(String label, Future<T> Function() body);
}

bool _sameStrings(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sameContent(Map<String, Object?> a, Map<String, Object?> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key)) return false;
    if (!_sameValue(entry.value, b[entry.key])) return false;
  }
  return true;
}

bool _sameValue(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key)) return false;
      if (!_sameValue(entry.value, b[entry.key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_sameValue(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
