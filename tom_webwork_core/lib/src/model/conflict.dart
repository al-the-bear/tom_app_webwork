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

/// A merge outcome that a person still has to look at, anchored on a section.
abstract interface class WebworkSyncConflict {
  /// The section UUID this conflict is anchored on — the key the shell
  /// navigates by, and the key both merges are performed per.
  String get sectionId;
}
