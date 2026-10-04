/// D5 §1.1 / §3.1 — annotations follow the content an extraction or an inline
/// moves.
///
/// An annotation is anchored on `(sectionId, blockId?)` (D2 §4.1) and lives in
/// the D11 store's bucket for that section. Extraction moves blocks into a new
/// section; left where they were, the comments on them would name blocks their
/// section no longer holds and degrade to section level on the **host** — a
/// comment about a paragraph shown beside a reference to it. So every
/// annotation anchored on a moved unit moves to the bucket of the section the
/// unit went to. Section-level annotations of the host stay with the host
/// (§1.1). Inline is the inverse: when the part is deleted, everything on it
/// moves to the host.
///
/// Each move is two [WebworkAnnotationEdit]s — added to the new bucket, then
/// removed from the old — so the caller records them in the same history group
/// as the document operation and one undo returns block and comment together.
/// The functions here write nothing to the document; the caller runs the
/// operation first and hands over what it needs to see.
library;

import '../collaboration/annotation_edit.dart';
import '../collaboration/annotation_store.dart';
import '../diagnostics/diagnostics.dart';
import '../formula/formula_rewrite.dart';
import '../model/comment.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import '../search/section_text.dart';
import 'extraction.dart';
import 'inline.dart';

/// What following a move did: the edits made, and the store write that
/// failed, if one did.
///
/// A failure stops the follow where it is and is reported, never thrown: the
/// operation it follows has already happened and stands (D11 §7.3 keeps what
/// happened apart from whether the store took it). The [edits] made before it
/// are complete moves — a move whose second write failed has had its first
/// put back — so recording them leaves nothing half-moved.
class WebworkAnnotationFollow {
  /// Every write made, two per moved annotation, in the order made.
  final List<WebworkAnnotationEdit> edits;

  /// The write that failed, or null when every move was made.
  final Object? error;

  /// The section whose bucket the failed write was for.
  final String? failedSectionId;

  const WebworkAnnotationFollow({
    required this.edits,
    this.error,
    this.failedSectionId,
  });

  /// Annotations moved.
  int get moved => edits.length ~/ 2;

  bool get failed => error != null;
}

/// Moves the annotations an extraction carried out of [hostBefore] (the host
/// as it was before the extraction, a clone) into the sections the units went
/// to.
///
/// [host] is the live host after the extraction, [selection] what was
/// extracted and [extraction] its result.
///
/// Where a unit went:
///
/// * **Its id survived** — a verbatim extraction keeps block, item and
///   appointment ids, and a `text → container` puts the blocks in a text child
///   — and the annotation keeps its anchor in that section.
/// * **A sheet cell** moves by the range offset: the range's top-left lands on
///   A1, so `C4` of a `B2:D5` extraction is `B3` of the new sheet. A sheet
///   extracted into another type has no cells, and the annotation anchors on
///   the new section.
/// * **Its id did not survive** — a type-changing extraction mints the target
///   type's ids — and the annotation anchors on the new section as a whole.
///   Section level is what an orphaned anchor shows as (D2 §4.2), so this is
///   that degradation made explicit, on the section the content went to.
///
/// An anchor still held by the host, or orphaned before the extraction, stays.
/// A reply goes where its thread root goes (D11 §8.1: it anchors where the
/// root does). Sidecar appointments carry no block anchor and stay.
///
/// [author] and [now] stamp each moved annotation, because D11 §7.2 merges on
/// the stamp: an unstamped move could lose to a remote copy of the old anchor.
Future<WebworkAnnotationFollow> webworkFollowExtraction(
  WebworkAnnotationStore store, {
  required WebworkSection hostBefore,
  required WebworkSection host,
  required WebworkSelection selection,
  required WebworkExtraction extraction,
  required String author,
  required DateTime now,
  String label = 'Extract to section',
}) async {
  final document = host.document;
  final section = extraction.section;
  final landed = [
    section,
    // `text → container`: the blocks live in a text child of the new part.
    for (final child in section.children)
      if (child.ref.isInternal)
        ?document?.sections[child.ref.sectionId],
  ];

  ({String sectionId, String? blockId})? targetOf(String? blockId) {
    if (blockId == null) return null;
    if (selection case WebworkCellRange(:final rect)) {
      final CellAddress address;
      try {
        address = CellAddress.parse(blockId);
      } on FormatException {
        return null;
      }
      if (!rect.contains(address)) return null;
      return (
        sectionId: section.id,
        blockId: section.type == WebworkSectionType.spreadsheet
            ? rect.rebase(address, const CellAddress(0, 1)).encode()
            : null,
      );
    }
    if (webworkSectionHasBlock(host, blockId)) return null;
    for (final candidate in landed) {
      if (webworkSectionHasBlock(candidate, blockId)) {
        return (sectionId: candidate.id, blockId: blockId);
      }
    }
    return webworkSectionHasBlock(hostBefore, blockId)
        ? (sectionId: section.id, blockId: null)
        : null;
  }

  return _follow(
    store,
    from: host.id,
    targetOf: targetOf,
    moveAppointments: false,
    author: author,
    now: now,
    label: label,
  );
}

/// Moves everything anchored on [part] (as it was before the inline, a clone)
/// to [host] — the inverse of [webworkFollowExtraction] — when [result] says
/// the part was deleted.
///
/// A part that survives the inline (a copy, a part something else references,
/// a part in another document) keeps its annotations: it is still there to
/// hold them, and the inlined content is a copy or a second showing of it.
///
/// A unit whose id survived keeps its anchor in the host; a sheet cell moves
/// by the offset of the section cell that held the part's place ([ref] names
/// the reference that was inlined, and [hostBefore] is the host as it was);
/// anything else — a section-level annotation of the part, a unit converted
/// under a new id — anchors on the host as a whole, which is where its
/// content now is. Appointments, which carry no anchor, move too: the section
/// they were on is gone.
Future<WebworkAnnotationFollow> webworkFollowInline(
  WebworkAnnotationStore store, {
  required WebworkSection part,
  required WebworkSection hostBefore,
  required WebworkSection host,
  required WebworkRef ref,
  required WebworkInline result,
  required String author,
  required DateTime now,
  String label = 'Inline section',
}) async {
  if (!result.partDeleted) return const WebworkAnnotationFollow(edits: []);

  CellAddress? held;
  if (part.type == WebworkSectionType.spreadsheet &&
      host.type == WebworkSectionType.spreadsheet) {
    final sheet = const WebworkSheetCodec().sheetFromSection(hostBefore);
    for (final entry in sheet.cells.entries) {
      if (entry.value.ref == ref) held = entry.key;
    }
  }

  ({String sectionId, String? blockId}) targetOf(String? blockId) {
    if (blockId == null) return (sectionId: host.id, blockId: null);
    final at = held;
    if (at != null) {
      try {
        const origin = CellAddress(0, 1);
        final moved = WebworkCellRect(origin, origin)
            .rebase(CellAddress.parse(blockId), at)
            .encode();
        return (sectionId: host.id, blockId: moved);
      } on FormatException {
        return (sectionId: host.id, blockId: null);
      }
    }
    return (
      sectionId: host.id,
      blockId: webworkSectionHasBlock(host, blockId) ? blockId : null,
    );
  }

  return _follow(
    store,
    from: part.id,
    targetOf: targetOf,
    moveAppointments: true,
    author: author,
    now: now,
    label: label,
  );
}

/// The D3 §7 finding for a store write refused while annotations were
/// following an extraction or an inline.
///
/// Says what stands and what does not: the operation happened, the moves
/// before the failure happened, and the annotations from the failure on are
/// still on the section they were on — kept, not lost, and shown there at
/// section level (D2 §4.2). Carries locators and a class name, never an
/// annotation's content (D3 §7.1).
WebworkDiagnosticNotice webworkAnnotationFollowNotice({
  required String scope,
  required String sectionId,
  required String label,
  required int moved,
  required Object error,
}) =>
    WebworkDiagnosticNotice(
      operation: 'annotation.follow',
      level: WebworkDiagnosticLevel.error,
      fields: {
        'scope': scope,
        'section': sectionId,
        'error': error.runtimeType.toString(),
      },
      message: '“$label” was done, but the collaboration store refused to move '
          'an annotation on section $sectionId in $scope: $error. '
          '${moved == 0 ? 'No annotation was moved' : '$moved annotation${moved == 1 ? ' was' : 's were'} moved'}; '
          'the rest are still on the section they were on, shown at section '
          'level. Undo reverses the whole step.',
    );

typedef _Target = ({String sectionId, String? blockId});

Future<WebworkAnnotationFollow> _follow(
  WebworkAnnotationStore store, {
  required String from,
  required _Target? Function(String? blockId) targetOf,
  required bool moveAppointments,
  required String author,
  required DateTime now,
  required String label,
}) async {
  final edits = <WebworkAnnotationEdit>[];
  try {
    await store.loadSection(from);
  } catch (error) {
    return WebworkAnnotationFollow(
        edits: edits, error: error, failedSectionId: from);
  }
  final bucket = store.annotationsFor(from);

  // Roots before replies: a reply goes where its root goes.
  final comments = {for (final c in bucket.comments) c.id: c};
  final placed = <String, _Target?>{};
  _Target? commentTarget(WebworkComment comment) {
    if (placed.containsKey(comment.id)) return placed[comment.id];
    placed[comment.id] = null; // a reply loop places nothing
    final root = comment.replyTo == null ? null : comments[comment.replyTo];
    final target =
        root == null ? targetOf(comment.blockId) : commentTarget(root);
    return placed[comment.id] = target;
  }

  Future<WebworkAnnotationFollow?> move(
    String target,
    Future<WebworkAnnotationEdit> Function() add,
    Future<WebworkAnnotationEdit?> Function() remove,
  ) async {
    WebworkAnnotationEdit? added;
    try {
      added = await add();
      final removed = await remove();
      edits.add(added);
      if (removed != null) edits.add(removed);
      return null;
    } catch (error) {
      // A move is whole or not made: a copy left in the new bucket beside the
      // original would be one comment shown twice.
      if (added != null) {
        try {
          await added.undo();
        } catch (_) {
          // The copy stays; the report below names the section.
        }
      }
      return WebworkAnnotationFollow(
        edits: edits,
        error: error,
        failedSectionId: added == null ? target : from,
      );
    }
  }

  for (final comment in [...bucket.comments]) {
    final target = commentTarget(comment);
    if (target == null) continue;
    final failed = await move(
      target.sectionId,
      () => WebworkCommentEdit.add(
        store,
        target.sectionId,
        comment.anchoredAt(target.blockId).editedAt(now, editor: author),
        label: label,
      ),
      () => WebworkCommentEdit.remove(store, from, comment.id, label: label),
    );
    if (failed != null) return failed;
  }
  for (final todo in [...bucket.todos]) {
    final target = targetOf(todo.envelope.blockId);
    if (target == null) continue;
    final failed = await move(
      target.sectionId,
      () => WebworkTodoAnnotationEdit.add(
        store,
        target.sectionId,
        todo.withEnvelope(todo.envelope
            .anchoredAt(target.blockId)
            .editedAt(now, editor: author)),
        label: label,
      ),
      () => WebworkTodoAnnotationEdit.remove(store, from, todo.id,
          label: label),
    );
    if (failed != null) return failed;
  }
  if (moveAppointments) {
    final to = targetOf(null)!.sectionId;
    for (final appointment in [...bucket.appointments]) {
      final failed = await move(
        to,
        () => WebworkAppointmentAnnotationEdit.add(store, to, appointment,
            label: label),
        () => WebworkAppointmentAnnotationEdit.remove(
            store, from, appointment.id,
            label: label),
      );
      if (failed != null) return failed;
    }
  }
  return WebworkAnnotationFollow(edits: edits);
}
