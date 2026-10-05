import '../model/change_event.dart';
import '../model/conflict.dart';
import '../model/document.dart';
import '../model/errors.dart';
import '../model/format_version.dart';
import '../model/mutation.dart';
import '../model/section.dart';
import '../yaml/section_codec.dart';

/// A same-section conflict: **both sides edited the same section, and
/// differently**. Both divergent versions are surfaced so the UI can render a
/// section-scoped three-way merge view (§3.6), and the losing version is
/// retained in `.history/` on save.
///
/// [webworkMergeDocuments] produces one only for two divergent *edits*. A
/// deletion on one side against an edit on the other is D28 §5's
/// `keepModifiedOverDelete` class, which settles silently on the edit and is
/// never surfaced. [ours] and [theirs] stay nullable for the D5 S13 callers
/// that hold a triple of their own ([WebworkMergeConflict.triple]), where a
/// missing side is a fact the view has to render. [chosen] is not nullable — a
/// conflict always has a surviving version.
class WebworkMergeConflict implements WebworkSyncConflict {
  @override
  final String sectionId;
  final WebworkSection? ours;
  final WebworkSection? theirs;

  /// The common ancestor, as the D5 §5 view's third pane.
  ///
  /// Carried on the record rather than looked up afterwards because it is only
  /// knowable *here*: the pull that produces a conflict then adopts `theirs` as
  /// the next ancestor, so by the time the merge view opens, the document's
  /// `base` is no longer the base this conflict was classified against.
  ///
  /// Null when both sides added the section independently — there is no
  /// ancestor, and the view degrades to two panes rather than inventing one.
  final WebworkSection? base;

  /// Auto-chosen winner. An edit always beats a deletion — content is never
  /// dropped silently. Between two edits the newer `modified` wins, ours on a
  /// tie.
  final WebworkSection chosen;

  const WebworkMergeConflict({
    required this.sectionId,
    required this.base,
    required this.ours,
    required this.theirs,
    required this.chosen,
  });

  /// A conflict over a `(base, ours, theirs)` triple **any caller** holds —
  /// D5 S13: the merge view is not reserved to the merge that produced the
  /// conflict. [chosen] is what [webworkMergeDocuments] would have chosen: an
  /// edit beats a deletion, otherwise the newer `modified`, ours on a tie.
  ///
  /// [ours] and [theirs] may not both be null: two sides that both deleted a
  /// section agree, and that is no conflict.
  factory WebworkMergeConflict.triple({
    required String sectionId,
    WebworkSection? base,
    required WebworkSection? ours,
    required WebworkSection? theirs,
  }) {
    if (ours == null && theirs == null) {
      throw ArgumentError(
        'Both sides deleted section $sectionId: they agree, so there is no '
        'conflict to show.',
      );
    }
    return WebworkMergeConflict(
      sectionId: sectionId,
      base: base,
      ours: ours,
      theirs: theirs,
      chosen: _winner(ours, theirs),
    );
  }

  /// The version that did not survive, or null when the losing side was a
  /// deletion — a deletion has nothing to snapshot.
  WebworkSection? get loser => identical(chosen, ours) ? theirs : ours;
}

/// Result of a per-UUID document merge.
class WebworkMergeResult {
  final WebworkDocument merged;
  final List<WebworkMergeConflict> conflicts;

  /// Losing conflict versions, keyed by section id — pass to
  /// `WebworkBundleStore.save(extraHistory: …)` so both sides stay
  /// recoverable from `.history/`.
  Map<String, WebworkSection> get losersForHistory => {
    for (final c in conflicts) c.sectionId: ?c.loser,
  };

  const WebworkMergeResult({required this.merged, required this.conflicts});
}

/// Merges two divergent copies of the same document **per section UUID** —
/// never line-based — against their common ancestor [base].
///
/// The ancestor is what makes the result honest. Without it, every section
/// that differs between the two sides looks like a conflict, including the
/// ones only *one* side touched — so an ordinary contended save would raise a
/// three-way merge view for edits that need no human, and a section one side
/// deliberately deleted would be silently resurrected by the other side's
/// untouched copy. With it, each section is classified by who actually changed
/// it:
///
/// * neither side changed it, or only one did → take that side, no conflict;
/// * both changed it to the same thing → take it, no conflict;
/// * one side deleted it and the other edited it → keep the edit, no conflict
///   (D28 §5 `keepModifiedOverDelete`: the deleting user can delete again, a
///   deletion has no state to retain, and nothing is left for a person to
///   compare);
/// * both edited it differently → a surfaced conflict; the newer `modified`
///   wins, ours on a tie, and the loser is retained for `.history/`.
///
/// [base] is required rather than optional on purpose: a caller that cannot
/// name the ancestor is merging blind, and passing an empty document says so
/// explicitly (everything present is then "added by that side").
///
/// Every surfaced conflict is also stamped onto
/// [WebworkMergeResult.merged] as a §8.4 [WebworkConflictRecord], so the
/// document that gets saved is the document that remembers what is unsettled.
///
/// **Only copies of one document merge** (§8.3 rule 4). [ours] and [theirs]
/// with different roots, or with `formatVersion`s of different majors, are
/// refused with a [WebworkMergeRefusedException] naming [locator] — before
/// any section is compared, so a refused merge has classified nothing.
WebworkMergeResult webworkMergeDocuments(
  WebworkDocument ours,
  WebworkDocument theirs, {
  required WebworkDocument base,
  WebworkSectionCodec codec = const WebworkSectionCodec(),
  String? locator,
}) {
  _refuseUnrelated(ours, theirs, locator);
  // Preferences are document-scoped, not section-scoped, so they have no UUID
  // to merge by — §5.7 settles it by taking the winning manifest's block
  // *whole*. A key-by-key blend could compose a permission set neither side
  // authored, which is the one thing a narrowing-only model must not produce.
  final oursWins = ours.version >= theirs.version;
  final winner = oursWins ? ours : theirs;
  final merged = WebworkDocument(
    rootId: ours.rootId,
    formatVersion: ours.formatVersion,
    version: oursWins ? ours.version : theirs.version,
    preferences: winner.preferences.clone(),
  )
    // Assets are content-addressed (D21 §3.1), so the union of both sides
    // cannot conflict: one id is one byte sequence. The union is the right
    // input to the save's §3.3 rule, which retires whatever the merged
    // sections no longer reference — so an image added on either side keeps
    // its bytes, and one removed on both goes to the history area.
    ..assets.adoptAll(ours.assets)
    ..assets.adoptAll(theirs.assets);
  final conflicts = <WebworkMergeConflict>[];
  final allIds = {
    ...base.sections.keys,
    ...ours.sections.keys,
    ...theirs.sections.keys,
  };

  for (final id in allIds) {
    final ancestor = base.sections[id];
    final our = ours.sections[id];
    final their = theirs.sections[id];

    final weChanged = !_same(codec, ancestor, our);
    final theyChanged = !_same(codec, ancestor, their);

    if (!theyChanged) {
      // Only we touched it (or nobody did). Ours stands — including ours
      // being a deletion.
      if (our != null) {
        merged.adoptSection(our.clone(), origin: WebworkChangeOrigin.merge);
      }
      continue;
    }
    if (!weChanged) {
      if (their != null) {
        merged.adoptSection(their.clone(), origin: WebworkChangeOrigin.merge);
      }
      continue;
    }
    if (_same(codec, our, their)) {
      // Both sides made the same edit, or both deleted it. No disagreement.
      if (our != null) {
        merged.adoptSection(our.clone(), origin: WebworkChangeOrigin.merge);
      }
      continue;
    }
    if (our == null || their == null) {
      // keepModifiedOverDelete (D28 §5): one side deleted what the other
      // edited. The edit stands and nothing surfaces — a deletion has no
      // state to retain, so there is no loser for `.history/`, no §8.4 record
      // to write and nothing a three-way view could put on the other side.
      // Checked after the agreement case above, which is what keeps two
      // deletions from reaching it.
      merged.adoptSection((our ?? their)!.clone(),
          origin: WebworkChangeOrigin.merge);
      continue;
    }

    final chosen = _winner(our, their);
    final conflict = WebworkMergeConflict(
      sectionId: id,
      base: ancestor?.clone(),
      ours: our,
      theirs: their,
      chosen: chosen,
    );
    conflicts.add(conflict);
    merged.adoptSection(chosen.clone(), origin: WebworkChangeOrigin.merge);

    // §8.4: the merged document itself remembers what is unsettled, so the
    // record reaches storage without a caller step to forget. Recorded here
    // rather than by the caller because this is the only place that knows
    // which side lost.
    merged.recordConflict(
      WebworkConflictRecord(sectionId: id, retained: conflict.loser!.clone()),
    );
  }

  // Conflict records the winning manifest already carried. Like preferences,
  // they are document-scoped and so have no UUID to merge by — §5.7's rule
  // applies unchanged: take the winning manifest's set **whole**. A union would
  // resurrect a record the winner deliberately resolved, and resolving is the
  // one thing §8.4 says makes a record go away. This round's own conflicts were
  // recorded above and are not overwritten.
  for (final record in winner.conflicts) {
    if (merged.conflictFor(record.sectionId) != null) continue;
    if (!merged.sections.containsKey(record.sectionId)) continue;
    merged.recordConflict(record.clone());
  }

  return WebworkMergeResult(merged: merged, conflicts: conflicts);
}

/// Merges [theirs] into [ours] **in place** — the merge a document somebody
/// has open receives (D2 §7, §8.2).
///
/// [webworkMergeDocuments] computes the result as a value; this applies it to [ours]
/// through the mutation API as **one** composite group with origin `merge`
/// ([WebworkDocument.applyMerged]). So the open document stays the same
/// object: the shell keeps its undo history and every index its subscription,
/// each hears exactly the sections that changed, and one undo restores the
/// document as it was before the merge. [ours] is the left side and the
/// target; the rules are [webworkMergeDocuments]'s, unchanged.
///
/// Returns the result for what only it carries — the conflicts, and the
/// losers a save must snapshot.
WebworkMergeResult webworkMergeInto(
  WebworkDocument ours,
  WebworkDocument theirs, {
  required WebworkDocument base,
  WebworkSectionCodec codec = const WebworkSectionCodec(),
  String? locator,
  String label = webworkMergeLabel,
}) {
  final result = webworkMergeDocuments(
    ours,
    theirs,
    base: base,
    codec: codec,
    locator: locator,
  );
  ours.applyMerged(result.merged, label: label);
  return result;
}

/// Whether two versions of a section are the same, treating absence as a
/// version in its own right so a deletion compares like any other change.
bool _same(WebworkSectionCodec codec, WebworkSection? a, WebworkSection? b) {
  if (a == null || b == null) return a == null && b == null;
  return webworkDeepEquals(codec.toMap(a), codec.toMap(b));
}

/// Picks the surviving version of a genuinely conflicting section.
///
/// A deletion never beats an edit: the deleting user can delete again, but the
/// editing user cannot retype what was thrown away.
WebworkSection _winner(WebworkSection? our, WebworkSection? their) {
  if (our == null) return their!;
  if (their == null) return our;
  return their.modified.isAfter(our.modified) ? their : our;
}

/// §8.3 rule 4: the inputs must be copies of one document.
void _refuseUnrelated(
  WebworkDocument ours,
  WebworkDocument theirs,
  String? locator,
) {
  if (ours.rootId != theirs.rootId) {
    throw WebworkMergeRefusedException(
      'their root sections differ (${ours.rootId} and ${theirs.rootId}).',
      location: locator,
    );
  }
  final ourMajor =
      WebworkFormatVersion.parse(ours.formatVersion, location: locator).major;
  final theirMajor =
      WebworkFormatVersion.parse(theirs.formatVersion, location: locator).major;
  if (ourMajor != theirMajor) {
    throw WebworkMergeRefusedException(
      'they are in different major format versions '
      '(${ours.formatVersion} and ${theirs.formatVersion}).',
      location: locator,
    );
  }
}
