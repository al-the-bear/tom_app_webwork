/// The document change stream (spec_core_model §8.2).
///
/// Every consumer — the search index, the TOC, dirty tracking, the UI — derives
/// from this one stream. There is no other change-propagation channel, which is
/// what lets a script run be indistinguishable from a sequence of human edits.
library;

enum WebworkChangeKind {
  added,
  removed,
  contentChanged,
  metaChanged,
  childrenChanged,

  /// Preferences belong to the document, not to a section, so the event
  /// carries a null [WebworkChangeEvent.sectionId] and names the affected
  /// group instead. Indexes ignore it.
  preferencesChanged,

  /// A §8.4 conflict record was added or resolved.
  ///
  /// It carries the section it is anchored on, but **no section changed** — a
  /// record is the document's memory of an unsettled merge, not content. So
  /// indexes ignore it exactly as they ignore [preferencesChanged], while the
  /// shell's conflict queue listens for it.
  conflictsChanged,
}

enum WebworkChangeOrigin { user, undo, merge, load }

class WebworkChangeEvent {
  /// Null for [WebworkChangeKind.preferencesChanged], and only for that kind.
  /// [WebworkChangeKind.conflictsChanged] does carry one — a conflict is always
  /// anchored on a section — even though no section content changed.
  final String? sectionId;

  final WebworkChangeKind kind;
  final WebworkChangeOrigin origin;

  /// The preference group affected; set only for
  /// [WebworkChangeKind.preferencesChanged].
  final String? group;

  const WebworkChangeEvent({
    required this.kind,
    required this.origin,
    this.sectionId,
    this.group,
  });

  /// Whether an incremental index should look at this event at all — i.e.
  /// whether some section's content or structure actually changed. Neither
  /// document-scoped kind changes a section, so there is nothing to reindex.
  bool get isSectionScoped =>
      kind != WebworkChangeKind.preferencesChanged &&
      kind != WebworkChangeKind.conflictsChanged;

  @override
  String toString() => 'WebworkChangeEvent(${kind.name}, origin: ${origin.name}'
      '${sectionId == null ? '' : ', section: $sectionId'}'
      '${group == null ? '' : ', group: $group'})';
}
