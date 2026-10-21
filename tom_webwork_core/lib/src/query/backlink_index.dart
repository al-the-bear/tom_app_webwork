/// D26 §2 — the reverse index over the `$ref` graph, across open documents.
///
/// The index itself — the edges, pending targets, ordering, the change stream
/// and the [TomIndex] entries — is `tom_core_query`'s [TomBacklinkIndex]. What
/// is Webwork's is how a document is read ([WebworkRefSource]: a section's
/// child slots), which D2 §8.2 events move an edge ([applyEvent]), and the
/// properties a query can ask of an edge (its source section's `type` and
/// `category`, through [WebworkIndexSections]).
library;

import 'package:tom_core_query/tom_core_query.dart';

import '../model/change_event.dart';
import '../model/document.dart';
import '../model/locator.dart';
import 'index_sections.dart';

/// Reads a [WebworkDocument]'s references: a section's child slots, each
/// target resolved to the absolute locator of its document (D26 §2.2).
///
/// Only child slots are read: a reference placed in a body (an embed block, a
/// section cell) is always also a slot (D5 §1), so reading bodies would count
/// it twice.
class WebworkRefSource implements TomRefSource<WebworkDocument> {
  const WebworkRefSource();

  @override
  Iterable<String> recordIds(WebworkDocument document) =>
      document.sections.keys;

  @override
  bool holds(WebworkDocument document, String recordId) =>
      document.sections[recordId] != null;

  @override
  List<TomRefSlot> slotsOf(
    String locator,
    WebworkDocument document,
    String recordId,
  ) {
    final section = document.sections[recordId];
    if (section == null) return const [];
    return [
      for (final (i, child) in section.children.indexed)
        TomRefSlot(
          childIndex: i,
          embedded: child.embedded,
          alias: child.alias,
          targetLocator: child.ref.isInternal
              ? locator
              : webworkAbsoluteLocator(
                  base: locator,
                  ref: child.ref.documentLocator!,
                ),
          targetId: child.ref.sectionId,
        ),
    ];
  }
}

/// Which `$ref` points where, for every open document (D26 §2).
///
/// **Derived, never persisted**, **workspace-scoped** and keyed by
/// `(locator, sectionId)`, with an edge whose target is not open or not there
/// kept as **pending** — the properties [TomBacklinkIndex] states. It is
/// **incremental** through [applyEvent], so undo, redo and merge converge it
/// through the same D2 §8.2 events as an edit.
///
/// It is the third instance of the D2 §6a contract: an entry is one edge, its
/// `ownerId` the section holding the slot, and a query filters edges by their
/// source section's type and categories.
class WebworkBacklinkIndex extends TomBacklinkIndex<WebworkDocument> {
  WebworkBacklinkIndex._() : super(const WebworkRefSource());

  /// The index over [documents], keyed by the locator each is open under.
  factory WebworkBacklinkIndex.build({
    Map<String, WebworkDocument> documents = const {},
  }) {
    final index = WebworkBacklinkIndex._();
    for (final entry in documents.entries) {
      index.openDocument(entry.key, entry.value);
    }
    return index;
  }

  late final WebworkIndexSections _sectionFacts = WebworkIndexSections(
    () => [for (final d in documents.values) ...d.sections.values],
  );

  @override
  Object? get entryOrigin => WebworkIndexSource.section;

  @override
  void edgesChanged() => _sectionFacts.invalidate();

  /// Folds one D2 §8.2 event of [document] in, and answers whether the edge
  /// set changed. A document this index does not hold, or an event that is not
  /// about a section's slots, changes nothing: refs live in children (D1
  /// §3.2), so a content or meta edit cannot move an edge.
  bool applyEvent(WebworkChangeEvent event, WebworkDocument document) {
    final id = event.sectionId;
    if (!event.isSectionScoped || id == null) return false;
    return switch (event.kind) {
      WebworkChangeKind.added ||
      WebworkChangeKind.childrenChanged ||
      WebworkChangeKind.removed => refreshRecord(document, id),
      _ => false,
    };
  }

  @override
  Set<String> get properties => WebworkIndexSections.properties;

  @override
  Object? valueOf(TomIndexEntry<TomBackref> entry, String key) =>
      _sectionFacts.valueOf(entry.ownerId, key);
}
