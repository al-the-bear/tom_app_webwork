/// The D3 §1.2 `scripting` settings group and the D1 §5.7
/// `preferences.scripting` group — one shape, decoded and encoded here.
///
/// The group is the payload D32 §4.3.2's narrowing resolver
/// (`scripting/script_permissions.dart`) consumes, and it lives beside the
/// other settings groups rather than in the scripting tree because it is a
/// codec: it parses and emits a `webwork.content` fragment, and the scripting
/// tree — the DOM and its host — reaches no codec (S27).
library;

import 'package:meta/meta.dart';
import 'package:tom_basics/utilities.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../model/preferences.dart';
import '../scripting/script_permissions.dart';

/// A per-profile narrowing map — the payload of **both** the D3 §1.2
/// `scripting` settings group and the D1 §5.7 `preferences.scripting` group.
///
/// One codec, two callers, deliberately: the two layers hold the same shape
/// because they do the same thing, and a second spelling would be a second
/// place for the exclusion rule to be forgotten.
class ScriptingPermissionSet {
  /// The group name — the same string at both layers, stated once.
  ///
  /// The D3 §1.2 settings group and the D1 §5.7 preference group *are* the same
  /// name, because they are the same idea at two heights of the resolution
  /// ladder. Two spellings would let the settings group and the document group
  /// drift apart silently.
  static const groupName = WebworkPreferences.scriptingGroup;

  /// The top-level key sizing the D32 §6.1 parsed-AST cache.
  ///
  /// A **settings-layer** key only: the cache is process-local, so its size is
  /// a fact about the machine running scripts, and the document binding
  /// ([WebworkDocumentScripting.scriptingPermissions]) rejects it.
  static const _astCacheCapacityKey = 'astCacheCapacity';

  /// The §6.1 cache size when the group states none.
  ///
  /// 32 programs: a document with a few dozen script sections and lowered
  /// formulas re-runs each without re-parsing, and a parsed unit of a few kB of
  /// source is a few hundred kB of AST at most, so the bound is small next to
  /// the documents themselves. Read through [effectiveAstCacheCapacity].
  @visibleForTesting
  static const defaultAstCacheCapacity = 32;

  final Map<ScriptProfile, WebworkScriptPermissionsNarrowing> _byProfile;

  /// How many parsed programs the §6.1 cache may hold, or null when this group
  /// states nothing — [effectiveAstCacheCapacity] resolves that to the default
  /// and is what a run reads.
  @visibleForTesting
  final int? astCacheCapacity;

  const ScriptingPermissionSet._(this._byProfile, {this.astCacheCapacity});

  static const empty = ScriptingPermissionSet._({});

  bool get isEmpty => _byProfile.isEmpty && astCacheCapacity == null;

  /// [astCacheCapacity], or [defaultAstCacheCapacity] when none is stated.
  int get effectiveAstCacheCapacity =>
      astCacheCapacity ?? defaultAstCacheCapacity;

  /// This set with its §6.1 cache size replaced; null states nothing.
  ScriptingPermissionSet withAstCacheCapacity(int? capacity) {
    if (capacity != null && capacity < 1) {
      throw ArgumentError.value(
        capacity,
        'capacity',
        'must be a positive number of programs',
      );
    }
    return ScriptingPermissionSet._(_byProfile, astCacheCapacity: capacity);
  }

  /// What this layer says about [profile] — [WebworkScriptPermissionsNarrowing.none]
  /// when it says nothing.
  WebworkScriptPermissionsNarrowing forProfile(ScriptProfile profile) =>
      _byProfile[profile] ?? WebworkScriptPermissionsNarrowing.none;

  /// Decodes the group's mapping.
  ///
  /// [documentLayer] is true for a document's `preferences.scripting` group,
  /// which may narrow permissions but may not carry [_astCacheCapacityKey]:
  /// rejected rather than ignored, because a key that is accepted and then has
  /// no effect reads as a working setting.
  factory ScriptingPermissionSet.fromMap(
    Map<String, Object?> raw, {
    String? location,
    bool documentLayer = false,
  }) {
    // The one key that is not a permission (D35 §5.2). Rejected rather than
    // ignored at *both* layers: silence here would look like a working grant.
    if (_containsKey(raw, WebworkPreferences.excludedKey)) {
      throw WebworkFormatException(
        'the scripting group carries "${WebworkPreferences.excludedKey}", '
        'which is not a permission: script-execution consent is '
        'per-invocation, default-false and never a stored value (D35 §5.2).',
        location: location,
      );
    }
    final byProfile = <ScriptProfile, WebworkScriptPermissionsNarrowing>{};
    int? capacity;
    for (final entry in raw.entries) {
      if (entry.key == _astCacheCapacityKey) {
        if (documentLayer) {
          throw WebworkFormatException(
            'the document scripting group carries "$_astCacheCapacityKey", '
            'which sizes a process-local cache and belongs to the D3 §1.2 '
            'settings group of the machine that runs scripts (D32 §6.1).',
            location: location,
          );
        }
        final value = entry.value;
        if (value is! int || value < 1) {
          throw WebworkFormatException(
            'scripting "$_astCacheCapacityKey" must be a positive integer, '
            'found $value',
            location: location,
          );
        }
        capacity = value;
        continue;
      }
      final profile = ScriptProfile.parse(entry.key);
      final value = entry.value;
      if (value is! Map) {
        throw WebworkFormatException(
          'scripting profile "${entry.key}" must be a mapping, found '
          '${value.runtimeType}',
          location: location,
        );
      }
      byProfile[profile] = WebworkScriptPermissionsNarrowing.fromMap(
        value.cast<String, Object?>(),
        location: location,
      );
    }
    return ScriptingPermissionSet._(byProfile, astCacheCapacity: capacity);
  }

  /// This set with [profile]'s narrowing replaced by [narrowing], which is
  /// first reduced to what it can actually do against the built-in defaults.
  ///
  /// The reduction is what keeps a stored set honest. A `true` withholds
  /// nothing, a capability the profile does not have by default cannot be
  /// withheld further, and a timeout at or above the default shortens nothing
  /// — so none of them is stored, and a set that states nothing about a
  /// profile drops it. What remains is exactly what this layer withholds,
  /// which is what a reader of the settings file needs to see.
  ScriptingPermissionSet withProfile(
    ScriptProfile profile,
    WebworkScriptPermissionsNarrowing narrowing,
  ) {
    final builtIn = ScriptPermissions.defaultsFor(profile);
    bool? withheld(bool? stated, bool byDefault) =>
        stated == false && byDefault ? false : null;
    final timeout = narrowing.timeout;
    final reduced = WebworkScriptPermissionsNarrowing(
      dcliBridges: withheld(narrowing.dcliBridges, builtIn.dcliBridges),
      agentsApi: withheld(narrowing.agentsApi, builtIn.agentsApi),
      allowSave: withheld(narrowing.allowSave, builtIn.allowSave),
      timeout: timeout != null && timeout < builtIn.timeout ? timeout : null,
    );
    return ScriptingPermissionSet._({
      for (final entry in _byProfile.entries)
        if (entry.key != profile) entry.key: entry.value,
      if (!reduced.isEmpty) profile: reduced,
    }, astCacheCapacity: astCacheCapacity);
  }

  @override
  bool operator ==(Object other) =>
      other is ScriptingPermissionSet &&
      other.astCacheCapacity == astCacheCapacity &&
      ScriptProfile.values.every(
        (profile) => other.forProfile(profile) == forProfile(profile),
      );

  @override
  int get hashCode => Object.hashAll([
    astCacheCapacity,
    for (final profile in ScriptProfile.values) forProfile(profile),
  ]);

  /// Parses a `webwork.content` fragment (the D3 §1.2 settings-group value).
  factory ScriptingPermissionSet.decode(String? fragment, {String? location}) {
    if (fragment == null || fragment.trim().isEmpty) return empty;
    final decoded = tomYamlToPlain(yaml.loadYaml(fragment));
    if (decoded == null) return empty;
    if (decoded is! Map) {
      throw WebworkFormatException(
        'the scripting settings fragment must be a mapping',
        location: location,
      );
    }
    return ScriptingPermissionSet.fromMap(
      decoded.cast<String, Object?>(),
      location: location,
    );
  }

  Map<String, Object?> toMap() => {
    if (astCacheCapacity != null) _astCacheCapacityKey: astCacheCapacity,
    for (final profile in ScriptProfile.values)
      if (_byProfile[profile] case final narrowing?
          when narrowing.isEmpty == false)
        profile.name: narrowing.toMap(),
  };

  /// The canonical fragment (§3.4, sorted keys) — byte-identical wherever it is
  /// stored.
  String encode() => isEmpty ? '' : tomEmitCanonicalFragment(toMap());

  static bool _containsKey(Object? node, String key) {
    if (node is Map) {
      if (node.keys.any((k) => k.toString() == key)) return true;
      return node.values.any((v) => _containsKey(v, key));
    }
    if (node is List) return node.any((v) => _containsKey(v, key));
    return false;
  }
}
