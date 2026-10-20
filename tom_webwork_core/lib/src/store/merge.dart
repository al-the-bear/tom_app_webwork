import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_core_sync/tom_core_sync.dart';

import '../model/change_event.dart';
import '../model/document.dart';
import '../model/format_version.dart';
import '../model/mutation.dart';
import '../model/section.dart';
import '../yaml/section_codec.dart';

/// How the keyed merge reads a section (D1 §8.3): by its UUID, by its
/// `modified` stamp, and by its canonical fragment.
///
/// Two versions of a section are the same exactly when their fragments are —
/// the fragment is the canonical serialization (§3.4), so comparing it is the
/// one comparison the bundle, the KDBX container and the merge all agree on.
class WebworkSectionRecordCodec implements TomRecordCodec<WebworkSection> {
  final WebworkSectionCodec codec;

  const WebworkSectionRecordCodec([this.codec = const WebworkSectionCodec()]);

  @override
  String idOf(WebworkSection record) => record.id;

  @override
  DateTime modifiedOf(WebworkSection record) => record.modified;

  @override
  Uint8List canonicalBytes(WebworkSection record) =>
      utf8.encode(codec.encode(record));
}

/// A conflict over a `(base, ours, theirs)` section triple **any caller**
/// holds — D5 S13: the merge view is not reserved to the merge that produced
/// the conflict. The kept version is what [webworkMergeDocuments] would have
/// kept: an edit beats a deletion, otherwise the newer `modified`, ours on a
/// tie.
TomMergeConflict<WebworkSection> webworkSectionConflict({
  required String sectionId,
  WebworkSection? base,
  required WebworkSection? ours,
  required WebworkSection? theirs,
}) =>
    tomMergeConflictOf(
      key: sectionId,
      base: base,
      ours: ours,
      theirs: theirs,
      codec: const WebworkSectionRecordCodec(),
    );

/// Result of a per-UUID document merge.
class WebworkMergeResult {
  final WebworkDocument merged;

  /// The two-sided divergences, each with both versions and the common
  /// ancestor — the D5 §5 view's three panes.
  final List<TomMergeConflict<WebworkSection>> conflicts;

  /// Losing conflict versions, keyed by section id — pass to
  /// `WebworkBundleStore.save(extraHistory: …)` so both sides stay
  /// recoverable from history.
  Map<String, WebworkSection> get losersForHistory => {
    for (final c in conflicts) c.key: ?c.loser,
  };

  const WebworkMergeResult({required this.merged, required this.conflicts});
}

/// Merges two divergent copies of the same document **per section UUID** —
/// never line-based — against their common ancestor [base].
///
/// The sections are merged by `tom_core_sync`'s keyed three-way merge with
/// D1 §8.3's rules: only one side changed a section → that side; both made
/// the same change → it; one side deleted what the other edited → the edit,
/// silently (D28 §5 `keepModifiedOverDelete`); both edited differently → a
/// surfaced conflict, the newer `modified` wins, ours on a tie, and the loser
/// is retained for history.
///
/// What is document-scoped rather than section-scoped is settled here:
/// preferences and the carried §8.4 records are taken **whole** from the
/// winning manifest (§5.7), and assets are the union of both sides
/// (content-addressed, so they cannot conflict). Every surfaced conflict is
/// also stamped onto [WebworkMergeResult.merged] as a §8.4 record, so the
/// document that gets saved is the document that remembers what is
/// unsettled.
///
/// **Only copies of one document merge** (§8.3 rule 4). Different roots, or
/// `formatVersion`s of different majors, are refused with a
/// [TomMergeRefusedException] naming [locator] — before any section is
/// compared.
WebworkMergeResult webworkMergeDocuments(
  WebworkDocument ours,
  WebworkDocument theirs, {
  required WebworkDocument base,
  WebworkSectionCodec codec = const WebworkSectionCodec(),
  String? locator,
}) {
  if (ours.rootId != theirs.rootId) {
    throw TomMergeRefusedException(
      'their root sections differ (${ours.rootId} and ${theirs.rootId}).',
      location: locator,
    );
  }
  // A malformed version is a format error, reported before any comparison.
  WebworkFormatVersion.parse(ours.formatVersion, location: locator);
  WebworkFormatVersion.parse(theirs.formatVersion, location: locator);
  final keyed = tomMergeKeyed<WebworkSection>(
    base: base.sections,
    ours: ours.sections,
    theirs: theirs.sections,
    codec: WebworkSectionRecordCodec(codec),
    formatVersions: (ours: ours.formatVersion, theirs: theirs.formatVersion),
    location: locator,
  );

  // Preferences have no UUID to merge by, so §5.7 takes the winning
  // manifest's block whole: a key-by-key blend could compose a permission set
  // neither side authored, which a narrowing-only model must not produce.
  final oursWins = ours.version >= theirs.version;
  final winner = oursWins ? ours : theirs;
  final merged = WebworkDocument(
    rootId: ours.rootId,
    formatVersion: ours.formatVersion,
    version: winner.version,
    preferences: winner.preferences.clone(),
  )
    // Content-addressed (D21 §3.1): the union cannot conflict, and the save's
    // §3.3 rule retires whatever the merged sections no longer reference.
    ..assets.adoptAll(ours.assets)
    ..assets.adoptAll(theirs.assets);
  for (final section in keyed.merged.values) {
    merged.adoptSection(section.clone(), origin: WebworkChangeOrigin.merge);
  }

  final conflicts = [
    for (final c in keyed.conflicts)
      TomMergeConflict<WebworkSection>(
        key: c.key,
        base: c.base?.clone(),
        ours: c.ours,
        theirs: c.theirs,
        chosen: c.chosen,
      ),
  ];
  // §8.4: the merged document itself remembers what is unsettled, so the
  // record reaches storage without a caller step to forget.
  for (final conflict in conflicts) {
    merged.recordConflict(
      TomConflictRecord<WebworkSection>(
        key: conflict.key,
        retained: conflict.loser!.clone(),
      ),
    );
  }
  // Records the winning manifest already carried are document-scoped and
  // taken whole (§5.7): a union would resurrect a record the winner
  // deliberately resolved. This round's own records are not overwritten.
  for (final record in winner.conflicts) {
    if (merged.conflictFor(record.key) != null) continue;
    if (!merged.sections.containsKey(record.key)) continue;
    merged.recordConflict(record.copyWith((s) => s.clone()));
  }

  return WebworkMergeResult(merged: merged, conflicts: conflicts);
}

/// Merges [theirs] into [ours] **in place** — the merge a document somebody
/// has open receives (D2 §7, §8.2).
///
/// [webworkMergeDocuments] computes the result as a value; this applies it to
/// [ours] through the mutation API as **one** composite group with origin
/// `merge` ([WebworkDocument.applyMerged]). So the open document stays the
/// same object: the shell keeps its undo history and every index its
/// subscription, each hears exactly the sections that changed, and one undo
/// restores the document as it was before the merge.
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
