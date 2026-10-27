/// The D11 §7.2 annotation merge: per `(sectionId, kind, id)` three-way.
///
/// It is the same principle as the document merge (D1 §8.3, `webworkMergeDocuments`)
/// applied one level finer. A document merges per section because a section is
/// the unit a user edits; a collaboration file merges per **annotation item**
/// because two people annotating the same section are not in conflict — they
/// are doing the ordinary thing. Merging a sidecar at section granularity would
/// make every second comment on a busy section a conflict.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_basics/utilities.dart';
import '../model/annotation.dart';
import '../model/collaboration.dart';
import '../model/comment.dart';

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
class WebworkAnnotationConflict implements TomSyncConflict {
  /// The section the annotation is anchored on.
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
  @override
  String get anchor => sectionId;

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

    _mergeKind<CalendarAppointment>(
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

/// One annotation kind of one section, merged by the keyed three-way merge.
///
/// Two D11 §7.2 rules differ from the document merge, and are the merge's
/// options rather than code of their own: an edit against a deletion is
/// **reported** (somebody removed a comment another person was answering),
/// and a tie between two edits with equal or missing stamps goes to the
/// version whose canonical text sorts later, so every host merging the same
/// three inputs keeps the same one. The items come out sorted by id, so the
/// merged list is the same on every host, not merely the same set.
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
  final result = tomMergeKeyed<T>(
    base: {for (final item in base) idOf(item): item},
    ours: {for (final item in ours) idOf(item): item},
    theirs: {for (final item in theirs) idOf(item): item},
    codec: _AnnotationCodec<T>(idOf, mapOf, stampOf),
    tie: TomMergeTie.canonicalOrder,
    deleteEdit: TomDeleteEditPolicy.keepEditAndReport,
  );
  into.addAll([...result.merged.values]..sort((a, b) => idOf(a).compareTo(idOf(b))));
  final found = [...result.conflicts]..sort((a, b) => a.key.compareTo(b.key));
  for (final conflict in found) {
    final our = conflict.ours;
    final their = conflict.theirs;
    conflicts.add(WebworkAnnotationConflict(
      sectionId: sectionId,
      kind: kind,
      id: conflict.key,
      ours: our == null ? null : mapOf(our),
      theirs: their == null ? null : mapOf(their),
      winner: conflict.oursChosen
          ? WebworkAnnotationSide.ours
          : WebworkAnnotationSide.theirs,
    ));
  }
}

/// How the keyed merge reads one annotation kind: its id, its envelope stamp
/// and its canonical YAML text.
class _AnnotationCodec<T> implements TomRecordCodec<T> {
  final String Function(T) _idOf;
  final Map<String, Object?> Function(T) _mapOf;
  final DateTime? Function(T) _stampOf;

  const _AnnotationCodec(this._idOf, this._mapOf, this._stampOf);

  @override
  String idOf(T record) => _idOf(record);

  @override
  DateTime? modifiedOf(T record) => _stampOf(record);

  @override
  Uint8List canonicalBytes(T record) =>
      utf8.encode(tomEmitYamlDocument(_mapOf(record)));
}
