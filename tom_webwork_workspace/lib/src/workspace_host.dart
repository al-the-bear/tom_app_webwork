/// The workspace package's side of the shell seam (D36 §1.3): the host a
/// composition root registers, over one [WebworkWorkspaceBrowser].
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:tom_file_system/io.dart';
import 'package:tom_file_session/tom_file_session.dart';
import 'package:tom_md_editor/tom_md_editor.dart';
import 'package:tom_file_editors/tom_file_editors.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart';
import 'package:tom_yaml_editor/tom_yaml_editor.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'area/workspace_area.dart';
import 'editor_file.dart';
import 'file_tab_host.dart';
import 'markdown_file_view.dart';
import 'yaml_file_view.dart';
import 'todo_file/todo_file_host.dart';
import 'file_tab_view.dart';
import 'quest/quest_view.dart';
import 'workspace_browser.dart';

/// The [WebworkWorkspaceHost] over a local [browser].
///
/// It holds one [ForgeFileSession] per open file — shared by every tab that
/// shows it, so two tabs on one file edit one text with one history — and
/// lets a session go when the last tab on its file closes. A Markdown or YAML
/// file shown in one of Forge's editors also has a [WebworkEditorFile], whose
/// controller keeps that file's history; undo and redo go to it.
class WebworkLocalWorkspaceHost extends ChangeNotifier
    implements WebworkWorkspaceHost {
  WebworkLocalWorkspaceHost({
    required this.app,
    required this.browser,
    this.pickFolder,
    TomFileSystem Function(String root)? treeFor,
    DateTime Function()? clock,
    TomSchemaReader? readSchema,
  })  : _treeFor = treeFor ?? TomLocalFileSystem.new,
        clock = clock ?? DateTime.now,
        schemas = TomSchemaCache(read: readSchema ?? _readFile) {
    app.workspace.addListener(_prune);
    browser.addListener(_onBrowser);
  }

  final WebworkAppState app;
  final WebworkWorkspaceBrowser browser;

  /// The platform's folder picker; null leaves *Add folder…* out.
  final Future<String?> Function()? pickFolder;

  /// The clock new ids and the archive stamps are read from.
  final DateTime Function() clock;

  /// The schemas the files it opens name (D36 §7.3, §9.3).
  final TomSchemaCache schemas;

  /// Validates every todo file the host opens (D36 §7.3).
  late final TomTodoFileValidator validator =
      TomTodoFileValidator(schemas: schemas);

  late final TomTodoRelocator relocator =
      TomTodoRelocator(clock: clock);

  final TomFileSystem Function(String root) _treeFor;
  final Map<String, TomFileSystem> _trees = {};
  final Map<String, ForgeFileSession> _sessions = {};
  final Map<String, WebworkEditorFile> _editorFiles = {};

  /// A todo to select when its file's editor next draws (D36 §7.5: an
  /// aggregate row opens its file with the todo selected).
  final Map<String, String> _pendingSelection = {};

  static Future<String?> _readFile(String path) async {
    final file = File(path);
    return file.existsSync() ? file.readAsString() : null;
  }

  static String _key(String root, String path) => '$root\u0000$path';

  /// The tree over [root] — the browser's when it shows that root.
  TomFileSystem treeFor(String root) {
    final shown = browser.tree;
    if (shown != null && shown.root == Uri.directory(root)) return shown;
    return _trees.putIfAbsent(root, () => _treeFor(root));
  }

  /// The session for [tab]'s file, opened on first use.
  ForgeFileSession fileSessionFor(WebworkFileTab tab) {
    final key = _key(tab.root, tab.path);
    final existing = _sessions[key];
    if (existing != null) return existing;
    final session = ForgeFileSession(
      fileSystem: treeFor(tab.root),
      path: tab.path,
      isBinary: (name, bytes) =>
          webworkFileKindOf(name, head: bytes) == WebworkFileKind.binary,
    )..addListener(notifyListeners);
    _sessions[key] = session;
    unawaited(session.load());
    return session;
  }

  /// [tab]'s Markdown file in Forge's Markdown editor, bound on first use.
  WebworkEditorFile<MdEditorController> markdownFileFor(WebworkFileTab tab) =>
      _editorFiles.putIfAbsent(
        _key(tab.root, tab.path),
        () => WebworkEditorFile.markdown(fileSessionFor(tab), name: tab.name),
      ) as WebworkEditorFile<MdEditorController>;

  /// [tab]'s YAML file in Forge's YAML editor, bound on first use.
  WebworkEditorFile<YamlEditorController> yamlFileFor(WebworkFileTab tab) =>
      _editorFiles.putIfAbsent(
        _key(tab.root, tab.path),
        () => WebworkEditorFile.yaml(fileSessionFor(tab), name: tab.name),
      ) as WebworkEditorFile<YamlEditorController>;

  WebworkEditorFile? _editorFileOf(WebworkFileTab tab) =>
      _editorFiles[_key(tab.root, tab.path)];

  /// The session for [tab]'s file, when one is open.
  @visibleForTesting
  ForgeFileSession? openSessionFor(WebworkFileTab tab) =>
      _sessions[_key(tab.root, tab.path)];

  /// Opens [path] of [root] in a tab and asks its editor to select the todo
  /// [todoId] (D36 §7.5).
  void openTodo(String root, String path, String todoId) {
    _pendingSelection[_key(root, path)] = todoId;
    app.workspace.openFile(root: root, path: path);
    notifyListeners();
  }

  /// The todo the editor of [tab] was asked to select; taken once.
  String? takeSelection(WebworkFileTab tab) =>
      _pendingSelection.remove(_key(tab.root, tab.path));

  Iterable<WebworkFileTab> get _fileTabs => [
        for (final pane in app.workspace.panes)
          for (final tab in pane.tabs)
            if (tab is WebworkFileTab) tab,
      ];

  /// Lets go of every session no tab shows any more.
  void _prune() {
    final open = {for (final t in _fileTabs) _key(t.root, t.path)};
    final gone = [
      for (final key in _sessions.keys)
        if (!open.contains(key)) key,
    ];
    for (final key in gone) {
      _editorFiles.remove(key)?.dispose();
    }
    for (final key in gone) {
      _sessions.remove(key)!
        ..removeListener(notifyListeners)
        ..dispose();
    }
    if (gone.isNotEmpty) notifyListeners();
  }

  /// A watch event (or a refresh on focus) is a reason to compare every
  /// open file with the disk (D36 §6.3).
  void _onBrowser() {
    for (final session in _sessions.values) {
      unawaited(session.checkExternal());
    }
  }

  @override
  Listenable get changes => this;

  @override
  Widget buildArea(BuildContext context) =>
      WebworkWorkspaceArea(browser: browser, pickFolder: pickFolder);

  @override
  Widget buildFileTab(BuildContext context, WebworkFileTab tab) =>
      WebworkFileTabView(
        key: ValueKey('${tab.root}/${tab.path}'),
        tab: tab,
        session: fileSessionFor(tab),
      );

  @override
  Future<bool> exists(String root, String path) {
    final tree = treeFor(root);
    return tree.exists(tree.uriOf(path));
  }

  @override
  bool isDirty(WebworkFileTab tab) => openSessionFor(tab)?.dirty ?? false;

  @override
  List<WebworkFileTab> get dirtyFiles {
    final seen = <String>{};
    return [
      for (final tab in _fileTabs)
        if ((openSessionFor(tab)?.dirty ?? false) &&
            seen.add(_key(tab.root, tab.path)))
          tab,
    ];
  }

  @override
  Future<bool> save(BuildContext context, WebworkFileTab tab) async {
    final session = openSessionFor(tab);
    if (session == null) return true;
    final outcome = await session.save();
    if (!context.mounted) return false;
    switch (outcome) {
      case ForgeFileSaveOutcome.saved:
      case ForgeFileSaveOutcome.clean:
        return true;
      case ForgeFileSaveOutcome.conflict:
        _say(context, '"${tab.name}" changed on disk. Choose in the bar above '
            'the file before saving.');
        return false;
      case ForgeFileSaveOutcome.refused:
        if (session.readOnlyReason != null) {
          _say(context, session.readOnlyReason!);
        }
        return false;
    }
  }

  @override
  Future<bool> settle(BuildContext context, WebworkFileTab tab) async {
    final session = openSessionFor(tab);
    if (session == null || !session.dirty) return true;
    final labels = [
      for (final entry in session.history.reversed.take(10)) entry.label,
    ];
    final choice =
        await showWebworkDirtyFileDialog(context, tab.name, changes: labels);
    if (!context.mounted) return false;
    switch (choice) {
      case WebworkDirtyChoice.cancel:
        return false;
      case WebworkDirtyChoice.discard:
        session.discard();
        return true;
      case WebworkDirtyChoice.save:
        return save(context, tab);
    }
  }

  @override
  Future<bool> mayClose(BuildContext context, WebworkFileTab tab) async {
    final others = _fileTabs
        .where((t) => !identical(t, tab) && t.sameFile(tab))
        .length;
    if (others > 0) return true;
    return settle(context, tab);
  }

  @override
  bool canUndo(WebworkFileTab tab) =>
      _editorFileOf(tab)?.canUndo ?? openSessionFor(tab)?.canUndo ?? false;

  @override
  bool canRedo(WebworkFileTab tab) =>
      _editorFileOf(tab)?.canRedo ?? openSessionFor(tab)?.canRedo ?? false;

  @override
  Future<void> undo(BuildContext context, WebworkFileTab tab) =>
      _step(context, tab, redo: false);

  @override
  Future<void> redo(BuildContext context, WebworkFileTab tab) =>
      _step(context, tab, redo: true);

  Future<void> _step(BuildContext context, WebworkFileTab tab,
      {required bool redo}) async {
    if (_editorFileOf(tab) case final file?) {
      redo ? file.redo() : file.undo();
      return;
    }
    final session = openSessionFor(tab);
    if (session == null) return;
    try {
      await (redo ? session.redo() : session.undo());
    } on StateError catch (e) {
      if (context.mounted) _say(context, e.message);
    } on TomFileConflict catch (e) {
      if (context.mounted) {
        final path = session.fileSystem.pathOf(e.uri) ?? e.uri.path;
        _say(context, '$path changed on disk since; the step was not '
            '${redo ? 'redone' : 'undone'}.');
      }
    }
  }

  void _say(BuildContext context, String message) => tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'workspace-history',
        message: message,
      );

  /// The absolute path of [tab]'s file.
  String absolutePath(WebworkFileTab tab) =>
      p.joinAll([tab.root, ...tab.path.split('/')]);

  @override
  void dispose() {
    app.workspace.removeListener(_prune);
    browser.removeListener(_onBrowser);
    for (final file in _editorFiles.values) {
      file.dispose();
    }
    _editorFiles.clear();
    for (final session in _sessions.values) {
      session
        ..removeListener(notifyListeners)
        ..dispose();
    }
    _sessions.clear();
    super.dispose();
  }
}

/// Gives [app] a Workspace area over [browser] (D36 §1.3), the file editors
/// this package carries — the todo-file editor (D36 §7), Markdown in
/// Webwork's rich editor and Forge's Markdown editor (D36 §8), YAML in
/// Forge's YAML editor, and the text and `.env` editors (D36 §9) — and the
/// quest view (D36 §11). What a composition
/// root that has a local file system calls. A root that does not call it — the
/// browser root, the Forge host — has no Workspace area (D36 §12).
WebworkLocalWorkspaceHost registerWebworkWorkspace(
  WebworkAppState app, {
  required WebworkWorkspaceBrowser browser,
  Future<String?> Function()? pickFolder,
  DateTime Function()? clock,
  TomSchemaReader? readSchema,
}) {
  final host = WebworkLocalWorkspaceHost(
    app: app,
    browser: browser,
    pickFolder: pickFolder,
    clock: clock,
    readSchema: readSchema,
  );
  app.workspaceHost = host;
  app.fileEditors
    ..register(
      WebworkFileKind.todoFile,
      (context, tab) => TomTodoFileEditor(
        host: WebworkTodoFileTabHost(workspace: host, tab: tab),
      ),
    )
    ..register(
      WebworkFileKind.markdown,
      (context, tab) => WebworkMarkdownFileView(
        host: WebworkFileTabHost(workspace: host, tab: tab),
        file: host.markdownFileFor(tab),
      ),
    )
    ..register(
      WebworkFileKind.yaml,
      (context, tab) => WebworkYamlFileView(file: host.yamlFileFor(tab)),
    )
    ..register(
      WebworkFileKind.env,
      (context, tab) => TomEnvFileEditor(
        host: WebworkFileTabHost(workspace: host, tab: tab),
      ),
    )
    ..register(
      WebworkFileKind.text,
      (context, tab) => TomTextFileEditor(
        host: WebworkFileTabHost(workspace: host, tab: tab),
      ),
    );
  app.paneViews.register(WebworkPaneView(
    id: webworkQuestViewId,
    title: (tab) => 'Quest: ${p.basename(tab.path.isEmpty ? tab.root : tab.path)}',
    build: (context, tab) => WebworkQuestView(
      key: ValueKey('quest-view-${tab.root}/${tab.path}'),
      host: host,
      tab: tab,
    ),
  ));
  return host;
}
