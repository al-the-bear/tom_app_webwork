/// The D3 §1.2 `ai` settings group: which AI backend a machine should use.
///
/// A **consumer** of `WebworkKdbxSettingsStore`, not an extension of it (seam
/// S23) — plain Dart with no `kdbx` import, so a plaintext-only build reads the
/// same settings from the same fragment without linking the KDBX seam.
///
/// Wave 1 carries exactly one key, and the group exists because that key cannot
/// be a free-text field. `hostedWorkspace` pins which VS Code window's CLI
/// server the hosted transport talks to, and the value it needs is **not
/// guessable**: a window reports the basename of its open `.code-workspace`
/// file without the extension, falling back to the workspace's reported name
/// and then to the root folder's basename. This very workspace sits in a folder
/// called `tom_agent_container` and answers `webwork`. A user typing what they
/// see would miss, and the miss reports as `unreachable` — which reads as "the
/// editor is not running" rather than "that is not what your window is called".
///
/// So the setting is chosen from what is currently answering, never typed. The
/// rest of D13 §9 (`enabled`, `semanticSearch`, a configurable provider) joins
/// this fragment as additive keys when the features that own them arrive.
library;

import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../model/preferences.dart';
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';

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

  /// This document carries the §4.2 opt-out.
  offByDocument;

  bool get isOn => this == WebworkAiSwitch.on;

  /// One sentence for the user, or null when nothing is off.
  String? get reason => switch (this) {
        WebworkAiSwitch.on => null,
        WebworkAiSwitch.offBySettings =>
          'AI is switched off in settings.',
        WebworkAiSwitch.offByDocument =>
          'This document has AI switched off.',
      };
}

/// The D13 §4.2 effective state: the AND of the global switch and the
/// document's own.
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
WebworkAiSwitch webworkAiSwitchFor({
  required WebworkAiSettings settings,
  WebworkPreferences? preferences,
}) {
  if (!settings.enabled) return WebworkAiSwitch.offBySettings;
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

  const WebworkAiSettings({this.hostedWorkspace, this.enabled = true});

  /// Nothing pinned.
  static const defaults = WebworkAiSettings();

  WebworkAiSettings copyWith({
    Object? hostedWorkspace = _unset,
    bool? enabled,
  }) =>
      WebworkAiSettings(
        hostedWorkspace: identical(hostedWorkspace, _unset)
            ? this.hostedWorkspace
            // Sentinel rather than `??`, because null is a MEANINGFUL value
            // here: "unpin" and "leave it alone" are different requests and a
            // nullable parameter cannot tell them apart.
            : hostedWorkspace as String?,
        enabled: enabled ?? this.enabled,
      );

  static const _unset = Object();

  static const _keyHostedWorkspace = 'hostedWorkspace';
  static const _keyEnabled = 'enabled';
  static const _knownKeys = {_keyHostedWorkspace, _keyEnabled};

  /// Parses a `webwork.content` fragment. A null or blank fragment is
  /// [defaults] — "the group states nothing" and "the group states the
  /// defaults" are the same situation and must not diverge.
  factory WebworkAiSettings.decode(String? fragment, {String? location}) {
    if (fragment == null || fragment.trim().isEmpty) return defaults;
    final decoded = toPlain(yaml.loadYaml(fragment));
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

    return WebworkAiSettings(hostedWorkspace: hosted, enabled: enabled);
  }

  // Only the non-default is written. An empty fragment and a fragment stating
  // the defaults must decode alike, so emitting `enabled: true` would put a key
  // in the file whose only job is to say nothing.
  Map<String, Object?> toMap() => {
        if (hostedWorkspace != null) _keyHostedWorkspace: hostedWorkspace,
        if (!enabled) _keyEnabled: false,
      };

  String encode() {
    final map = toMap();
    return map.isEmpty ? '' : emitCanonicalFragment(map);
  }

  @override
  String toString() => 'WebworkAiSettings(enabled: $enabled, hostedWorkspace: '
      '${hostedWorkspace ?? '<whichever answers>'})';

  @override
  bool operator ==(Object other) =>
      other is WebworkAiSettings &&
      other.hostedWorkspace == hostedWorkspace &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(hostedWorkspace, enabled);
}
