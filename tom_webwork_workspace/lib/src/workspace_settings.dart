/// D36 §13: what the Workspace browser keeps in the **device** settings —
/// roots, the last root, the per-root filter state and the user's presets.
library;

import 'package:tom_file_session/tom_file_session.dart';


/// A registered root (D36 §2.1).
class WebworkWorkspaceRoot {
  final String name;

  /// The folder's absolute path — the root's identity.
  final String path;

  const WebworkWorkspaceRoot({required this.name, required this.path});

  Map<String, Object?> encode() => {'name': name, 'path': path};

  static WebworkWorkspaceRoot? decode(Object? value) {
    if (value is! Map) return null;
    final name = value['name'];
    final path = value['path'];
    if (path is! String || path.isEmpty) return null;
    return WebworkWorkspaceRoot(
      name: name is String && name.isNotEmpty ? name : path,
      path: path,
    );
  }

  WebworkWorkspaceRoot renamed(String to) =>
      WebworkWorkspaceRoot(name: to, path: path);
}

/// One root's filter state (D36 §4.5): the selected preset and, when it was
/// edited after choosing and not saved as a preset, the edited rules.
class WebworkRootFilterState {
  final String preset;

  /// The edited rules, or null when the preset is used as it is.
  final ForgeFilter? rules;

  const WebworkRootFilterState({required this.preset, this.rules});

  /// A new root's state (D36 §13).
  static const initial =
      WebworkRootFilterState(preset: ForgeBuiltInPresets.allFilesName);

  bool get modified => rules != null;

  Map<String, Object?> encode() => {
        'preset': preset,
        if (rules case final rules?) 'rules': rules.encode(),
      };

  static WebworkRootFilterState decode(Object? value) {
    if (value is! Map) return initial;
    final preset = value['preset'];
    return WebworkRootFilterState(
      preset: preset is String && preset.isNotEmpty
          ? preset
          : ForgeBuiltInPresets.allFilesName,
      rules: value.containsKey('rules')
          ? ForgeFilter.decode(value['rules'])
          : null,
    );
  }
}

/// Everything D36 keeps on a device, as one value.
class WebworkWorkspaceSettings {
  final List<WebworkWorkspaceRoot> roots;
  final String? lastRoot;
  final Map<String, WebworkRootFilterState> filters;
  final List<ForgeFilterPreset> presets;

  /// D36 §7.5: per todo file, by absolute path, the board the user made over
  /// it — a kanban section body, `{columns: [...]}`, stored as it is.
  final Map<String, Map<String, Object?>> boards;

  const WebworkWorkspaceSettings({
    this.roots = const [],
    this.lastRoot,
    this.filters = const {},
    this.presets = const [],
    this.boards = const {},
  });

  /// Read from the device keys' stored values.
  factory WebworkWorkspaceSettings.decode({
    List<Object?>? roots,
    String? lastRoot,
    Map<String, Object?>? filters,
    List<Object?>? presets,
    Map<String, Object?>? boards,
  }) =>
      WebworkWorkspaceSettings(
        roots: [
          for (final r in roots ?? const [])
            ?WebworkWorkspaceRoot.decode(r),
        ],
        lastRoot: lastRoot,
        filters: {
          for (final e in (filters ?? const {}).entries)
            e.key: WebworkRootFilterState.decode(e.value),
        },
        presets: [
          for (final r in presets ?? const [])
            ?ForgeFilterPreset.decode(r),
        ],
        boards: {
          for (final e in (boards ?? const {}).entries)
            if (e.value is Map) e.key: (e.value as Map).cast<String, Object?>(),
        },
      );

  List<Object?> encodeRoots() => [for (final r in roots) r.encode()];

  Map<String, Object?> encodeFilters() => {
        for (final e in filters.entries) e.key: e.value.encode(),
      };

  List<Object?> encodePresets() => [for (final p in presets) p.encode()];

  Map<String, Object?> encodeBoards() => {...boards};
}

/// Where a root keeps the workspace settings — the desktop root binds it to
/// `device.webwork.yaml`. Answers whether the write landed.
typedef WebworkWorkspaceSettingsWriter = Future<bool> Function(
  WebworkWorkspaceSettings settings,
);
