/// What else in a document names a todo item — the reason deleting one asks
/// first (D8 §4).
///
/// Two things can name a C3 item from elsewhere: another todo's
/// `dependencies`, and a manual board column's pin `#<section>!<item>`
/// (D8 §5.4). Deleting the item leaves both in place — they are other
/// sections' content, and silently rewriting them as a side effect of a
/// delete would make one keypress a multi-section edit nobody asked for —
/// so the user is told what will point at nothing before the item goes.
///
/// The scan covers the item's own document. A reference from another document
/// cannot be seen from here and is not claimed to be absent.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';


/// One place that names the item.
class TomTodoReference {
  const TomTodoReference(this.description);

  /// What a person reads in the confirmation: which todo or board, and how.
  final String description;
}

/// Everything in [host]'s document that names the item [itemId] of [host].
List<TomTodoReference> webworkTodoItemReferences(
  WebworkSection host,
  String itemId,
) {
  final document = host.document;
  if (document == null) return const [];
  const todoCodec = WebworkTodoCodec();
  const boardCodec = WebworkBoardCodec();
  final found = <TomTodoReference>[];
  for (final section in document.sections.values) {
    switch (section.type) {
      case WebworkSectionType.todo:
        final WebworkTodoList list;
        try {
          list = todoCodec.listFromSection(section);
        } on FormatException {
          continue;
        }
        for (final todo in list.items) {
          if (section.id == host.id && todo.id == itemId) continue;
          if (todo.dependencies.contains(itemId)) {
            found.add(TomTodoReference(
              '"${todo.headline}" in "${section.headline}" depends on it',
            ));
          }
        }
      case WebworkSectionType.kanban:
        final WebworkBoard board;
        try {
          board = boardCodec.boardFromSection(section);
        } on FormatException {
          continue;
        }
        for (final column in board.columns) {
          final pinned = column.order.any(
            (anchor) => anchor.sectionId == host.id && anchor.itemId == itemId,
          );
          if (pinned) {
            found.add(TomTodoReference(
              'the board "${section.headline}" pins it in "${column.name}"',
            ));
          }
        }
      default:
        break;
    }
  }
  return found;
}

/// The todos of [document]'s C3 sections a dependency may name (D8 §4), in
/// document order, each with the headline of the list it is in.
List<TomTodoCandidate> webworkTodoCandidates(WebworkDocument? document) {
  if (document == null) return const [];
  const codec = WebworkTodoCodec();
  return [
    for (final section in document.sections.values)
      if (section.type == WebworkSectionType.todo)
        for (final todo in _itemsOf(codec, section))
          TomTodoCandidate(
            id: todo.id,
            title: todo.headline.isEmpty ? '(untitled)' : todo.headline,
            where: section.headline,
          ),
  ];
}

List<TomItem> _itemsOf(WebworkTodoCodec codec, WebworkSection section) {
  try {
    return codec.listFromSection(section).items;
  } on FormatException {
    return const [];
  }
}
