/// The D32 §4.3 capability profiles, the permission set they resolve to, and
/// the narrowing-only resolver of §4.3.2.
///
/// **A permission set is not a sandbox** (D-D32-5). It is a bridge-registration
/// set plus two behavioural flags and a deadline. A script under *any* resolved
/// set still reaches `dart:io` — the D4rt host grants it to every interpreter —
/// and withholding [ScriptPermissions.dcliBridges]
/// removes an ergonomic path, not a capability. Making the set document-stored
/// changes **who decides it**, not what it achieves — so nothing in this
/// library, and no message derived from it, may describe a preference as
/// *restricting* or *containing* a script.
///
/// This library is plain Dart on purpose: it names the ceiling and the
/// narrowing algebra, and knows nothing about d4rt, dcli, or KDBX. The host
/// that registers bridges lives in `tom_webwork_scripts` (seam S30); the
/// settings container that supplies the ceiling is read by whoever holds it and
/// handed here as a fragment.
library;

import 'package:yaml/yaml.dart' as yaml;

import '../model/change_event.dart';
import '../model/document.dart';
import '../model/errors.dart';
import '../model/preferences.dart';
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';

/// What role a run has. A profile *names* the role; what the run may do is a
/// [ScriptPermissions] resolved per document at run time (§4.3.2).
///
/// The set is open: adding a profile is an enum value plus a default set.
enum ScriptProfile {
  /// User-authored `script` sections run from the editor; D34's script-scoped
  /// formula runs.
  full,

  /// The D35 agent-facing tool surface.
  agent;

  static ScriptProfile parse(String name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    throw WebworkFormatException('unknown script profile "$name"');
  }
}

/// What a run may do (D32 §4.3.1). Always fully populated — resolution never
/// yields a null field.
class ScriptPermissions {
  /// Register `tom_d4rt_dcli` + `dcli`.
  final bool dcliBridges;

  /// Register the agents API bridge. The `agent` profile withholds this
  /// **solely** as an agent → script → agent recursion guard (§4.3.1).
  final bool agentsApi;

  /// `document.save()` permitted.
  final bool allowSave;

  /// §6.2 run deadline — always non-null after resolution.
  final Duration timeout;

  const ScriptPermissions({
    required this.dcliBridges,
    required this.agentsApi,
    required this.allowSave,
    required this.timeout,
  });

  /// The §4.3.1 built-in defaults — what wave 1 ships when nothing else is
  /// stated. Separate timeouts per profile, per §6.2 ("separate defaults for
  /// user-authored runs and agent tool calls").
  static const _fullDefaults = ScriptPermissions(
    dcliBridges: true,
    agentsApi: true,
    allowSave: true,
    timeout: Duration(seconds: 30),
  );

  static const _agentDefaults = ScriptPermissions(
    dcliBridges: false,
    agentsApi: false,
    allowSave: false,
    timeout: Duration(seconds: 10),
  );

  static ScriptPermissions defaultsFor(ScriptProfile profile) =>
      switch (profile) {
        ScriptProfile.full => _fullDefaults,
        ScriptProfile.agent => _agentDefaults,
      };

  /// The boolean capability names, in a fixed order. Used by the resolver to
  /// report *which* capabilities a layer withheld, and by the tests that walk
  /// the whole space.
  static const capabilityNames = <String>['agentsApi', 'allowSave', 'dcliBridges'];

  bool capability(String name) => switch (name) {
        'dcliBridges' => dcliBridges,
        'agentsApi' => agentsApi,
        'allowSave' => allowSave,
        _ => throw ArgumentError.value(name, 'name', 'not a capability'),
      };

  /// This set narrowed by [narrowing] — the §4.3.2 intersection.
  ///
  /// Every boolean is `this && narrowing`; the timeout is the smaller of the
  /// two; an omitted key leaves this set untouched. There is no other
  /// combinator, and deliberately no inverse: a layer can withhold and can
  /// never grant.
  ScriptPermissions narrowedBy(WebworkScriptPermissionsNarrowing narrowing) {
    final other = narrowing.timeout;
    return ScriptPermissions(
      dcliBridges: dcliBridges && (narrowing.dcliBridges ?? true),
      agentsApi: agentsApi && (narrowing.agentsApi ?? true),
      allowSave: allowSave && (narrowing.allowSave ?? true),
      timeout: other != null && other < timeout ? other : timeout,
    );
  }

  /// Capability names present in this set but absent from [narrowed], i.e.
  /// what the narrowing layer withheld. Ordered, so a message built from it is
  /// stable.
  List<String> withheldIn(ScriptPermissions narrowed) => [
        for (final name in capabilityNames)
          if (capability(name) && !narrowed.capability(name)) name,
        if (narrowed.timeout < timeout) 'timeout',
      ];

  @override
  bool operator ==(Object other) =>
      other is ScriptPermissions &&
      other.dcliBridges == dcliBridges &&
      other.agentsApi == agentsApi &&
      other.allowSave == allowSave &&
      other.timeout == timeout;

  @override
  int get hashCode => Object.hash(dcliBridges, agentsApi, allowSave, timeout);

  @override
  String toString() => 'ScriptPermissions(dcliBridges: $dcliBridges, '
      'agentsApi: $agentsApi, allowSave: $allowSave, '
      'timeout: ${timeout.inMilliseconds}ms)';
}

/// A partially-stated permission set: what one layer says about a profile.
///
/// Named for what it does. Every field is nullable because **omission is the
/// neutral element**, not a default value — a layer that says nothing about a
/// capability leaves the layer beneath it exactly as it was.
class WebworkScriptPermissionsNarrowing {
  /// The YAML key for [timeout]. Spelled with its unit because YAML has no
  /// duration type and a bare `timeout: 30` would be ambiguous.
  static const timeoutKey = 'timeoutMs';

  final bool? dcliBridges;
  final bool? agentsApi;
  final bool? allowSave;
  final Duration? timeout;

  const WebworkScriptPermissionsNarrowing({
    this.dcliBridges,
    this.agentsApi,
    this.allowSave,
    this.timeout,
  });

  /// States nothing — the identity of [ScriptPermissions.narrowedBy].
  static const none = WebworkScriptPermissionsNarrowing();

  bool get isEmpty =>
      dcliBridges == null &&
      agentsApi == null &&
      allowSave == null &&
      timeout == null;

  factory WebworkScriptPermissionsNarrowing.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    bool? boolAt(String key) {
      if (!raw.containsKey(key)) return null;
      final value = raw[key];
      if (value is bool) return value;
      throw WebworkFormatException(
        'scripting permission "$key" must be a boolean, found '
        '${value.runtimeType}',
        location: location,
      );
    }

    Duration? timeoutAt() {
      if (!raw.containsKey(timeoutKey)) return null;
      final value = raw[timeoutKey];
      if (value is int && value > 0) return Duration(milliseconds: value);
      throw WebworkFormatException(
        'scripting permission "$timeoutKey" must be a positive integer number '
        'of milliseconds, found $value',
        location: location,
      );
    }

    const known = {'dcliBridges', 'agentsApi', 'allowSave', timeoutKey};
    for (final key in raw.keys) {
      if (known.contains(key)) continue;
      throw WebworkFormatException(
        'unknown scripting permission key "$key"',
        location: location,
      );
    }

    return WebworkScriptPermissionsNarrowing(
      dcliBridges: boolAt('dcliBridges'),
      agentsApi: boolAt('agentsApi'),
      allowSave: boolAt('allowSave'),
      timeout: timeoutAt(),
    );
  }

  Map<String, Object?> toMap() => {
        if (agentsApi != null) 'agentsApi': agentsApi,
        if (allowSave != null) 'allowSave': allowSave,
        if (dcliBridges != null) 'dcliBridges': dcliBridges,
        if (timeout != null) timeoutKey: timeout!.inMilliseconds,
      };

  @override
  bool operator ==(Object other) =>
      other is WebworkScriptPermissionsNarrowing &&
      other.dcliBridges == dcliBridges &&
      other.agentsApi == agentsApi &&
      other.allowSave == allowSave &&
      other.timeout == timeout;

  @override
  int get hashCode => Object.hash(dcliBridges, agentsApi, allowSave, timeout);
}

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
  static const astCacheCapacityKey = 'astCacheCapacity';

  /// The §6.1 cache size when the group states none.
  ///
  /// 32 programs: a document with a few dozen script sections and lowered
  /// formulas re-runs each without re-parsing, and a parsed unit of a few kB of
  /// source is a few hundred kB of AST at most, so the bound is small next to
  /// the documents themselves.
  static const defaultAstCacheCapacity = 32;

  final Map<ScriptProfile, WebworkScriptPermissionsNarrowing> _byProfile;

  /// How many parsed programs the §6.1 cache may hold, or null when this group
  /// states nothing — [effectiveAstCacheCapacity] resolves that to the default.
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
          capacity, 'capacity', 'must be a positive number of programs');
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
  /// which may narrow permissions but may not carry [astCacheCapacityKey]:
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
      if (entry.key == astCacheCapacityKey) {
        if (documentLayer) {
          throw WebworkFormatException(
            'the document scripting group carries "$astCacheCapacityKey", '
            'which sizes a process-local cache and belongs to the D3 §1.2 '
            'settings group of the machine that runs scripts (D32 §6.1).',
            location: location,
          );
        }
        final value = entry.value;
        if (value is! int || value < 1) {
          throw WebworkFormatException(
            'scripting "$astCacheCapacityKey" must be a positive integer, '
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
          (profile) => other.forProfile(profile) == forProfile(profile));

  @override
  int get hashCode => Object.hashAll([
        astCacheCapacity,
        for (final profile in ScriptProfile.values) forProfile(profile),
      ]);

  /// Parses a `webwork.content` fragment (the D3 §1.2 settings-group value).
  factory ScriptingPermissionSet.decode(String? fragment, {String? location}) {
    if (fragment == null || fragment.trim().isEmpty) return empty;
    final decoded = webworkToPlain(yaml.loadYaml(fragment));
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
        if (astCacheCapacity != null) astCacheCapacityKey: astCacheCapacity,
        for (final profile in ScriptProfile.values)
          if (_byProfile[profile] case final narrowing?
              when narrowing.isEmpty == false)
            profile.name: narrowing.toMap(),
      };

  /// The canonical fragment (§3.4, sorted keys) — byte-identical wherever it is
  /// stored.
  String encode() => isEmpty ? '' : webworkEmitCanonicalFragment(toMap());

  static bool _containsKey(Object? node, String key) {
    if (node is Map) {
      if (node.keys.any((k) => k.toString() == key)) return true;
      return node.values.any((v) => _containsKey(v, key));
    }
    if (node is List) return node.any((v) => _containsKey(v, key));
    return false;
  }
}

/// The two bindings of [ScriptingPermissionSet] to the layers that hold it.
///
/// Both are one line, and that is the point of seam S23: the D3 §1.2
/// `scripting` settings group needed no change to
/// `WebworkKdbxSettingsStore` — it is a caller of the generic
/// `readFragment`/`writeFragment` pair, exactly like `preferences` and
/// `conversion-service`. The document side is likewise a caller of the generic
/// D1 §5.7 preference registry.
extension WebworkDocumentScripting on WebworkDocument {
  /// This document's `preferences.scripting` group, decoded.
  ScriptingPermissionSet get scriptingPermissions =>
      ScriptingPermissionSet.fromMap(
        preferences[WebworkPreferences.scriptingGroup] ?? const {},
        location: 'preferences.${WebworkPreferences.scriptingGroup}',
        documentLayer: true,
      );

  /// Replaces the group through the D2 §2.3 mutation API — the one write path,
  /// so a preference change is a mutation on the change stream and never a
  /// side channel (S8). A [set] that states nothing removes the group.
  ///
  /// A settings-layer cache size on [set] is not written: the document group
  /// may not carry one, and writing it would make the document unreadable.
  void setScriptingPermissions(
    ScriptingPermissionSet set, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    final narrowing = set.withAstCacheCapacity(null);
    updatePreferences(
      WebworkPreferences.scriptingGroup,
      narrowing.isEmpty ? null : narrowing.toMap(),
      origin: origin,
    );
  }
}

/// The outcome of §4.3.2 resolution: what the run may do, and who decided it.
///
/// [documentWithheld] is carried so the §5.4 result panel and the §7.6 run
/// record can say *the document you opened chose this*, which is
/// what makes a run failing for a reason the user chose distinguishable from
/// one failing for a reason they did not.
class WebworkScriptPermissionsResolution {
  final ScriptProfile profile;

  /// Built-in defaults narrowed by the settings group. What this machine's
  /// user is willing to let *any* document do.
  final ScriptPermissions ceiling;

  /// The ceiling narrowed by the document. What the run actually gets.
  final ScriptPermissions resolved;

  /// Capability names the **settings group** withheld from the built-in
  /// defaults.
  final List<String> settingsWithheld;

  /// Capability names the **document** withheld from the ceiling.
  final List<String> documentWithheld;

  const WebworkScriptPermissionsResolution({
    required this.profile,
    required this.ceiling,
    required this.resolved,
    required this.settingsWithheld,
    required this.documentWithheld,
  });

  /// Whether the document narrowed the ceiling at all (§7.6).
  bool get documentNarrowed => documentWithheld.isNotEmpty;

  /// A neutral, one-line account of what the document withheld (§4.3.2).
  String? get documentNarrowingSummary =>
      webworkDocumentNarrowingSummary(profile, documentWithheld);
}

/// The **one** wording of what a document withheld (D32 §4.3.2, D-D32-5).
///
/// A free function rather than a getter on either reader, because there are
/// two: the resolution knows it at resolve time and the [ScriptRunRecord] has
/// to repeat it afterwards, and the §5.4 panel is handed the record rather than
/// the resolution. Two getters would be two sentences, and the framing rule
/// below is exactly the kind that survives in one copy and rots in the second.
///
/// The phrasing is a claim about **which paths were registered**, never about
/// what the script was prevented from doing. That is not delicacy: withholding
/// `dcliBridges` removes an ergonomic path and not a capability — a script
/// under any resolved set still reaches `dart:io`, which the host grants to
/// every interpreter — so "restricted",
/// "contained" or "sandboxed" would describe a mechanism that does not exist.
/// `tool/package_seams.dart` scans every `tom_webwork_*` package for that
/// vocabulary, and this function is the sentence it is guarding.
///
/// Returns null when the document withheld nothing, so a caller renders
/// **nothing** rather than an empty section — "this document withholds
/// nothing" is a sentence no one needs and a panel row no one should see.
String? webworkDocumentNarrowingSummary(
  ScriptProfile profile,
  List<String> withheld,
) =>
    withheld.isEmpty
        ? null
        : 'This document withholds ${withheld.join(', ')} for '
            '${profile.name} scripts.';

/// Resolves the permissions for one run (D32 §4.3.2).
///
/// Two steps, both **narrowing**: built-in defaults ∧ [settings] gives the
/// ceiling; ceiling ∧ [document] gives the result. A layer may withhold a
/// capability and can never grant one, so there is no widening mode, no trust
/// flag and no per-document bypass — not as a default a caller may change, but
/// because no such parameter exists.
///
/// Note that step 1 narrows rather than freely overrides: a settings file that
/// could *raise* the agent profile would re-enable the agents API bridge for
/// agent runs and defeat the §4.3.1 agent → script → agent recursion guard,
/// which is a structural invariant and not a user preference.
WebworkScriptPermissionsResolution webworkResolveScriptPermissions({
  required ScriptProfile profile,
  ScriptingPermissionSet settings = ScriptingPermissionSet.empty,
  ScriptingPermissionSet document = ScriptingPermissionSet.empty,
}) {
  final defaults = ScriptPermissions.defaultsFor(profile);
  final ceiling = defaults.narrowedBy(settings.forProfile(profile));
  final resolved = ceiling.narrowedBy(document.forProfile(profile));
  return WebworkScriptPermissionsResolution(
    profile: profile,
    ceiling: ceiling,
    resolved: resolved,
    settingsWithheld: defaults.withheldIn(ceiling),
    documentWithheld: ceiling.withheldIn(resolved),
  );
}
