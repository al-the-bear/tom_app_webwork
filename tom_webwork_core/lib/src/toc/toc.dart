import '../model/ref_resolver.dart';
import '../model/document.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../model/tree_path.dart';

/// One table-of-contents entry produced by the headline generator
/// (spec_core_model §6).
class WebworkTocEntry {
  /// UUID of the section (or, for an unresolved reference, the referenced
  /// section id from the `$ref`).
  final String sectionId;

  /// Verbatim headline, or a placeholder for an unresolved reference.
  final String headline;

  /// Nesting depth; the root section is depth 0.
  final int depth;

  /// Where in the tree this entry is: the root and the `(parent, index)` hops
  /// down to it (D2 §2.2). A section reached through two slots — of two
  /// parents, or of one parent twice — has two entries with two paths.
  final WebworkTreePath path;

  /// Whether this entry stands in for a `$ref` that could not be resolved.
  final bool unresolved;

  const WebworkTocEntry({
    required this.sectionId,
    required this.headline,
    required this.depth,
    required this.path,
    this.unresolved = false,
  });

  @override
  String toString() =>
      'WebworkTocEntry(${'  ' * depth}$headline [$sectionId]'
      '${unresolved ? ' (unresolved)' : ''})';
}

/// A pluggable TOC generator invoked over the [WebworkTocVisitor] walk. 1.0
/// ships [WebworkHeadlineTocGenerator]; figure/citation generators are declared
/// (settings key `tocGenerators`) but deferred to the content-type specs that
/// define those blocks.
abstract class WebworkTocGenerator<E> {
  /// Called in pre-order for each resolved section.
  void onSection(WebworkSection section, int depth, WebworkTreePath path);

  /// Called for a `$ref` that could not be resolved.
  void onUnresolved(WebworkRef ref, int depth, WebworkTreePath path);

  /// The entries collected so far, in walk order.
  List<E> get entries;
}

/// The 1.0 headline generator: one [WebworkTocEntry] per visited section.
class WebworkHeadlineTocGenerator
    implements WebworkTocGenerator<WebworkTocEntry> {
  final List<WebworkTocEntry> _entries = [];

  @override
  List<WebworkTocEntry> get entries => List.unmodifiable(_entries);

  @override
  void onSection(WebworkSection section, int depth, WebworkTreePath path) {
    _entries.add(WebworkTocEntry(
      sectionId: section.id,
      headline: section.headline,
      depth: depth,
      path: path,
    ));
  }

  @override
  void onUnresolved(WebworkRef ref, int depth, WebworkTreePath path) {
    _entries.add(WebworkTocEntry(
      sectionId: ref.sectionId,
      headline: '(unresolved reference: ${ref.encode()})',
      depth: depth,
      path: path,
      unresolved: true,
    ));
  }
}

/// Walks the rendered document tree depth-first, pre-order, driving a
/// [WebworkTocGenerator] (spec_core_model §6). Descends into internal and
/// resolved external children alike; unresolved refs yield a placeholder;
/// cycles are cut at the closing edge (the first re-entry of a section already
/// on the current ancestor path stops recursion).
class WebworkTocVisitor {
  const WebworkTocVisitor();

  /// Runs [generator] over the tree rooted at the document's root section.
  void walk(
    WebworkDocument document,
    WebworkTocGenerator generator, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  }) {
    final root = document.sections[document.rootId];
    if (root == null) return;
    _visit(
      document: document,
      section: root,
      depth: 0,
      path: WebworkTreePath.start(root.id),
      ancestors: {root.id},
      generator: generator,
      resolver: resolver,
    );
  }

  /// Convenience: run the shipped headline generator and return its entries.
  List<WebworkTocEntry> headlines(
    WebworkDocument document, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  }) {
    final generator = WebworkHeadlineTocGenerator();
    walk(document, generator, resolver: resolver);
    return generator.entries;
  }

  void _visit({
    required WebworkDocument document,
    required WebworkSection section,
    required int depth,
    required WebworkTreePath path,
    required Set<String> ancestors,
    required WebworkTocGenerator generator,
    required WebworkDocumentResolver resolver,
  }) {
    generator.onSection(section, depth, path);

    final children = section.children;
    for (var index = 0; index < children.length; index++) {
      final child = children[index];
      final resolved = document.resolveRef(child.ref, resolver: resolver);
      final childDepth = depth + 1;
      final childPath = path.child(section.id, index);

      if (resolved == null) {
        generator.onUnresolved(child.ref, childDepth, childPath);
        continue;
      }

      // Cut cycles at the closing edge: emit the entry but do not recurse into
      // a section already on the current ancestor path.
      if (ancestors.contains(resolved.id)) {
        generator.onSection(resolved, childDepth, childPath);
        continue;
      }

      // A reference is relative to the document holding it (format spec
      // §4.1): past a cross-document edge, the next level resolves from the
      // referenced document, not from the one the walk started in.
      _visit(
        document: resolved.document ?? document,
        section: resolved,
        depth: childDepth,
        path: childPath,
        ancestors: {...ancestors, resolved.id},
        generator: generator,
        resolver: resolver,
      );
    }
  }
}
