/// D36 §10.3: todos landing in a todo file. Every todo gets a new id by the
/// date-code convention — on a move as well as a copy, since a C3 item's
/// UUID can start with a digit, which the workspace schema refuses — and a
/// reference back to where it came from.
library;

import 'package:flutter/widgets.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';


/// [transfer]'s todos as they land in a todo file whose folder already uses
/// [existingIds]: the first gets `<base>_<date code>-<slug of its title>`,
/// each next one the next base of the series (`todo4`, `todo5`, …). A todo
/// with no description gets its title as one, the workspace schema
/// requiring a description.
List<TomItem> webworkTodosIntoFile(
  WebworkTodoTransfer transfer, {
  required String base,
  required Set<String> existingIds,
  required DateTime when,
}) {
  final taken = {...existingIds};
  final landed = <TomItem>[];
  var next = base;
  for (final todo in transfer.todos) {
    var id = tomMintTodoId(next, when, slug: todo.headline);
    for (var n = 2; taken.contains(id); n++) {
      id = tomMintTodoId(next, when, slug: '${todo.headline} $n');
    }
    taken.add(id);
    final copy = webworkTodoRelabelled(
      todo,
      id: id,
      reference: webworkTodoTransferReference(todo, transfer.source,
          move: transfer.isMove),
    );
    if ((copy.description ?? '').trim().isEmpty) copy.description = copy.headline;
    landed.add(copy);
    next = tomNextTodoBase(id, taken);
  }
  return landed;
}

/// Puts [transfer]'s todos into [controller]'s file after the todo [after]
/// (the end when null), once the user confirmed the base id: one history
/// entry in the file, and for a dragged move one at the source. Answers the
/// todos that landed, or null when the user cancelled.
///
/// The one receive of a todo file — its list and its board both call it, so
/// a todo reaching a file by either gets the file's id rule.
Future<List<TomItem>?> webworkReceiveTodosIntoFile(
  BuildContext context,
  TomTodoFileController controller,
  WebworkTodoTransfer transfer, {
  String? after,
}) async {
  final ids = await controller.folderIds();
  if (!context.mounted) return null;
  final when = controller.clock();
  List<TomItem> landed(String base) =>
      webworkTodosIntoFile(transfer, base: base, existingIds: ids, when: when);
  final choice = await showWebworkTodoTransferDialog(
    context,
    transfer: transfer,
    move: transfer.isMove,
    target: controller.fileName,
    base: controller.suggestedBase(ids),
    ids: (base, _) =>
        base == null ? const [] : [for (final t in landed(base)) t.id],
  );
  if (choice == null || !controller.editable) return null;
  final todos = landed(choice.base!);
  final n = todos.length;
  controller.insertMany(
    todos,
    '${transfer.isMove ? 'Move' : 'Copy'} '
    '${n == 1 ? '`${todos.single.id}`' : '$n todos'} in',
    after: after,
  );
  transfer.removeFromSource?.call();
  return todos;
}
