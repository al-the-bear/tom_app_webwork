/// The one todo row (D8 §4), shared by every surface that shows a todo as a
/// line rather than as a card.
///
/// It was extracted from the checklist when the D11 §8 annotation panel needed
/// the same row: a second todo form would have meant two places to keep the
/// checkbox-is-`not-started`↔`completed`-only rule, two row menus, and two
/// answers to what a blank title means. The row is deliberately **controlled** —
/// it owns no state and reports every change — so the checklist can edit the
/// section body in place while the annotation panel writes through the D11
/// store, without the row knowing which of the two it is in.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'todo_badges.dart';

/// One todo rendered as a row: checkbox, title field, badges, row menu, and —
/// when [index] is given — a reorder handle.
///
/// [index] is null wherever the row is not inside a `ReorderableListView`; a
/// drag handle outside one throws, so the absence of an index is what makes
/// this reusable rather than a flag that asks for the same thing.
class WebworkTodoRow extends StatelessWidget {
  const WebworkTodoRow({
    super.key,
    this.index,
    required this.item,
    required this.readOnly,
    required this.controller,
    required this.focusNode,
    required this.onToggleDone,
    required this.onCommitTitle,
    this.onSubmitted,
    required this.onStatus,
    required this.onPriority,
    required this.onDue,
    this.onPromote,
    this.onDelete,
  });

  /// Position within the enclosing reorderable list, or null when there is
  /// none.
  final int? index;

  final WebworkTodo item;

  /// D5 §5 renders base/ours/theirs through this same row. Read-only means no
  /// checkbox, no editable title, no menu and no handle — not a greyed-out copy
  /// of the editing surface.
  final bool readOnly;

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onToggleDone;
  final ValueChanged<String> onCommitTitle;

  /// Enter behaviour. Null where there is no "next row" to insert (the D11
  /// panel edits one todo, not a list), in which case Enter commits in place.
  final VoidCallback? onSubmitted;

  final ValueChanged<WebworkTodoStatus> onStatus;
  final ValueChanged<WebworkTodoPriority?> onPriority;
  final ValueChanged<DateTime?> onDue;

  /// D8 §3.4 promotion, offered only where the item is a **section body** item.
  ///
  /// Null in the D11 §8 annotation panel, and absent from the menu there
  /// rather than disabled: an anchored todo lives in the folder's store, not in
  /// a section's `content.items`, so there is nothing for the D5 §2 extraction
  /// to move out.
  final VoidCallback? onPromote;

  /// Deletes the item (D8 §4), offered where the host's list owns deletion.
  ///
  /// Null in the D11 §8 annotation panel, and absent from the menu there:
  /// D11 §7.2 makes deleting an anchored todo the panel's own explicit act,
  /// with its own control beside the row.
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      item.title,
      style: item.isDone
          ? const TextStyle(decoration: TextDecoration.lineThrough)
          : null,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      // The row's width is read so the badges can be capped at a share of it:
      // a `Wrap` placed in a `Row` as a non-flex child is given no width
      // limit, so it never wrapped — a row with a due date, an estimate and
      // three tags ran 450 px past a desktop pane's edge (woneqrc7). Half the
      // row is the cap: the title keeps at least as much as the facets.
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Checkbox(
              // Keyed per item so the control is addressable rather than found
              // by type. The D11 §8.1 panel's own suites stub this row and key
              // it exactly this way; an unkeyed production checkbox meant the
              // stub and the real row could not be driven by the same finder,
              // which is how the join between them went untested.
              key: Key('todo-done-${item.id}'),
              value: item.isDone,
              // The checkbox is the `not-started` ↔ `completed` control only
              // (§4); the other three statuses come from the row menu, so a
              // blocked item's box is unchecked and stays that way when clicked
              // into `completed`.
              onChanged: readOnly ? null : (_) => onToggleDone(),
            ),
            Expanded(
              child: readOnly
                  ? title
                  : TextField(
                      controller: controller,
                      focusNode: focusNode,
                      decoration: const InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: 'Todo',
                      ),
                      style: item.isDone
                          ? const TextStyle(
                              decoration: TextDecoration.lineThrough,
                            )
                          : null,
                      // No rich-text toolbar binds to a title (§2.1) — it is a
                      // plain single-line string, and this is the whole editor
                      // for it.
                      // Exactly two commit paths, and they are disjoint: Enter
                      // commits (and, in a list, inserts below), losing focus
                      // commits in place. There is deliberately no
                      // `onEditingComplete` — it fires *in addition to*
                      // `onSubmitted` on a done action, so one keypress would run
                      // two writes and yield two inverses for a single user
                      // action.
                      onSubmitted: (_) =>
                          (onSubmitted ??
                          () => onCommitTitle(controller.text))(),
                      onTapOutside: (_) {
                        focusNode.unfocus();
                        onCommitTitle(controller.text);
                      },
                    ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth.isFinite
                    ? constraints.maxWidth * _badgeShare
                    : double.infinity,
              ),
              child: WebworkTodoBadges(item: item),
            ),
            if (!readOnly)
              WebworkTodoRowMenu(
                item: item,
                onStatus: onStatus,
                onPriority: onPriority,
                onDue: onDue,
                onPromote: onPromote,
                onDelete: onDelete,
              ),
            if (!readOnly && index != null)
              ReorderableDragStartListener(
                index: index!,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.drag_handle, size: 18),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The most of the row's width the badges may take; they wrap inside it.
  static const double _badgeShare = 0.5;
}

/// The row's status / priority / due control (§4: "context menu / detail
/// popover"). One menu rather than three inline pickers, because a checklist
/// row is read far more often than its facets are changed.
class WebworkTodoRowMenu extends StatelessWidget {
  const WebworkTodoRowMenu({
    super.key,
    required this.item,
    required this.onStatus,
    required this.onPriority,
    required this.onDue,
    this.onPromote,
    this.onDelete,
  });

  final WebworkTodo item;
  final ValueChanged<WebworkTodoStatus> onStatus;
  final ValueChanged<WebworkTodoPriority?> onPriority;
  final ValueChanged<DateTime?> onDue;
  final VoidCallback? onPromote;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) => PopupMenuButton<void>(
    icon: const Icon(Icons.more_horiz, size: 18),
    tooltip: 'Todo options',
    itemBuilder: (context) => [
      for (final status in WebworkTodoStatus.values)
        PopupMenuItem<void>(
          value: null,
          onTap: () => onStatus(status),
          child: Row(
            children: [
              Icon(
                status == item.status
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 16,
              ),
              const SizedBox(width: 8),
              Text(status.wire),
            ],
          ),
        ),
      const PopupMenuDivider(),
      for (final priority in WebworkTodoPriority.values)
        PopupMenuItem<void>(
          onTap: () => onPriority(priority == item.priority ? null : priority),
          child: Row(
            children: [
              Icon(
                priority == item.priority
                    ? Icons.check_box
                    : Icons.check_box_outline_blank,
                size: 16,
              ),
              const SizedBox(width: 8),
              Text(priority.wire),
            ],
          ),
        ),
      const PopupMenuDivider(),
      PopupMenuItem<void>(
        onTap: () async {
          final picked = await showDatePicker(
            context: context,
            initialDate: item.due ?? DateTime.now(),
            firstDate: DateTime.utc(2000),
            lastDate: DateTime.utc(2100),
          );
          if (picked != null) onDue(picked);
        },
        child: const Text('Set due date…'),
      ),
      if (item.due != null)
        PopupMenuItem<void>(
          onTap: () => onDue(null),
          child: const Text('Clear due date'),
        ),
      if (onPromote != null) ...[
        const PopupMenuDivider(),
        PopupMenuItem<void>(
          key: const Key('webwork-todo-promote'),
          onTap: onPromote,
          child: const Text('Promote to section…'),
        ),
      ],
      if (onDelete != null) ...[
        const PopupMenuDivider(),
        PopupMenuItem<void>(
          key: const Key('webwork-todo-delete'),
          onTap: onDelete,
          child: const Row(
            children: [
              Icon(Icons.delete_outline, size: 16),
              SizedBox(width: 8),
              Text('Delete todo'),
            ],
          ),
        ),
      ],
    ],
  );
}
