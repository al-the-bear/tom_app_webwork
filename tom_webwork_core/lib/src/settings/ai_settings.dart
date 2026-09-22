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

  const WebworkAiSettings({this.hostedWorkspace});

  /// Nothing pinned.
  static const defaults = WebworkAiSettings();

  WebworkAiSettings copyWith({Object? hostedWorkspace = _unset}) =>
      WebworkAiSettings(
        hostedWorkspace: identical(hostedWorkspace, _unset)
            ? this.hostedWorkspace
            // Sentinel rather than `??`, because null is a MEANINGFUL value
            // here: "unpin" and "leave it alone" are different requests and a
            // nullable parameter cannot tell them apart.
            : hostedWorkspace as String?,
      );

  static const _unset = Object();

  static const _keyHostedWorkspace = 'hostedWorkspace';
  static const _knownKeys = {_keyHostedWorkspace};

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

    return WebworkAiSettings(hostedWorkspace: hosted);
  }

  Map<String, Object?> toMap() => {
        if (hostedWorkspace != null) _keyHostedWorkspace: hostedWorkspace,
      };

  String encode() {
    final map = toMap();
    return map.isEmpty ? '' : emitCanonicalFragment(map);
  }

  @override
  String toString() => 'WebworkAiSettings(hostedWorkspace: '
      '${hostedWorkspace ?? '<whichever answers>'})';

  @override
  bool operator ==(Object other) =>
      other is WebworkAiSettings && other.hostedWorkspace == hostedWorkspace;

  @override
  int get hashCode => hostedWorkspace.hashCode;
}
