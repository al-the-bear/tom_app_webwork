/// The D3 §1.2 `collaboration` settings group: which container form a folder's
/// collaboration file takes when one is first created (D11 §4.2).
///
/// A **consumer** of `WebworkKdbxSettingsStore`, not an extension of it (seam
/// S23) — and, like `WebworkSyncSettings`, plain Dart with no `kdbx` import, so
/// a plaintext-only build reads the same setting from the same fragment.
///
/// The group holds only the creation preference. Everything else about a
/// folder's collaboration file — which form it *has*, whether both exist — is
/// discovered from the folder itself (`collaboration_container.dart`), because
/// a setting that claims to know what is on disk is a setting that goes stale.
library;

import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';
import 'collaboration_container.dart';

/// The `collaboration` group's decoded payload.
class WebworkCollaborationSettings {
  /// The D3 §1.2 group name.
  static const groupName = 'collaboration';

  /// Preferred form per **storage location** (D3 §2.2 locator prefix).
  ///
  /// Keyed by location rather than by folder because D11 §4.2 records the
  /// preference "per storage location": a user who keeps one repository
  /// encrypted and another in plaintext states that once, not once per folder.
  final Map<String, WebworkCollaborationForm> forms;

  const WebworkCollaborationSettings._({required this.forms});

  factory WebworkCollaborationSettings({
    Map<String, WebworkCollaborationForm> forms = const {},
  }) =>
      WebworkCollaborationSettings._(forms: Map.unmodifiable(forms));

  /// What a workspace with no settings container does: state nothing, and let
  /// §4.2's "KDBX when the folder holds a KDBX document" default decide.
  static final defaults = WebworkCollaborationSettings();

  /// The configured form for [folder], or null when no location covers it.
  ///
  /// Longest-prefix wins, so a setting on a sub-location overrides the one on
  /// the repository that contains it — the ordinary reading of a nested
  /// setting, and the only one under which adding a narrower rule is an
  /// additive act.
  WebworkCollaborationForm? formFor(String folder) {
    String? best;
    for (final location in forms.keys) {
      if (!folder.startsWith(location)) continue;
      if (best == null || location.length > best.length) best = location;
    }
    return best == null ? null : forms[best];
  }

  /// This settings object with [location]'s preference replaced. A null [form]
  /// removes the entry, so "no preference" has one stored representation.
  WebworkCollaborationSettings withForm(
    String location,
    WebworkCollaborationForm? form,
  ) {
    final next = Map<String, WebworkCollaborationForm>.from(forms);
    if (form == null) {
      next.remove(location);
    } else {
      next[location] = form;
    }
    return WebworkCollaborationSettings(forms: next);
  }

  // ── Codec ───────────────────────────────────────────────────────────────

  static const _keyForm = 'form';
  static const _knownKeys = {_keyForm};

  /// Parses a `webwork.content` fragment. A null or blank fragment is
  /// [defaults].
  factory WebworkCollaborationSettings.decode(
    String? fragment, {
    String? location,
  }) {
    if (fragment == null || fragment.trim().isEmpty) return defaults;
    final decoded = toPlain(yaml.loadYaml(fragment));
    if (decoded == null) return defaults;
    if (decoded is! Map) {
      throw WebworkFormatException(
        'the collaboration settings fragment must be a mapping, found '
        '${decoded.runtimeType}',
        location: location,
      );
    }
    return WebworkCollaborationSettings.fromMap(
      decoded.cast<String, Object?>(),
      location: location,
    );
  }

  factory WebworkCollaborationSettings.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    for (final key in raw.keys) {
      if (_knownKeys.contains(key)) continue;
      throw WebworkFormatException(
        'unknown collaboration setting "$key"',
        location: location,
      );
    }

    final forms = <String, WebworkCollaborationForm>{};
    if (raw.containsKey(_keyForm)) {
      final value = raw[_keyForm];
      if (value is! Map) {
        throw WebworkFormatException(
          'collaboration setting "$_keyForm" must be a mapping of storage '
          'location to container form, found ${value.runtimeType}',
          location: location,
        );
      }
      for (final entry in value.entries) {
        final name = entry.value;
        if (name is! String) {
          throw WebworkFormatException(
            'collaboration form for "${entry.key}" must be a string, found '
            '${name.runtimeType}',
            location: location,
          );
        }
        forms[entry.key.toString()] = _parseForm(name, location: location);
      }
    }

    return WebworkCollaborationSettings(forms: forms);
  }

  static WebworkCollaborationForm _parseForm(String name, {String? location}) {
    for (final value in WebworkCollaborationForm.values) {
      if (value.name == name) return value;
    }
    throw WebworkFormatException(
      'unknown collaboration form "$name" — expected one of '
      '${WebworkCollaborationForm.values.map((v) => v.name).join(', ')}',
      location: location,
    );
  }

  Map<String, Object?> toMap() => {
        if (forms.isNotEmpty)
          _keyForm: {
            for (final key in forms.keys.toList()..sort()) key: forms[key]!.name,
          },
      };

  /// The canonical fragment (§3.4, sorted keys). All-defaults encodes to the
  /// empty string, which the store writes as "no entry".
  String encode() {
    final map = toMap();
    return map.isEmpty ? '' : emitCanonicalFragment(map);
  }

  @override
  String toString() =>
      'WebworkCollaborationSettings(forms: ${forms.length})';
}
