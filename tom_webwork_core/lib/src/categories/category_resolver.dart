import '../model/document.dart';
import '../model/section.dart';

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

  /// Resolves the effective category set for the section reached by [path] — a
  /// list of sections from the root section to the target, inclusive. The root
  /// section resolves against [documentDefaults]; every deeper section against
  /// its parent's effective set.
  Set<String> effectiveForPath(
    List<WebworkSection> path, {
    Set<String> documentDefaults = const {},
  }) {
    var inherited = _ordered(documentDefaults);
    for (final section in path) {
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
