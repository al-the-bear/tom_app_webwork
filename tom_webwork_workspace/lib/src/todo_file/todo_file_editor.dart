/// D36 §7: the todo-file editor — a `*.todo.yaml` file as a list of todos,
/// edited with the D8 row and details editor, with a board over the file and
/// an aggregate over every todo file under the root.
///
/// One implementation, two hosts (§7.2): the row, its menu and the details
/// editor are `tom_webwork_todos`'s, exactly as a todo section draws them. The
/// difference is where a change goes — here, a text edit through the file's
/// session, one history entry per gesture.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import '../file_tab_view.dart';
import '../yaml/yaml_file_editor.dart';
import '../workspace_host.dart';
import 'todo_aggregate.dart';
import 'todo_file.dart';
import 'todo_file_board.dart';
import 'todo_file_controller.dart';
import 'todo_ids.dart';
import 'todo_relocation.dart';
import 'todo_transfer_file.dart';

/// The three views of a todo file (D36 §7.5).
enum WebworkTodoFileView { list, board, aggregate, source }

/// A todo file's editor, inside its file tab.
class WebworkTodoFileEditor extends StatefulWidget {
  const WebworkTodoFileEditor({
    super.key,
    required this.host,
    required this.tab,
  });

  final WebworkLocalWorkspaceHost host;
  final WebworkFileTab tab;

  @override
  State<WebworkTodoFileEditor> createState() => _TodoFileEditorState();
}

class _TodoFileEditorState extends State<WebworkTodoFileEditor> {
  WebworkTodoFileController? _controller;
  WebworkTodoFileView _view = WebworkTodoFileView.list;
  String? _selected;

  /// D36 §10: whether rows show their selection control, and which are in it.
  bool _selecting = false;
  final Set<String> _selection = {};

  // The list's filters (D8 §4).
  WebworkTodoStatus? _status;
  bool _hideDone = false;
  final TextEditingController _query = TextEditingController();

  final Map<String, TextEditingController> _titles = {};
  final Map<String, FocusNode> _focus = {};
  final Map<String, GlobalKey> _rowKeys = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = WebworkFileSessionScope.of(context);
    if (_controller?.session != session) {
      if (_controller?.session.beforeSave == _beforeSave) {
        _controller!.session.beforeSave = null;
      }
      _controller?.dispose();
      _controller = WebworkTodoFileController(
        session: session,
        absolutePath: widget.host.absolutePath(widget.tab),
        validator: widget.host.validator,
        relocator: widget.host.relocator,
        clock: widget.host.clock,
        author: () => TomIdentity.attributionOf(widget.host.app.authorId),
      );
      session.beforeSave = _beforeSave;
    }
    final select = widget.host.takeSelection(widget.tab);
    if (select != null) {
      _selected = select;
      _view = WebworkTodoFileView.list;
      _clearFilters();
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(select));
    }
  }

  @override
  void dispose() {
    final controller = _controller;
    if (controller != null && controller.session.beforeSave == _beforeSave) {
      controller.session.beforeSave = null;
    }
    controller?.dispose();
    _query.dispose();
    for (final c in _titles.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  void _clearFilters() {
    _status = null;
    _hideDone = false;
    _query.clear();
  }

  void _reveal(String id) {
    final ctx = _rowKeys[id]?.currentContext;
    if (ctx != null) {
      unawaited(Scrollable.ensureVisible(ctx,
          duration: const Duration(milliseconds: 200), alignment: 0.3));
    }
  }

  /// D36 §7.3: a save is refused while the file is invalid, unless the user
  /// insists after reading what is wrong.
  Future<bool> _beforeSave() async {
    final validation = await _controller?.validateNow();
    if (validation == null || validation.valid || !mounted) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-todo-file-invalid'),
        title: const Text('This file does not validate'),
        content: SizedBox(
          width: 480,
          child: ListView(
            shrinkWrap: true,
            children: [
              Text(validation.schemaPath == null
                  ? 'The todo model\'s rules refuse it:'
                  : 'The schema ${validation.schemaPath} refuses it:'),
              const SizedBox(height: 8),
              for (final issue in validation.issues.take(20))
                Text('• $issue',
                    style: Theme.of(context).textTheme.bodySmall),
              if (validation.issues.length > 20)
                Text('… and ${validation.issues.length - 20} more.'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-todo-file-save-anyway'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save anyway'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller!;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final file = controller.file;
        if (file == null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'This is not a todo file the editor can read: '
                '${controller.parseError ?? 'unknown reason'}.',
                key: const Key('webwork-todo-file-unreadable'),
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return Column(
          key: const Key('webwork-todo-file-editor'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _toolbar(context, controller),
            if (_view == WebworkTodoFileView.list ||
                _view == WebworkTodoFileView.board)
              _HeaderPanel(controller: controller),
            if (_view != WebworkTodoFileView.source)
              _FileIssues(controller: controller),
            const Divider(height: 1),
            Expanded(
              child: switch (_view) {
                WebworkTodoFileView.list => _list(context, controller, file),
                WebworkTodoFileView.board => WebworkTodoFileBoard(
                    controller: controller,
                    board: widget.host.browser.boardFor(controller.absolutePath),
                    onBoardChanged: (board) => unawaited(widget.host.browser
                        .setBoard(controller.absolutePath, board)),
                    key: const Key('webwork-todo-file-board'),
                  ),
                WebworkTodoFileView.aggregate => WebworkTodoAggregateView(
                    host: widget.host,
                    root: widget.tab.root,
                  ),
                WebworkTodoFileView.source => WebworkYamlFileEditor(
                    host: widget.host,
                    tab: widget.tab,
                  ),
              },
            ),
          ],
        );
      },
    );
  }

  Widget _toolbar(BuildContext context, WebworkTodoFileController controller) {
    final validation = controller.validation;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<WebworkTodoFileView>(
            key: const Key('webwork-todo-file-view'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: WebworkTodoFileView.list,
                icon: Icon(Icons.checklist, size: 16),
                label: Text('List'),
              ),
              ButtonSegment(
                value: WebworkTodoFileView.board,
                icon: Icon(Icons.view_kanban_outlined, size: 16),
                label: Text('Board'),
              ),
              ButtonSegment(
                value: WebworkTodoFileView.aggregate,
                icon: Icon(Icons.folder_copy_outlined, size: 16),
                label: Text('All files'),
              ),
              ButtonSegment(
                value: WebworkTodoFileView.source,
                icon: Icon(Icons.code, size: 16),
                label: Text('Source'),
              ),
            ],
            selected: {_view},
            onSelectionChanged: (v) => setState(() => _view = v.first),
          ),
          if (_view == WebworkTodoFileView.list ||
              _view == WebworkTodoFileView.board)
            FilledButton.tonalIcon(
              key: const Key('webwork-todo-file-add'),
              onPressed: controller.editable
                  ? () => unawaited(_addTodo(context, controller))
                  : null,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add todo'),
            ),
          if (validation != null && _view != WebworkTodoFileView.source)
            Tooltip(
              message: validation.schemaPath == null
                  ? (validation.note ?? 'Checked against the todo model')
                  : 'Checked against ${validation.schemaPath}',
              child: Chip(
                key: const Key('webwork-todo-file-validity'),
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  validation.valid
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                  size: 16,
                  color: validation.valid ? scheme.primary : scheme.error,
                ),
                label: Text(validation.valid
                    ? 'Valid'
                    : '${validation.issues.length} '
                        '${validation.issues.length == 1 ? 'problem' : 'problems'}'),
              ),
            ),
          if (controller.session.readOnlyReason != null)
            Text(controller.session.readOnlyReason!),
        ],
      ),
    );
  }

  // ── List ────────────────────────────────────────────────────────────────

  bool get _filtered =>
      _status != null || _hideDone || _query.text.trim().isNotEmpty;

  bool _matches(WebworkTodo todo) {
    if (_status != null && todo.status != _status) return false;
    if (_hideDone && todo.isDone) return false;
    final q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    return todo.id.toLowerCase().contains(q) ||
        todo.title.toLowerCase().contains(q) ||
        (todo.description ?? '').toLowerCase().contains(q) ||
        todo.tags.any((t) => t.toLowerCase().contains(q));
  }

  Widget _list(
    BuildContext context,
    WebworkTodoFileController controller,
    WebworkTodoFile file,
  ) {
    final entries = [
      for (final e in file.entries)
        if (e.todo == null || _matches(e.todo!)) e,
    ];
    // A wrap rather than a row: in a pane half a window wide the filters and
    // the transfer bar do not fit one line.
    final filters = Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          SizedBox(
            width: 220,
            child: TextField(
              key: const Key('webwork-todo-file-search'),
              controller: _query,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Filter by id, title, tag',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          DropdownButton<WebworkTodoStatus?>(
            key: const Key('webwork-todo-file-status-filter'),
            value: _status,
            hint: const Text('Any status'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Any status')),
              for (final s in WebworkTodoStatus.values)
                DropdownMenuItem(value: s, child: Text(s.wire)),
            ],
            onChanged: (v) => setState(() => _status = v),
          ),
          FilterChip(
            label: const Text('Hide done'),
            selected: _hideDone,
            onSelected: (v) => setState(() => _hideDone = v),
          ),
          Text('${entries.length} of ${file.entries.length}',
              style: Theme.of(context).textTheme.labelSmall),
          WebworkTodoTransferBar(
            selecting: _selecting,
            selectedCount: _selection.length,
            onToggleSelecting: () => setState(() {
              _selecting = !_selecting;
              if (!_selecting) _selection.clear();
            }),
            onCut: _selection.isEmpty || !controller.editable
                ? null
                : () => unawaited(_cut(controller, _idsFor(file, null))),
            onCopy: _selection.isEmpty
                ? null
                : () => unawaited(_copy(controller, _idsFor(file, null))),
            onPaste: controller.editable
                ? () => unawaited(_paste(context, controller))
                : null,
          ),
        ],
      ),
    );
    Widget droppable(Widget child) => !controller.editable
        ? child
        : WebworkTodoDropZone(
            key: const Key('webwork-todo-file-drop'),
            onDrop: (t, copy) => _onDrop(context, controller, t, copy),
            child: child,
          );
    if (file.entries.isEmpty) {
      return Column(children: [
        filters,
        Expanded(
          child: droppable(
              const Center(child: Text('No todos in this file yet.'))),
        ),
      ]);
    }
    final reorderable = !_filtered && controller.editable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        filters,
        Expanded(
          child: droppable(ReorderableListView.builder(
            key: const Key('webwork-todo-file-list'),
            buildDefaultDragHandles: false,
            itemCount: entries.length,
            onReorderItem: (from, to) {
              if (!reorderable) return;
              controller.move(entries[from].index, entries[to].index);
            },
            itemBuilder: (context, i) =>
                _row(context, controller, file, entries[i],
                    reorderable ? i : null),
          )),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    WebworkTodoFileController controller,
    WebworkTodoFile file,
    WebworkTodoFileEntry entry,
    int? index,
  ) {
    final key = _rowKeys.putIfAbsent(entry.id, GlobalKey.new);
    final scheme = Theme.of(context).colorScheme;
    final issues = controller.validation?.forTodo(entry.index) ?? const [];
    final todo = entry.todo;
    final Widget body;
    if (todo == null) {
      body = ListTile(
        dense: true,
        leading: Icon(Icons.error_outline, color: scheme.error),
        title: Text(entry.id.isEmpty ? 'Todo ${entry.index + 1}' : entry.id),
        subtitle: Text('Shown, not edited: ${entry.error}'),
      );
    } else {
      final title = _titles.putIfAbsent(
          entry.id, () => TextEditingController(text: todo.title));
      final focus = _focus.putIfAbsent(entry.id, FocusNode.new);
      if (!focus.hasFocus && title.text != todo.title) title.text = todo.title;
      final editable = controller.editable;
      body = WebworkTodoRow(
        index: index,
        item: todo,
        readOnly: !editable,
        controller: title,
        focusNode: focus,
        onToggleDone: () => controller.toggleDone(entry.index),
        onCommitTitle: (text) {
          if (text.trim() != todo.title) controller.retitle(entry.index, text);
        },
        onDetails: () => unawaited(_details(context, controller, file, entry)),
        onArchive: controller.relocationRefusal(
                    entry.index, WebworkTodoRelocationKind.archive) ==
                null
            ? () => unawaited(_relocate(context, controller, entry,
                WebworkTodoRelocationKind.archive))
            : null,
        onDelete: controller.relocationRefusal(
                    entry.index, WebworkTodoRelocationKind.delete) ==
                null
            ? () => unawaited(_relocate(context, controller, entry,
                WebworkTodoRelocationKind.delete))
            : null,
        selected: _selecting ? _selection.contains(entry.id) : null,
        onSelectedChanged: (on) => setState(() {
          if (on) {
            _selection.add(entry.id);
          } else {
            _selection.remove(entry.id);
          }
        }),
        onCut: editable
            ? () => unawaited(_cut(controller, _idsFor(file, entry.id)))
            : null,
        onCopy: () => unawaited(_copy(controller, _idsFor(file, entry.id))),
        dragHandle: editable
            ? WebworkTodoDragHandle(
                key: Key('webwork-todo-file-drag-${entry.id}'),
                transfer: () =>
                    _moveOf(controller, file, _idsFor(file, entry.id), drag: true),
                label: _idsFor(file, entry.id).length == 1
                    ? todo.title
                    : '${_idsFor(file, entry.id).length} todos',
              )
            : null,
      );
    }
    return Container(
      key: ValueKey('webwork-todo-file-row-${entry.id}-${entry.index}'),
      color: _selected == entry.id ? scheme.secondaryContainer : null,
      child: Column(
        key: key,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  entry.id,
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          body,
          for (final issue in issues)
            Padding(
              padding: const EdgeInsets.fromLTRB(48, 0, 8, 4),
              child: Text(
                '${issue.path.isEmpty ? '' : '${issue.path.substring(1)}: '}'
                '${issue.message}',
                key: Key('webwork-todo-file-issue-${entry.index}'),
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  // ── moving and copying (D36 §10) ────────────────────────────────────────

  WebworkTodoTransferSource _source(WebworkTodoFileController controller) =>
      WebworkTodoTransferSource(
        kind: WebworkTodoTransferSourceKind.file,
        label: widget.tab.path,
        filePath: widget.host.absolutePath(widget.tab),
      );

  /// The ids a gesture on [id] acts on: the selection when the todo is in
  /// it, the todo alone otherwise; the selection with no todo named.
  List<String> _idsFor(WebworkTodoFile file, String? id) {
    if (id == null || _selection.contains(id)) {
      return [for (final t in file.todos) if (_selection.contains(t.id)) t.id];
    }
    return [id];
  }

  WebworkTodoTransfer _moveOf(
    WebworkTodoFileController controller,
    WebworkTodoFile file,
    List<String> ids, {
    bool drag = false,
  }) {
    final moved = [for (final t in file.todos) if (ids.contains(t.id)) t];
    final idSet = ids.toSet();
    return WebworkTodoTransfer(todos: moved, source: _source(controller))
        .asMove(
      links: webworkTodoTransferLinks(moved: moved, remaining: file.todos),
      removeFromSource: drag
          ? () {
              if (!mounted) return;
              controller.removeMany(idSet,
                  idSet.length == 1 ? 'Move todo out' : 'Move ${idSet.length} todos out');
              setState(() => _selection.removeAll(idSet));
            }
          : null,
    );
  }

  Future<void> _copy(
      WebworkTodoFileController controller, List<String> ids) async {
    final file = controller.file;
    if (file == null || ids.isEmpty) return;
    await WebworkTodoClipboard.instance.put(WebworkTodoTransfer(
      todos: [for (final t in file.todos) if (ids.contains(t.id)) t],
      source: _source(controller),
    ));
  }

  Future<void> _cut(
      WebworkTodoFileController controller, List<String> ids) async {
    final file = controller.file;
    if (file == null || ids.isEmpty || !controller.editable) return;
    await WebworkTodoClipboard.instance.put(_moveOf(controller, file, ids));
    if (!mounted) return;
    controller.removeMany(
        ids.toSet(), ids.length == 1 ? 'Cut `${ids.single}`' : 'Cut ${ids.length} todos');
    setState(() => _selection.removeAll(ids));
  }

  Future<void> _paste(
      BuildContext context, WebworkTodoFileController controller) async {
    final transfer = await WebworkTodoClipboard.instance.read();
    if (!context.mounted) return;
    if (transfer == null) {
      webworkShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'todo-clipboard',
        message: 'The clipboard holds no todos.',
      );
      return;
    }
    if (await _receive(context, controller, transfer)) {
      WebworkTodoClipboard.instance.pasted();
    }
  }

  void _onDrop(BuildContext context, WebworkTodoFileController controller,
      WebworkTodoTransfer transfer, bool copy) {
    // Within one file a plain drag is a reorder, which the list's own handle
    // does; only a copy lands here.
    // From this file's own board, too: the todo is already here.
    if (transfer.source.filePath == widget.host.absolutePath(widget.tab) &&
        !copy) {
      return;
    }
    unawaited(
        _receive(context, controller, copy ? transfer.asCopy() : transfer));
  }

  /// Puts [transfer]'s todos into this file after the selected todo, once
  /// the user confirmed the base id: one history entry here, and for a
  /// dragged move one at the source. Answers whether it landed.
  Future<bool> _receive(BuildContext context,
      WebworkTodoFileController controller, WebworkTodoTransfer transfer) async {
    final todos = await webworkReceiveTodosIntoFile(
        context, controller, transfer,
        after: _selected);
    if (todos == null || !mounted) return false;
    setState(() {
      _selected = todos.last.id;
      _clearFilters();
    });
    return true;
  }

  Future<void> _details(
    BuildContext context,
    WebworkTodoFileController controller,
    WebworkTodoFile file,
    WebworkTodoFileEntry entry,
  ) async {
    final edited = await showWebworkTodoDetails(
      context,
      todo: entry.todo!.copy(),
      candidates: [
        for (final other in file.todos)
          if (other.id != entry.id)
            WebworkTodoCandidate(
              id: other.id,
              title: other.title,
              where: controller.fileName,
            ),
      ],
      author: controller.author(),
    );
    if (edited == null || !mounted) return;
    final current = controller.file?.entryFor(entry.id);
    if (current == null) return;
    controller.write(current.index, edited, 'Edit `${entry.id}`');
  }

  Future<void> _relocate(
    BuildContext context,
    WebworkTodoFileController controller,
    WebworkTodoFileEntry entry,
    WebworkTodoRelocationKind kind,
  ) async {
    final sibling = webworkTodoSiblingName(controller.fileName, kind);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: Key('webwork-todo-file-confirm-${kind.name}'),
        title: Text('${kind.verb} `${entry.id}`?'),
        content: Text(
          '${kind == WebworkTodoRelocationKind.archive ? 'The todo moves to' : 'The todo moves to'} '
          '$sibling, stamped "${kind.stamp}: ${WebworkTodo.encodeDate(controller.today)}". '
          '${controller.session.dirty ? 'Your other unsaved changes to this file are saved first. ' : ''}'
          'This writes the files now; Undo moves it back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-todo-file-relocate'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(kind.verb),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (controller.session.dirty &&
          !await widget.host.save(context, widget.tab)) {
        return;
      }
      final current = controller.file?.entryFor(entry.id);
      if (current == null) return;
      await controller.relocate(current.index, kind);
      webworkShowNotice(
        messenger,
        kind: 'todo-relocation',
        message: '${kind == WebworkTodoRelocationKind.archive ? 'Archived' : 'Deleted'} '
            '`${entry.id}` to $sibling.',
      );
    } on Object catch (e) {
      webworkShowNotice(messenger, kind: 'todo-relocation', message: '$e');
    }
  }

  Future<void> _addTodo(
    BuildContext context,
    WebworkTodoFileController controller,
  ) async {
    final ids = await controller.folderIds();
    if (!context.mounted) return;
    final todo = await showDialog<WebworkTodo>(
      context: context,
      builder: (context) => _AddTodoDialog(
        controller: controller,
        folderIds: ids,
      ),
    );
    if (todo == null || !mounted) return;
    controller.add(todo);
    setState(() {
      _selected = todo.id;
      _clearFilters();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(todo.id));
  }
}

/// D36 §7.1: the file-level keys, shown and edited above the list.
class _HeaderPanel extends StatelessWidget {
  const _HeaderPanel({required this.controller});

  final WebworkTodoFileController controller;

  @override
  Widget build(BuildContext context) {
    final header = controller.file!.header;
    final editable = controller.editable;
    String text(String key) => header[key]?.toString() ?? '';
    Widget field(String key, String label, {double width = 160}) => SizedBox(
          width: width,
          child: _CommitField(
            key: Key('webwork-todo-file-header-$key'),
            label: label,
            value: text(key),
            enabled: editable,
            onCommit: (v) =>
                controller.setFileKey(key, v.trim().isEmpty ? null : v.trim()),
          ),
        );
    final scope = header['scope'];
    final references = header['references'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          field('quest', 'Quest'),
          field('author', 'Author'),
          field('created', 'Created', width: 110),
          field('updated', 'Updated', width: 110),
          TextButton.icon(
            key: const Key('webwork-todo-file-header-more'),
            onPressed: editable
                ? () => unawaited(_editScope(context, controller))
                : null,
            icon: const Icon(Icons.tune, size: 16),
            label: Text([
              if (scope is Map && scope.isNotEmpty) 'Scope',
              if (references is List && references.isNotEmpty)
                '${references.length} references',
            ].join(', ').ifEmpty('Scope and references…')),
          ),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// The file's scope and references in one dialog.
Future<void> _editScope(
  BuildContext context,
  WebworkTodoFileController controller,
) async {
  final header = controller.file!.header;
  final scopeMap = header['scope'];
  final scope = scopeMap is Map
      ? WebworkTodoScope.fromMap(scopeMap)
      : WebworkTodoScope();
  final refs = [
    for (final r in (header['references'] as List? ?? const []))
      if (r is Map) WebworkTodoReference.fromMap(r),
  ];
  final project = TextEditingController(text: scope.project ?? '');
  final module = TextEditingController(text: scope.module ?? '');
  final area = TextEditingController(text: scope.area ?? '');
  final files = TextEditingController(text: scope.files.join('\n'));
  final references = TextEditingController(text: [
    for (final r in refs)
      [r.path ?? r.url ?? '', if (r.description != null) r.description]
          .join(' — '),
  ].join('\n'));
  try {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('webwork-todo-file-scope-dialog'),
        title: const Text('Scope and references'),
        content: SizedBox(
          width: 520,
          child: ListView(
            shrinkWrap: true,
            children: [
              TextField(
                  controller: project,
                  decoration: const InputDecoration(labelText: 'Project')),
              TextField(
                  controller: module,
                  decoration: const InputDecoration(labelText: 'Module')),
              TextField(
                  controller: area,
                  decoration: const InputDecoration(labelText: 'Area')),
              TextField(
                controller: files,
                maxLines: 4,
                minLines: 2,
                decoration:
                    const InputDecoration(labelText: 'Files, one per line'),
              ),
              TextField(
                key: const Key('webwork-todo-file-references'),
                controller: references,
                maxLines: 6,
                minLines: 2,
                decoration: const InputDecoration(
                  labelText: 'References, one per line',
                  helperText: 'A path or URL, then " — " and a description',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-todo-file-scope-apply'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    String? or(String v) => v.trim().isEmpty ? null : v.trim();
    final nextScope = WebworkTodoScope(
      project: or(project.text),
      projects: scope.projects,
      module: or(module.text),
      area: or(area.text),
      files: [
        for (final f in files.text.split('\n'))
          if (f.trim().isNotEmpty) f.trim(),
      ],
      path: scope.path,
    );
    final nextRefs = [
      for (final line in references.text.split('\n'))
        if (line.trim().isNotEmpty) _reference(line.trim()),
    ];
    final file = controller.file!;
    var text = file.withFileKey(
        'scope', nextScope.isEmpty ? null : nextScope.toMap());
    text = WebworkTodoFile.parse(text).withFileKey('references',
        nextRefs.isEmpty ? null : [for (final r in nextRefs) r.toMap()]);
    if (text != controller.session.text) {
      controller.session.edit(text, 'Edit the file\'s scope and references');
    }
  } finally {
    for (final c in [project, module, area, files, references]) {
      c.dispose();
    }
  }
}

WebworkTodoReference _reference(String line) {
  final parts = line.split(' — ');
  final target = parts.first.trim();
  final description =
      parts.length > 1 ? parts.sublist(1).join(' — ').trim() : null;
  final url = Uri.tryParse(target)?.hasScheme ?? false;
  return WebworkTodoReference(
    path: url ? null : target,
    url: url ? target : null,
    description: description,
  );
}

/// The file-level problems — those no single todo carries.
class _FileIssues extends StatelessWidget {
  const _FileIssues({required this.controller});

  final WebworkTodoFileController controller;

  @override
  Widget build(BuildContext context) {
    final validation = controller.validation;
    final issues = validation?.fileIssues.toList() ?? const [];
    final note = validation?.note;
    if (issues.isEmpty && note == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (note != null)
            Text(note, style: Theme.of(context).textTheme.bodySmall),
          for (final issue in issues)
            Text(issue.message,
                key: const Key('webwork-todo-file-file-issue'),
                style: TextStyle(color: scheme.error, fontSize: 12)),
        ],
      ),
    );
  }
}

/// A text field that reports its value when the user commits it — Enter or
/// leaving the field — and shows the stored value otherwise.
class _CommitField extends StatefulWidget {
  const _CommitField({
    super.key,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onCommit,
  });

  final String label;
  final String value;
  final bool enabled;
  final ValueChanged<String> onCommit;

  @override
  State<_CommitField> createState() => _CommitFieldState();
}

class _CommitFieldState extends State<_CommitField> {
  late final TextEditingController _text =
      TextEditingController(text: widget.value);
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_CommitField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && _text.text != widget.value) {
      _text.text = widget.value;
    }
  }

  void _commit() {
    if (_text.text != widget.value) widget.onCommit(_text.text);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _text,
        focusNode: _focus,
        enabled: widget.enabled,
        decoration: InputDecoration(isDense: true, labelText: widget.label),
        onSubmitted: (_) => _commit(),
      );
}

/// D36 §7.3: a new todo — its id by the date-code convention, with the
/// stem-reuse warning, its title and description.
class _AddTodoDialog extends StatefulWidget {
  const _AddTodoDialog({required this.controller, required this.folderIds});

  final WebworkTodoFileController controller;
  final Set<String> folderIds;

  @override
  State<_AddTodoDialog> createState() => _AddTodoDialogState();
}

class _AddTodoDialogState extends State<_AddTodoDialog> {
  late final TextEditingController _base = TextEditingController(
      text: widget.controller.suggestedBase(widget.folderIds));
  final TextEditingController _title = TextEditingController();
  final TextEditingController _description = TextEditingController();

  @override
  void dispose() {
    _base.dispose();
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  String? get _id {
    final base = _base.text.trim();
    if (!webworkIsTodoBase(base)) return null;
    return webworkMintTodoId(base, widget.controller.clock(),
        slug: _title.text);
  }

  @override
  Widget build(BuildContext context) {
    final id = _id;
    final scheme = Theme.of(context).colorScheme;
    final duplicate = id != null && widget.folderIds.contains(id);
    final warning = id == null
        ? null
        : webworkStemReuseWarning(id, webworkStemReuse(id, widget.folderIds));
    final ready = id != null &&
        !duplicate &&
        _title.text.trim().isNotEmpty &&
        _description.text.trim().isNotEmpty;
    return AlertDialog(
      key: const Key('webwork-todo-file-add-dialog'),
      title: const Text('Add todo'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('webwork-todo-file-add-base'),
              controller: _base,
              decoration: const InputDecoration(
                labelText: 'Base id',
                helperText: 'Letters and digits; the date code is added',
              ),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              key: const Key('webwork-todo-file-add-title'),
              controller: _title,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Title'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              key: const Key('webwork-todo-file-add-description'),
              controller: _description,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(labelText: 'Description'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Text(
              id == null ? 'The base id is not valid.' : 'Id: $id',
              key: const Key('webwork-todo-file-add-id'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (duplicate)
              Text('This id is already used in this folder.',
                  style: TextStyle(color: scheme.error)),
            if (warning != null)
              Text(warning,
                  key: const Key('webwork-todo-file-add-warning'),
                  style: TextStyle(color: scheme.tertiary)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webwork-todo-file-add-confirm'),
          onPressed: !ready
              ? null
              : () => Navigator.pop(
                    context,
                    WebworkTodo(
                      id: id,
                      title: _title.text.trim(),
                      description: _description.text.trim(),
                    ),
                  ),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
