/// The D8 §9 Boards aggregation: every board and every todo in the **open
/// set**, keyed by the document each one can be opened from.
///
/// **A projection, not a fourth index (seam S5).** It aggregates nothing of its
/// own: the todo half is `WebworkTodoIndex` built per document, and the §5.2
/// filtering is that grammar's evaluator (seam S6). What this type adds is the
/// one fact a *document-scoped* index cannot carry — which document a row opens
/// from — plus the two decisions that follow from it: attribution by
/// containment, and what to say about an annotation whose section is not open.
///
/// It is in core for the reason `WebworkSearch` is, and `WebworkBoardProjection`
/// before it: that arithmetic is testable without a widget, and a widget is
/// exactly where it would otherwise have grown.
library;

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:tom_core_query/tom_core_query.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import '../query/index_sections.dart';
import '../categories/category_resolver.dart';
import '../collaboration/annotation_store.dart';
import 'event_index.dart';
import 'board.dart';
import 'board_projection.dart';
import 'document.dart';
import 'section.dart';
import 'todo_index.dart';

/// One `kanban` section in the open set.
class WebworkBoardListing {
  final String documentLocator;
  final String sectionId;

  /// The section's headline, or its id when it has none — a board with no
  /// headline is still a board, and a blank row is not a row a user can pick.
  final String headline;

  /// How many columns it defines, for the subtitle.
  final int columnCount;

  const WebworkBoardListing({
    required this.documentLocator,
    required this.sectionId,
    required this.headline,
    required this.columnCount,
  });

  @override
  bool operator ==(Object other) =>
      other is WebworkBoardListing &&
      other.documentLocator == documentLocator &&
      other.sectionId == sectionId &&
      other.headline == headline &&
      other.columnCount == columnCount;

  @override
  int get hashCode =>
      Object.hash(documentLocator, sectionId, headline, columnCount);

  @override
  String toString() => 'WebworkBoardListing($headline @$documentLocator)';
}

/// One todo the open set aggregates, with the document it is reachable from.
///
/// Wraps [TomIndexEntry<TomTodo>] rather than restating it: the todo, its section and
/// its origin are the D8 §3 index's answer and stay that answer. What this adds
/// is the locator, which is the one thing a document-scoped index cannot know.
class WebworkWorkspaceTodo {
  final String documentLocator;
  final TomIndexEntry<TomTodo> entry;

  /// The section the todo lives in (C3) or is anchored on (D11), and that
  /// section's **effective** categories — the two inputs D8 §5.2's evaluator
  /// reads that the todo itself does not carry.
  ///
  /// Held rather than re-derived per filter keystroke: resolving effective
  /// categories walks the whole document, and a panel rebuilds on every frame.
  final WebworkSection section;
  final Set<String> categories;

  const WebworkWorkspaceTodo({
    required this.documentLocator,
    required this.entry,
    required this.section,
    required this.categories,
  });

  String get sectionId => entry.ownerId;
  WebworkIndexSource get source => entry.origin as WebworkIndexSource;

  /// Whether [condition] accepts this todo, evaluated through the **D8 §5.2
  /// grammar itself** (seam S6) rather than by reading fields here. A second
  /// evaluator is a second set of answers about `due: this-week`.
  bool matches(WebworkMatchCondition condition, {required DateTime today}) =>
      condition.lower(today: today).matches(
            WebworkBoardProjection.itemLookup(section, entry.payload, categories),
          );

  @override
  bool operator ==(Object other) =>
      other is WebworkWorkspaceTodo &&
      other.documentLocator == documentLocator &&
      other.entry == entry &&
      other.section.id == section.id;

  @override
  int get hashCode => Object.hash(documentLocator, entry);

  @override
  String toString() => 'WebworkWorkspaceTodo($documentLocator ${entry.payload.id})';
}

/// One calendar event in the open set, with the document it opens from.
///
/// The D9 §5 "workspace-level calendar view": *"the calendar editor of a
/// calendar section shows that section's own appointments; the workspace-level
/// calendar view (D4 activity area) shows the full index."* D8 §9.3 is where
/// that area lands, since `WebworkActivityArea` is closed and Boards is the
/// panel §9 gives the cross-cutting views to.
class WebworkWorkspaceEvent {
  final String documentLocator;
  final TomIndexEntry<CalendarAppointment> event;

  const WebworkWorkspaceEvent({
    required this.documentLocator,
    required this.event,
  });

  String get sectionId => event.ownerId;
  WebworkIndexSource get source => event.origin as WebworkIndexSource;

  @override
  bool operator ==(Object other) =>
      other is WebworkWorkspaceEvent &&
      other.documentLocator == documentLocator &&
      other.event == event;

  @override
  int get hashCode => Object.hash(documentLocator, event);

  @override
  String toString() =>
      'WebworkWorkspaceEvent($documentLocator ${event.payload.id})';
}

/// Boards, todos and events across every open document (D8 §9).
class WebworkBoardsOverview {
  static const _boardCodec = WebworkBoardCodec();

  /// Kanban sections, ordered by `(documentLocator, headline, sectionId)`.
  final List<WebworkBoardListing> boards;

  /// Todos, ordered by `(documentLocator, sectionId, todo id)`.
  final List<WebworkWorkspaceTodo> todos;

  /// Appointments, ordered by `(start, id)` — the §5.3 bodies of every
  /// calendar section in the open set plus the folders' §6.1 sidecar
  /// appointments, attributed like [todos].
  ///
  /// **Series, not occurrences.** A recurring appointment appears once; the
  /// expansion is a calendar grid's business (`eventsOnDayIn`), and a list
  /// that expanded would be unbounded for a rule with no `COUNT`.
  final List<WebworkWorkspaceEvent> events;

  /// Anchored todos whose section is in **no** open document.
  ///
  /// Counted rather than listed. A folder's collaboration store spans every
  /// document in the folder, so opening one document routinely brings a store
  /// holding annotations on twenty others; listing those as rows would flood
  /// the panel with entries whose only action — open that section — is the one
  /// thing they cannot do. Dropping them in silence is the other failure, so
  /// the panel reports the count and the remedy (open the document).
  final int unreachableAnchoredTodos;

  const WebworkBoardsOverview._({
    required this.boards,
    required this.todos,
    required this.events,
    required this.unreachableAnchoredTodos,
  });

  bool get isEmpty =>
      boards.isEmpty &&
      todos.isEmpty &&
      events.isEmpty &&
      unreachableAnchoredTodos == 0;

  /// [todos] accepted by [condition] — D8 §9.2's "filterable by the §5.2 facet
  /// vocabulary", evaluated through that grammar rather than beside it.
  ///
  /// An empty condition accepts everything, which is what makes "no filter" the
  /// same code path as "some filter" instead of a branch that can disagree.
  List<WebworkWorkspaceTodo> todosMatching(
    WebworkMatchCondition condition, {
    DateTime? today,
  }) {
    if (condition.isEmpty) return todos;
    final now = today ?? DateTime.now();
    final day = DateTime.utc(now.year, now.month, now.day);
    return [
      for (final todo in todos)
        if (todo.matches(condition, today: day)) todo,
    ];
  }

  /// [todos] grouped by document, in [todos] order — D8 §9.2's "grouped by
  /// document".
  Map<String, List<WebworkWorkspaceTodo>> groupTodos(
      Iterable<WebworkWorkspaceTodo> of) {
    final grouped = <String, List<WebworkWorkspaceTodo>>{};
    for (final todo in of) {
      grouped.putIfAbsent(todo.documentLocator, () => []).add(todo);
    }
    return grouped;
  }

  /// Projects [documents] — the open set, keyed by locator.
  ///
  /// [annotationsFor] resolves a locator to its **folder's** D11 store; several
  /// documents in one folder resolve to the same object, which is why the
  /// anchored half is attributed by *containment* rather than by iteration: a
  /// section lives in exactly one document, so each anchored todo is claimed
  /// once no matter how many of its folder's documents are open.
  ///
  /// [documentDefaults] is the D2 §3.3 root context the effective categories
  /// resolve against — the shell's configured default categories, which a
  /// board in a tab resolves against too, so a row and its card agree.
  ///
  /// [todoIndexFor] supplies a **converged** `WebworkTodoIndex` for a locator,
  /// for a caller that holds one — which the shell does, fed from the §8.2
  /// stream. Without it this builds one per document per call, re-parsing
  /// every C3 body: correct, and what a headless caller (a D19 milestone pass,
  /// a D20 planner) has no stream to avoid. The *aggregate* is recomputed
  /// either way — this type caches nothing, because a panel rebuilds on every
  /// frame it is shown and a cached aggregate is one that can be stale.
  factory WebworkBoardsOverview.build({
    required Map<String, WebworkDocument> documents,
    WebworkAnnotationStore? Function(String locator)? annotationsFor,
    WebworkTodoIndex? Function(String locator)? todoIndexFor,
    WebworkEventIndex? Function(String locator)? eventIndexFor,
    Set<String> documentDefaults = const {},
  }) {
    const resolver = WebworkCategoryResolver();
    final boards = <WebworkBoardListing>[];
    final todos = <WebworkWorkspaceTodo>[];
    final events = <WebworkWorkspaceEvent>[];
    final sectionOwner = <String, String>{};
    final sectionById = <String, WebworkSection>{};
    final categoriesById = <String, Set<String>>{};

    for (final entry in documents.entries) {
      final effective = resolver.effectiveByPrimaryPath(
        entry.value,
        documentDefaults: documentDefaults,
      );
      for (final section in entry.value.sections.values) {
        sectionOwner[section.id] = entry.key;
        sectionById[section.id] = section;
        categoriesById[section.id] = effective[section.id] ?? const <String>{};
      }
    }

    for (final document in documents.entries) {
      final locator = document.key;
      for (final section in document.value.sections.values) {
        if (section.type == WebworkSectionType.kanban) {
          boards.add(WebworkBoardListing(
            documentLocator: locator,
            sectionId: section.id,
            headline:
                section.headline.trim().isEmpty ? section.id : section.headline,
            columnCount: _boardCodec.boardFromSection(section).columns.length,
          ));
        }
      }

      // **The aggregation is `WebworkTodoIndex`'s, not this type's.** It is
      // built per document *with* the folder's store, so both origins come
      // back from the one place D8 §3.3 assigns them to; what is left here is
      // attribution — deciding which document a row opens from — which a
      // document-scoped index cannot answer and does not try to.
      final index = todoIndexFor?.call(locator) ??
          WebworkTodoIndex.build(
            sections: document.value.sections.values.toList(),
            annotations: annotationsFor?.call(locator),
          );
      // The §6.1 aggregation, per document and with the same store — so a
      // sidecar appointment reaches this list exactly as it reaches the
      // section editor, and by the same code. The whole section list, because
      // the index keeps the calendars itself (woneprpc64): a filter repeated
      // at every call site is a filter one call site will omit.
      final eventIndex = eventIndexFor?.call(locator) ??
          WebworkEventIndex.build(
            sections: document.value.sections.values.toList(),
            annotations: annotationsFor?.call(locator),
          );
      for (final event in eventIndex.entries) {
        if (sectionOwner[event.ownerId] != locator) continue;
        events.add(
            WebworkWorkspaceEvent(documentLocator: locator, event: event));
      }

      for (final todo in index.entries) {
        // A folder's store spans every document in the folder, so the same
        // index reports annotations on sections this document does not hold.
        // Containment is the filter, and it is also the de-duplication: a
        // section lives in exactly one document, so each anchored todo is
        // claimed once however many of its folder's documents are open.
        if (sectionOwner[todo.ownerId] != locator) continue;
        todos.add(WebworkWorkspaceTodo(
          documentLocator: locator,
          entry: todo,
          section: sectionById[todo.ownerId]!,
          categories: categoriesById[todo.ownerId]!,
        ));
      }
    }

    // What containment filtered out: annotations on sections no open document
    // holds. Counted per *store*, so a folder with two open documents reports
    // its unreachable set once rather than twice.
    var unreachable = 0;
    final seen = <WebworkAnnotationStore>{};
    for (final locator in documents.keys) {
      final store = annotationsFor?.call(locator);
      if (store == null || !seen.add(store)) continue;
      for (final bucket in store.allSections()) {
        if (sectionOwner.containsKey(bucket.key)) continue;
        unreachable += bucket.value.todos.length;
      }
    }

    boards.sort((a, b) {
      final byDocument = a.documentLocator.compareTo(b.documentLocator);
      if (byDocument != 0) return byDocument;
      final byHeadline = a.headline.compareTo(b.headline);
      return byHeadline != 0 ? byHeadline : a.sectionId.compareTo(b.sectionId);
    });
    todos.sort((a, b) {
      final byDocument = a.documentLocator.compareTo(b.documentLocator);
      if (byDocument != 0) return byDocument;
      final bySection = a.sectionId.compareTo(b.sectionId);
      return bySection != 0 ? bySection : a.entry.payload.id.compareTo(b.entry.payload.id);
    });

    events.sort((a, b) {
      final byStart =
          a.event.payload.start.compareTo(b.event.payload.start);
      return byStart != 0
          ? byStart
          : a.event.payload.id.compareTo(b.event.payload.id);
    });

    return WebworkBoardsOverview._(
      boards: List.unmodifiable(boards),
      todos: List.unmodifiable(todos),
      events: List.unmodifiable(events),
      unreachableAnchoredTodos: unreachable,
    );
  }
}
