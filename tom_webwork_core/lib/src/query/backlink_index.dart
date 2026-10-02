/// D26 §2 — the reverse index over the `$ref` graph, across open documents.
library;

import 'dart:async';

import '../model/change_event.dart';
import '../model/document.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../model/locator.dart';
import 'index_contract.dart';

/// One child slot, seen from the section it points at (D26 §2.1).
///
/// The slot's own metadata travels with it — [childIndex], [embedded],
/// [alias] — because the same target is routinely referenced from several
/// places under different labels, and a backlinks view shows each place.
class WebworkBackref {
  /// The section holding the slot, named from [sourceLocator]'s document.
  final WebworkRef sourceRef;

  /// The locator of the document holding the slot, as the workspace opened it.
  final String sourceLocator;

  /// The slot's position in the source's `children`.
  final int childIndex;
  final bool embedded;
  final String? alias;

  /// What the slot points at: the absolute locator of the target document
  /// (the source's own for an internal reference) and the section id.
  final String targetLocator;
  final String targetId;

  const WebworkBackref({
    required this.sourceRef,
    required this.sourceLocator,
    required this.childIndex,
    required this.embedded,
    required this.alias,
    required this.targetLocator,
    required this.targetId,
  });

  String get sourceId => sourceRef.sectionId;

  @override
  bool operator ==(Object other) =>
      other is WebworkBackref &&
      other.sourceRef == sourceRef &&
      other.sourceLocator == sourceLocator &&
      other.childIndex == childIndex &&
      other.embedded == embedded &&
      other.alias == alias &&
      other.targetLocator == targetLocator &&
      other.targetId == targetId;

  @override
  int get hashCode => Object.hash(
    sourceRef,
    sourceLocator,
    childIndex,
    embedded,
    alias,
    targetLocator,
    targetId,
  );

  @override
  String toString() =>
      'WebworkBackref($sourceLocator#$sourceId[$childIndex] '
      '→ $targetLocator#$targetId${alias == null ? '' : ' "$alias"'})';
}

/// Which `$ref` points where, for every open document (D26 §2).
///
/// **Derived, never persisted.** Everything it holds is read off the child
/// slots of the open documents, so a reopened workspace rebuilds it and no
/// container gains a byte for it.
///
/// **Workspace-scoped, keyed by `(locator, sectionId)`** (§2.2): a backlink is
/// cross-document by nature, and two documents may hold the same UUID. An edge
/// is indexed from its *source*: it exists while the document holding the slot
/// is open, whether or not its target's document is. An edge whose target is
/// not open, or not there, is **pending** ([isPending]) — never dropped, since
/// the slot still carries the reference (D1 §4.3). Closing a document removes
/// its outgoing edges; edges *into* it from documents still open become
/// pending again.
///
/// **Incremental** (§2.3): it keeps each section's previous outgoing edges and
/// [applyEvent] replaces them from the section's current slots, so add, remove,
/// move and an alias edit are one code path, and undo, redo and merge converge
/// it through the same events as an edit. A removed section drops its
/// outgoing edges and keeps its incoming ones, which now point at a broken
/// target. Only child slots are read: a reference placed in a body (an embed
/// block, a section cell) is always also a slot (D5 §1), so reading bodies
/// would count it twice.
///
/// It is the third instance of the D2 §6a contract: an entry is one edge, its
/// `sectionId` the section holding the slot, and `query` filters edges by
/// their source section's type and categories.
class WebworkBacklinkIndex with WebworkIndexQuery<WebworkBackref> {
  final Map<String, WebworkDocument> _documents = {};

  /// Outgoing edges per source, keyed `(locator, sectionId)`.
  final Map<(String, String), List<WebworkBackref>> _outgoing = {};

  late final WebworkIndexSections _sectionFacts = WebworkIndexSections(
    () => [for (final d in _documents.values) ...d.sections.values],
  );

  final StreamController<void> _changes = StreamController<void>.broadcast(
    sync: true,
  );

  WebworkBacklinkIndex._();

  /// The index over [documents], keyed by the locator each is open under.
  factory WebworkBacklinkIndex.build({
    Map<String, WebworkDocument> documents = const {},
  }) {
    final index = WebworkBacklinkIndex._();
    for (final entry in documents.entries) {
      index._index(entry.key, entry.value);
    }
    return index;
  }

  /// Fires after any change to the edge set, so a view refreshes without
  /// polling (§2.1).
  Stream<void> get changes => _changes.stream;

  /// The documents currently indexed, keyed by locator.
  Map<String, WebworkDocument> get documents => Map.unmodifiable(_documents);

  /// Adds — or re-reads — the document at [locator].
  void openDocument(String locator, WebworkDocument document) {
    _forget(locator);
    _index(locator, document);
    _changes.add(null);
  }

  /// Removes the document at [locator]: its outgoing edges go, and edges into
  /// it from other documents become pending.
  void closeDocument(String locator) {
    if (_forget(locator)) _changes.add(null);
  }

  /// Folds one D2 §8.2 event of [document] in, and answers whether the edge
  /// set changed. A document this index does not hold, or an event that is not
  /// about a section's slots, changes nothing.
  bool applyEvent(WebworkChangeEvent event, WebworkDocument document) {
    if (!event.isSectionScoped) return false;
    final locator = _locatorOf(document);
    final id = event.sectionId;
    if (locator == null || id == null) return false;
    switch (event.kind) {
      case WebworkChangeKind.added || WebworkChangeKind.childrenChanged:
        final section = document.sections[id];
        final next = section == null
            ? const <WebworkBackref>[]
            : _edgesOf(locator, section);
        final key = (locator, id);
        final previous = _outgoing[key] ?? const <WebworkBackref>[];
        if (_sameEdges(previous, next)) return false;
        if (next.isEmpty) {
          _outgoing.remove(key);
        } else {
          _outgoing[key] = next;
        }
      case WebworkChangeKind.removed:
        if (_outgoing.remove((locator, id)) == null) return false;
      default:
        // Refs live in children (D1 §3.2); a content or meta edit cannot
        // move an edge.
        return false;
    }
    _sectionFacts.invalidate();
    _changes.add(null);
    return true;
  }

  /// Every slot pointing at [sectionId] of the document at [locator], ordered
  /// by source locator, then source section, then slot position (§2.1).
  /// Empty — never null — for a section nothing references.
  List<WebworkBackref> backrefsOf(String locator, String sectionId) {
    final found = [
      for (final edges in _outgoing.values)
        for (final edge in edges)
          if (edge.targetLocator == locator && edge.targetId == sectionId) edge,
    ]..sort(_order);
    return found;
  }

  /// Whether anything references [sectionId] of [locator] — a badge's
  /// question, answered without building the list.
  bool hasBackrefs(String locator, String sectionId) => _outgoing.values.any(
    (edges) =>
        edges.any((e) => e.targetLocator == locator && e.targetId == sectionId),
  );

  /// The slots of [sectionId] in the document at [locator], in child order —
  /// the graph's one adjacency source (§2.1, §5).
  List<WebworkBackref> forwardRefsOf(String locator, String sectionId) =>
      List.unmodifiable(_outgoing[(locator, sectionId)] ?? const []);

  /// Whether [edge]'s target is not, or not yet, reachable: its document is
  /// not open, or holds no such section (§2.2, §2.4).
  bool isPending(WebworkBackref edge) =>
      _documents[edge.targetLocator]?.sections[edge.targetId] == null;

  @override
  List<WebworkIndexEntry<WebworkBackref>> get entries => [
    for (final key in _outgoing.keys.toList()..sort(_keyOrder))
      for (final edge in _outgoing[key]!)
        WebworkIndexEntry(
          payload: edge,
          id: '${edge.sourceLocator}#${edge.sourceId}/${edge.childIndex}',
          sectionId: edge.sourceId,
          source: WebworkIndexSource.section,
        ),
  ];

  @override
  Set<String> get properties => WebworkIndexSections.properties;

  @override
  Object? valueOf(WebworkIndexEntry<WebworkBackref> entry, String key) =>
      _sectionFacts.valueOf(entry.sectionId, key);

  /// Releases the [changes] stream.
  Future<void> dispose() => _changes.close();

  // ── internals ──────────────────────────────────────────────────────────

  void _index(String locator, WebworkDocument document) {
    _documents[locator] = document;
    for (final section in document.sections.values) {
      final edges = _edgesOf(locator, section);
      if (edges.isNotEmpty) _outgoing[(locator, section.id)] = edges;
    }
    _sectionFacts.invalidate();
  }

  bool _forget(String locator) {
    final had = _documents.remove(locator) != null;
    _outgoing.removeWhere((key, _) => key.$1 == locator);
    _sectionFacts.invalidate();
    return had;
  }

  String? _locatorOf(WebworkDocument document) {
    for (final entry in _documents.entries) {
      if (identical(entry.value, document)) return entry.key;
    }
    return null;
  }

  static List<WebworkBackref> _edgesOf(String locator, WebworkSection section) {
    final sourceRef = WebworkRef(
      documentLocator: locator,
      sectionId: section.id,
    );
    return [
      for (final (i, child) in section.children.indexed)
        WebworkBackref(
          sourceRef: sourceRef,
          sourceLocator: locator,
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

  static bool _sameEdges(List<WebworkBackref> a, List<WebworkBackref> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static int _keyOrder((String, String) a, (String, String) b) {
    final byLocator = a.$1.compareTo(b.$1);
    return byLocator != 0 ? byLocator : a.$2.compareTo(b.$2);
  }

  static int _order(WebworkBackref a, WebworkBackref b) {
    final byKey = _keyOrder(
      (a.sourceLocator, a.sourceId),
      (b.sourceLocator, b.sourceId),
    );
    return byKey != 0 ? byKey : a.childIndex.compareTo(b.childIndex);
  }
}
