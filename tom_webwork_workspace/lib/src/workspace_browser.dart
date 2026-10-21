/// The Workspace browser's state (D36 §2–§4): the registered roots, the one
/// shown, its filter, and the tree as that filter sees it.
library;

import 'package:tom_basics/utilities.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:tom_forge_core/io.dart';
import 'package:tom_forge_files/tom_forge_files.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'workspace_settings.dart';

/// One row of the tree.
class WebworkFileTreeNode {
  final ForgeFileEntry entry;

  /// The D36 §5.1 kind; null for a plain folder.
  final WebworkFileKind? kind;

  /// For a todo file, its family and sibling state.
  final TomTodoFileName? todo;

  const WebworkFileTreeNode(this.entry, this.kind, this.todo);

  String get path => entry.path;
  String get name => entry.name;

  /// A plain folder the tree can open — not a `.webwork` document folder,
  /// which opens as a document.
  bool get isFolder => entry.isDirectory && kind == null;
}

/// An entry the filter hid, and the rule that hid it (D36 §4.2).
class WebworkHiddenEntry {
  final String path;
  final String rule;

  const WebworkHiddenEntry(this.path, this.rule);
}

/// The tree of one root under one filter: computed in one walk, so every
/// count is exact and a folder knows whether anything inside it shows.
class WebworkTreeModel {
  /// Visible children by folder path (`''` is the root), sorted folders first
  /// and then by name, case-insensitively (D36 §3.2).
  final Map<String, List<WebworkFileTreeNode>> children;

  /// Hidden entries counted per folder — direct children only.
  final Map<String, int> hiddenIn;

  /// Every hidden entry with its rule, for the header's list.
  final List<WebworkHiddenEntry> hidden;

  /// True when the walk stopped at [WebworkWorkspaceBrowser.maxEntries].
  final bool truncated;

  /// Folders the walk did not enter, because the filter hides them whole —
  /// and so the folders whose changes the tree never shows (D36 §3.4).
  final Set<String> skipped;

  /// Every folder the walk entered (`''` is the root), with its modification
  /// time as the walk saw it. Adding, removing or renaming an entry changes
  /// its folder's time, so a changed time is a tree to walk again: what the
  /// browser checks when the platform's watch says nothing.
  final Map<String, DateTime> directories;

  const WebworkTreeModel({
    required this.children,
    required this.hiddenIn,
    required this.hidden,
    this.truncated = false,
    this.skipped = const {},
    this.directories = const {},
  });

  int get hiddenTotal => hidden.length;
}

/// The Workspace browser: roots, presets, the per-root filter, the tree.
class WebworkWorkspaceBrowser extends ChangeNotifier {
  WebworkWorkspaceBrowser({
    WebworkWorkspaceSettings settings = const WebworkWorkspaceSettings(),
    this.write,
    ForgeFileSystem Function(String root)? treeFor,
    String? home,
    Duration? verifyEvery = const Duration(seconds: 4),
  })  : _verifyEvery = verifyEvery,
        home = home ??
            Platform.environment['HOME'] ??
            Platform.environment['USERPROFILE'],
        _roots = [...settings.roots],
        _filters = {...settings.filters},
        _presets = [...settings.presets],
        _boards = {...settings.boards},
        _treeFor = treeFor ?? ForgeLocalFileSystem.new {
    final last = settings.lastRoot;
    _currentPath = _roots.any((r) => r.path == last)
        ? last
        : (_roots.isEmpty ? null : _roots.first.path);
  }

  /// The home directory a root's path is shortened against when it is shown
  /// (`~/…`, `webworkShortPath`): the user's, from the environment, unless a
  /// host names another. The golden harness names the package root, so a shot
  /// reads the same on every machine.
  String? home;

  /// D36 §2.2 bounds the walk so a root pointed at a home folder cannot hang
  /// the browser; past it the tree says it stopped.
  static const maxEntries = 50000;

  /// How long watch events are gathered before one rescan.
  static const _watchDebounce = Duration(milliseconds: 300);

  /// How often the folders the walk entered are checked for a change the
  /// watch did not report; null checks never.
  ///
  /// The platform's watch is advisory (D36 §3.4) and, measured, not reliable
  /// enough to be the only signal. On macOS a watch can deliver nothing for
  /// its whole life — no event, no error, no end — while the machine is busy
  /// (wonetestc1: one or two of three full workspace suite runs met one),
  /// because Dart's runtime does not report an FSEvents stream that never
  /// delivers; and anywhere, a change made between the walk and the watch's
  /// start is not reported. So the browser compares each entered folder's
  /// modification time with the walk's, a batch per tick, and walks again
  /// when one changed or went away. A stat per folder every few seconds is
  /// cheap beside a walk, and it costs nothing when the watch works: a
  /// rescan it already caused leaves no difference to find.
  final Duration? _verifyEvery;

  /// How many folders one check stats; a large tree is checked over several
  /// ticks, in turn.
  static const _verifyBatch = 256;

  /// Where the settings are kept; null keeps them in memory only. A root sets
  /// it once the device file is open, which is after the browser exists.
  WebworkWorkspaceSettingsWriter? write;

  final ForgeFileSystem Function(String root) _treeFor;

  final List<WebworkWorkspaceRoot> _roots;
  final Map<String, WebworkRootFilterState> _filters;
  final List<ForgeFilterPreset> _presets;
  String? _currentPath;

  ForgeFileSystem? _tree;
  WebworkTreeModel? _model;
  Object? _scanError;
  bool _scanning = false;
  int _generation = 0;
  StreamSubscription<ForgeFileChange>? _watch;
  bool _watching = false;
  Timer? _debounce;
  Timer? _verify;
  int _verifyCursor = 0;
  bool _verifying = false;
  bool? _lastWriteLanded;
  final Map<String, Set<String>> _expanded = {};

  /// The registered roots, in the order they were added.
  List<WebworkWorkspaceRoot> get roots => List.unmodifiable(_roots);

  /// The root shown, or null when none is registered.
  WebworkWorkspaceRoot? get current =>
      _roots.where((r) => r.path == _currentPath).firstOrNull;

  /// The port over [current].
  ForgeFileSystem? get tree => _tree;

  /// The tree as the filter sees it, or null before the first walk ends.
  WebworkTreeModel? get model => _model;

  /// Why the last walk failed, or null.
  Object? get scanError => _scanError;

  /// Whether the shown root's folder was missing when it was last walked —
  /// a missing one stays listed, marked (D36 §2.1).
  bool get rootMissing => _rootMissing;
  bool _rootMissing = false;

  bool get scanning => _scanning;

  /// Whether changes under the root arrive by themselves (D36 §3.4).
  bool get watching => _watching;

  /// Whether the last settings write landed; null before any.
  bool? get lastWriteLanded => _lastWriteLanded;

  /// The three built-ins and then the user's presets (D36 §4.3).
  List<ForgeFilterPreset> get presets =>
      [...ForgeBuiltInPresets.all, ..._presets];

  /// [current]'s filter state.
  WebworkRootFilterState get filterState => _currentPath == null
      ? WebworkRootFilterState.initial
      : _filters[_currentPath] ?? WebworkRootFilterState.initial;

  /// The selected preset, falling back to **All files** when its name no
  /// longer exists.
  ForgeFilterPreset get preset =>
      presets.where((p) => p.name == filterState.preset).firstOrNull ??
      ForgeBuiltInPresets.allFiles;

  /// The filter in force: the edited rules when there are some, else the
  /// preset's.
  ForgeFilter get filter => filterState.rules ?? preset.filter;

  /// The folders open in [current]'s tree.
  Set<String> get expanded =>
      _expanded.putIfAbsent(_currentPath ?? '', () => {});

  /// The settings as they stand.
  WebworkWorkspaceSettings get settings => WebworkWorkspaceSettings(
        roots: _roots,
        lastRoot: _currentPath,
        filters: _filters,
        presets: _presets,
        boards: _boards,
      );

  // --- Todo-file boards (D36 §7.5) -----------------------------------------

  final Map<String, Map<String, Object?>> _boards;

  /// The board the user made over the todo file at [absolutePath], or null
  /// when they made none and the file's board is the default one.
  Map<String, Object?>? boardFor(String absolutePath) =>
      _boards[p.normalize(absolutePath)];

  /// Keeps [board] — a kanban section body — as the board of the todo file
  /// at [absolutePath], or forgets it when null. The file is not touched: a
  /// todo file has no place for a board.
  Future<void> setBoard(
    String absolutePath,
    Map<String, Object?>? board,
  ) async {
    final key = p.normalize(absolutePath);
    if (board == null) {
      if (_boards.remove(key) == null) return;
    } else {
      _boards[key] = board;
    }
    await _persist();
  }

  /// Carries the boards of [from] — a file, or a folder and everything in
  /// it — to [to], after the file or folder was renamed or moved.
  Future<void> moveBoards(String from, String to) async {
    final source = p.normalize(from);
    final target = p.normalize(to);
    final moved = {
      for (final key in _boards.keys)
        if (key == source || p.isWithin(source, key))
          key: key == source
              ? target
              : p.join(target, p.relative(key, from: source)),
    };
    if (moved.isEmpty) return;
    for (final e in moved.entries) {
      _boards[e.value] = _boards.remove(e.key)!;
    }
    await _persist();
  }

  // --- Roots ---------------------------------------------------------------

  /// Registers the folder [path] as a root named [name] (default: its base
  /// name) and shows it. An already registered path is just shown.
  Future<void> addRoot(String path, {String? name}) async {
    final normalized = p.normalize(p.absolute(path));
    if (!_roots.any((r) => r.path == normalized)) {
      _roots.add(WebworkWorkspaceRoot(
        name: (name == null || name.trim().isEmpty)
            ? p.basename(normalized)
            : name.trim(),
        path: normalized,
      ));
    }
    await selectRoot(normalized);
  }

  /// Forgets [path] as a root. Touches nothing in the folder (D36 §2.1).
  Future<void> removeRoot(String path) async {
    _roots.removeWhere((r) => r.path == path);
    _filters.remove(path);
    _expanded.remove(path);
    if (_currentPath == path) {
      await _show(_roots.isEmpty ? null : _roots.first.path);
    } else {
      notifyListeners();
    }
    await _persist();
  }

  /// Renames [path]'s root.
  Future<void> renameRoot(String path, String name) async {
    final i = _roots.indexWhere((r) => r.path == path);
    if (i == -1 || name.trim().isEmpty) return;
    _roots[i] = _roots[i].renamed(name.trim());
    notifyListeners();
    await _persist();
  }

  /// Shows [path]'s tree.
  Future<void> selectRoot(String path) async {
    await _show(path);
    await _persist();
  }

  /// Starts the browser on the last root; a root calls it once.
  Future<void> start() => _show(_currentPath);

  /// Takes [settings] as read from the device file, **without writing them
  /// back** — hydrating must not author a device-file revision — and shows
  /// the last root.
  Future<void> adopt(WebworkWorkspaceSettings settings) async {
    _roots
      ..clear()
      ..addAll(settings.roots);
    _filters
      ..clear()
      ..addAll(settings.filters);
    _presets
      ..clear()
      ..addAll(settings.presets);
    _boards
      ..clear()
      ..addAll(settings.boards);
    final last = settings.lastRoot;
    await _show(_roots.any((r) => r.path == last)
        ? last
        : (_roots.isEmpty ? null : _roots.first.path));
  }

  // --- Filter --------------------------------------------------------------

  /// Chooses the preset [name] for [current], dropping any unsaved edit.
  Future<void> selectPreset(String name) =>
      _setFilter(WebworkRootFilterState(preset: name));

  /// Puts [filter] in force for [current] as an unsaved edit of the preset.
  Future<void> editFilter(ForgeFilter filter) =>
      _setFilter(WebworkRootFilterState(preset: preset.name, rules: filter));

  /// Saves the filter in force as the user preset [name] and selects it. A
  /// built-in's name cannot be taken.
  Future<bool> saveAsPreset(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        ForgeBuiltInPresets.all.any((b) => b.name == trimmed)) {
      return false;
    }
    final saved = ForgeFilterPreset(trimmed, filter);
    final i = _presets.indexWhere((p) => p.name == trimmed);
    if (i == -1) {
      _presets.add(saved);
    } else {
      _presets[i] = saved;
    }
    await _setFilter(WebworkRootFilterState(preset: trimmed));
    return true;
  }

  /// Deletes the user preset [name]; roots that chose it fall back to
  /// **All files**. Built-ins cannot be deleted.
  Future<void> deletePreset(String name) async {
    _presets.removeWhere((p) => p.name == name);
    for (final e in [..._filters.entries]) {
      if (e.value.preset == name) {
        _filters[e.key] = WebworkRootFilterState.initial;
      }
    }
    await _rescan();
    await _persist();
  }

  /// Renames the user preset [from] to [to].
  Future<bool> renamePreset(String from, String to) async {
    final trimmed = to.trim();
    final i = _presets.indexWhere((p) => p.name == from);
    if (i == -1 ||
        trimmed.isEmpty ||
        presets.any((p) => p.name == trimmed)) {
      return false;
    }
    _presets[i] = ForgeFilterPreset(trimmed, _presets[i].filter);
    for (final e in [..._filters.entries]) {
      if (e.value.preset == from) {
        _filters[e.key] =
            WebworkRootFilterState(preset: trimmed, rules: e.value.rules);
      }
    }
    notifyListeners();
    await _persist();
    return true;
  }

  Future<void> _setFilter(WebworkRootFilterState state) async {
    final path = _currentPath;
    if (path == null) return;
    _filters[path] = state;
    await _rescan();
    await _persist();
  }

  // --- Tree ----------------------------------------------------------------

  /// Opens or closes the folder [path].
  void toggle(String path) {
    final open = expanded;
    if (!open.remove(path)) open.add(path);
    notifyListeners();
  }

  /// Opens [path] and every folder above it, so the folder shows in the tree
  /// with its contents (D36 §8.1: a link to a folder reveals it).
  void revealFolder(String path) {
    final open = expanded;
    final parts = path.split('/').where((s) => s.isNotEmpty).toList();
    for (var i = 1; i <= parts.length; i++) {
      open.add(parts.sublist(0, i).join('/'));
    }
    notifyListeners();
  }

  /// Walks the root again — what a watch event or a focus does.
  Future<void> refresh() => _rescan();

  Future<void> _show(String? path) async {
    _currentPath = path;
    // Not awaited: a cancel takes effect when called (the shell's rule).
    unawaited(_watch?.cancel());
    _watch = null;
    _watching = false;
    _debounce?.cancel();
    _verify?.cancel();
    _verify = null;
    _tree = path == null ? null : _treeFor(path);
    _model = null;
    _scanError = null;
    _rootMissing = false;
    notifyListeners();
    final tree = _tree;
    if (tree == null) return;
    // Walked first, so the watch knows which folders the walk does not
    // enter: on Linux each watched folder is a watch of its own.
    await _rescan();
    if (_tree != tree) return;
    final changes = await tree.exists(tree.uriOf(''))
        ? tree.watch(
            descend: (dir) => !(_model?.skipped.contains(dir) ?? false),
          )
        : null;
    if (changes != null) {
      _watching = true;
      _watch = changes.listen(
        (change) {
          _debounce?.cancel();
          _debounce = Timer(_watchDebounce, () => unawaited(_rescan()));
        },
        // D36 §3.4: a watch the platform gives up degrades to refresh on
        // focus, and the footer says so.
        onError: (Object _) {
          _watching = false;
          notifyListeners();
        },
        onDone: () {
          _watching = false;
          notifyListeners();
        },
      );
      notifyListeners();
    }
    final every = _verifyEvery;
    if (every != null) {
      _verifyCursor = 0;
      _verify = Timer.periodic(every, (_) => unawaited(_verifyTick(tree)));
    }
  }

  /// One check of the folders the last walk entered (see [_verifyEvery]).
  Future<void> _verifyTick(ForgeFileSystem tree) async {
    final model = _model;
    if (_disposed || _verifying || _scanning || model == null ||
        _tree != tree) {
      return;
    }
    final folders = model.directories.entries.toList();
    if (folders.isEmpty) return;
    _verifying = true;
    try {
      for (var i = 0; i < _verifyBatch && i < folders.length; i++) {
        final folder = folders[(_verifyCursor + i) % folders.length];
        final now = await tree.stat(tree.uriOf(folder.key));
        if (_disposed || _tree != tree || _model != model) return;
        if (now == null || now.modified != folder.value) {
          await _rescan();
          return;
        }
      }
      _verifyCursor = (_verifyCursor + _verifyBatch) % folders.length;
    } on Object {
      // An unreadable folder is the next walk's to report.
    } finally {
      _verifying = false;
    }
  }

  Future<void> _rescan() async {
    final tree = _tree;
    if (tree == null) {
      notifyListeners();
      return;
    }
    final generation = ++_generation;
    _scanning = true;
    notifyListeners();
    try {
      final missing = !await tree.exists(tree.root);
      if (generation != _generation) return;
      _rootMissing = missing;
      final model = await webworkScanTree(tree, filter, limit: maxEntries);
      if (generation != _generation) return;
      _model = model;
      _scanError = null;
    } on Object catch (error) {
      if (generation != _generation) return;
      _scanError = error;
    } finally {
      if (generation == _generation) {
        _scanning = false;
        notifyListeners();
      }
    }
  }

  Future<void> _persist() async {
    final write = this.write;
    if (write == null) return;
    _lastWriteLanded = await write(settings);
    notifyListeners();
  }

  bool _disposed = false;

  /// A walk started by the folder check or the watch can end after the
  /// browser is gone (a tab closed, a test torn down); its answer is dropped.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _verify?.cancel();
    unawaited(_watch?.cancel());
    super.dispose();
  }
}

/// Walks [tree] under [filter] once (D36 §4): every entry evaluated, hidden
/// entries counted with their rule, and each folder shown when it is shown
/// itself or anything inside it is. A folder hidden as hidden or gitignored
/// is not descended into; a `.webwork` folder is a document and is not
/// descended into either.
Future<WebworkTreeModel> webworkScanTree(
  ForgeFileSystem tree,
  ForgeFilter filter, {
  int limit = WebworkWorkspaceBrowser.maxEntries,
}) async {
  final children = <String, List<WebworkFileTreeNode>>{};
  final hiddenIn = <String, int>{};
  final hidden = <WebworkHiddenEntry>[];
  final skipped = <String>{};
  final directories = <String, DateTime>{};
  var seen = 0;
  var truncated = false;
  final rootEntry = await tree.stat(tree.uriOf(''));
  if (rootEntry != null) directories[''] = rootEntry.modified;

  Future<bool> walk(String dir, List<TomGitignore> ignores) async {
    final entries = await tree.list(tree.uriOf(dir));
    final scoped = [...ignores];
    if (entries.any((e) => e.name == '.gitignore' && !e.isDirectory)) {
      try {
        final file = await tree
            .read(tree.uriOf(dir.isEmpty ? '.gitignore' : '$dir/.gitignore'));
        scoped.add(TomGitignore.parse(dir, utf8.decode(file.bytes,
            allowMalformed: true)));
      } on Object {
        // An unreadable .gitignore ignores nothing.
      }
    }
    final visible = <WebworkFileTreeNode>[];
    for (final entry in entries) {
      if (++seen > limit) {
        truncated = true;
        break;
      }
      final isDir = entry.isDirectory;
      bool? ignored;
      for (final g in scoped) {
        final v = g.verdict(entry.path, isDirectory: isDir);
        if (v != null) ignored = v;
      }
      final subject = ForgeFilterSubject(
        path: entry.path,
        name: entry.name,
        isDirectory: isDir,
        gitignored: ignored ?? false,
      );
      final verdict = filter.evaluate(subject);
      final kind = webworkFileKindOf(entry.name, isDirectory: isDir);
      final node = WebworkFileTreeNode(
        entry,
        kind,
        kind == WebworkFileKind.todoFile
            ? TomTodoFileName.parse(entry.name)
            : null,
      );
      var shown = verdict.shown;
      if (isDir && kind == null && entry.expandable) {
        if (!filter.hidesSubtree(subject, verdict)) {
          directories[entry.path] = entry.modified;
          final inner = await walk(entry.path, scoped);
          shown = shown || inner;
        } else {
          skipped.add(entry.path);
        }
      }
      if (shown) {
        visible.add(node);
      } else {
        hiddenIn[dir] = (hiddenIn[dir] ?? 0) + 1;
        hidden.add(WebworkHiddenEntry(
          entry.path,
          verdict.rule?.describe() ?? 'no rule',
        ));
      }
    }
    visible.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    children[dir] = visible;
    return visible.isNotEmpty;
  }

  await walk('', const []);
  return WebworkTreeModel(
    children: children,
    hiddenIn: hiddenIn,
    hidden: hidden,
    truncated: truncated,
    skipped: skipped,
    directories: directories,
  );
}
