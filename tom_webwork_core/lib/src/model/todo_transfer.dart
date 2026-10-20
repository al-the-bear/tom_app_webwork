/// D36 §10: moving and copying todos between a C3 todo section, a C4 board
/// and a todo file — what travels, and the rules that apply where it lands.
///
/// The three places share one field set (D8 §2.2), so a todo travels whole:
/// a [WebworkTodo] is the payload, and nothing is converted. What differs is
/// the id rule — a section item's id is a UUID, the workspace schema refuses
/// an id that starts with a digit — and that is the target's business: a
/// section keeps a free id ([webworkTodosIntoSection]), a todo file mints one
/// by the date-code convention (in `tom_webwork_workspace`, beside the id
/// helpers).
///
/// Pure: the gestures, the clipboard and the confirmation are the editors'.
library;

import 'package:tom_basics/utilities.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../yaml/section_codec.dart';
import 'board.dart';
import 'document.dart';
import 'section.dart';
import 'todo.dart';
import 'todo_list.dart';

/// Where a transfer came from.
enum WebworkTodoTransferSourceKind {
  /// A C3 todo section's items.
  section,

  /// Item cards of a C4 board — todos that live in a C3 section.
  board,

  /// A `*.todo.yaml` file.
  file,

  /// Text from outside Webwork that parsed as a todo list.
  text,
}

/// Where a transfer came from, as its references and its confirmation say it.
class WebworkTodoTransferSource {
  const WebworkTodoTransferSource({
    required this.kind,
    required this.label,
    this.document,
    this.sectionId,
    this.filePath,
  });

  final WebworkTodoTransferSourceKind kind;

  /// How a reader names the place: `Handbook § Tasks`, or a file's path.
  final String label;

  /// The document of a section or board source.
  final WebworkDocument? document;

  /// The C3 section the todos live in, for a section or board source.
  final String? sectionId;

  /// The file's path, for a file source.
  final String? filePath;

  /// The source for a C3 section's items: `<document root> § <headline>`, or
  /// the headline alone where the section is the document's only name.
  factory WebworkTodoTransferSource.section(WebworkSection section,
      {bool board = false}) {
    final document = section.document;
    final root = document?.root.headline;
    return WebworkTodoTransferSource(
      kind: board
          ? WebworkTodoTransferSourceKind.board
          : WebworkTodoTransferSourceKind.section,
      label: root == null || root == section.headline
          ? section.headline
          : '$root § ${section.headline}',
      document: document,
      sectionId: section.id,
    );
  }
}

/// A link a move left pointing across the boundary (D36 §10.4).
class WebworkTodoTransferLink {
  const WebworkTodoTransferLink({
    required this.from,
    required this.field,
    required this.to,
    required this.fromMoved,
  });

  /// The todo holding the link.
  final String from;

  /// `dependencies` or `blocked_by`.
  final String field;

  /// The todo it names.
  final String to;

  /// Whether [from] is one of the moved todos (its link now points back to
  /// the source) — otherwise it stayed behind and names a todo that left.
  final bool fromMoved;

  @override
  String toString() => fromMoved
      ? '$from ($field) still names $to, which stayed behind'
      : '$from ($field) names $to, which moved away';
}

/// A board pin naming a moved item (D36 §10.4).
class WebworkTodoTransferPin {
  const WebworkTodoTransferPin({
    required this.boardHeadline,
    required this.column,
    required this.itemId,
  });

  final String boardHeadline;
  final String column;
  final String itemId;

  @override
  String toString() => '"$boardHeadline" pins $itemId in column "$column"';
}

/// One or several todos on their way from [source] to somewhere else.
///
/// Extended by a board's own card drag, so a card dropped on a section or a
/// file is a transfer like any other.
class WebworkTodoTransfer {
  WebworkTodoTransfer({
    required List<WebworkTodo> todos,
    required this.source,
    this.isMove = false,
    this.links = const [],
    this.pins = const [],
    this.removeFromSource,
  }) : todos = [for (final t in todos) t.copy()];

  /// The todos, as they were in the source.
  final List<WebworkTodo> todos;

  final WebworkTodoTransferSource source;

  /// A move (a plain drag, or a cut) rather than a copy.
  final bool isMove;

  /// Links the move leaves pointing across the boundary.
  final List<WebworkTodoTransferLink> links;

  /// Board pins naming a moved item.
  final List<WebworkTodoTransferPin> pins;

  /// Takes the todos out of the source — a drag's move, which the target
  /// calls once its own side is written. Null for a copy, and for a cut,
  /// which took them out when it happened.
  final void Function()? removeFromSource;

  /// The same todos as a copy — what a cut's clipboard becomes after its
  /// first paste, so a second paste does not claim the ids again.
  WebworkTodoTransfer asCopy() =>
      WebworkTodoTransfer(todos: todos, source: source);

  /// The same todos as a move, with what a move leaves behind.
  WebworkTodoTransfer asMove({
    List<WebworkTodoTransferLink> links = const [],
    List<WebworkTodoTransferPin> pins = const [],
    void Function()? removeFromSource,
  }) =>
      WebworkTodoTransfer(
        todos: todos,
        source: source,
        isMove: true,
        links: links,
        pins: pins,
        removeFromSource: removeFromSource,
      );
}

/// The links between [moved] and [remaining] todos (D36 §10.4): both
/// directions, `dependencies` and `blocked_by`.
List<WebworkTodoTransferLink> webworkTodoTransferLinks({
  required Iterable<WebworkTodo> moved,
  required Iterable<WebworkTodo> remaining,
}) {
  final movedIds = {for (final t in moved) t.id};
  final staying = {for (final t in remaining) t.id}..removeAll(movedIds);
  final links = <WebworkTodoTransferLink>[];
  void scan(WebworkTodo todo, Set<String> others, bool fromMoved) {
    for (final (field, ids) in [
      ('dependencies', todo.dependencies),
      ('blocked_by', todo.blockedBy),
    ]) {
      for (final id in ids) {
        if (others.contains(id)) {
          links.add(WebworkTodoTransferLink(
              from: todo.id, field: field, to: id, fromMoved: fromMoved));
        }
      }
    }
  }

  for (final t in moved) {
    scan(t, staying, true);
  }
  for (final t in remaining) {
    if (!movedIds.contains(t.id)) scan(t, movedIds, false);
  }
  return links;
}

/// The board pins in [document] that name one of [itemIds] of the section
/// [sectionId] (D8 §5.4 anchors `#<section>!<item>`).
List<WebworkTodoTransferPin> webworkTodoTransferPins(
  WebworkDocument document,
  String sectionId,
  Set<String> itemIds,
) {
  const codec = WebworkBoardCodec();
  final pins = <WebworkTodoTransferPin>[];
  for (final section in document.sections.values) {
    if (section.type != WebworkSectionType.kanban) continue;
    final WebworkBoard board;
    try {
      board = codec.boardFromSection(section);
    } on FormatException {
      continue;
    }
    for (final column in board.columns) {
      if (!column.manual) continue;
      for (final anchor in column.order) {
        final item = anchor.itemId;
        if (anchor.sectionId == sectionId &&
            item != null &&
            itemIds.contains(item)) {
          pins.add(WebworkTodoTransferPin(
              boardHeadline: section.headline,
              column: column.name,
              itemId: item));
        }
      }
    }
  }
  return pins;
}

/// The reference a transferred todo carries back to where it came from
/// (D36 §10.3): `moved from <source>, item <id>` or `copied from …`.
WebworkTodoReference webworkTodoTransferReference(
  WebworkTodo todo,
  WebworkTodoTransferSource source, {
  required bool move,
}) =>
    WebworkTodoReference(
      description: '${move ? 'moved' : 'copied'} from ${source.label}, '
          'item ${todo.id}',
    );

/// [todo] with [id] and [reference] added — every other field as it was.
WebworkTodo webworkTodoRelabelled(
  WebworkTodo todo, {
  required String id,
  WebworkTodoReference? reference,
}) {
  final map = todo.toMap()..['id'] = id;
  final copy = WebworkTodo.fromMap(map);
  if (reference != null && !copy.references.contains(reference)) {
    copy.references.add(reference);
  }
  return copy;
}

/// [transfer]'s todos as they land in a C3 section whose items are
/// [existingIds] (D36 §10.3): a move keeps an id that is free there, a copy
/// and a collision get [newId]; each carries a reference to its source. Ids
/// are kept unique among the landed todos as well.
List<WebworkTodo> webworkTodosIntoSection(
  WebworkTodoTransfer transfer, {
  required Set<String> existingIds,
  required String Function() newId,
}) {
  final taken = {...existingIds};
  return [
    for (final todo in transfer.todos)
      () {
        var id = todo.id;
        if (!transfer.isMove || taken.contains(id)) {
          do {
            id = newId();
          } while (taken.contains(id));
        }
        taken.add(id);
        return webworkTodoRelabelled(
          todo,
          id: id,
          reference: webworkTodoTransferReference(todo, transfer.source,
              move: transfer.isMove),
        );
      }(),
  ];
}

/// The todos as plain text: a YAML list in the workspace todo schema
/// (D36 §10.1) — what a text editor receives, and valid todo YAML.
String webworkTodoTransferText(Iterable<WebworkTodo> todos) =>
    tomEmitYamlDocument([for (final t in todos) t.toMap()]);

/// The todos [text] holds, or null when it is not a todo list: a YAML list
/// of todos, or a todo file's mapping with a `todos:` list. One item that is
/// not a todo makes the whole text not one.
List<WebworkTodo>? webworkParseTodoTransferText(String text) {
  Object? parsed;
  try {
    parsed = webworkToPlain(yaml.loadYaml(text));
  } on Object {
    return null;
  }
  final items = switch (parsed) {
    final List<Object?> list => list,
    {'todos': final List<Object?> list} => list,
    _ => null,
  };
  if (items == null || items.isEmpty) return null;
  final todos = <WebworkTodo>[];
  for (final item in items) {
    if (item is! Map) return null;
    try {
      todos.add(WebworkTodo.fromMap(item));
    } on Object {
      return null;
    }
  }
  return todos;
}

/// [todos] removed from the C3 section [section] as one history entry
/// labelled [label] — a move's source side (D36 §10.4).
void webworkRemoveTodosFromSection(
  WebworkSection section,
  Set<String> ids, {
  required String label,
}) {
  const codec = WebworkTodoCodec();
  final list = codec.listFromSection(section);
  list.items.removeWhere((t) => ids.contains(t.id));
  codec.storeListInSection(section, list, label: label);
}

/// [todos] inserted into the C3 section [section] after the item [after]
/// (the end when null or absent), as one history entry labelled [label].
void webworkInsertTodosIntoSection(
  WebworkSection section,
  List<WebworkTodo> todos, {
  String? after,
  required String label,
}) {
  const codec = WebworkTodoCodec();
  final list = codec.listFromSection(section);
  final found = after == null ? -1 : list.items.indexWhere((t) => t.id == after);
  list.items.insertAll(found < 0 ? list.items.length : found + 1, todos);
  codec.storeListInSection(section, list, label: label);
}
