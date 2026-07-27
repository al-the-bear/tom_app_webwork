import '../collaboration/annotation_store.dart';
import 'collaboration.dart';
import 'section.dart';
import 'todo.dart';
import 'todo_list.dart';

/// Where an aggregated todo came from.
enum WebworkTodoSource {
  /// An item stored in a C3 `todo` section's body (§2.1).
  section,

  /// A section-anchored todo from the §6.1 sidecar collaboration file.
  collaboration,
}

/// One aggregated todo: the item plus the section it belongs to.
///
/// For [WebworkTodoSource.section] entries [sectionId] is the todo section
/// holding the item; for [WebworkTodoSource.collaboration] entries it is the
/// section the todo is *anchored on*. In both cases "open this todo" means
/// "open that section".
class WebworkTodoEntry {
  final WebworkTodo todo;
  final String sectionId;
  final WebworkTodoSource source;

  const WebworkTodoEntry({
    required this.todo,
    required this.sectionId,
    required this.source,
  });

  @override
  bool operator ==(Object other) =>
      other is WebworkTodoEntry &&
      other.todo == todo &&
      other.sectionId == sectionId &&
      other.source == source;

  @override
  int get hashCode => Object.hash(todo, sectionId, source);

  @override
  String toString() => 'WebworkTodoEntry(${source.name} $sectionId ${todo.id})';
}

/// Aggregates C3 `todo` sections and the §6.1 collaboration sidecar into one
/// queryable set (D8 §3.3) — the model behind the Boards-panel todo list.
///
/// It exposes the **full shared field set** (§2.2), `estimate`, `tags`, and
/// `dependencies` included, so D19 (milestone dates) and D20 (DeepWork slot
/// planning) read one model with no adapter. It deliberately carries no
/// store-local fields: DeepWork's `context` and `actualTime` stay on the
/// DeepWork record.
///
/// Entry order is **stored order** — section items in body order, then
/// anchored todos — because the C3 body order is the user's display order and
/// the index must not silently re-rank it. Callers that want a different
/// ranking sort the result themselves.
class WebworkTodoIndex {
  static const _codec = WebworkTodoCodec();

  final List<WebworkTodoEntry> entries;

  WebworkTodoIndex._(this.entries);

  /// Builds the index from the open documents' todo [sections] and the
  /// folder's [annotations] store (if present).
  ///
  /// [annotations] is the D11 §3 interface, not a [WebworkCollaboration]: the
  /// index must aggregate a GitHub-Issues-backed folder exactly as it does a
  /// sidecar one (D11 §8), and taking the content type instead would have made
  /// the backend visible to every consumer.
  ///
  /// The store must already be loaded — `allSections()` is read-through and
  /// synchronous by contract, and an index that awaited a fetch could not be
  /// rebuilt synchronously from a change event.
  factory WebworkTodoIndex.build({
    List<WebworkSection> sections = const [],
    WebworkAnnotationStore? annotations,
  }) =>
      WebworkTodoIndex._([
        for (final section in sections)
          if (section.type == WebworkSectionType.todo)
            for (final item in _codec.listFromSection(section).items)
              WebworkTodoEntry(
                todo: item,
                sectionId: section.id,
                source: WebworkTodoSource.section,
              ),
        if (annotations != null)
          for (final bucket in annotations.allSections())
            for (final todo in bucket.value.todos)
              WebworkTodoEntry(
                todo: todo.todo,
                sectionId: bucket.key,
                source: WebworkTodoSource.collaboration,
              ),
      ]);

  /// Entries in the done group (`completed` / `cancelled`).
  Iterable<WebworkTodoEntry> get done => entries.where((e) => e.todo.isDone);

  /// Entries outside the done group.
  Iterable<WebworkTodoEntry> get open => entries.where((e) => !e.todo.isDone);

  /// Entries carrying [tag] — the facet D19 projects milestone membership on.
  Iterable<WebworkTodoEntry> withTag(String tag) =>
      entries.where((e) => e.todo.tags.contains(tag));

  /// The entry for todo [id], or null. Todo ids are unique across the index:
  /// they are the annotation anchor `blockId` and the board anchor qualifier.
  WebworkTodoEntry? byId(String id) {
    for (final entry in entries) {
      if (entry.todo.id == id) return entry;
    }
    return null;
  }
}
