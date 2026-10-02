/// One step down the rendered tree: the child slot at [index] of [parentId]
/// (D2 §2.2).
///
/// A slot, not a section. A section may be referenced from several slots —
/// of several parents, or of **one** parent twice — and each is a different
/// place in the tree with its own ancestry; naming the child alone would make
/// two of them one.
class WebworkTreeHop {
  /// The section whose child list holds the slot.
  final String parentId;

  /// The slot's position in that list.
  final int index;

  const WebworkTreeHop(this.parentId, this.index);

  @override
  bool operator ==(Object other) =>
      other is WebworkTreeHop &&
      other.parentId == parentId &&
      other.index == index;

  @override
  int get hashCode => Object.hash(parentId, index);

  @override
  String toString() => '$parentId[$index]';
}

/// A place in the rendered tree: a start section and the chain of
/// `(parent, index)` hops from it (D2 §2.2).
///
/// D2 §2.2 makes tree-shaped operations take a path wherever ancestry matters
/// — category inheritance (§3.3) and the TOC (§6) — because a multi-parent
/// section has a different ancestry under each parent. A path of section ids
/// cannot say *which* slot it went through, so two slots of one parent that
/// name the same child collapsed into one path; hops keep them apart.
///
/// A path is data: it names slots as they stood when it was taken, and a later
/// edit to a child list can leave it pointing somewhere else. Consumers that
/// resolve one ([WebworkCategoryResolver.effectiveForPath]) check each hop.
class WebworkTreePath {
  /// The section the path starts at — the document's root for every path the
  /// TOC produces.
  final String startId;

  /// The hops from [startId] down, outermost first. Empty for the start
  /// section itself.
  final List<WebworkTreeHop> hops;

  /// The path that is just [startId].
  const WebworkTreePath.start(this.startId) : hops = const [];

  WebworkTreePath._(this.startId, this.hops);

  /// This path extended through slot [index] of [parentId].
  WebworkTreePath child(String parentId, int index) => WebworkTreePath._(
        startId,
        List.unmodifiable([...hops, WebworkTreeHop(parentId, index)]),
      );

  /// How many hops below [startId] the path ends — the TOC's depth.
  int get depth => hops.length;

  /// The plain form a tool result carries (D35 `webwork_get_toc`):
  /// `{start, hops: [{parentId, index}, …]}`.
  Map<String, Object?> toJson() => {
        'start': startId,
        'hops': [
          for (final hop in hops) {'parentId': hop.parentId, 'index': hop.index},
        ],
      };

  @override
  bool operator ==(Object other) {
    if (other is! WebworkTreePath || other.startId != startId) return false;
    if (other.hops.length != hops.length) return false;
    for (var i = 0; i < hops.length; i++) {
      if (other.hops[i] != hops[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(startId, Object.hashAll(hops));

  @override
  String toString() =>
      'WebworkTreePath($startId${hops.map((h) => ' > $h').join()})';
}
