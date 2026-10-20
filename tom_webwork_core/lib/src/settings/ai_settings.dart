/// The D3 §1.2 `ai` settings group: which AI backend a machine should use.
///
/// A **consumer** of `WebworkKdbxSettingsStore`, not an extension of it (seam
/// S23) — plain Dart with no `kdbx` import, so a plaintext-only build reads the
/// same settings from the same fragment without linking the KDBX seam.
///
/// The group exists because its first key cannot be a free-text field. `hostedWorkspace` pins which VS Code window's CLI
/// server the hosted transport talks to, and the value it needs is **not
/// guessable**: a window reports the basename of its open `.code-workspace`
/// file without the extension, falling back to the workspace's reported name
/// and then to the root folder's basename. This very workspace sits in a folder
/// called `tom_agent_container` and answers `webwork`. A user typing what they
/// see would miss, and the miss reports as `unreachable` — which reads as "the
/// editor is not running" rather than "that is not what your window is called".
///
/// So the setting is chosen from what is currently answering, never typed.
/// Beside it are the D13 §9 master switch (`enabled`), the per-location rules
/// (`folderEnabled`), the §6 switch (`semanticSearch`) and the Node.js path
/// the standalone transport runs on (`nodePath`, absent for "discover it" —
/// see `webworkDiscoverNode`). A configurable provider (`ai.provider`) is not
/// a key: wave 1 configures none.
library;

import 'package:tom_basics/utilities.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../model/preferences.dart';
import '../yaml/section_codec.dart';
import 'agent_tool_settings.dart';

/// One VS Code CLI server that answered a discovery scan.
///
/// Carries the port as well as the identity because the identity is **not
/// unique**: two windows with the same workspace open answer identically
/// (D13 §2.3), and a picker that showed only the name would offer two rows a
/// user cannot tell apart. The port is not stored — it is reassigned on every
/// restart — so it is shown and discarded.
class WebworkAiWorkspaceCandidate {
  /// What the window reports as its workspace identity.
  final String identity;

  /// The loopback port it answered on, for this scan only.
  final int port;

  const WebworkAiWorkspaceCandidate({
    required this.identity,
    required this.port,
  });

  @override
  String toString() => 'WebworkAiWorkspaceCandidate($identity on $port)';

  @override
  bool operator ==(Object other) =>
      other is WebworkAiWorkspaceCandidate &&
      other.identity == identity &&
      other.port == port;

  @override
  int get hashCode => Object.hash(identity, port);
}

/// Why AI is switched off, or that it is not — the D13 §4.2 AND, resolved.
///
/// An enum rather than a bare bool because the §8 surface has to *say* why an
/// affordance is greyed out (D13 §8), and "the user switched it off here"
/// and "this document opted out" send a reader to two different places. The
/// boolean alone would make both of them "AI is unavailable".
enum WebworkAiSwitch {
  /// Nothing has switched it off. Whether a backend answers is a separate
  /// question, and [WebworkAiProvider.isAvailable] is the one that asks it.
  on,

  /// The D13 §9 global master switch is off.
  offBySettings,

  /// The D35 §10 `agentTools.enabled` switch is off — asked only about the
  /// agent surface, which conjoins it to the D13 §4.2 AND.
  offByAgentTools,

  /// A D13 §9 `ai.folderEnabled` rule covering the document's folder is off.
  offByFolder,

  /// This document carries the §4.2 opt-out.
  offByDocument;

  bool get isOn => this == WebworkAiSwitch.on;

  /// One sentence for the user, or null when nothing is off.
  String? get reason => switch (this) {
    WebworkAiSwitch.on => null,
    WebworkAiSwitch.offBySettings => 'AI is switched off in settings.',
    WebworkAiSwitch.offByAgentTools =>
      'Agent tools are switched off in settings.',
    WebworkAiSwitch.offByFolder =>
      'AI is switched off for this folder in settings.',
    WebworkAiSwitch.offByDocument => 'This document has AI switched off.',
  };
}

/// The D13 §4.2 effective state: the AND of the global switch, the folder
/// rule covering the document's folder, and the document's own.
///
/// **Ordered, and the order is the answer a user needs.** Both layers can be
/// off at once; reporting the settings layer first is right because it is the
/// one the user can change from the settings panel, and because a document
/// opt-out on top of a global one is not the thing standing in their way.
///
/// A null [preferences] is a document that has not been loaded, not a document
/// that opted out — callers asking about the app rather than about a document
/// pass null and get the global answer.
///
/// Widening is impossible by construction rather than by a check: `false` from
/// either layer wins, so a document stating `enabled: true` against a settings
/// layer stating `false` still resolves off. That is the whole of the
/// narrowing-only rule D32 §4.3.2 spells out for scripting, and it needs no
/// algebra of its own for a single boolean.
///
/// Three layers — global, folder, document — reported in that order, which is
/// the order of how far a user has to reach to change them: the settings
/// panel's switch, then its per-folder rule, then the document itself. A null
/// [folder] is the app-wide question, as a null [preferences] is.
///
/// The folder layer keeps the whole resolution narrowing-only: a folder rule
/// that says `true` does not switch AI on, it only declines to switch it off,
/// so a document from anyone's repository still meets the global switch and
/// its own opt-out whatever the folder rules say.
///
/// **The agent surface conjoins one more layer** (D35 §10): pass [agentTools]
/// and its `enabled` switch is ANDed in, reported straight after the global
/// switch because it sits beside it in the settings panel. Extended by
/// conjunction, never by exception: it can only switch the agent surface off.
WebworkAiSwitch webworkAiSwitchFor({
  required WebworkAiSettings settings,
  String? folder,
  WebworkPreferences? preferences,
  WebworkAgentToolSettings? agentTools,
}) {
  if (!settings.enabled) return WebworkAiSwitch.offBySettings;
  if (agentTools != null && !agentTools.enabled) {
    return WebworkAiSwitch.offByAgentTools;
  }
  if (folder != null && !settings.enabledForFolder(folder)) {
    return WebworkAiSwitch.offByFolder;
  }
  if (preferences != null && !preferences.aiEnabled) {
    return WebworkAiSwitch.offByDocument;
  }
  return WebworkAiSwitch.on;
}

/// The D3 §1.2 `ai` group.
class WebworkAiSettings {
  /// The group name in the settings container.
  static const groupName = 'ai';

  /// The workspace identity the hosted transport should pin to, or null for
  /// "whichever answers".
  ///
  /// **Null is the right default and not an absence of one.** On a
  /// single-window machine there is nothing to choose, and the transport's
  /// documented unpinned rule — the lowest responding server — is the honest
  /// answer there. A pin is what a user with several windows open adds.
  final String? hostedWorkspace;

  /// The D13 §9 global master switch.
  ///
  /// **Default true**, and that is an amendment to §9's letter rather than a
  /// deviation from it. §9 says "default off until a provider is configured",
  /// which describes the `ai.provider` row's world — an endpoint URL and a
  /// token a user types. Wave 1 configures no provider: both transports are
  /// *discovered*, so "until a provider is configured" has no trigger and a
  /// false default would mean off for ever, in a build where the §8 gate
  /// already reports unreachability on its own.
  ///
  /// What the switch is for is the decision the gate cannot make: a user who
  /// has a working transport and still does not want AI. Nothing is sent
  /// without an explicit §5 gesture, so defaulting it on does not send anything
  /// a user did not ask for.
  final bool enabled;

  /// D13 §9 `ai.folderEnabled`: per storage location, whether AI is allowed
  /// for documents in folders that location covers (woneprpd109).
  ///
  /// Keyed and resolved exactly as the `collaboration` group is — longest
  /// location on a path boundary wins ([tomLongestLocationPrefix]) — so a
  /// rule on a repository covers every folder in it and a rule on a
  /// sub-folder overrides it. That reuse was the user's decision: consent and
  /// storage are different subjects, but "a setting about a place" is one
  /// shape, and two rules for which place a setting reaches would be two
  /// things for a user to learn. A folder no location covers is allowed.
  final Map<String, bool> folderEnabled;

  /// D13 §9 `ai.semanticSearch`: whether the §6 embedding augmentation runs
  /// at all, independently of the master switch — embedding a large folder
  /// can be costly.
  ///
  /// **Default false, and inert in wave 1.** The only wave-1 provider reports
  /// `canEmbed = false`, so §6 is dormant and there is nothing for the switch
  /// to enable. It is part of the group now so the first provider that can
  /// embed needs no settings migration; the shell ANDs it with the provider's
  /// `canEmbed`, which keeps the affordance absent until both say yes.
  final bool semanticSearch;

  /// D13 §9 `ai.nodePath`: the Node.js executable the standalone transport
  /// runs the AI server on, or null for "discover one".
  ///
  /// **Null is the ordinary value.** Discovery (`webworkDiscoverNode`) looks
  /// on `PATH`, under nvm, in Homebrew and in `/usr/local`, and takes the
  /// first Node at or above the floor — which finds the right one on every
  /// machine where the user did nothing special. The setting is for the
  /// machine where discovery picks wrongly or finds nothing: it replaces the
  /// search outright, so a path that turns out to be an old Node is reported
  /// as such rather than quietly passed over for a discovered one. A typed
  /// path, unlike the workspace pin, is something a user can know.
  final String? nodePath;

  const WebworkAiSettings({
    this.hostedWorkspace,
    this.enabled = true,
    this.folderEnabled = const {},
    this.semanticSearch = false,
    this.nodePath,
  });

  /// The folder layer's answer for [folder]: allowed unless the longest
  /// covering rule says otherwise.
  bool enabledForFolder(String folder) =>
      tomLongestLocationPrefix(folderEnabled, folder) ?? true;

  /// This settings object with [location]'s folder rule replaced; null
  /// removes it, so "no rule" has one stored representation.
  WebworkAiSettings withFolderEnabled(String location, bool? allowed) {
    final next = Map<String, bool>.from(folderEnabled);
    if (allowed == null) {
      next.remove(location);
    } else {
      next[location] = allowed;
    }
    return WebworkAiSettings(
      hostedWorkspace: hostedWorkspace,
      enabled: enabled,
      folderEnabled: Map.unmodifiable(next),
      semanticSearch: semanticSearch,
      nodePath: nodePath,
    );
  }

  /// Nothing pinned.
  static const defaults = WebworkAiSettings();

  WebworkAiSettings copyWith({
    Object? hostedWorkspace = _unset,
    bool? enabled,
    Map<String, bool>? folderEnabled,
    bool? semanticSearch,
    Object? nodePath = _unset,
  }) => WebworkAiSettings(
    hostedWorkspace: identical(hostedWorkspace, _unset)
        ? this.hostedWorkspace
        // Sentinel rather than `??`, because null is a MEANINGFUL value
        // here: "unpin" and "leave it alone" are different requests and a
        // nullable parameter cannot tell them apart.
        : hostedWorkspace as String?,
    enabled: enabled ?? this.enabled,
    folderEnabled: folderEnabled ?? this.folderEnabled,
    semanticSearch: semanticSearch ?? this.semanticSearch,
    // The same sentinel, for the same reason: "discover again" is a request.
    nodePath: identical(nodePath, _unset) ? this.nodePath : nodePath as String?,
  );

  static const _unset = Object();

  static const _keyHostedWorkspace = 'hostedWorkspace';
  static const _keyEnabled = 'enabled';
  static const _keyFolderEnabled = 'folderEnabled';
  static const _keySemanticSearch = 'semanticSearch';
  static const _keyNodePath = 'nodePath';
  static const _knownKeys = {
    _keyHostedWorkspace,
    _keyEnabled,
    _keyFolderEnabled,
    _keySemanticSearch,
    _keyNodePath,
  };

  /// Parses a `webwork.content` fragment. A null or blank fragment is
  /// [defaults] — "the group states nothing" and "the group states the
  /// defaults" are the same situation and must not diverge.
  factory WebworkAiSettings.decode(String? fragment, {String? location}) {
    if (fragment == null || fragment.trim().isEmpty) return defaults;
    final decoded = webworkToPlain(yaml.loadYaml(fragment));
    if (decoded == null) return defaults;
    if (decoded is! Map) {
      throw WebworkFormatException(
        'the ai settings fragment must be a mapping, found '
        '${decoded.runtimeType}',
        location: location,
      );
    }
    return WebworkAiSettings.fromMap(
      decoded.cast<String, Object?>(),
      location: location,
    );
  }

  factory WebworkAiSettings.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    for (final key in raw.keys) {
      if (_knownKeys.contains(key)) continue;
      throw WebworkFormatException(
        'unknown ai setting "$key"',
        location: location,
      );
    }

    String? hosted;
    if (raw.containsKey(_keyHostedWorkspace)) {
      final value = raw[_keyHostedWorkspace];
      if (value != null && value is! String) {
        throw WebworkFormatException(
          'ai setting "$_keyHostedWorkspace" must be a string, found '
          '${value.runtimeType}',
          location: location,
        );
      }
      // Blank is unpinned, not a workspace called "". A field cleared in the
      // UI and a field never set must resolve to the same transport behaviour.
      final text = (value as String?)?.trim();
      hosted = (text == null || text.isEmpty) ? null : text;
    }

    var enabled = true;
    if (raw.containsKey(_keyEnabled)) {
      final value = raw[_keyEnabled];
      if (value is! bool) {
        throw WebworkFormatException(
          'ai setting "$_keyEnabled" must be a boolean, found '
          '${value.runtimeType}',
          location: location,
        );
      }
      enabled = value;
    }

    var folders = const <String, bool>{};
    if (raw.containsKey(_keyFolderEnabled)) {
      final value = raw[_keyFolderEnabled];
      if (value is! Map) {
        throw WebworkFormatException(
          'ai setting "$_keyFolderEnabled" must be a mapping from location to '
          'boolean, found ${value.runtimeType}',
          location: location,
        );
      }
      final parsed = <String, bool>{};
      for (final entry in value.entries) {
        final key = entry.key;
        final allowed = entry.value;
        if (key is! String || key.trim().isEmpty || allowed is! bool) {
          throw WebworkFormatException(
            'ai setting "$_keyFolderEnabled" maps a non-empty location to a '
            'boolean; found $key: $allowed',
            location: location,
          );
        }
        parsed[key] = allowed;
      }
      folders = Map.unmodifiable(parsed);
    }

    var semantic = false;
    if (raw.containsKey(_keySemanticSearch)) {
      final value = raw[_keySemanticSearch];
      if (value is! bool) {
        throw WebworkFormatException(
          'ai setting "$_keySemanticSearch" must be a boolean, found '
          '${value.runtimeType}',
          location: location,
        );
      }
      semantic = value;
    }

    String? nodePath;
    if (raw.containsKey(_keyNodePath)) {
      final value = raw[_keyNodePath];
      if (value != null && value is! String) {
        throw WebworkFormatException(
          'ai setting "$_keyNodePath" must be a string, found '
          '${value.runtimeType}',
          location: location,
        );
      }
      // Blank is "discover", not an executable called "". A field cleared in
      // the UI and a field never set must resolve to the same search.
      final text = (value as String?)?.trim();
      nodePath = (text == null || text.isEmpty) ? null : text;
    }

    return WebworkAiSettings(
      hostedWorkspace: hosted,
      enabled: enabled,
      folderEnabled: folders,
      semanticSearch: semantic,
      nodePath: nodePath,
    );
  }

  // Only the non-default is written. An empty fragment and a fragment stating
  // the defaults must decode alike, so emitting `enabled: true` would put a key
  // in the file whose only job is to say nothing.
  Map<String, Object?> toMap() => {
    if (hostedWorkspace != null) _keyHostedWorkspace: hostedWorkspace,
    if (!enabled) _keyEnabled: false,
    if (folderEnabled.isNotEmpty)
      _keyFolderEnabled: {
        for (final key in folderEnabled.keys.toList()..sort())
          key: folderEnabled[key],
      },
    if (semanticSearch) _keySemanticSearch: true,
    if (nodePath != null) _keyNodePath: nodePath,
  };

  String encode() {
    final map = toMap();
    return map.isEmpty ? '' : tomEmitCanonicalFragment(map);
  }

  @override
  String toString() =>
      'WebworkAiSettings(enabled: $enabled, hostedWorkspace: '
      '${hostedWorkspace ?? '<whichever answers>'}, folderEnabled: '
      '$folderEnabled, semanticSearch: $semanticSearch, nodePath: '
      '${nodePath ?? '<discovered>'})';

  @override
  bool operator ==(Object other) =>
      other is WebworkAiSettings &&
      other.hostedWorkspace == hostedWorkspace &&
      other.enabled == enabled &&
      other.semanticSearch == semanticSearch &&
      other.nodePath == nodePath &&
      _sameRules(other.folderEnabled, folderEnabled);

  static bool _sameRules(Map<String, bool> a, Map<String, bool> b) =>
      a.length == b.length &&
      a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);

  @override
  int get hashCode => Object.hash(
    hostedWorkspace,
    enabled,
    semanticSearch,
    nodePath,
    Object.hashAllUnordered(
      folderEnabled.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}
