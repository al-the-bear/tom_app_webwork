/// The Webwork keys of the D3 §1.1 **device** settings scope:
/// `device.webwork.yaml`.
///
/// The file itself — plain YAML, never synced, never a secret, an open
/// registry written back whole — is `tom_core_settings`' [TomDeviceSettings],
/// which also carries the keys every application has: the settings-key handle
/// (D3 §1.4), the log's path and level (§7.1) and the cache's quota and
/// sealing (§3). What follows are the keys only Webwork reads: the layout the
/// shell left, the Workspace browser's state, the AI trail and sessions, the
/// formula backend and the device theme.
library;

import 'package:meta/meta.dart';
import 'package:tom_core_settings/tom_core_settings.dart';

import 'roaming_preferences.dart';

/// Webwork's keys on the device settings file.
extension WebworkDeviceKeys on TomDeviceSettings {
  /// The conventional file name of the device settings file.
  static const fileName = 'device.webwork.yaml';

  /// D34 §4.5: which formula backend this device evaluates with — a
  /// developer/diagnostic entry, absent (native) unless somebody chose the
  /// interpreter to measure it.
  ///
  /// Device-scoped because the backend is chosen once per **process**, at
  /// composition time (§4.1), from a file read before the first frame; and
  /// because a promotion decision is about a machine's measurements, not about
  /// the user who signs in.
  @visibleForTesting
  static const formulaBackendKey = 'formulaBackend';

  /// D4 §2.1: how wide the desktop side panel is on this device, in logical
  /// pixels.
  ///
  /// Device-scoped because it is a fact about a screen: the width that suits a
  /// 27-inch monitor is wrong on a laptop the same user signs in on (D3 §1.1
  /// lists window and pane layout among the device keys).
  @visibleForTesting
  static const sidePanelWidthKey = 'sidePanelWidth';

  /// D4 §2.2: the editing area as it was left — which documents were open,
  /// the panes, their proportions and their tabs — restored on the next start.
  ///
  /// A mapping the shell owns the shape of; this class stores it verbatim, as
  /// it stores every key it does not interpret. Device-scoped as D3 §1.1's
  /// "last-open state": the documents open on one machine say nothing about
  /// what should open on another.
  @visibleForTesting
  static const workspaceLayoutKey = 'workspaceLayout';

  /// D4 §3.2: the corner the phone overlay cluster sits in on this device —
  /// one of [overlayClusterCorners].
  ///
  /// Device-scoped for the reason [sidePanelWidthKey] is: where a thumb rests
  /// is a fact about the hand and the handset, and the same user's tablet has
  /// no cluster at all.
  @visibleForTesting
  static const overlayClusterCornerKey = 'overlayClusterCorner';

  /// The values [overlayClusterCornerKey] may hold.
  @visibleForTesting
  static const overlayClusterCorners = {
    'topLeft',
    'topRight',
    'bottomLeft',
    'bottomRight',
  };

  /// D4 §3.2: whether the phone overlay cluster is a column or a row on this
  /// device — one of [overlayClusterArrangements].
  @visibleForTesting
  static const overlayClusterArrangementKey = 'overlayClusterArrangement';

  /// The values [overlayClusterArrangementKey] may hold.
  @visibleForTesting
  static const overlayClusterArrangements = {'column', 'row'};

  /// D13 §12.5: the AI trail panel's `{open, height}` on this device.
  ///
  /// Device-scoped for [sidePanelWidthKey]'s reason — a height is a fact about
  /// a screen — and one of the [layoutKeys], since the panel is part of the
  /// arrangement a layout reset puts back.
  @visibleForTesting
  static const aiTrailPanelKey = 'aiTrailPanel';

  /// D13 §12.6: the directory the AI sessions' trail files are written to on
  /// this device. Absent means the command line, the working directory or the
  /// app's data directory decides, in that order.
  @visibleForTesting
  static const aiTrailDirectoryKey = 'aiTrailDirectory';

  /// D13 §12.5: whether a starting AI run opens the trail panel on this
  /// device. Absent means yes.
  @visibleForTesting
  static const aiTrailAutoOpenKey = 'aiTrailAutoOpen';

  /// D13 §12.8: the AI sessions the user created on this device, a list of
  /// `{id, name, kind, folder?}` (`WebworkAiSessionRegistry.encode`). Device
  /// scoped because a quest session names a folder on this machine.
  @visibleForTesting
  static const aiSessionsKey = 'aiSessions';

  /// The keys D4 §5's "Reset pane layout" clears: everything the shell writes
  /// as it is arranged, and nothing else on the file.
  @visibleForTesting
  static const layoutKeys = {
    sidePanelWidthKey,
    workspaceLayoutKey,
    overlayClusterCornerKey,
    overlayClusterArrangementKey,
    aiTrailPanelKey,
  };

  /// D36 §2.1: the folders registered as Workspace roots on this device, a
  /// list of `{name, path}` mappings.
  ///
  /// Like [workspaceLayoutKey], a value whose shape the owner reads — here
  /// `tom_webwork_workspace` — stored verbatim. Device-scoped because a root
  /// is a path on this machine (D36 §13).
  @visibleForTesting
  static const workspaceRootsKey = 'workspaceRoots';

  /// D36 §2.1: the path of the root the Workspace area showed last.
  @visibleForTesting
  static const workspaceLastRootKey = 'workspaceLastRoot';

  /// D36 §4.5: per root path, the selected filter preset and any unsaved
  /// edit of its rules.
  @visibleForTesting
  static const workspaceFiltersKey = 'workspaceFilters';

  /// D36 §4.3: the user's own filter presets, a list of `{name, rules}`.
  @visibleForTesting
  static const workspacePresetsKey = 'workspacePresets';

  /// D36 §7.5: per todo file, by its absolute path, the board the user made
  /// over it — the kanban section body `{columns: [...]}`. A todo file has no
  /// place for a board of its own, so the board is kept beside it, on the
  /// device that shows it.
  @visibleForTesting
  static const workspaceBoardsKey = 'workspaceBoards';

  /// D4 §5 "Appearance": this device's theme, shadowing the roaming
  /// `preferences.themeMode` (D3 §1.2) while it is stated.
  ///
  /// The one per-device override of a user setting, and therefore — by the
  /// D3 §1.1 rule that the two scopes hold disjoint keys — a key of its own
  /// name rather than `themeMode` repeated here. A dark room is a fact about
  /// a machine; the theme a person prefers everywhere else still roams, and
  /// the Settings area shows the device value with an override badge.
  @visibleForTesting
  static const appearanceThemeModeKey = 'appearanceThemeMode';

  /// D34 §4.5: the formula backend id this device states, or null for the
  /// default (native). A value that is not a string states nothing.
  String? get formulaBackend {
    final value = this[formulaBackendKey];
    return value is String && value.isNotEmpty ? value : null;
  }

  set formulaBackend(String? id) => this[formulaBackendKey] = id;

  /// D4 §2.1: the side panel's width, or null when this device states none and
  /// the shell's default applies. A value that is not a positive number states
  /// nothing.
  double? get sidePanelWidth {
    final value = this[sidePanelWidthKey];
    return value is num && value > 0 ? value.toDouble() : null;
  }

  set sidePanelWidth(double? width) => this[sidePanelWidthKey] = width;

  /// D4 §2.2: the stored editing-area arrangement, or null when this device
  /// states none. A value that is not a mapping states nothing; what is inside
  /// one is the shell's to read.
  Map<String, Object?>? get workspaceLayout {
    final value = this[workspaceLayoutKey];
    return value is Map ? value.cast<String, Object?>() : null;
  }

  set workspaceLayout(Map<String, Object?>? layout) =>
      this[workspaceLayoutKey] = layout;

  /// D36 §2.1: the registered Workspace roots as stored, or null when this
  /// device states none. What is inside a mapping is the workspace's to read.
  List<Object?>? get workspaceRoots {
    final value = this[workspaceRootsKey];
    return value is List ? value.cast<Object?>() : null;
  }

  set workspaceRoots(List<Object?>? roots) =>
      this[workspaceRootsKey] = (roots == null || roots.isEmpty) ? null : roots;

  /// D36 §2.1: the root shown last, or null.
  String? get workspaceLastRoot {
    final value = this[workspaceLastRootKey];
    return value is String && value.isNotEmpty ? value : null;
  }

  set workspaceLastRoot(String? path) => this[workspaceLastRootKey] = path;

  /// D36 §4.5: the per-root filter state as stored, or null.
  Map<String, Object?>? get workspaceFilters {
    final value = this[workspaceFiltersKey];
    return value is Map ? value.cast<String, Object?>() : null;
  }

  set workspaceFilters(Map<String, Object?>? filters) =>
      this[workspaceFiltersKey] =
          (filters == null || filters.isEmpty) ? null : filters;

  /// D36 §4.3: the user's presets as stored, or null.
  List<Object?>? get workspacePresets {
    final value = this[workspacePresetsKey];
    return value is List ? value.cast<Object?>() : null;
  }

  set workspacePresets(List<Object?>? presets) =>
      this[workspacePresetsKey] =
          (presets == null || presets.isEmpty) ? null : presets;

  /// D36 §7.5: the todo-file boards as stored, or null.
  Map<String, Object?>? get workspaceBoards {
    final value = this[workspaceBoardsKey];
    return value is Map ? value.cast<String, Object?>() : null;
  }

  set workspaceBoards(Map<String, Object?>? boards) =>
      this[workspaceBoardsKey] =
          (boards == null || boards.isEmpty) ? null : boards;

  /// D4 §3.2: the overlay cluster's corner, or null when this device states
  /// none and the default (lower right) applies. A value that names no corner
  /// states nothing.
  String? get overlayClusterCorner {
    final value = this[overlayClusterCornerKey];
    return overlayClusterCorners.contains(value) ? value as String : null;
  }

  set overlayClusterCorner(String? corner) {
    assert(corner == null || overlayClusterCorners.contains(corner),
        'not a corner: $corner');
    this[overlayClusterCornerKey] = corner;
  }

  /// D4 §3.2: the overlay cluster's arrangement, or null when this device
  /// states none and the default (a column) applies. A value that names no
  /// arrangement states nothing.
  String? get overlayClusterArrangement {
    final value = this[overlayClusterArrangementKey];
    return overlayClusterArrangements.contains(value) ? value as String : null;
  }

  set overlayClusterArrangement(String? arrangement) {
    assert(
        arrangement == null ||
            overlayClusterArrangements.contains(arrangement),
        'not an arrangement: $arrangement');
    this[overlayClusterArrangementKey] = arrangement;
  }

  /// D13 §12.5: whether the trail panel was left open, or null when this
  /// device states nothing.
  bool? get aiTrailPanelOpen {
    final value = this[aiTrailPanelKey];
    return value is Map && value['open'] is bool ? value['open'] as bool : null;
  }

  /// D13 §12.5: the trail panel's height, or null when this device states
  /// none. A value that is not a positive number states nothing.
  double? get aiTrailPanelHeight {
    final value = this[aiTrailPanelKey];
    final height = value is Map ? value['height'] : null;
    return height is num && height > 0 ? height.toDouble() : null;
  }

  /// Records the trail panel's state as one mapping.
  void setAiTrailPanel({required bool open, required double height}) =>
      this[aiTrailPanelKey] = {'open': open, 'height': height};

  /// D13 §12.6: the trail directory this device states, or null.
  String? get aiTrailDirectory {
    final value = this[aiTrailDirectoryKey];
    return value is String && value.isNotEmpty ? value : null;
  }

  set aiTrailDirectory(String? path) =>
      this[aiTrailDirectoryKey] = (path == null || path.isEmpty) ? null : path;

  /// D13 §12.5: whether a starting run opens the panel, or null when this
  /// device states nothing (and the default, yes, applies).
  bool? get aiTrailAutoOpen {
    final value = this[aiTrailAutoOpenKey];
    return value is bool ? value : null;
  }

  set aiTrailAutoOpen(bool? open) => this[aiTrailAutoOpenKey] = open;

  /// D13 §12.8: the user-created AI sessions as stored, or null.
  List<Object?>? get aiSessions {
    final value = this[aiSessionsKey];
    return value is List ? value.cast<Object?>() : null;
  }

  set aiSessions(List<Object?>? sessions) => this[aiSessionsKey] =
      (sessions == null || sessions.isEmpty) ? null : sessions;

  /// D4 §5: this device's theme, or null when it states none and the roaming
  /// theme applies. A value that names no mode states nothing.
  WebworkThemeMode? get appearanceThemeMode {
    final value = this[appearanceThemeModeKey];
    for (final mode in WebworkThemeMode.values) {
      if (mode.name == value) return mode;
    }
    return null;
  }

  set appearanceThemeMode(WebworkThemeMode? mode) =>
      this[appearanceThemeModeKey] = mode?.name;

  /// D4 §5's layout reset: removes every [layoutKeys] entry, so the next
  /// start lays the shell out from its defaults.
  void clearLayout() {
    for (final key in layoutKeys) {
      this[key] = null;
    }
  }
}
