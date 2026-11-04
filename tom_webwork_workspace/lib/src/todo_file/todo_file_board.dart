/// D36 §7.5: the D8 §7 board over a todo file.
///
/// The board is `tom_webwork_todos`'s, not a copy: it is drawn over an
/// in-memory document holding the file's todos in one todo section and a
/// kanban section with a column per status (the D8 columns a file states
/// none of). Every write the board makes — a card dropped into another
/// column, an edit in its overlay — lands on that document through the D2
/// mutation API as it would for a section, and the change stream carries it
/// back here, where it becomes one text edit on the file: one history entry,
/// every other todo's bytes kept.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import 'todo_transfer_file.dart';

const String _rootId = '00000000-0000-4000-8000-0000000d3601';
const String _todosId = '00000000-0000-4000-8000-0000000d3602';
const String _boardId = '00000000-0000-4000-8000-0000000d3603';

/// The default board's columns: one per D8 status, in the order work moves.
const List<(String, String)> webworkTodoFileBoardColumns = [
  ('To do', 'not-started'),
  ('In progress', 'in-progress'),
  ('Blocked', 'blocked'),
  ('Decision needed', 'decision-needed'),
  ('Done', 'completed'),
  ('Cancelled', 'cancelled'),
];

/// A deep copy of a board body, so the in-memory document and the settings
/// that keep the board never share a map.
Map<String, Object?>? _copy(Map<String, Object?>? board) => board == null
    ? null
    : (jsonDecode(jsonEncode(board)) as Map).cast<String, Object?>();

/// The board a todo file shows until the user changes its columns.
Map<String, Object?> webworkTodoFileDefaultBoard() => {
      'columns': [
        for (final (name, status) in webworkTodoFileBoardColumns)
          {
            'name': name,
            'match': {'status': status},
          },
      ],
    };

/// The board over [controller]'s file.
///
/// A todo file has no place for a board, so the columns the user makes are
/// kept beside it (D36 §7.5): [board] is the stored kanban body to draw — null
/// for the default column per status — and [onBoardChanged] is told the body
/// after every change to the columns.
class WebworkTodoFileBoard extends StatefulWidget {
  const WebworkTodoFileBoard({
    super.key,
    required this.controller,
    this.board,
    this.onBoardChanged,
  });

  final TomTodoFileController controller;
  final Map<String, Object?>? board;
  final void Function(Map<String, Object?> board)? onBoardChanged;

  @override
  State<WebworkTodoFileBoard> createState() => _TodoFileBoardState();
}

class _TodoFileBoardState extends State<WebworkTodoFileBoard> {
  WebworkDocument? _document;
  StreamSubscription<WebworkChangeEvent>? _changes;

  /// The text the in-memory document was built from or last wrote.
  String? _builtFrom;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onFile);
    _build();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onFile);
    unawaited(_changes?.cancel());
    super.dispose();
  }

  void _onFile() {
    if (widget.controller.session.text != _builtFrom) {
      setState(_build);
    }
  }

  void _build() {
    unawaited(_changes?.cancel());
    final file = widget.controller.file;
    _builtFrom = widget.controller.session.text;
    if (file == null) {
      _document = null;
      return;
    }
    final document = WebworkDocument.of(rootId: _rootId, sections: [
      WebworkSection(
        id: _rootId,
        headline: widget.controller.fileName,
        type: WebworkSectionType.container,
      ),
    ]);
    document.attachSection(WebworkSection(
      id: _todosId,
      headline: widget.controller.fileName,
      type: WebworkSectionType.todo,
      content: const WebworkTodoCodec()
          .contentFromList(WebworkTodoList(items: file.todos.toList())),
    ));
    document.attachSection(WebworkSection(
      id: _boardId,
      headline: 'Board',
      type: WebworkSectionType.kanban,
      content: _copy(widget.board) ?? webworkTodoFileDefaultBoard(),
    ));
    // In the tree, as a section of a document would be: the board's index
    // walks from the root.
    document.insertChild(_rootId, null, const WebworkRef.section(_todosId));
    document.insertChild(_rootId, null, const WebworkRef.section(_boardId));
    document.markClean();
    _document = document;
    _changes = document.changes.listen(_onBoardChange);
  }

  /// A write the board made: a change to the columns is kept beside the
  /// file, a change to the todos is carried to it as one text edit.
  void _onBoardChange(WebworkChangeEvent event) {
    final document = _document;
    final file = widget.controller.file;
    if (document == null || file == null) return;
    if (event.sectionId == _boardId) {
      final board = document.sections[_boardId];
      if (board != null) {
        widget.onBoardChanged?.call(_copy(board.content)!);
      }
      return;
    }
    final section = document.sections[_todosId];
    if (section == null) return;
    final items = const WebworkTodoCodec().listFromSection(section).items;
    var text = widget.controller.session.text;
    var current = file;
    String? label;
    for (final item in items) {
      final entry = current.entryFor(item.id);
      if (entry == null) {
        text = current.withInserted(item.copy()..created = widget.controller.today);
        label ??= 'Add `${item.id}` on the board';
      } else if (entry.todo != null && entry.todo != item) {
        final stamped = item.copy()..updated = widget.controller.today;
        text = current.withTodo(entry.index, stamped);
        label ??= entry.todo!.status != item.status
            ? 'Move `${item.id}` to ${item.status.wire}'
            : 'Edit `${item.id}` on the board';
      } else {
        continue;
      }
      current = TomTodoFile.parse(text);
    }
    final kept = {for (final item in items) item.id};
    for (final entry in current.entries.reversed) {
      if (entry.todo != null && !kept.contains(entry.id)) {
        text = current.withoutTodo(entry.index);
        current = TomTodoFile.parse(text);
        label ??= 'Remove `${entry.id}` on the board';
      }
    }
    if (label == null || text == widget.controller.session.text) return;
    _builtFrom = text;
    widget.controller.session.edit(text, label);
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    if (document == null) return const SizedBox.shrink();
    final app = WebworkAppState.of(context);
    return WebworkBoardView(
      key: ValueKey(_builtFrom),
      document: document,
      section: document.sections[_boardId]!,
      scope: app.renderScopeFor(document),
      readOnly: !widget.controller.editable,
      // D36 §10: todos dropped or pasted here land in the file, by its id
      // rule, rather than in the in-memory list the board is drawn over.
      transferSource: (_) => WebworkTodoTransferSource(
        kind: WebworkTodoTransferSourceKind.file,
        label: widget.controller.session.path,
        filePath: widget.controller.absolutePath,
      ),
      onReceiveTodos: (transfer) async =>
          await webworkReceiveTodosIntoFile(
              context, widget.controller, transfer) !=
          null,
    );
  }
}
