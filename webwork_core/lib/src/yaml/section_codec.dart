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
  Map<String, Object?> toMap(WebworkSection section) => {
        'id': section.id,
        'type': section.type.name,
        'headline': section.headline,
        if (section.categories.isNotEmpty) 'categories': section.categories,
        'created': section.created.toIso8601String(),
        'modified': section.modified.toIso8601String(),
        if (section.content.isNotEmpty) 'content': section.content,
        if (section.children.isNotEmpty)
          'children': [
            for (final child in section.children)
              {
                r'$ref': child.ref.encode(),
                if (child.embedded) 'embedded': true,
              },
          ],
      };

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
          ),
      ],
    );
  }
}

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
