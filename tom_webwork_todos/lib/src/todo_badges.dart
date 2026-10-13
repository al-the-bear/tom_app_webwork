/// The facet badges an item wears, on a checklist row (§4) and on a board card
/// (§6.3).
///
/// One widget rather than two: the two surfaces show the *same* facets, and
/// two renderings of one fact drift — the board would gain a badge the
/// checklist never grew, and the user would learn each surface separately.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Priority, due, estimate and tag badges for one todo item. Renders nothing
/// when the item has none of them.
class WebworkTodoBadges extends StatelessWidget {
  const WebworkTodoBadges({
    super.key,
    required this.item,
  });

  final WebworkTodo item;

  /// Whether [status] wears a badge: every status the checkbox cannot express
  /// (§4). `not-started` and `completed` are already visible as the checkbox
  /// state, so badging them would be a second, redundant channel.
  ///
  /// Exhaustive on purpose, so a status the shared model gains is a compile
  /// error here rather than a silently unbadged row.
  static bool _badgesStatus(WebworkTodoStatus status) => switch (status) {
    WebworkTodoStatus.notStarted || WebworkTodoStatus.completed => false,
    WebworkTodoStatus.inProgress ||
    WebworkTodoStatus.blocked ||
    WebworkTodoStatus.decisionNeeded ||
    WebworkTodoStatus.cancelled => true,
  };

  static Color _priorityColor(WebworkTodoPriority priority) =>
      switch (priority) {
        WebworkTodoPriority.low => Colors.blueGrey,
        WebworkTodoPriority.medium => Colors.blue,
        WebworkTodoPriority.high => Colors.orange,
        WebworkTodoPriority.critical => Colors.red,
      };

  /// Whether [item] wears any badge — what a row asks before giving the
  /// badges a line of their own.
  static bool hasAny(WebworkTodo item) => _badgesOf(item).isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final badges = _badgesOf(item);
    if (badges.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 4, runSpacing: 2, children: badges);
  }

  static List<Widget> _badgesOf(WebworkTodo item) => <Widget>[
      if (_badgesStatus(item.status))
        _Badge(text: item.status.wire, color: Colors.purple),
      if (item.priority != null)
        _Badge(text: item.priority!.wire, color: _priorityColor(item.priority!)),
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
      for (final tag in item.tags) _Badge(text: '#$tag', color: Colors.grey),
      // What the row does not show: that there is more to read (a
      // description) and what the todo waits on (its dependencies). Shown on
      // the row and on a board card alike, so the details are discoverable
      // without opening every todo.
      if (item.hasBlocker)
        Tooltip(
          key: Key('webwork-todo-has-blockers-${item.id}'),
          message: [
            if (item.blockedBy.isNotEmpty)
              'Blocked by ${item.blockedBy.length} '
                  '${item.blockedBy.length == 1 ? 'todo' : 'todos'}',
            for (final condition in item.blockedUntil) 'Until $condition',
          ].join('\n'),
          child: _Badge(
            text: '${item.blockedBy.length + item.blockedUntil.length}',
            color: Colors.red,
            icon: Icons.block,
          ),
        ),
      if (item.hasOpenDecision)
        Tooltip(
          key: Key('webwork-todo-has-open-decisions-${item.id}'),
          message: [
            for (final d in item.decisions)
              if (d.isOpen) d.summary,
          ].join('\n'),
          child: _Badge(
            text: '${item.decisions.where((d) => d.isOpen).length}',
            color: Colors.purple,
            icon: Icons.help_outline,
          ),
        ),
      if ((item.description ?? '').trim().isNotEmpty ||
          (item.notes ?? '').trim().isNotEmpty)
        Tooltip(
          key: Key('webwork-todo-has-description-${item.id}'),
          message: 'Has a description or notes',
          child: const _Badge(
            text: 'notes',
            color: Colors.brown,
            icon: Icons.notes,
          ),
        ),
      if (item.dependencies.isNotEmpty)
        Tooltip(
          key: Key('webwork-todo-has-dependencies-${item.id}'),
          message: 'Depends on ${item.dependencies.length} '
              '${item.dependencies.length == 1 ? 'todo' : 'todos'}',
          child: _Badge(
            text: '${item.dependencies.length}',
            color: Colors.deepOrange,
            icon: Icons.link,
          ),
        ),
    ];
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    // The hue names the facet; its lightness is moved until the text reads on
    // the chip, in either theme (wonetestb4).
    final chip =
        webworkTintedChip(color, Theme.of(context).colorScheme.surface);
    return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: chip.background,
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: chip.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 11, color: chip.foreground),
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
            style: TextStyle(fontSize: 11, color: chip.foreground),
          ),
        ),
      ],
    ),
  );
  }
}
