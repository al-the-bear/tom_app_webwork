/// The D3 §1.2 `collaboration` settings group: which **backend** a folder's
/// annotations use (D11 §5), and which container **form** its collaboration file
/// takes when one is first created (D11 §4.2).
///
/// A **consumer** of `WebworkKdbxSettingsStore`, not an extension of it (seam
/// S23) — and, like `WebworkSyncSettings`, plain Dart with no `kdbx` import, so
/// a plaintext-only build reads the same settings from the same fragment.
///
/// The two maps answer different questions and neither implies the other: a
/// GitHub-hosted folder pinned to the sidecar backend still has to choose
/// between a plaintext and an encrypted sidecar, and a folder on the issues
/// backend has no sidecar to have a form.
///
/// The group holds only *preferences*. Everything else about a folder's
/// collaboration file — which form it *has*, whether both exist — is discovered
/// from the folder itself (`collaboration_container.dart`), because a setting
/// that claims to know what is on disk is a setting that goes stale.
library;

import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';
import 'backend_selection.dart';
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

  /// Preferred annotation backend per **storage location**, keyed exactly as
  /// [forms] is.
  ///
  /// This is the setting `resolveAnnotationBackend`'s `configured` argument
  /// reads. Without it the selection function could only ever return a scope's
  /// default, which would make D11 §5's central promise — that a folder pinned
  /// to a backend is *never* silently served by the other — unstatable rather
  /// than merely unenforced.
  final Map<String, WebworkAnnotationBackend> backends;

  const WebworkCollaborationSettings._({
    required this.forms,
    required this.backends,
  });

  factory WebworkCollaborationSettings({
    Map<String, WebworkCollaborationForm> forms = const {},
    Map<String, WebworkAnnotationBackend> backends = const {},
  }) =>
      WebworkCollaborationSettings._(
        forms: Map.unmodifiable(forms),
        backends: Map.unmodifiable(backends),
      );

  /// What a workspace with no settings container does: state nothing, and let
  /// §4.2's "KDBX when the folder holds a KDBX document" default decide.
  static final defaults = WebworkCollaborationSettings();

  /// The configured form for [folder], or null when no location covers it.
  ///
  /// Longest-prefix wins, so a setting on a sub-location overrides the one on
  /// the repository that contains it — the ordinary reading of a nested
  /// setting, and the only one under which adding a narrower rule is an
  /// additive act.
  WebworkCollaborationForm? formFor(String folder) =>
      _longestPrefix(forms, folder);

  /// The configured backend for [folder] — [formFor]'s rule, same map shape.
  WebworkAnnotationBackend? backendFor(String folder) =>
      _longestPrefix(backends, folder);

  static T? _longestPrefix<T>(Map<String, T> map, String folder) {
    String? best;
    for (final location in map.keys) {
      if (!folder.startsWith(location)) continue;
      if (best == null || location.length > best.length) best = location;
    }
    return best == null ? null : map[best];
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
    return WebworkCollaborationSettings(forms: next, backends: backends);
  }

  /// [withForm] for the backend map. A null [backend] removes the entry.
  WebworkCollaborationSettings withBackend(
    String location,
    WebworkAnnotationBackend? backend,
  ) {
    final next = Map<String, WebworkAnnotationBackend>.from(backends);
    if (backend == null) {
      next.remove(location);
    } else {
      next[location] = backend;
    }
    return WebworkCollaborationSettings(forms: forms, backends: next);
  }

  // ── Codec ───────────────────────────────────────────────────────────────

  static const _keyForm = 'form';
  static const _keyBackend = 'backend';
  static const _knownKeys = {_keyForm, _keyBackend};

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

    return WebworkCollaborationSettings(
      forms: _parseLocationMap(
        raw,
        _keyForm,
        'container form',
        _parseForm,
        location: location,
      ),
      backends: _parseLocationMap(
        raw,
        _keyBackend,
        'annotation backend',
        _parseBackend,
        location: location,
      ),
    );
  }

  /// Decodes one `location -> name` sub-mapping.
  ///
  /// Shared by both settings because they are the same shape down to the error
  /// wording; only the value vocabulary differs, which is what [parse] supplies.
  static Map<String, T> _parseLocationMap<T>(
    Map<String, Object?> raw,
    String key,
    String what,
    T Function(String name, {String? location}) parse, {
    String? location,
  }) {
    final result = <String, T>{};
    if (!raw.containsKey(key)) return result;
    final value = raw[key];
    if (value is! Map) {
      throw WebworkFormatException(
        'collaboration setting "$key" must be a mapping of storage location '
        'to $what, found ${value.runtimeType}',
        location: location,
      );
    }
    for (final entry in value.entries) {
      final name = entry.value;
      if (name is! String) {
        throw WebworkFormatException(
          'collaboration $what for "${entry.key}" must be a string, found '
          '${name.runtimeType}',
          location: location,
        );
      }
      result[entry.key.toString()] = parse(name, location: location);
    }
    return result;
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

  static WebworkAnnotationBackend _parseBackend(
    String name, {
    String? location,
  }) {
    for (final value in WebworkAnnotationBackend.values) {
      if (value.wire == name) return value;
    }
    // Deliberately not a default: D11 §5 forbids resolving an unrecognised
    // preference to the other backend, and a settings file from a newer build
    // is exactly the case where that would put annotations in the wrong place.
    throw WebworkFormatException(
      'unknown annotation backend "$name" — expected one of '
      '${WebworkAnnotationBackend.values.map((v) => v.wire).join(', ')}',
      location: location,
    );
  }

  Map<String, Object?> toMap() => {
        if (backends.isNotEmpty)
          _keyBackend: {
            for (final key in backends.keys.toList()..sort())
              key: backends[key]!.wire,
          },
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
  String toString() => 'WebworkCollaborationSettings(forms: ${forms.length}, '
      'backends: ${backends.length})';
}
