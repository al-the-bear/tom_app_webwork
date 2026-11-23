/// The D11 §8 annotation panel's todo slot (D8 §1.3).
///
/// The panel cannot name this package (seam S26), so `tom_webwork_ui` declares
/// [WebworkAnnotationTodoBuilder] and this widget satisfies it. What it adds
/// over [TomTodoRow] is only the difference between the two hosts: a
/// checklist row edits an item that already lives in the section body, while an
/// annotated todo lives in an envelope in the collaboration container and has
/// to be handed back for `WebworkAnnotationStore.updateTodo` to write. So this
/// row **reports a copy** and never mutates what it was given — a row that
/// mutated in place would have applied the edit before the store learned of it,
/// and the store's dirty tracking would never fire.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';

import 'todo_references.dart';

/// One D11 annotated todo, rendered as the D8 §4 row.
class WebworkAnnotationTodoRow extends StatefulWidget {
  const WebworkAnnotationTodoRow({super.key, required this.data});

  /// The slot contract declared by the shell.
  final WebworkAnnotationTodoContext data;

  @override
  State<WebworkAnnotationTodoRow> createState() =>
      _WebworkAnnotationTodoRowState();
}

class _WebworkAnnotationTodoRowState extends State<WebworkAnnotationTodoRow> {
  late final TextEditingController _title =
      TextEditingController(text: widget.data.todo.headline);
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _title.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(WebworkAnnotationTodoRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Follow the model when the change came from elsewhere (a merge, a pull,
    // an undo) without stomping on typing.
    if (_title.text != widget.data.todo.headline && !_focus.hasFocus) {
      _title.text = widget.data.todo.headline;
    }
  }

  /// Reports `todo` with [edit] applied, leaving the original untouched.
  void _report(void Function(TomItem draft) edit) {
    final draft = widget.data.todo.copy();
    edit(draft);
    widget.data.onChanged(draft);
  }

  @override
  Widget build(BuildContext context) {
    final todo = widget.data.todo;
    return TomTodoRow(
      item: todo,
      readOnly: widget.data.readOnly,
      controller: _title,
      focusNode: _focus,
      onToggleDone: () => _report((d) => d.changeStatus(
            todo.isDone
                ? TomTodoStatus.notStarted
                : TomTodoStatus.completed,
            on: DateTime.now(),
            by: widget.data.author,
          )),
      onCommitTitle: (text) {
        final trimmed = text.trim();
        // Unlike a checklist row, an emptied annotated todo is *not* removed:
        // it is one annotation with its own envelope, and D11 §7.2 keeps
        // deletion an explicit act. The panel owns the delete control.
        if (trimmed.isEmpty || trimmed == todo.headline) return;
        _report((d) => d.headline = trimmed);
      },
      // The facets are edited in the details editor (D8 §4); what it returns
      // is reported like every other edit, so the panel writes it through
      // the D11 store as one edit.
      onDetails: widget.data.readOnly
          ? null
          : () async {
              final edited = await showTomTodoDetails(
                context,
                todo: todo,
                candidates: webworkTodoCandidates(
                  widget.data.section?.document,
                ),
                author: widget.data.author,
              );
              if (edited == null) return;
              _report((d) => tomCopyTodoDetails(edited, d));
            },
    );
  }
}
