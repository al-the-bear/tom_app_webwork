/// The D11 §7.2 annotation merge: per `(sectionId, kind, id)` three-way.
///
/// It is the same principle as the document merge (D1 §8.3, `webworkMergeDocuments`)
/// applied one level finer. A document merges per section because a section is
/// the unit a user edits; a collaboration file merges per **annotation item**
/// because two people annotating the same section are not in conflict — they
/// are doing the ordinary thing. Merging a sidecar at section granularity would
/// make every second comment on a busy section a conflict.
library;

import 'package:tom_basics/utilities.dart';
import '../model/annotation.dart';
import '../model/appointment.dart';
import '../model/collaboration.dart';
import '../model/comment.dart';
import '../model/conflict.dart';
import '../yaml/section_codec.dart';

/// Which side of a merge a value came from.
enum WebworkAnnotationSide { ours, theirs }

/// A genuine annotation conflict: **both sides changed the same item, and
/// differently**.
///
/// The two versions are carried in serialized form rather than as typed
/// objects. The three annotation kinds share no supertype — inventing one just
/// so a conflict record could hold "an annotation" would put a type into the
/// model whose only purpose is this list. The map is what a three-way merge
/// view renders anyway, and the *merged* store keeps the winner fully typed.
class WebworkAnnotationConflict implements WebworkSyncConflict {
  @override
  final String sectionId;
  final WebworkAnnotationKind kind;

  /// The annotation's id within its bucket.
  final String id;

  /// Our version, or null when our side deleted it.
  final Map<String, Object?>? ours;

  /// Their version, or null when their side deleted it.
  final Map<String, Object?>? theirs;

  /// Which side survived. A conflict always has a survivor: two sides that
  /// both deleted an item agree, and so never conflict.
  final WebworkAnnotationSide winner;

  const WebworkAnnotationConflict({
    required this.sectionId,
    required this.kind,
    required this.id,
    required this.ours,
    required this.theirs,
    required this.winner,
  });

  /// The version that did not survive, or null when the losing side was a
  /// deletion — a deletion has nothing to show.
  Map<String, Object?>? get loser =>
      winner == WebworkAnnotationSide.ours ? theirs : ours;

  @override
  String toString() =>
      'WebworkAnnotationConflict(${kind.name} $id on $sectionId, '
      '${winner.name} won)';
}

/// Result of a per-item collaboration merge.
class WebworkAnnotationMergeResult {
  final WebworkCollaboration merged;
  final List<WebworkAnnotationConflict> conflicts;

  const WebworkAnnotationMergeResult({
    required this.merged,
    required this.conflicts,
  });

  bool get hasConflicts => conflicts.isNotEmpty;
}

/// Merges two divergent copies of a folder's collaboration content against
/// their common ancestor [base].
///
/// Classification per item, mirroring `webworkMergeDocuments`:
///
/// * neither side changed it, or only one did → take that side, no conflict;
/// * both changed it to the same thing → take it, no conflict;
/// * both changed it differently → a surfaced conflict, auto-resolved by
///   [_winner].
///
/// [base] is required rather than optional for the same reason it is in
/// `webworkMergeDocuments`: a caller that cannot name the ancestor is merging blind,
/// and passing an empty [WebworkCollaboration] says so explicitly.
///
/// **Anchoring is preserved, never resolved by merge** (D11 §7.2): no item is
/// dropped because its `blockId`/`sectionId` no longer resolves. That is a
/// presentation-time degrade (D2 §4.2), and a merge that pruned orphans would
/// delete a user's comment as a side effect of an unrelated edit.
WebworkAnnotationMergeResult webworkMergeAnnotations(
  WebworkCollaboration ours,
  WebworkCollaboration theirs, {
  required WebworkCollaboration base,
}) {
  final merged = WebworkCollaboration();
  final conflicts = <WebworkAnnotationConflict>[];

  final sectionIds = <String>{
    ...base.sections.keys,
    ...ours.sections.keys,
    ...theirs.sections.keys,
  };

  for (final sectionId in sectionIds) {
    final bucket = WebworkSectionAnnotations();

    _mergeKind<WebworkComment>(
      sectionId: sectionId,
      kind: WebworkAnnotationKind.comment,
      base: base.sections[sectionId]?.comments ?? const [],
      ours: ours.sections[sectionId]?.comments ?? const [],
      theirs: theirs.sections[sectionId]?.comments ?? const [],
      idOf: (c) => c.id,
      mapOf: (c) => c.toMap(),
      stampOf: (c) => c.mergeStamp,
      into: bucket.comments,
      conflicts: conflicts,
    );

    _mergeKind<WebworkAnnotatedTodo>(
      sectionId: sectionId,
      kind: WebworkAnnotationKind.todo,
      base: base.sections[sectionId]?.todos ?? const [],
      ours: ours.sections[sectionId]?.todos ?? const [],
      theirs: theirs.sections[sectionId]?.todos ?? const [],
      idOf: (t) => t.id,
      mapOf: (t) => t.toMap(),
      stampOf: (t) => t.envelope.mergeStamp,
      into: bucket.todos,
      conflicts: conflicts,
    );

    _mergeKind<WebworkAppointment>(
      sectionId: sectionId,
      kind: WebworkAnnotationKind.appointment,
      base: base.sections[sectionId]?.appointments ?? const [],
      ours: ours.sections[sectionId]?.appointments ?? const [],
      theirs: theirs.sections[sectionId]?.appointments ?? const [],
      idOf: (a) => a.id,
      mapOf: (a) => a.toMap(),
      // Appointments carry no envelope (D11 §1.4 keeps the D9 schema
      // unchanged), so they always fall through to the content tiebreak.
      stampOf: (a) => null,
      into: bucket.appointments,
      conflicts: conflicts,
    );

    if (bucket.isNotEmpty) merged.sections[sectionId] = bucket;
  }

  return WebworkAnnotationMergeResult(merged: merged, conflicts: conflicts);
}

void _mergeKind<T>({
  required String sectionId,
  required WebworkAnnotationKind kind,
  required List<T> base,
  required List<T> ours,
  required List<T> theirs,
  required String Function(T) idOf,
  required Map<String, Object?> Function(T) mapOf,
  required DateTime? Function(T) stampOf,
  required List<T> into,
  required List<WebworkAnnotationConflict> conflicts,
}) {
  final baseById = {for (final item in base) idOf(item): item};
  final oursById = {for (final item in ours) idOf(item): item};
  final theirsById = {for (final item in theirs) idOf(item): item};

  // Sorted so the merge itself is deterministic: two hosts merging the same
  // three inputs must produce the same list, not merely the same set.
  final ids = <String>{...baseById.keys, ...oursById.keys, ...theirsById.keys}
      .toList()
    ..sort();

  for (final id in ids) {
    final ancestor = baseById[id];
    final our = oursById[id];
    final their = theirsById[id];

    final weChanged = !_same(ancestor, our, mapOf);
    final theyChanged = !_same(ancestor, their, mapOf);

    if (!theyChanged) {
      // Only we touched it (or nobody did) — including ours being a deletion.
      if (our != null) into.add(our);
      continue;
    }
    if (!weChanged) {
      if (their != null) into.add(their);
      continue;
    }
    if (_same(our, their, mapOf)) {
      // Both sides made the same edit, or both deleted it. No disagreement.
      if (our != null) into.add(our);
      continue;
    }

    final side = _winner(our, their, mapOf, stampOf);
    final chosen = side == WebworkAnnotationSide.ours ? our : their;
    conflicts.add(WebworkAnnotationConflict(
      sectionId: sectionId,
      kind: kind,
      id: id,
      ours: our == null ? null : mapOf(our),
      theirs: their == null ? null : mapOf(their),
      winner: side,
    ));
    into.add(chosen as T);
  }
}

bool _same<T>(T? a, T? b, Map<String, Object?> Function(T) mapOf) {
  if (a == null || b == null) return a == null && b == null;
  return webworkDeepEquals(mapOf(a), mapOf(b));
}

/// Picks the surviving version of a genuinely conflicting item.
///
/// 1. **An edit always beats a deletion** — content is never lost. The
///    deleting user can delete again; the editing user cannot retype what was
///    thrown away.
/// 2. Otherwise the newer [WebworkAnnotationEnvelope.mergeStamp] wins
///    (`updated`, falling back to `created` — D11 §7.2).
/// 3. On an equal or absent stamp, the lexicographically greater serialized
///    form wins.
///
/// Rule 3 is not arbitrary tie-breaking, it is what makes the merge
/// **convergent**. `webworkMergeDocuments` can afford "ours on a tie" because two
/// sections rarely share a `modified` instant; here appointments carry no
/// timestamp at all (D11 §1.4), so a side-preferring tiebreak would have each
/// host keep its own version forever and the folder would never converge. A
/// content-derived rule gives both hosts the same answer.
WebworkAnnotationSide _winner<T>(
  T? our,
  T? their,
  Map<String, Object?> Function(T) mapOf,
  DateTime? Function(T) stampOf,
) {
  if (our == null) return WebworkAnnotationSide.theirs;
  if (their == null) return WebworkAnnotationSide.ours;

  final ourStamp = stampOf(our);
  final theirStamp = stampOf(their);
  if (ourStamp != null && theirStamp != null && ourStamp != theirStamp) {
    return theirStamp.isAfter(ourStamp)
        ? WebworkAnnotationSide.theirs
        : WebworkAnnotationSide.ours;
  }

  final ourText = tomEmitYamlDocument(mapOf(our));
  final theirText = tomEmitYamlDocument(mapOf(their));
  return theirText.compareTo(ourText) > 0
      ? WebworkAnnotationSide.theirs
      : WebworkAnnotationSide.ours;
}
