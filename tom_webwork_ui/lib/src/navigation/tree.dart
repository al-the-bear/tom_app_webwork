import 'package:tom_webwork_core/tom_webwork_core.dart';

/// A node in the Explorer tree (spec_app_shell §5.1). One node per child slot
/// in the rendered tree: a section reached from its parent through a
/// [WebworkChild]. The root section is the single top-level node.
///
/// The builder walks the document exactly like [WebworkTocVisitor] — depth-first
/// pre-order, descending into internal and resolved external children alike,
/// emitting a placeholder for unresolved `$ref`s and cutting cycles at the
/// closing edge — so the Explorer, the TOC panel and search stay consistent.
class WebworkTreeNode {
  /// UUID of the section this node stands for (or the referenced id when the
  /// node is [unresolved]).
  final String sectionId;

  /// Verbatim headline, or a placeholder for an unresolved reference.
  final String headline;

  /// The section type, or `null` when the reference could not be resolved.
  final WebworkSectionType? type;

  /// Nesting depth; the root node is depth 0.
  final int depth;

  /// Section ids from the root to this node, inclusive.
  final List<String> path;

  /// Whether the child slot that produced this node is an *embedded* section
  /// (extracted-out content that renders inline) versus an ordinary
  /// sub-section / transclusion. The root node is never embedded.
  final bool embedded;

  /// Whether this node lies outside the tree's root document: its slot is a
  /// cross-document (`<locator>#uuid`) reference, or the section holding the
  /// slot is itself in another document — so a node reached through a bare
  /// `#uuid` *inside* a referenced document is external too. The tree walks
  /// into other documents (D4 §6.1); this is the flag that says where it is.
  final bool external;

  /// Whether this node stands in for a `$ref` that could not be resolved
  /// (rendered as a broken-reference placeholder, §5.1).
  final bool unresolved;

  /// Why an [unresolved] node does not resolve — a document that is not
  /// loaded (which expanding the node loads, D3 §2.4), one on another storage
  /// backend (D3 §2.2, never), or a section that is not there. Null for a
  /// resolved node.
  final WebworkUnresolvedReason? unresolvedReason;

  /// The locator an expansion loads, for a [WebworkUnresolvedReason.notLoaded]
  /// node — the reference's own joined to its holder's.
  final String? unloadedLocator;

  /// The sentence behind [unresolvedReason], for a tooltip.
  final String? unresolvedMessage;

  /// Whether recursion was cut here because the section is already on the
  /// ancestor path (a cycle's closing edge). Such a node has no children even
  /// though the underlying section does.
  final bool cycle;

  final List<WebworkTreeNode> children;

  WebworkTreeNode({
    required this.sectionId,
    required this.headline,
    required this.type,
    required this.depth,
    required this.path,
    this.embedded = false,
    this.external = false,
    this.unresolved = false,
    this.unresolvedReason,
    this.unloadedLocator,
    this.unresolvedMessage,
    this.cycle = false,
    List<WebworkTreeNode>? children,
  }) : children = children ?? [];

  bool get hasChildren => children.isNotEmpty;
}

/// Builds [WebworkTreeNode] trees from a [WebworkDocument] for the Explorer and
/// breadcrumb (spec_app_shell §5).
class WebworkTreeBuilder {
  const WebworkTreeBuilder();

  /// Builds the rendered tree rooted at the document's root section. Returns
  /// `null` when the root section is missing.
  WebworkTreeNode? build(
    WebworkDocument document, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  }) {
    final root = document.sections[document.rootId];
    if (root == null) return null;
    return _node(
      root: document,
      document: document,
      section: root,
      depth: 0,
      path: [root.id],
      ancestors: {root.id},
      embedded: false,
      external: false,
      resolver: resolver,
    );
  }

  /// The ancestor path from the root to [sectionId] (inclusive), or an empty
  /// list when the section is unreachable from the root. Drives the breadcrumb
  /// (§5.2). The first matching primary path wins.
  List<WebworkTreeNode> pathTo(
    WebworkDocument document,
    String sectionId, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  }) {
    final root = build(document, resolver: resolver);
    if (root == null) return const [];
    final trail = <WebworkTreeNode>[];
    return _findPath(root, sectionId, trail) ? trail : const [];
  }

  bool _findPath(
    WebworkTreeNode node,
    String sectionId,
    List<WebworkTreeNode> trail,
  ) {
    trail.add(node);
    if (node.sectionId == sectionId && !node.unresolved) return true;
    for (final child in node.children) {
      if (_findPath(child, sectionId, trail)) return true;
    }
    trail.removeLast();
    return false;
  }

  WebworkTreeNode _node({
    required WebworkDocument root,
    required WebworkDocument document,
    required WebworkSection section,
    required int depth,
    required List<String> path,
    required Set<String> ancestors,
    required bool embedded,
    required bool external,
    required WebworkDocumentResolver resolver,
  }) {
    final node = WebworkTreeNode(
      sectionId: section.id,
      headline: section.headline,
      type: section.type,
      depth: depth,
      path: List.unmodifiable(path),
      embedded: embedded,
      external: external,
    );
    for (final child in section.children) {
      final resolved =
          document.resolveRef(child.ref, resolver: resolver);
      final childDepth = depth + 1;
      final childPath = [...path, child.ref.sectionId];
      // External whenever the node's document is not the tree's: the slot
      // crosses, or the section holding it is already in another document.
      final childExternal =
          !child.ref.isInternal || !identical(document, root);

      if (resolved == null) {
        final miss = resolver.unresolvedFrom(document, child.ref) ??
            WebworkUnresolvedReference(
                child.ref, WebworkUnresolvedReason.missingSection);
        node.children.add(WebworkTreeNode(
          sectionId: child.ref.sectionId,
          headline: '(${miss.label})',
          type: null,
          depth: childDepth,
          path: List.unmodifiable(childPath),
          embedded: child.embedded,
          external: childExternal,
          unresolved: true,
          unresolvedReason: miss.reason,
          unloadedLocator: miss.reason == WebworkUnresolvedReason.notLoaded
              ? miss.locator
              : null,
          unresolvedMessage: miss.message,
        ));
        continue;
      }
      if (ancestors.contains(resolved.id)) {
        node.children.add(WebworkTreeNode(
          sectionId: resolved.id,
          headline: resolved.headline,
          type: resolved.type,
          depth: childDepth,
          path: List.unmodifiable(childPath),
          embedded: child.embedded,
          external: childExternal,
          cycle: true,
        ));
        continue;
      }
      // A reference is relative to the document holding it (format spec
      // §4.1): past a cross-document edge, the next level resolves from the
      // referenced document, not from the one the tree started in.
      node.children.add(_node(
        root: root,
        document: resolved.document ?? document,
        section: resolved,
        depth: childDepth,
        path: childPath,
        ancestors: {...ancestors, resolved.id},
        embedded: child.embedded,
        external: childExternal,
        resolver: resolver,
      ));
    }
    return node;
  }
}
