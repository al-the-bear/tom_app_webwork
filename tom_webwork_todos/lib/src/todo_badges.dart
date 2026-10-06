/// The facet badges an item wears, on a checklist row (§4) and on a board card
/// (§6.3).
///
/// One widget rather than two: the two surfaces show the *same* facets, and
/// two renderings of one fact drift — the board would gain a badge the
/// checklist never grew, and the user would learn each surface separately.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Priority, due, estimate and tag badges for one todo item. Renders nothing
/// when the item has none of them.
class WebworkTodoBadges extends StatelessWidget {
  const WebworkTodoBadges({
    super.key,
    required this.item,
    this.showTags = true,
  });

  final WebworkTodo item;
  final bool showTags;

  /// Whether [status] wears a badge: every status the checkbox cannot express
  /// (§4). `not-started` and `completed` are already visible as the checkbox
  /// state, so badging them would be a second, redundant channel.
  ///
  /// Exhaustive on purpose, so a status the shared model gains is a compile
  /// error here rather than a silently unbadged row.
  static bool badgesStatus(WebworkTodoStatus status) => switch (status) {
    WebworkTodoStatus.notStarted || WebworkTodoStatus.completed => false,
    WebworkTodoStatus.inProgress ||
    WebworkTodoStatus.blocked ||
    WebworkTodoStatus.decisionNeeded ||
    WebworkTodoStatus.cancelled => true,
  };

  static Color priorityColor(WebworkTodoPriority priority) =>
      switch (priority) {
        WebworkTodoPriority.low => Colors.blueGrey,
        WebworkTodoPriority.medium => Colors.blue,
        WebworkTodoPriority.high => Colors.orange,
        WebworkTodoPriority.critical => Colors.red,
      };

  @override
  Widget build(BuildContext context) {
    final badges = <Widget>[
      if (badgesStatus(item.status))
        _Badge(text: item.status.wire, color: Colors.purple),
      if (item.priority != null)
        _Badge(text: item.priority!.wire, color: priorityColor(item.priority!)),
      if (item.due != null)
        _Badge(
          text: WebworkTodo.encodeDate(item.due!),
          color: Colors.teal,
          icon: Icons.event,
        ),
      if (item.estimate != null)
        _Badge(
          text: item.estimate!,
          color: Colors.indigo,
          icon: Icons.timer_outlined,
        ),
      if (showTags)
        for (final tag in item.tags) _Badge(text: '#$tag', color: Colors.grey),
    ];
    if (badges.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 4, runSpacing: 2, children: badges);
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: color.withValues(alpha: 0.4)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
        ],
        // Flexible, because a `Wrap` wraps *between* badges, never
        // inside one: a single badge wider than the line — a long tag at
        // double text scale on a 238 px card — overflowed (woneqrc7).
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: color),
          ),
        ),
      ],
    ),
  );
}
