/// Condition-directed drag (D8 §7.1) — computed as a **plan**, never as a
/// mutation.
///
/// The spec's wording is precise and worth preserving in the code: the drop is
/// refused *before* any mutation. So this returns what the edit would be and
/// whether the column would then accept the card; the caller applies it (as one
/// undo group, together with the un-pin) only once it knows the answer. A
/// planner that mutated first and rolled back on failure would be observably
/// different — the change stream would carry an edit nobody asked for.
library;

import 'board.dart';
import 'board_projection.dart';
import 'section.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

/// The outcome of planning a drop onto a column.
class WebworkBoardDropPlan {
  final bool accepted;

  /// Why the drop was refused — user-facing, null when [accepted].
  final String? reason;

  /// The status the item would be given, or null for "leave unchanged".
  final TomTodoStatus? status;

  /// The priority the item would be given, or null for "leave unchanged".
  final TomTodoPriority? priority;

  const WebworkBoardDropPlan.accept({this.status, this.priority})
      : accepted = true,
        reason = null;

  const WebworkBoardDropPlan.refuse(String this.reason)
      : accepted = false,
        status = null,
        priority = null;

  /// Whether accepting this plan actually changes the item.
  bool changes(TomItem item) =>
      (status != null && status != item.status) ||
      (priority != null && priority != item.priority);

  /// Applies the plan to [item] on [on], completing it as [by] when the plan
  /// moves it to `completed` (D8 §2.1, [TomItem.changeStatus]). Callers
  /// pair this with the un-pin in a single undo group (§7.1).
  void applyTo(TomItem item, {required DateTime on, String? by}) {
    if (!accepted) {
      throw StateError('Cannot apply a refused drop plan: $reason');
    }
    if (status != null) item.changeStatus(status!, on: on, by: by);
    if (priority != null) item.priority = priority;
  }
}

/// Plans condition-directed drops.
abstract final class WebworkBoardDrop {
  /// Plans dropping [item] (owned by [section], whose effective categories are
  /// [categories]) onto [column].
  ///
  /// Single-valued `status:` / `priority:` facets become edits; every other
  /// facet is a **precondition**, checked against the item as it would be after
  /// those edits. A multi-valued facet is not an edit — but it is not an
  /// automatic refusal either: an item that already satisfies it passes.
  static WebworkBoardDropPlan plan({
    required WebworkBoardColumn column,
    required TomItem item,
    required WebworkSection section,
    required Set<String> categories,
    DateTime? today,
  }) {
    if (column.manual) {
      // A manual column pins; it derives no mutation (§7.1). The caller inserts
      // the anchor instead — a different operation, not a variant of this one.
      return const WebworkBoardDropPlan.refuse(
        'A manual column pins the card rather than editing it.',
      );
    }

    final condition = column.match!;
    if (condition.isEmpty) {
      // The projection shows nothing in such a column (§5.2), so accepting a
      // drop would move a card into a column it then does not appear in.
      return WebworkBoardDropPlan.refuse(
        '"${column.name}" has no condition yet, so it shows no cards; edit '
        'its condition from the column menu first.',
      );
    }
    final status =
        condition.statuses.length == 1 ? condition.statuses.single : null;
    final priority =
        condition.priorities.length == 1 ? condition.priorities.single : null;

    final now = today ?? DateTime.now();
    final query = condition.lower(
      today: DateTime.utc(now.year, now.month, now.day),
    );

    // Evaluate against the item *as it would be*, without touching it.
    final candidate = item.copy()
      ..status = status ?? item.status
      ..priority = priority ?? item.priority;

    if (!query.matches(
      WebworkBoardProjection.itemLookup(section, candidate, categories),
    )) {
      return WebworkBoardDropPlan.refuse(
        'This card cannot be moved into "${column.name}": the column\'s '
        'condition would still not match it, and no further change is '
        'derivable from the condition.',
      );
    }

    return WebworkBoardDropPlan.accept(status: status, priority: priority);
  }
}
