/// D36 §7: Webwork's host for `tom_todo_ui`'s todo-file editor — the
/// file tab's session, save and schemas ([WebworkFileTabHost]), and what
/// Webwork adds to the editor: the D8 board over the file, the aggregate over
/// the root's todo files, and moving todos between todo files and a
/// document's todo lists (D36 §10).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_file_session/tom_file_session.dart';
import 'package:tom_file_system/tom_file_system.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';

import '../file_tab_host.dart';
import '../workspace_host.dart';
import 'todo_file_board.dart';
import 'todo_transfer_file.dart';

/// The todo-file editor's host for one file tab.
class WebworkTodoFileTabHost extends WebworkFileTabHost
    implements TomTodoFileEditorHost {
  WebworkTodoFileTabHost({required super.workspace, required super.tab});

  @override
  TomTodoFileValidator get validator => workspace.validator;

  @override
  TomTodoRelocator get relocator => workspace.relocator;

  @override
  DateTime Function() get clock => workspace.clock;

  /// The D3 §1.2 identity's attribution, which a todo's `completed_by` and a
  /// decision's author record.
  @override
  String? author() => TomIdentity.attributionOf(workspace.app.authorId);

  @override
  String? takeSelection() => workspace.takeSelection(tab);

  @override
  Future<bool> save(BuildContext context) => workspace.save(context, tab);

  @override
  late final TomTodoAggregateSource aggregate = WebworkTodoAggregateSource(
    workspace: workspace,
    root: tab.root,
  );

  @override
  late final TomTodoFileTransfer transfer = WebworkTodoFileTransfer(
    label: tab.path,
    filePath: filePath,
  );

  /// The D8 board over the file, its columns kept in device settings beside
  /// the file rather than in it.
  @override
  Widget Function(BuildContext, TomTodoFileController) get board =>
      (context, controller) => WebworkTodoFileBoard(
        key: const Key('webwork-todo-file-board'),
        controller: controller,
        board: workspace.browser.boardFor(controller.absolutePath),
        onBoardChanged: (board) => unawaited(
          workspace.browser.setBoard(controller.absolutePath, board),
        ),
      );
}

/// The root's todo files, for the aggregate view.
class WebworkTodoAggregateSource implements TomTodoAggregateSource {
  WebworkTodoAggregateSource({required this.workspace, required this.root});

  final WebworkLocalWorkspaceHost workspace;

  /// The Workspace root the view lists.
  final String root;

  @override
  TomFileSystem get tree => workspace.treeFor(root);

  /// The root's `todoSiblings` choice: the last such rule of its filter, and
  /// shown when it states none — or when the root is not the current one.
  @override
  bool get includeSiblings {
    final browser = workspace.browser;
    if (browser.current?.path != root) return true;
    final rule = browser.filter.rules
        .whereType<ForgeTodoSiblingsRule>()
        .lastOrNull;
    return rule?.show ?? true;
  }

  @override
  void openTodo(String path, String id) => workspace.openTodo(root, path, id);
}

/// Moving and copying todos between a todo file and the other places D36 §10
/// knows — another todo file, a C3 todo list, a C4 board — over Webwork's
/// transfer model ([WebworkTodoTransfer]) and clipboard.
class WebworkTodoFileTransfer implements TomTodoFileTransfer {
  WebworkTodoFileTransfer({required this.label, required this.filePath});

  /// How the file is named in a transfer's references.
  final String label;

  /// The file's absolute path — what tells a drop from this file itself.
  final String filePath;

  WebworkTodoTransferSource get _source => WebworkTodoTransferSource(
    kind: WebworkTodoTransferSourceKind.file,
    label: label,
    filePath: filePath,
  );

  List<TomItem> _todos(TomTodoFileController controller, List<String> ids) => [
    for (final t in controller.file?.items ?? const <TomItem>[])
      if (ids.contains(t.id)) t,
  ];

  WebworkTodoTransfer _move(
    TomTodoFileController controller,
    List<String> ids, {
    VoidCallback? removeFromSource,
  }) {
    final moved = _todos(controller, ids);
    return WebworkTodoTransfer(todos: moved, source: _source).asMove(
      links: webworkTodoTransferLinks(
        moved: moved,
        remaining: controller.file?.items ?? const [],
      ),
      removeFromSource: removeFromSource,
    );
  }

  @override
  Widget bar({
    required bool selecting,
    required int selectedCount,
    required VoidCallback onToggleSelecting,
    required VoidCallback? onCut,
    required VoidCallback? onCopy,
    required VoidCallback? onPaste,
  }) => WebworkTodoTransferBar(
    selecting: selecting,
    selectedCount: selectedCount,
    onToggleSelecting: onToggleSelecting,
    onCut: onCut,
    onCopy: onCopy,
    onPaste: onPaste,
  );

  @override
  Future<void> copy(TomTodoFileController controller, List<String> ids) =>
      WebworkTodoClipboard.instance.put(
        WebworkTodoTransfer(todos: _todos(controller, ids), source: _source),
      );

  @override
  Future<void> cut(TomTodoFileController controller, List<String> ids) =>
      WebworkTodoClipboard.instance.put(_move(controller, ids));

  @override
  Future<List<TomItem>?> paste(
    BuildContext context,
    TomTodoFileController controller, {
    String? after,
  }) async {
    final transfer = await WebworkTodoClipboard.instance.read();
    if (!context.mounted) return null;
    if (transfer == null) {
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'todo-clipboard',
        message: 'The clipboard holds no todos.',
      );
      return null;
    }
    final todos = await webworkReceiveTodosIntoFile(
      context,
      controller,
      transfer,
      after: after,
    );
    if (todos != null) WebworkTodoClipboard.instance.pasted();
    return todos;
  }

  @override
  Widget dragHandle({
    required TomTodoFileController controller,
    required List<String> ids,
    required String label,
    required VoidCallback movedOut,
  }) => WebworkTodoDragHandle(
    key: Key('webwork-todo-file-drag-${ids.first}'),
    transfer: () => _move(controller, ids, removeFromSource: movedOut),
    label: label,
  );

  @override
  Widget dropZone({
    required BuildContext context,
    required TomTodoFileController controller,
    required Widget child,
    required String? Function() after,
    required void Function(List<TomItem> todos) landed,
  }) => WebworkTodoDropZone(
    key: const Key('webwork-todo-file-drop'),
    onDrop: (transfer, copy) {
      // Within one file a plain drag is a reorder, which the list's own
      // handle does — from this file's own board too; only a copy lands.
      if (transfer.source.filePath == filePath && !copy) return;
      unawaited(() async {
        final todos = await webworkReceiveTodosIntoFile(
          context,
          controller,
          copy ? transfer.asCopy() : transfer,
          after: after(),
        );
        if (todos != null) landed(todos);
      }());
    },
    child: child,
  );
}
