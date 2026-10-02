/// The D3 §1.2 roaming `preferences` group: the user's choices that should
/// follow them between devices.
///
/// **"Roaming" is the whole distinction.** D3 §1.1 gives the application two
/// settings scopes, and the split between them is not importance but
/// *portability*: a pane width or a window position describes the machine and
/// belongs in `device.webwork.yaml`; a theme choice and a default category set
/// describe the person and belong in the synced container. This group is the
/// second kind. Anything that would be wrong on the user's other machine does
/// not go here.
///
/// It is a one-entry fragment group, so it is a caller of the store's generic
/// `readFragment`/`writeFragment` pair exactly like `sync`, `collaboration` and
/// `scripting` — no store edit, seam S23.
library;

import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';

/// Which theme the shell renders in.
///
/// [system] is the default and is a real value rather than the absence of one:
/// "follow the platform" is a choice a user can make deliberately, and a build
/// that modelled it as null could not tell it from "never asked".
enum WebworkThemeMode {
  system,
  light,
  dark;

  static WebworkThemeMode parse(String name, {String? location}) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    throw WebworkFormatException(
      'unknown theme mode "$name" — expected one of '
      '${values.map((v) => v.name).join(', ')}',
      location: location,
    );
  }
}

/// The `preferences` group's decoded payload.
class WebworkRoamingPreferences {
  /// The D3 §1.2 group name. Named here rather than in the store (seam S23).
  static const groupName = 'preferences';

  final WebworkThemeMode themeMode;

  /// Categories applied to a newly created document's root (D1 §5.1).
  ///
  /// Held as given, but treated everywhere as a **set**: the order the user
  /// happened to type them in is not information, so [canonicalCategories]
  /// sorts and de-duplicates, and that is the form [toMap], [encode] and
  /// equality all use. Two devices that added the same two categories in
  /// opposite orders therefore produce the same fragment and never present a
  /// merge conflict over nothing.
  ///
  /// The canonicalization is on the way *out* rather than in the constructor
  /// only because the constructor is `const` — which it is so that a compile-time
  /// default set can be stated as one.
  final List<String> defaultCategories;

  const WebworkRoamingPreferences({
    this.themeMode = WebworkThemeMode.system,
    this.defaultCategories = const [],
  });

  /// What a workspace with no settings container does.
  static const defaults = WebworkRoamingPreferences();

  /// [defaultCategories] as the set it means: sorted, de-duplicated, blanks
  /// dropped.
  List<String> get canonicalCategories {
    final unique = {
      for (final category in defaultCategories)
        if (category.trim().isNotEmpty) category,
    }.toList()
      ..sort();
    return List.unmodifiable(unique);
  }

  WebworkRoamingPreferences copyWith({
    WebworkThemeMode? themeMode,
    List<String>? defaultCategories,
  }) =>
      WebworkRoamingPreferences(
        themeMode: themeMode ?? this.themeMode,
        defaultCategories: defaultCategories ?? this.defaultCategories,
      );

  // ── Codec ───────────────────────────────────────────────────────────────

  static const _keyThemeMode = 'themeMode';
  static const _keyDefaultCategories = 'defaultCategories';

  static const _knownKeys = {_keyThemeMode, _keyDefaultCategories};

  /// Parses a `webwork.content` fragment. A null or blank fragment is
  /// [defaults] — "the group states nothing" and "the group states the
  /// defaults" are the same situation and must not diverge.
  factory WebworkRoamingPreferences.decode(
    String? fragment, {
    String? location,
  }) {
    if (fragment == null || fragment.trim().isEmpty) return defaults;
    final decoded = webworkToPlain(yaml.loadYaml(fragment));
    if (decoded == null) return defaults;
    if (decoded is! Map) {
      throw WebworkFormatException(
        'the preferences fragment must be a mapping, found '
        '${decoded.runtimeType}',
        location: location,
      );
    }
    return WebworkRoamingPreferences.fromMap(
      decoded.cast<String, Object?>(),
      location: location,
    );
  }

  factory WebworkRoamingPreferences.fromMap(
    Map<String, Object?> raw, {
    String? location,
  }) {
    // Refused rather than ignored, exactly as `sync` and `collaboration` do.
    // A group that silently drops what it cannot read rewrites the user's
    // settings the first time it saves — so the older build would quietly
    // delete the newer one's preference instead of leaving it alone.
    for (final key in raw.keys) {
      if (_knownKeys.contains(key)) continue;
      throw WebworkFormatException(
        'unknown preference "$key"',
        location: location,
      );
    }

    var themeMode = WebworkThemeMode.system;
    if (raw.containsKey(_keyThemeMode)) {
      final value = raw[_keyThemeMode];
      if (value is! String) {
        throw WebworkFormatException(
          'preference "$_keyThemeMode" must be a string, found '
          '${value.runtimeType}',
          location: location,
        );
      }
      themeMode = WebworkThemeMode.parse(value, location: location);
    }

    final categories = <String>[];
    if (raw.containsKey(_keyDefaultCategories)) {
      final value = raw[_keyDefaultCategories];
      if (value is! List) {
        throw WebworkFormatException(
          'preference "$_keyDefaultCategories" must be a list of category '
          'names, found ${value.runtimeType}',
          location: location,
        );
      }
      for (final item in value) {
        if (item is! String || item.trim().isEmpty) {
          throw WebworkFormatException(
            'preference "$_keyDefaultCategories" must hold non-empty category '
            'names, found $item',
            location: location,
          );
        }
        categories.add(item);
      }
    }

    return WebworkRoamingPreferences(
      themeMode: themeMode,
      defaultCategories: categories,
    );
  }

  /// The plain map form. Only non-default values are emitted, so a settings
  /// file records what the user chose rather than a snapshot of this build's
  /// defaults — which is what lets a default change actually reach an existing
  /// installation.
  Map<String, Object?> toMap() {
    final categories = canonicalCategories;
    return {
      if (themeMode != WebworkThemeMode.system) _keyThemeMode: themeMode.name,
      if (categories.isNotEmpty) _keyDefaultCategories: categories.toList(),
    };
  }

  /// The canonical fragment (§3.4, sorted keys) — byte-identical wherever it is
  /// stored. All-defaults encodes to the empty string, which the store writes
  /// as "no entry".
  String encode() {
    final map = toMap();
    return map.isEmpty ? '' : webworkEmitCanonicalFragment(map);
  }

  /// Equality over the *canonical* form, so two values that differ only in the
  /// order the user typed their categories are the same preferences — which is
  /// what makes "did this actually change?" answerable before a write.
  @override
  bool operator ==(Object other) {
    if (other is! WebworkRoamingPreferences) return false;
    if (other.themeMode != themeMode) return false;
    final mine = canonicalCategories;
    final theirs = other.canonicalCategories;
    if (mine.length != theirs.length) return false;
    for (var i = 0; i < mine.length; i++) {
      if (mine[i] != theirs[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(themeMode, Object.hashAll(canonicalCategories));

  @override
  String toString() {
    final categories = canonicalCategories;
    return 'WebworkRoamingPreferences(${themeMode.name}'
        '${categories.isEmpty ? '' : ', ${categories.length} default categories'})';
  }
}
