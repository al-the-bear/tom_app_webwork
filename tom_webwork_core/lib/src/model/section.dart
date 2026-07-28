import 'ref.dart';

/// The node/content types a Webwork section can have.
enum WebworkSectionType {
  text,
  spreadsheet,
  todo,
  kanban,
  calendar,
  password,
  container;

  static WebworkSectionType parse(String name) =>
      tryParse(name) ??
      (throw FormatException('Unknown webwork section type: "$name"'));

  /// The type named by [name], or null when no section type has that name.
  ///
  /// The nullable form is what lets a reader distinguish a **reserved** KDBX
  /// entry (format spec §6.4 — document-scoped data such as preferences or the
  /// asset store) from a corrupt section, without knowing the reserved set.
  static WebworkSectionType? tryParse(String name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }
}

/// A child slot of a section: a `$ref` entry, optionally marked as embedded.
///
/// Embedded children were extracted out of the host's own content ("extract to
/// embedded section") and render inline; non-embedded children are ordinary
/// sub-sections / transclusions.
class WebworkChild {
  final WebworkRef ref;
  final bool embedded;

  const WebworkChild({required this.ref, this.embedded = false});

  WebworkChild withRef(WebworkRef newRef) =>
      WebworkChild(ref: newRef, embedded: embedded);

  @override
  bool operator ==(Object other) =>
      other is WebworkChild && other.ref == ref && other.embedded == embedded;

  @override
  int get hashCode => Object.hash(ref, embedded);
}

/// One section = one part (one bundle file / one KDBX entry).
///
/// Identity is the stable [id] UUID — never the headline or the filename.
class WebworkSection {
  /// Stable UUID (canonical lowercase `8-4-4-4-12` form). This *is* the KDBX
  /// entry UUID and the key a folder/zip resolves.
  final String id;

  String headline;
  WebworkSectionType type;
  List<String> categories;

  /// Type-specific content. For [WebworkSectionType.password] sections this
  /// holds `username` / `password` / `url` keys and is mapped onto native
  /// KDBX fields (KDBX-only; stripped on YAML export).
  Map<String, Object?> content;

  List<WebworkChild> children;

  DateTime created;
  DateTime modified;

  WebworkSection({
    required this.id,
    required this.headline,
    required this.type,
    List<String>? categories,
    Map<String, Object?>? content,
    List<WebworkChild>? children,
    DateTime? created,
    DateTime? modified,
  })  : categories = categories ?? [],
        content = content ?? {},
        children = children ?? [],
        created = (created ?? DateTime.now()).toUtc(),
        modified = (modified ?? created ?? DateTime.now()).toUtc();

  /// Deep copy (content map / children list copied; strings immutable).
  WebworkSection clone() => WebworkSection(
        id: id,
        headline: headline,
        type: type,
        categories: List.of(categories),
        content: _deepCopyMap(content),
        children: List.of(children),
        created: created,
        modified: modified,
      );

  static Map<String, Object?> _deepCopyMap(Map<String, Object?> map) =>
      map.map((k, v) => MapEntry(k, _deepCopyValue(v)));

  static Object? _deepCopyValue(Object? v) {
    if (v is Map<String, Object?>) return _deepCopyMap(v);
    if (v is Map) {
      return v.map((k, val) => MapEntry(k.toString(), _deepCopyValue(val)));
    }
    if (v is List) return v.map(_deepCopyValue).toList();
    return v;
  }
}
