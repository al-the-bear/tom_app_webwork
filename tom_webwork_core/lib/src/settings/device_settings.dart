/// The D3 §1.1 **device** settings scope: `device.webwork.yaml`.
///
/// The other half of the §1.1 pair. Where the user scope
/// (`settings.webwork.kdbx`) holds what should follow the person, this holds
/// what describes the machine — and the three properties §1.1 gives it all
/// follow from that one fact:
///
/// - **Plain YAML**, §3.4-deterministic. It is the file that has to be readable
///   when nothing else works, including when the settings container will not
///   open, so it cannot be encrypted by the key it is supposed to help find.
/// - **Never synced.** A window position is wrong on the other machine by
///   definition; there is nothing here two devices could usefully agree on.
/// - **Never a secret** (§1.3). The one device-local secret is the settings
///   key, and it lives in the platform secret store with only its *handle*
///   here (§1.4).
///
/// Like the §1.2 groups, the key set is an **open registry**: this class offers
/// map access plus typed accessors for the keys it knows, and [save] writes
/// back everything it read. A build that predates a key must not delete it —
/// two Webwork versions on one machine is the ordinary case, not an exotic one.
///
/// It reads and writes through [TomStorage] rather than `dart:io`, so it
/// stays inside the default entry point's platform-neutral seam (S26): on the
/// web the "device" scope is a browser-local store, and a class that named a
/// file path could not express that.
library;

import 'package:tom_basics/utilities.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:yaml/yaml.dart' as yaml;

import 'package:tom_basics/diagnostics.dart';
import '../yaml/section_codec.dart';
import 'roaming_preferences.dart';

/// The device-scoped settings file at one locator.
class WebworkDeviceSettings {
  /// The conventional file name of the device settings file.
  static const fileName = 'device.webwork.yaml';

  /// D3 §1.4: the handle under which the platform secret store holds this
  /// device's `settings.webwork.kdbx` master key.
  @visibleForTesting
  static const settingsKeyHandleKey = 'settingsKeyHandle';

  /// D3 §7.1: where this device's rolling diagnostics log is written.
  ///
  /// The location lives here rather than in the §1.2 user groups because it
  /// describes the machine — a path that is right on one device is meaningless
  /// on another — and because it has to be readable when the settings container
  /// will not open, which is one of the situations somebody reads a log for.
  @visibleForTesting
  static const diagnosticsLogPathKey = 'diagnosticsLogPath';

  /// D3 §7.1: the least severe level this device's log keeps.
  ///
  /// Beside the path, for the path's two reasons: it describes the machine —
  /// verbose logging is turned on where a problem is being chased, not
  /// everywhere the user signs in — and it has to be readable when the settings
  /// container will not open.
  @visibleForTesting
  static const diagnosticsLogLevelKey = 'diagnosticsLogLevel';

  /// D3 §3.1: how many bytes of file content this device's cache may hold.
  @visibleForTesting
  static const cacheQuotaBytesKey = 'cacheQuotaBytes';

  /// D3 §3.2: whether plaintext cache files are sealed on this device.
  @visibleForTesting
  static const cacheEncryptionKey = 'cacheEncryption';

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

  final String locator;
  final TomStorage storage;

  final Map<String, Object?> _values = {};
  String? _head;
  bool _loaded = false;

  WebworkDeviceSettings({required this.locator, required this.storage});

  /// Whether [load] has run. Before it has, every read answers with nothing —
  /// which is the same answer a first run gives, so no caller needs a third
  /// state.
  bool get isLoaded => _loaded;

  /// The keys present, including ones this build does not understand.
  Iterable<String> get keys => _values.keys;

  Object? operator [](String key) => _values[key];

  /// Sets [key], or removes it when [value] is null — so "states nothing" has
  /// one on-disk representation rather than two.
  void operator []=(String key, Object? value) {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }

  /// D3 §1.4: the secret-store handle for the settings container's key.
  String? get settingsKeyHandle {
    final value = _values[settingsKeyHandleKey];
    return value is String && value.isNotEmpty ? value : null;
  }

  set settingsKeyHandle(String? handle) =>
      this[settingsKeyHandleKey] = handle;

  /// D3 §7.1: the rolling log's path, or null when this device states none.
  ///
  /// Null is the ordinary first-run answer rather than an error: a root
  /// resolves a default, writes it here so the location is discoverable, and
  /// honours a value already present.
  String? get diagnosticsLogPath {
    final value = _values[diagnosticsLogPathKey];
    return value is String && value.isNotEmpty ? value : null;
  }

  set diagnosticsLogPath(String? path) =>
      this[diagnosticsLogPathKey] = path;

  /// D3 §7.1: the log's level, or null when this device states none and the
  /// default (`info`) applies. A value that names no level states nothing,
  /// rather than failing the whole file over one hand-edited key.
  TomDiagnosticLevel? get diagnosticsLogLevel {
    final value = _values[diagnosticsLogLevelKey];
    for (final level in TomDiagnosticLevel.values) {
      if (level.name == value) return level;
    }
    return null;
  }

  set diagnosticsLogLevel(TomDiagnosticLevel? level) =>
      this[diagnosticsLogLevelKey] = level?.name;

  /// D3 §3.1: the cache quota, or null when this device states none and the
  /// platform default applies. A value that is not a positive whole number
  /// states nothing.
  int? get cacheQuotaBytes {
    final value = _values[cacheQuotaBytesKey];
    return value is int && value > 0 ? value : null;
  }

  set cacheQuotaBytes(int? bytes) => this[cacheQuotaBytesKey] = bytes;

  /// D3 §3.2: whether the cache is sealed, or null when this device states
  /// nothing and the platform default applies — off where the platform has
  /// disk encryption to rely on, on where it has none.
  bool? get cacheEncryption {
    final value = _values[cacheEncryptionKey];
    return value is bool ? value : null;
  }

  set cacheEncryption(bool? sealed) => this[cacheEncryptionKey] = sealed;

  /// D34 §4.5: the formula backend id this device states, or null for the
  /// default (native). A value that is not a string states nothing.
  String? get formulaBackend {
    final value = _values[formulaBackendKey];
    return value is String && value.isNotEmpty ? value : null;
  }

  set formulaBackend(String? id) => this[formulaBackendKey] = id;

  /// D4 §2.1: the side panel's width, or null when this device states none and
  /// the shell's default applies. A value that is not a positive number states
  /// nothing.
  double? get sidePanelWidth {
    final value = _values[sidePanelWidthKey];
    return value is num && value > 0 ? value.toDouble() : null;
  }

  set sidePanelWidth(double? width) => this[sidePanelWidthKey] = width;

  /// D4 §2.2: the stored editing-area arrangement, or null when this device
  /// states none. A value that is not a mapping states nothing; what is inside
  /// one is the shell's to read.
  Map<String, Object?>? get workspaceLayout {
    final value = _values[workspaceLayoutKey];
    return value is Map ? value.cast<String, Object?>() : null;
  }

  set workspaceLayout(Map<String, Object?>? layout) =>
      this[workspaceLayoutKey] = layout;

  /// D36 §2.1: the registered Workspace roots as stored, or null when this
  /// device states none. What is inside a mapping is the workspace's to read.
  List<Object?>? get workspaceRoots {
    final value = _values[workspaceRootsKey];
    return value is List ? value.cast<Object?>() : null;
  }

  set workspaceRoots(List<Object?>? roots) =>
      this[workspaceRootsKey] = (roots == null || roots.isEmpty) ? null : roots;

  /// D36 §2.1: the root shown last, or null.
  String? get workspaceLastRoot {
    final value = _values[workspaceLastRootKey];
    return value is String && value.isNotEmpty ? value : null;
  }

  set workspaceLastRoot(String? path) => this[workspaceLastRootKey] = path;

  /// D36 §4.5: the per-root filter state as stored, or null.
  Map<String, Object?>? get workspaceFilters {
    final value = _values[workspaceFiltersKey];
    return value is Map ? value.cast<String, Object?>() : null;
  }

  set workspaceFilters(Map<String, Object?>? filters) =>
      this[workspaceFiltersKey] =
          (filters == null || filters.isEmpty) ? null : filters;

  /// D36 §4.3: the user's presets as stored, or null.
  List<Object?>? get workspacePresets {
    final value = _values[workspacePresetsKey];
    return value is List ? value.cast<Object?>() : null;
  }

  set workspacePresets(List<Object?>? presets) =>
      this[workspacePresetsKey] =
          (presets == null || presets.isEmpty) ? null : presets;

  /// D36 §7.5: the todo-file boards as stored, or null.
  Map<String, Object?>? get workspaceBoards {
    final value = _values[workspaceBoardsKey];
    return value is Map ? value.cast<String, Object?>() : null;
  }

  set workspaceBoards(Map<String, Object?>? boards) =>
      this[workspaceBoardsKey] =
          (boards == null || boards.isEmpty) ? null : boards;

  /// D4 §3.2: the overlay cluster's corner, or null when this device states
  /// none and the default (lower right) applies. A value that names no corner
  /// states nothing.
  String? get overlayClusterCorner {
    final value = _values[overlayClusterCornerKey];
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
    final value = _values[overlayClusterArrangementKey];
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
    final value = _values[aiTrailPanelKey];
    return value is Map && value['open'] is bool ? value['open'] as bool : null;
  }

  /// D13 §12.5: the trail panel's height, or null when this device states
  /// none. A value that is not a positive number states nothing.
  double? get aiTrailPanelHeight {
    final value = _values[aiTrailPanelKey];
    final height = value is Map ? value['height'] : null;
    return height is num && height > 0 ? height.toDouble() : null;
  }

  /// Records the trail panel's state as one mapping.
  void setAiTrailPanel({required bool open, required double height}) =>
      this[aiTrailPanelKey] = {'open': open, 'height': height};

  /// D13 §12.6: the trail directory this device states, or null.
  String? get aiTrailDirectory {
    final value = _values[aiTrailDirectoryKey];
    return value is String && value.isNotEmpty ? value : null;
  }

  set aiTrailDirectory(String? path) =>
      this[aiTrailDirectoryKey] = (path == null || path.isEmpty) ? null : path;

  /// D13 §12.5: whether a starting run opens the panel, or null when this
  /// device states nothing (and the default, yes, applies).
  bool? get aiTrailAutoOpen {
    final value = _values[aiTrailAutoOpenKey];
    return value is bool ? value : null;
  }

  set aiTrailAutoOpen(bool? open) => this[aiTrailAutoOpenKey] = open;

  /// D13 §12.8: the user-created AI sessions as stored, or null.
  List<Object?>? get aiSessions {
    final value = _values[aiSessionsKey];
    return value is List ? value.cast<Object?>() : null;
  }

  set aiSessions(List<Object?>? sessions) => this[aiSessionsKey] =
      (sessions == null || sessions.isEmpty) ? null : sessions;

  /// D4 §5: this device's theme, or null when it states none and the roaming
  /// theme applies. A value that names no mode states nothing.
  WebworkThemeMode? get appearanceThemeMode {
    final value = _values[appearanceThemeModeKey];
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
      _values.remove(key);
    }
  }

  /// Reads the file, treating "no file" as "an empty file".
  ///
  /// A malformed file is treated the same way rather than raised. This is the
  /// file the application reads *before* it can show the user anything, so a
  /// parse error here would be a launch failure with no surface to report it
  /// on — and the content is by definition device-local and reconstructible.
  Future<void> load() async {
    _values.clear();
    _loaded = true;
    Uint8List bytes;
    try {
      bytes = await storage.readBytes(locator);
      _head = await storage.headOf(locator);
    } on TomStorageException {
      _head = null;
      return;
    }
    final decoded = webworkToPlain(yaml.loadYaml(utf8.decode(bytes)));
    if (decoded is Map) {
      _values.addAll(decoded.cast<String, Object?>());
    }
  }

  /// Commits the current values, refusing the write if the file moved.
  ///
  /// **Writes are serialized** — one queue in front of the file, the shape the
  /// settings container's writer has. The file has several writers in one
  /// process (the layout as it changes, the cache settings, the log's location
  /// and level, the formula backend), and each save is a compare-and-swap on
  /// the head the previous one left: two in flight at once would both carry
  /// the same expected head, and the second would be refused although nothing
  /// outside this process touched the file. Queued, each write commits the
  /// values as they are when its turn comes, over the head the write before
  /// it produced — so a later write also carries every key an earlier one set.
  ///
  /// A refused write does not stall the queue: its exception reaches its own
  /// caller and the next write still runs.
  ///
  /// With nothing in flight the write starts at once rather than behind an
  /// already-completed future: a future carries the zone it was made in, and
  /// a write queued behind one made elsewhere waits for that zone to run it.
  Future<String?> save({String? message}) {
    final previous = _writes;
    final result = previous == null
        ? _saveNow(message)
        : previous.then((_) => _saveNow(message));
    late final Future<void> tail;
    tail = result.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_writes, tail)) _writes = null;
    });
    _writes = tail;
    return result;
  }

  /// The tail of the write queue [save] appends to; null when nothing is in
  /// flight.
  Future<void>? _writes;

  Future<String?> _saveNow(String? message) async {
    final text = _values.isEmpty ? '{}\n' : tomEmitCanonicalFragment(_values);
    final head = await storage.commit(
      locator,
      TomChangeset.singleFile(
        Uint8List.fromList(utf8.encode(text)),
      ),
      expectedHead: _head,
      message: message ?? 'Update Webwork device settings',
    );
    _head = head;
    return head;
  }
}
