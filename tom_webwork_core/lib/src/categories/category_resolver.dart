import '../model/document.dart';
import '../model/section.dart';
import '../model/tree_path.dart';

/// Resolves effective category sets from the verbatim, unresolved category
/// lists stored on sections (spec_core_model §3).
///
/// The resolver is a **pure function**: it never mutates the document and never
/// persists the resolved sets. Effective categories are *path-dependent* — a
/// multi-parent section can have different effective sets under different
/// parents — so resolution always happens against a concrete inherited set.
///
/// Set semantics with **stable (insertion) order** for deterministic display.
class WebworkCategoryResolver {
  const WebworkCategoryResolver();

  /// Applies the §3.1 mode rules of [categories] onto the [inherited] set:
  ///
  /// 1. Absent/empty list → *inherit* (return [inherited] unchanged).
  /// 2. No prefixed entry → *replace* (effective = exactly the listed names).
  /// 3. At least one prefixed entry → *modify* (start from [inherited], then
  ///    apply entries in list order: `+name`/bare `name` add, `-name` removes).
  ///
  /// Removing a name that is not present is a no-op. Names are validated per
  /// §3.2; an invalid name throws [FormatException].
  Set<String> apply(List<String> categories, Set<String> inherited) {
    if (categories.isEmpty) return _ordered(inherited);

    final hasPrefixed =
        categories.any((c) => c.startsWith('+') || c.startsWith('-'));

    if (!hasPrefixed) {
      // Replace mode: inheritance is cut.
      final result = <String>{};
      for (final entry in categories) {
        result.add(_validate(entry));
      }
      return _ordered(result);
    }

    // Modify mode: start from the inherited effective set.
    final result = _ordered(inherited);
    for (final entry in categories) {
      if (entry.startsWith('-')) {
        result.remove(_validate(entry.substring(1)));
      } else if (entry.startsWith('+')) {
        result.add(_validate(entry.substring(1)));
      } else {
        // A bare name in a modify-mode list is an addition.
        result.add(_validate(entry));
      }
    }
    return result;
  }

  /// Resolves the effective category set at [path] in [document] — D2 §3.3's
  /// `effective(path)`. The start section resolves against
  /// [documentDefaults]; each `(parent, index)` hop against the set above it.
  ///
  /// A path names **slots**, so a section a parent holds twice, or two parents
  /// hold, resolves per slot (§2.2). Each hop must name the section the path
  /// has reached, an existing slot of it, and an internal child that resolves;
  /// anything else is an [ArgumentError] — a stale or foreign path, not a
  /// document state. External children are not followed: a referenced
  /// section's category context belongs to its own document.
  Set<String> effectiveForPath(
    WebworkDocument document,
    WebworkTreePath path, {
    Set<String> documentDefaults = const {},
  }) {
    var section = document.sections[path.startId] ??
        (throw ArgumentError.value(
            path, 'path', 'The start section is not in the document'));
    var inherited = apply(section.categories, _ordered(documentDefaults));
    for (final hop in path.hops) {
      if (hop.parentId != section.id) {
        throw ArgumentError.value(path, 'path',
            'Hop $hop does not start at ${section.id}, where the path is');
      }
      final children = section.children;
      if (hop.index < 0 || hop.index >= children.length) {
        throw ArgumentError.value(path, 'path', 'Hop $hop names no slot');
      }
      final ref = children[hop.index].ref;
      final next = ref.isInternal ? document.sections[ref.sectionId] : null;
      if (next == null) {
        throw ArgumentError.value(
            path, 'path', 'Hop $hop is not an internal child that resolves');
      }
      section = next;
      inherited = apply(section.categories, inherited);
    }
    return inherited;
  }

  /// Resolves every section's effective categories along its **primary path** —
  /// the first path reached from the root section in a depth-first, pre-order
  /// walk of internal children. Sections unreachable from the root (orphans)
  /// resolve directly against [documentDefaults].
  ///
  /// External references are not followed: a referenced section's category
  /// context belongs to its own document.
  Map<String, Set<String>> effectiveByPrimaryPath(
    WebworkDocument document, {
    Set<String> documentDefaults = const {},
  }) {
    final result = <String, Set<String>>{};
    final root = document.sections[document.rootId];
    if (root != null) {
      _walk(document, root, _ordered(documentDefaults), result);
    }
    // Orphans not reachable from the root resolve at root context.
    for (final section in document.sections.values) {
      result.putIfAbsent(
        section.id,
        () => apply(section.categories, _ordered(documentDefaults)),
      );
    }
    return result;
  }

  void _walk(
    WebworkDocument document,
    WebworkSection section,
    Set<String> inherited,
    Map<String, Set<String>> result,
  ) {
    // First path reached wins; this also cuts cycles.
    if (result.containsKey(section.id)) return;
    final effective = apply(section.categories, inherited);
    result[section.id] = effective;
    for (final child in section.children) {
      if (!child.ref.isInternal) continue;
      final childSection = document.sections[child.ref.sectionId];
      if (childSection == null) continue;
      _walk(document, childSection, effective, result);
    }
  }

  /// Validates a category identifier per §3.2 and returns it unchanged.
  static String validate(String name) => _validate(name);

  static String _validate(String name) {
    if (name.isEmpty) {
      throw const FormatException('Category name must not be empty');
    }
    if (name.startsWith('+') || name.startsWith('-')) {
      throw FormatException(
          'Category name must not start with "+" or "-": "$name"');
    }
    if (name.contains(';') || name.contains(',')) {
      throw FormatException(
          'Category name must not contain ";" or ",": "$name"');
    }
    if (name.trim() != name) {
      throw FormatException(
          'Category name must not have leading/trailing whitespace: "$name"');
    }
    return name;
  }

  /// A set that preserves insertion order (Dart's default `{}` literal already
  /// is a `LinkedHashSet`).
  static Set<String> _ordered(Iterable<String> source) =>
      <String>{...source};
}

/// Validates one entry of a stored category list (D2 §3.1): a bare name, or a
/// name with **one** `+`/`-` mode prefix. The name itself must satisfy §3.2;
/// an invalid one is a [FormatException].
///
/// What D32 §7.4's setter refuses with — the list a script stores is the
/// verbatim list, so its entries are checked in the form they are stored in.
String webworkValidateCategoryEntry(String entry) {
  final name = entry.startsWith('+') || entry.startsWith('-')
      ? entry.substring(1)
      : entry;
  WebworkCategoryResolver.validate(name);
  return entry;
}
