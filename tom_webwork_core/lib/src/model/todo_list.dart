import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'document.dart';
import 'mutation.dart';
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

  /// Replaces [section]'s body with [list]'s, through the D2 §2.3 mutation
  /// API. Returns the inverse, or null when the body was already this.
  WebworkSectionEdit? storeListInSection(
    WebworkSection section,
    WebworkTodoList list, {
    String label = 'Edit todo list',
  }) {
    if (section.type != WebworkSectionType.todo) {
      throw StateError('Section ${section.id} is ${section.type.name}, not todo');
    }
    return webworkWriteContent(section, contentFromList(list), label: label);
  }

  /// The D8 §3.1 / D5 §7 projection: one checkbox list item per todo, whose
  /// text is `title (priority, due YYYY-MM-DD, estimate)` with parenthesized
  /// facets only when set, and whose box is checked for the done group.
  ///
  /// This is the **single** place a todo's rendering is decided. The §7
  /// serialize visitor delegates here rather than formatting a todo itself —
  /// the copy in a visitor would be the one nobody's type tests cover, so
  /// print output would drift from copy-paste output unnoticed.
  List<WebworkSerializedBlock> project(WebworkTodoList list) =>
      [for (final item in list.items) projectItem(item)];

  /// [project] over a `todo` section's stored body — the
  /// [WebworkSectionProjection] the §7 registry binds.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) =>
      project(listFromSection(context.section));

  WebworkListItemBlock projectItem(WebworkTodo item) {
    final facets = <String>[
      if (item.priority != null) item.priority!.wire,
      if (item.due != null) 'due ${WebworkTodo.encodeDate(item.due!)}',
      if (item.estimate != null) item.estimate!,
    ];
    return WebworkListItemBlock(
      facets.isEmpty ? item.title : '${item.title} (${facets.join(', ')})',
      checked: item.isDone,
    );
  }

  /// The plain-text flavor of [project] — `- [ ] title (…)`, `- [x] …` for the
  /// done group.
  ///
  /// Derived, not written twice: the bullet and the box are Markdown syntax and
  /// belong to [WebworkPlainTextEmitter], which is also what turns the same
  /// projection into an HTML checkbox.
  List<String> plainTextLines(WebworkTodoList list) =>
      const WebworkPlainTextEmitter().emit(project(list));

  String plainTextLine(WebworkTodo item) =>
      const WebworkPlainTextEmitter().emit([projectItem(item)]).single;
}
