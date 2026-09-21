/// The one thing every conflict record in Webwork has in common.
///
/// Webwork merges two unrelated kinds of thing per UUID — document sections
/// (D1 §8.3) and folder annotations (D11 §7.2) — and the records they produce
/// are genuinely different shapes: a section conflict carries
/// `WebworkSection` objects, an annotation conflict carries serialized
/// annotation maps. Converting one into the other to share a queue would be a
/// lie about what the merge found.
///
/// So they share the only thing they honestly have in common: **the section a
/// person has to look at**. That is enough for the sync engine to hold one
/// queue and for the D5 §5 merge view to be one exit, which is what D28 §8's
/// "adds no new conflict UI" actually requires. Everything past the anchor is
/// resolved by the renderer, on the concrete type.
library;

import 'section.dart';

/// A merge outcome that a person still has to look at, anchored on a section.
abstract interface class WebworkSyncConflict {
  /// The section UUID this conflict is anchored on — the key the shell
  /// navigates by, and the key both merges are performed per.
  String get sectionId;
}

/// The §8.4 record of an **unresolved** conflict — the part that survives a
/// save, a close and a reopen.
///
/// A merge produces a rich [WebworkSyncConflict] with both sides in hand, but
/// that object lives only as long as the process does. §8.4 requires the
/// *document* to remember that a section is unsettled, and it does so with the
/// two facts a later session cannot re-derive: **which section**, and **where
/// the auto-losing state was retained**. Everything else the three-way view
/// needs is reachable from those two — the winner is the live section, and the
/// loser is read back out of history.
///
/// [loser] is deliberately a single mode-dependent string rather than two typed
/// fields. §8.4 names the loser differently per serialization (a `.history/`
/// path in mode a, an entry-history index in mode b) because the two containers
/// genuinely address history differently; a common representation would have to
/// invent one that neither container uses.
class WebworkConflictRecord implements WebworkSyncConflict {
  @override
  final String sectionId;

  /// Where the losing state is stored, spelled the way its container spells it:
  ///
  /// * **mode a** — the `.history/<uuid>/<stamp>.webwork.yaml` path;
  /// * **mode b** — the `KdbxEntry.history` index, as a decimal string.
  ///
  /// Null between the merge that created the record and the save that stored
  /// the loser: the locator is assigned by storage, so it is not knowable
  /// before there is storage to assign it. A record read back from a container
  /// always has one — though it may no longer resolve, which is a state D1
  /// §8.4 requires a reader to **keep** rather than drop.
  String? loser;

  /// The losing state itself.
  ///
  /// Held alongside the locator rather than instead of it, and **not** cleared
  /// once stored. It is what lets a save name the loser in the first place, and
  /// what lets a document that was loaded from one mode be written to the other
  /// (§9) without the record decaying into a pointer no container can follow.
  /// Populated by the merge, and re-populated on load from the named snapshot
  /// — **eagerly**, in both modes (D1 §9.6 rule 2), so a record reaching the
  /// D5 §5 view without a losing side means the snapshot is gone rather than
  /// not yet fetched. Null after a load whose locator did not resolve: the
  /// record is kept because *which section is unsettled* is not re-derivable,
  /// and only the losing content has been lost.
  WebworkSection? retained;

  WebworkConflictRecord({
    required this.sectionId,
    this.loser,
    this.retained,
  });

  WebworkConflictRecord clone() => WebworkConflictRecord(
        sectionId: sectionId,
        loser: loser,
        retained: retained?.clone(),
      );

  @override
  String toString() =>
      'WebworkConflictRecord($sectionId, loser: ${loser ?? "unstored"})';
}
