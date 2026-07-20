import '../model/document.dart';
import '../model/section.dart';
import '../yaml/section_codec.dart';

/// A same-section conflict: both divergent versions are surfaced so the UI
/// can render a section-scoped three-way merge view (§3.6), and the losing
/// version is retained in `.history/` on save.
class WebworkMergeConflict {
  final String sectionId;
  final WebworkSection ours;
  final WebworkSection theirs;

  /// Auto-chosen winner (newer `modified` wins; ours on a tie).
  final WebworkSection chosen;

  const WebworkMergeConflict({
    required this.sectionId,
    required this.ours,
    required this.theirs,
    required this.chosen,
  });

  WebworkSection get loser => identical(chosen, ours) ? theirs : ours;
}

/// Result of a per-UUID document merge.
class WebworkMergeResult {
  final WebworkDocument merged;
  final List<WebworkMergeConflict> conflicts;

  /// Losing conflict versions, keyed by section id — pass to
  /// `WebworkBundleStore.save(extraHistory: …)` so both sides stay
  /// recoverable from `.history/`.
  Map<String, WebworkSection> get losersForHistory =>
      {for (final c in conflicts) c.sectionId: c.loser};

  const WebworkMergeResult({required this.merged, required this.conflicts});
}

/// Merges two divergent copies of the same document **per section UUID** —
/// never line-based:
///
/// * sections present on only one side are taken as-is;
/// * identical sections are kept;
/// * same-UUID sections with different content are a surfaced conflict — the
///   newer `modified` side wins automatically, the loser is retained for
///   `.history/`.
WebworkMergeResult mergeDocuments(
  WebworkDocument ours,
  WebworkDocument theirs, {
  SectionCodec codec = const SectionCodec(),
}) {
  final merged = WebworkDocument(
    rootId: ours.rootId,
    formatVersion: ours.formatVersion,
    version: ours.version > theirs.version ? ours.version : theirs.version,
  );
  final conflicts = <WebworkMergeConflict>[];
  final allIds = {...ours.sections.keys, ...theirs.sections.keys};
  for (final id in allIds) {
    final our = ours.sections[id];
    final their = theirs.sections[id];
    if (our == null) {
      merged.add(their!.clone());
    } else if (their == null) {
      merged.add(our.clone());
    } else if (deepEquals(codec.toMap(our), codec.toMap(their))) {
      merged.add(our.clone());
    } else {
      final chosen = their.modified.isAfter(our.modified) ? their : our;
      conflicts.add(
        WebworkMergeConflict(
          sectionId: id,
          ours: our,
          theirs: their,
          chosen: chosen,
        ),
      );
      merged.add(chosen.clone());
    }
  }
  return WebworkMergeResult(merged: merged, conflicts: conflicts);
}
