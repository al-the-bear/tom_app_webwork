import '../model/errors.dart';
import '../model/rebased_heading.dart';
import '../model/ref_resolver.dart';
import '../model/document.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../model/tree_path.dart';

/// Where the TOC walk is when it reaches an entry (spec_core_model §6).
class WebworkTocPlace {
  /// Nesting depth; the root section is depth 0.
  final int depth;

  /// The root and the `(parent, index)` hops down to this slot (D2 §2.2).
  final WebworkTreePath path;

  /// The heading the section's headline renders as at this place — D5 §6's
  /// `min(H + 1, 6)` with `H` the host's level, and whether that clamped.
  ///
  /// Decided by [WebworkRebasedHeading], the rule the serialize visitor and
  /// the on-screen frame share, so a TOC entry and the printed headline it
  /// points at name the same level.
  final WebworkRebasedHeading heading;

  /// Whether the slot that reached this place is marked `embedded` — the
  /// section renders inside its host's page rather than as a page of its own.
  final bool embedded;

  const WebworkTocPlace({
    required this.depth,
    required this.path,
    required this.heading,
    this.embedded = false,
  });
}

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

  /// The rebased heading the headline renders as (D5 §6). A clamped one is a
  /// bold paragraph in the rendered document, not a level-6 heading.
  final WebworkRebasedHeading heading;

  /// Whether the entry was reached through an `embedded` slot.
  final bool embedded;

  /// Whether this entry stands in for a `$ref` that could not be resolved.
  final bool unresolved;

  const WebworkTocEntry({
    required this.sectionId,
    required this.headline,
    required this.depth,
    required this.path,
    required this.heading,
    this.embedded = false,
    this.unresolved = false,
  });

  @override
  String toString() =>
      'WebworkTocEntry(${'  ' * depth}$headline [$sectionId] $heading'
      '${embedded ? ' (embedded)' : ''}'
      '${unresolved ? ' (unresolved)' : ''})';
}

/// A pluggable TOC generator invoked over the [WebworkTocVisitor] walk. 1.0
/// ships [WebworkHeadlineTocGenerator]; figure/citation generators are declared
/// ([WebworkTocGeneratorKind], settings key `tocGenerators`) but deferred to
/// the content-type specs that define those blocks.
abstract class WebworkTocGenerator<E> {
  /// Called in pre-order for each resolved section.
  void onSection(WebworkSection section, WebworkTocPlace place);

  /// Called for a `$ref` that could not be resolved.
  void onUnresolved(WebworkRef ref, WebworkTocPlace place);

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
  void onSection(WebworkSection section, WebworkTocPlace place) {
    _entries.add(WebworkTocEntry(
      sectionId: section.id,
      headline: section.headline,
      depth: place.depth,
      path: place.path,
      heading: place.heading,
      embedded: place.embedded,
    ));
  }

  @override
  void onUnresolved(WebworkRef ref, WebworkTocPlace place) {
    _entries.add(WebworkTocEntry(
      sectionId: ref.sectionId,
      headline: '(unresolved reference: ${ref.encode()})',
      depth: place.depth,
      path: place.path,
      heading: place.heading,
      embedded: place.embedded,
      unresolved: true,
    ));
  }
}

/// The generators the `tocGenerators` setting can name (spec_core_model §6).
///
/// All three are **declared**; only [headlines] is shipped in 1.0. Figures and
/// citations wait for the content-type specs that define figure and citation
/// blocks, so naming one is legal and yields nothing — [create] answers null
/// and [shipped] says so — rather than being refused, which would make a
/// setting written by a later build unreadable here.
enum WebworkTocGeneratorKind {
  headlines,
  figures,
  citations;

  /// The setting's value when nobody stated one.
  static const List<WebworkTocGeneratorKind> defaults = [headlines];

  /// Whether this build has an implementation.
  bool get shipped => this == headlines;

  /// A fresh generator of this kind, or null for a declared-but-deferred one.
  WebworkTocGenerator<Object?>? create() => switch (this) {
        headlines => WebworkHeadlineTocGenerator(),
        figures || citations => null,
      };

  /// The kind named [name] — its wire name, which is its Dart name.
  static WebworkTocGeneratorKind parse(String name, {String? location}) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    throw WebworkFormatException(
      'unknown TOC generator "$name" — expected one of '
      '${values.map((v) => v.name).join(', ')}',
      location: location,
    );
  }
}

/// Walks the rendered document tree depth-first, pre-order, driving a
/// [WebworkTocGenerator] (spec_core_model §6).
///
/// * Child slots are followed in list order, internal and resolved external
///   alike; unresolved refs yield a placeholder; cycles are cut at the closing
///   edge (the first re-entry of a section already on the current ancestor
///   path stops recursion).
/// * A reference resolves **in the document holding it** (format spec §4.1):
///   past a cross-document edge, the next level resolves from the referenced
///   section's own document, not from the one the walk started in.
/// * Every entry's heading is rebased onto its host by
///   [WebworkRebasedHeading] (D5 §6): a slot under a host at level `H` renders
///   its headline at `min(H + 1, 6)`, clamped beyond that.
/// * An **embedded** slot (`child.embedded`) is part of its host's page
///   (strategy §3.7): it is rebased under the host like any slot, and what
///   travels with it is its own body and its own embeds — not its child
///   sections, which render where the section is a page of its own. So below
///   an embedded slot the walk follows embedded slots only, exactly as the
///   serialize visitor and the on-screen embed frame draw it.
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
      place: WebworkTocPlace(
        depth: 0,
        path: WebworkTreePath.start(root.id),
        heading: WebworkRebasedHeading.under(0, 1),
      ),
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

  /// Runs every shipped generator [kinds] names over **one** walk and returns
  /// each one's entries by kind. A declared-but-deferred kind has no entry in
  /// the result; a kind named twice runs once.
  Map<WebworkTocGeneratorKind, List<Object?>> generate(
    WebworkDocument document,
    Iterable<WebworkTocGeneratorKind> kinds, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  }) {
    final generators = <WebworkTocGeneratorKind, WebworkTocGenerator<Object?>>{
      for (final kind in kinds.toSet()) kind: ?kind.create(),
    };
    if (generators.isNotEmpty) {
      walk(document, _FanOut(generators.values.toList()), resolver: resolver);
    }
    return {
      for (final entry in generators.entries) entry.key: entry.value.entries,
    };
  }

  void _visit({
    required WebworkDocument document,
    required WebworkSection section,
    required WebworkTocPlace place,
    required Set<String> ancestors,
    required WebworkTocGenerator generator,
    required WebworkDocumentResolver resolver,
  }) {
    generator.onSection(section, place);

    // The document holding this section: the walk's own for its sections,
    // the referenced one once the walk has crossed into another document.
    final holder = section.document ?? document;
    final children = section.children;
    for (var index = 0; index < children.length; index++) {
      final child = children[index];
      // An embed carries its embeds, not its children (see the class doc).
      if (place.embedded && !child.embedded) continue;

      final resolved = holder.resolveRef(child.ref, resolver: resolver);
      final childPlace = WebworkTocPlace(
        depth: place.depth + 1,
        path: place.path.child(section.id, index),
        // D5 §6: the slot's host level is the host's own headline level, and
        // the slot's headline (local level 1) lands one below it.
        heading: WebworkRebasedHeading.under(place.depth + 1, 1),
        embedded: place.embedded || child.embedded,
      );

      if (resolved == null) {
        generator.onUnresolved(child.ref, childPlace);
        continue;
      }

      // Cut cycles at the closing edge: emit the entry but do not recurse into
      // a section already on the current ancestor path.
      if (ancestors.contains(resolved.id)) {
        generator.onSection(resolved, childPlace);
        continue;
      }

      _visit(
        document: holder,
        section: resolved,
        place: childPlace,
        ancestors: {...ancestors, resolved.id},
        generator: generator,
        resolver: resolver,
      );
    }
  }
}

/// Drives several generators from one walk.
class _FanOut implements WebworkTocGenerator<Never> {
  final List<WebworkTocGenerator<Object?>> generators;

  _FanOut(this.generators);

  @override
  void onSection(WebworkSection section, WebworkTocPlace place) {
    for (final generator in generators) {
      generator.onSection(section, place);
    }
  }

  @override
  void onUnresolved(WebworkRef ref, WebworkTocPlace place) {
    for (final generator in generators) {
      generator.onUnresolved(ref, place);
    }
  }

  @override
  List<Never> get entries => const [];
}
