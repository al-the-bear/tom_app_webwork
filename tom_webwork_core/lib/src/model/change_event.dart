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

  /// The one **document-scoped** kind: preferences belong to the document, not
  /// to a section, so the event carries a null [WebworkChangeEvent.sectionId]
  /// and names the affected group instead. Indexes ignore it.
  preferencesChanged,
}

enum WebworkChangeOrigin { user, undo, merge, load }

class WebworkChangeEvent {
  /// Null for [WebworkChangeKind.preferencesChanged], and only for that kind.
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

  /// Whether an incremental index should look at this event at all. A
  /// document-scoped event touches no section, so there is nothing for a
  /// section index to reindex.
  bool get isSectionScoped => kind != WebworkChangeKind.preferencesChanged;

  @override
  String toString() => 'WebworkChangeEvent(${kind.name}, origin: ${origin.name}'
      '${sectionId == null ? '' : ', section: $sectionId'}'
      '${group == null ? '' : ', group: $group'})';
}
