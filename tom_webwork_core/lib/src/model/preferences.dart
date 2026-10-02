/// Document-scoped preferences — the format spec §5.7 `preferences:` manifest
/// mapping and its §6.7 KDBX counterpart.
///
/// **What makes preferences different from settings.** The three settings
/// layers (D3 §1.1) belong to a user or a machine. Preferences belong to the
/// *document*, so they travel with it — which is exactly why they may only ever
/// **narrow**: a document is an artifact that can arrive from anyone's
/// repository, and reading a capability *grant* out of one would make opening a
/// file a privilege decision. This library enforces the shape and the
/// exclusions; D32 §4.3.2's resolver (`script_permissions.dart`) enforces the
/// narrowing algebra.
library;

import 'package:yaml/yaml.dart' as yaml;

import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';
import 'errors.dart';

/// The `preferences:` mapping: group name → that group's mapping.
///
/// Deliberately *not* a `Map` subclass. The one write path is D2 §2.3's
/// `WebworkDocument.updatePreferences`, and a mutable map handed out from here
/// would be a second one (S8).
class WebworkPreferences {
  /// The scripting narrowing map (D32 §4.3).
  static const scriptingGroup = 'scripting';

  /// The D13 §4.2 per-document AI opt-out.
  ///
  /// Carries one key, [aiEnabledKey], and the same narrowing rule the scripting
  /// group has: a document may switch AI **off**, never on. That falls out of
  /// the algebra rather than needing a check — §4.2 makes the effective state
  /// an AND, so a document stating `true` against a settings layer stating
  /// `false` still yields `false`. Writing `true` is therefore permitted and
  /// narrows nothing; it is the default.
  static const aiGroup = 'ai';

  /// The one key [aiGroup] defines.
  static const aiEnabledKey = 'enabled';

  /// Groups **this build** understands. The registry is open: a group outside
  /// this set is preserved verbatim rather than dropped (§5.7), but it may not
  /// be written or removed through the mutation API, because this build cannot
  /// know what a valid value for it looks like.
  static const knownGroups = <String>{scriptingGroup, aiGroup};

  /// Whether this document permits AI at all (D13 §4.2).
  ///
  /// **Absent is true**, which is §4.2's stated default: a document that says
  /// nothing has not opted out. A non-boolean value is treated as *opted out*
  /// rather than ignored — an unreadable privacy flag is the one case where
  /// falling back to the permissive default would be the wrong way to be
  /// wrong, and §5.7 requires the value be preserved rather than corrected.
  bool get aiEnabled {
    final group = this[aiGroup];
    if (group == null || !group.containsKey(aiEnabledKey)) return true;
    final value = group[aiEnabledKey];
    return value is bool ? value : false;
  }

  /// The consent flag that is not a preference (D35 §5.2, D-D32-10). Its
  /// presence anywhere in a document is a rejection, never an ignore.
  static const excludedKey = 'allowScriptExecution';

  final Map<String, Map<String, Object?>> _groups;

  const WebworkPreferences._(this._groups);

  /// The empty mapping — what a document that states nothing yields, and what
  /// is written as an *absent* `preferences:` key.
  static const empty = WebworkPreferences._({});

  /// Validates and adopts [raw] (a decoded `group → mapping` structure).
  ///
  /// Throws [WebworkFormatException] when the shape is wrong or when the
  /// document carries [excludedKey].
  factory WebworkPreferences.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    final groups = <String, Map<String, Object?>>{};
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! Map) {
        throw WebworkFormatException(
          'preferences group "${entry.key}" must be a mapping, found '
          '${value.runtimeType}',
          location: location,
        );
      }
      final group = (webworkDeepSortKeys(value) as Map).cast<String, Object?>();
      _rejectExcludedKey(entry.key, group, location);
      groups[entry.key] = group;
    }
    final sorted = groups.keys.toList()..sort();
    return WebworkPreferences._({for (final key in sorted) key: groups[key]!});
  }

  /// Parses a canonical fragment (the KDBX §6.7 `webwork.content` value).
  /// An empty or blank fragment is the empty mapping.
  factory WebworkPreferences.decode(String fragment, {String? location}) {
    if (fragment.trim().isEmpty) return empty;
    final decoded = webworkToPlain(yaml.loadYaml(fragment));
    if (decoded == null) return empty;
    if (decoded is! Map) {
      throw WebworkFormatException(
        'preferences fragment must be a mapping',
        location: location,
      );
    }
    return WebworkPreferences.fromMap(
      decoded.cast<String, Object?>(),
      location: location,
    );
  }

  bool get isEmpty => _groups.isEmpty;
  bool get isNotEmpty => _groups.isNotEmpty;

  /// Group names present, sorted.
  List<String> get groupNames => List.unmodifiable(_groups.keys);

  /// The mapping stored for [group], or null when the document states none.
  /// The returned map is unmodifiable — writes go through
  /// `WebworkDocument.updatePreferences`.
  Map<String, Object?>? operator [](String group) {
    final value = _groups[group];
    return value == null ? null : Map.unmodifiable(value);
  }

  /// Plain nested form, for splicing into the bundle manifest.
  Map<String, Object?> toMap() => {
        for (final entry in _groups.entries)
          entry.key: webworkDeepSortKeys(entry.value),
      };

  /// The canonical fragment (§3.4, sorted keys) — the KDBX §6.7
  /// `webwork.content` value, byte-identical with the manifest block's value.
  /// The empty mapping encodes to the empty string, which is the signal to omit
  /// the manifest key and the reserved entry entirely.
  String encode() => isEmpty ? '' : webworkEmitCanonicalFragment(toMap());

  /// This mapping with [group] replaced wholesale, or removed when [mapping] is
  /// null. Whole-group by design: a half-authored permission set is one nobody
  /// authored (D2 §2.3).
  WebworkPreferences withGroup(String group, Map<String, Object?>? mapping) {
    final next = <String, Map<String, Object?>>{..._groups};
    if (mapping == null) {
      next.remove(group);
    } else {
      final sorted = (webworkDeepSortKeys(mapping) as Map).cast<String, Object?>();
      _rejectExcludedKey(group, sorted, null);
      next[group] = sorted;
    }
    final keys = next.keys.toList()..sort();
    return WebworkPreferences._({for (final key in keys) key: next[key]!});
  }

  WebworkPreferences clone() => WebworkPreferences._({
        for (final entry in _groups.entries)
          entry.key: (webworkDeepSortKeys(entry.value) as Map).cast<String, Object?>(),
      });

  @override
  bool operator ==(Object other) =>
      other is WebworkPreferences && webworkDeepEquals(toMap(), other.toMap());

  @override
  int get hashCode => encode().hashCode;

  @override
  String toString() => 'WebworkPreferences(${encode().trim()})';

  /// Rejects [excludedKey] at any depth of a `scripting` group.
  ///
  /// Rejecting rather than ignoring is the whole point: a document that
  /// *believes* it holds the execution grant must never behave as though it
  /// might (D35 §5.2, D-D32-10).
  static void _rejectExcludedKey(
    String group,
    Map<String, Object?> mapping,
    String? location,
  ) {
    if (group != scriptingGroup) return;
    if (!_containsKey(mapping, excludedKey)) return;
    throw WebworkFormatException(
      'preferences.$group carries "$excludedKey", which is not a preference: '
      'script-execution consent is per-invocation, default-false and never a '
      'stored value (D35 §5.2). The document is non-conforming.',
      location: location,
    );
  }

  static bool _containsKey(Object? node, String key) {
    if (node is Map) {
      if (node.keys.any((k) => k.toString() == key)) return true;
      return node.values.any((v) => _containsKey(v, key));
    }
    if (node is List) return node.any((v) => _containsKey(v, key));
    return false;
  }
}
