import 'section.dart';
import 'todo.dart';

/// The C3 `todo` body (D8 §2.1): an **ordered** item list.
///
/// List order is user-meaningful — it is the display order — so the codec
/// preserves it verbatim and never sorts.
class WebworkTodoList {
  final List<WebworkTodo> items;

  WebworkTodoList({List<WebworkTodo>? items}) : items = items ?? [];

  /// The item with [id], or null.
  WebworkTodo? byId(String id) {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// Items in the **done group** (D8 §2.2): `completed` and `cancelled`.
  Iterable<WebworkTodo> get done => items.where((i) => i.isDone);

  /// Items outside the done group, in stored order.
  Iterable<WebworkTodo> get open => items.where((i) => !i.isDone);
}

/// Codec between [WebworkTodoList] and the C3 `todo` `content` map
/// (format spec §7.3).
///
/// Emission is deterministic: items in stored order, each item's fields in the
/// D8 §2.1 order, absent optionals omitted. That is what lets history
/// snapshots and per-UUID merge compare section fragments byte-wise.
class WebworkTodoCodec {
  const WebworkTodoCodec();

  WebworkTodoList listFromContent(Map<String, Object?> content) {
    final raw = content['items'];
    if (raw == null) return WebworkTodoList();
    if (raw is! List) {
      throw const FormatException('Todo body "items" must be a list');
    }
    return WebworkTodoList(items: [
      for (final item in raw)
        if (item is Map)
          WebworkTodo.fromMap(item)
        else
          throw FormatException('Todo item is not a map: $item'),
    ]);
  }

  WebworkTodoList listFromSection(WebworkSection section) {
    if (section.type != WebworkSectionType.todo) {
      throw StateError('Section ${section.id} is ${section.type.name}, not todo');
    }
    return listFromContent(section.content);
  }

  Map<String, Object?> contentFromList(WebworkTodoList list) => {
        'items': [for (final item in list.items) item.toMap()],
      };

  /// Replaces [section]'s content with [list]'s serialized body.
  void storeListInSection(WebworkSection section, WebworkTodoList list) {
    if (section.type != WebworkSectionType.todo) {
      throw StateError('Section ${section.id} is ${section.type.name}, not todo');
    }
    section.content = contentFromList(list);
  }

  /// The D8 §3.1 plain-text projection: one line per item,
  /// `- [ ] title (priority, due YYYY-MM-DD, estimate)`, with `[x]` for the
  /// done group and parenthesized facets only when set.
  ///
  /// This is the normative lossy path for serialize/print (D5 §7).
  List<String> plainTextLines(WebworkTodoList list) =>
      [for (final item in list.items) plainTextLine(item)];

  String plainTextLine(WebworkTodo item) {
    final facets = <String>[
      if (item.priority != null) item.priority!.wire,
      if (item.due != null) 'due ${WebworkTodo.encodeDate(item.due!)}',
      if (item.estimate != null) item.estimate!,
    ];
    final box = item.isDone ? '[x]' : '[ ]';
    return facets.isEmpty
        ? '- $box ${item.title}'
        : '- $box ${item.title} (${facets.join(', ')})';
  }
}
