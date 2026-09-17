import 'package:yaml/yaml.dart' as yaml;

import '../model/ref.dart';
import '../model/section.dart';
import 'yaml_writer.dart';

/// Section ↔ YAML fragment codec.
///
/// The same YAML fragment is used verbatim as the bundle section-file content
/// and as the KDBX entry's `webwork.content` value — the section ↔ part
/// mapping is symmetric across both modes.
class SectionCodec {
  const SectionCodec();

  /// Canonical map form of a section (what the YAML fragment contains).
  ///
  /// Key order is the ten-field order of format spec §3.1, which §3.4 rule 1
  /// makes normative: history diffing and merge equality compare fragments
  /// byte-wise, so a reordering is a spurious change.
  ///
  /// Three fields are **withheld from a password section** — `content`,
  /// `presentation` and `template` (§7.6, §3.1 fields 9/10). The withholding
  /// is done here, at the one place a fragment is produced, rather than by
  /// each caller: a password section's secrets live in native KDBX fields and
  /// "never serialized to a fragment" has to hold on every path that can
  /// write one, including a mode-b entry, a history snapshot and a merge
  /// comparison. Withheld rather than rejected, so a section that acquired a
  /// marker before its type changed still saves.
  Map<String, Object?> toMap(WebworkSection section) {
    final isPassword = section.type == WebworkSectionType.password;
    final presentation = section.presentation;
    return {
      'id': section.id,
      'type': section.type.name,
      'headline': section.headline,
      if (section.categories.isNotEmpty) 'categories': section.categories,
      'created': section.created.toIso8601String(),
      'modified': section.modified.toIso8601String(),
      if (!isPassword && section.content.isNotEmpty)
        'content': _canonicalContent(section),
      if (section.children.isNotEmpty)
        'children': [
          for (final child in section.children)
            {
              r'$ref': child.ref.encode(),
              if (child.embedded) 'embedded': true,
              if (child.alias != null) 'alias': child.alias,
            },
        ],
      if (!isPassword && presentation != null && !presentation.isEmpty)
        'presentation': presentation.toMap(),
      if (!isPassword && section.template) 'template': true,
    };
  }

  /// [section]'s `content`, in the order §3.4 rule 1 requires of it.
  ///
  /// Rule 1 fixes the key order inside `content` to "the key order defined by
  /// the per-type schema (§7)", and §7 says the same from its side: "keys
  /// appear in the listed order". That is a claim about **every** type with a
  /// body, and only `dataset` is enforced here so far — it is the type whose
  /// order a writer is most able to get wrong, because D25 §10.2 nests a second
  /// order inside it (each record's keys follow the schema list) and its body
  /// is assembled rather than authored.
  ///
  /// For the other types the content is passed through, so their order is still
  /// whatever the caller's map happened to hold. That is a real gap in §3.4
  /// conformance rather than a decision — it is simply narrower work than this
  /// one, and doing it needs the §7 key list for each of the six.
  Map<String, Object?> _canonicalContent(WebworkSection section) =>
      section.type == WebworkSectionType.dataset
          ? _canonicalDatasetBody(section.content)
          : section.content;

  /// Serializes a section to its canonical YAML fragment.
  String encode(WebworkSection section) => emitYamlDocument(toMap(section));

  /// Parses a canonical YAML fragment back into a section.
  WebworkSection decode(String yamlText) {
    final map = toPlain(yaml.loadYaml(yamlText)) as Map<String, Object?>;
    return fromMap(map);
  }

  WebworkSection fromMap(Map<String, Object?> map) {
    final childrenRaw = (map['children'] as List?) ?? const [];
    return WebworkSection(
      id: map['id'] as String,
      type: WebworkSectionType.parse(map['type'] as String),
      headline: (map['headline'] as String?) ?? '',
      categories: ((map['categories'] as List?) ?? const []).cast<String>().toList(),
      created: DateTime.parse(map['created'] as String),
      modified: DateTime.parse(map['modified'] as String),
      content: (map['content'] as Map<String, Object?>?) ?? {},
      children: [
        for (final raw in childrenRaw.cast<Map<String, Object?>>())
          WebworkChild(
            ref: WebworkRef.parse(raw[r'$ref'] as String),
            embedded: (raw['embedded'] as bool?) ?? false,
            alias: raw['alias'] as String?,
          ),
      ],
      presentation: map['presentation'] == null
          ? null
          : WebworkPresentation.fromMap(
              (map['presentation'] as Map).cast<String, Object?>(),
            ),
      template: (map['template'] as bool?) ?? false,
    );
  }
}

/// The D25 §10.2 key order for a `dataset` body, with §3.1's computed
/// properties withheld.
///
/// Two rules, applied in one pass because they read the same input — the body's
/// own `schema` list, which names the properties and says which of them are
/// derived:
///
/// * **Order.** §10.2 fixes `content` as `schema, records, source, views`, and
///   each record's keys as `id` then the schema's listed order. D1 §3.4 rule 1
///   makes that normative rather than cosmetic: history diffing, change
///   detection and merge equality all compare fragments byte-wise, so a body
///   that re-keyed itself between two writers would read as an edit on every
///   save. Keys the schema does not name are emitted **sorted by code point**,
///   which is §3.4's woneprp9 rule for an open key set and is here for its
///   reason: a reader that does not know a key must still preserve it, and
///   insertion order would make the bytes depend on the order a writer happened
///   to learn it.
/// * **Withholding.** §3.1 says `formula` and `rollup` values are never
///   serialized — every load recomputes them. Done here, at the one place a
///   fragment is produced, for the same reason the password withholding above
///   is: the rule has to hold on every path that writes a fragment, including a
///   KDBX entry, a history snapshot and a merge comparison. Withheld rather
///   than rejected, so a body that acquired a stale computed value some other
///   way still saves — and saves *correctly*, which refusing it would not.
///
/// Total by construction. A body whose `schema` or `records` are not the shapes
/// §10.2 describes is passed through untouched: a wave-1 build must be able to
/// re-save a dataset it does not fully understand, and guessing at a malformed
/// one would turn a file it could have preserved into one it corrupted.
Map<String, Object?> _canonicalDatasetBody(Map<String, Object?> content) {
  const declaredOrder = ['schema', 'records', 'source', 'views'];
  final schema = content['schema'];
  if (schema != null && schema is! List) return content;

  final properties = <Map<Object?, Object?>>[
    for (final property in (schema as List? ?? const []))
      if (property is Map<Object?, Object?>) property,
  ];
  final names = <String>[
    for (final property in properties)
      if (property['name'] case final String name) name,
  ];
  final computed = <String>{
    for (final property in properties)
      if (property['type'] == 'formula' || property['type'] == 'rollup')
        if (property['name'] case final String name) name,
  };

  Object? canonicalRecords(Object? records) {
    if (records is! List) return records;
    return [
      for (final record in records)
        if (record is Map<Object?, Object?>)
          _orderedRow(record, names: names, computed: computed)
        else
          record,
    ];
  }

  return {
    for (final key in declaredOrder)
      if (content.containsKey(key))
        key: key == 'records' ? canonicalRecords(content[key]) : content[key],
    for (final key in _sortedRemainder(content.keys, declaredOrder))
      key: content[key],
  };
}

/// One record row: `id`, then the schema's listed order, then whatever is left
/// — and never a computed property.
Map<String, Object?> _orderedRow(
  Map<Object?, Object?> record, {
  required List<String> names,
  required Set<String> computed,
}) {
  final row = <String, Object?>{
    for (final entry in record.entries)
      if (entry.key case final String key)
        if (!computed.contains(key)) key: entry.value,
  };
  return {
    if (row.containsKey('id')) 'id': row['id'],
    for (final name in names)
      if (name != 'id' && row.containsKey(name)) name: row[name],
    for (final key in _sortedRemainder(row.keys, ['id', ...names]))
      key: row[key],
  };
}

/// The keys of [all] that [known] does not name, sorted by code point.
List<String> _sortedRemainder(Iterable<String> all, List<String> known) =>
    [
      for (final key in all)
        if (!known.contains(key)) key,
    ]..sort();

/// Converts `package:yaml` node types into plain Dart maps/lists/scalars.
Object? toPlain(Object? node) {
  if (node is yaml.YamlMap) {
    return <String, Object?>{
      for (final e in node.entries) e.key.toString(): toPlain(e.value),
    };
  }
  if (node is yaml.YamlList) return [for (final e in node) toPlain(e)];
  if (node is Map) {
    return <String, Object?>{
      for (final e in node.entries) e.key.toString(): toPlain(e.value),
    };
  }
  if (node is List) return [for (final e in node) toPlain(e)];
  return node;
}

/// Deep structural equality over plain maps / lists / scalars.
bool deepEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
