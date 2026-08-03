/// The C3 checklist editor (D8 §4).
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';

import 'content_edit.dart';
import 'todo_badges.dart';

/// One row per item: checkbox, title field, badges, drag handle.
///
/// The widget edits the section body **in place** through
/// [WebworkTodoCodec.storeListInSection], so the open document and every
/// cross-cutting index (the D8 §8 `WebworkTodoIndex`, D5 print, search) see the
/// same body the editor sees. It does not keep a second model of the list: the
/// section *is* the model, re-read on every build.
class WebworkTodoChecklist extends StatefulWidget {
  const WebworkTodoChecklist({
    super.key,
    required this.section,
    this.readOnly = false,
    this.onChanged,
    this.onEdit,
  });

  final WebworkSection section;

  /// D5 §5 renders base/ours/theirs through this same builder. Read-only means
  /// no checkbox, no editable title, no reorder handle — not a greyed-out copy
  /// of the editing surface.
  final bool readOnly;

  /// Called after every applied mutation; the shell marks the document dirty.
  final VoidCallback? onChanged;

  /// Receives the per-step inverse of each mutation (see [WebworkContentEdit]).
  final WebworkContentEditSink? onEdit;

  @override
  State<WebworkTodoChecklist> createState() => _WebworkTodoChecklistState();
}

class _WebworkTodoChecklistState extends State<WebworkTodoChecklist> {
  static const _codec = WebworkTodoCodec();

  /// Per-editor, per-device view state — deliberately *not* in the body (§4).
  bool _doneCollapsed = false;

  /// Title controllers, keyed by item id. Kept across rebuilds so typing does
  /// not reset the cursor; pruned when an item disappears.
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, FocusNode> _focusNodes = {};

  /// The row to focus once after an insert.
  String? _pendingFocusId;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final f in _focusNodes.values) {
      f.dispose();
    }
    super.dispose();
  }

  WebworkTodoList get _list => _codec.listFromSection(widget.section);

  /// Applies [mutate] to the section's list, captures the inverse, and
  /// notifies. Every mutation in this editor goes through here — that is what
  /// makes "each edit is undoable and marks the document dirty" a property of
  /// the editor rather than of each call site.
  void _mutate(String label, void Function(WebworkTodoList list) mutate) {
    if (widget.readOnly) return;
    final previous = Map<String, Object?>.of(widget.section.content);
    final list = _list;
    mutate(list);
    _codec.storeListInSection(widget.section, list);
    widget.onEdit?.call(WebworkContentEdit(
      sectionId: widget.section.id,
      label: label,
      previousContent: previous,
    ));
    widget.onChanged?.call();
    setState(() {});
  }

  TextEditingController _controllerFor(WebworkTodo item) {
    final existing = _controllers[item.id];
    if (existing != null) {
      // Keep the field in step with the model when the change came from
      // elsewhere (an undo, a merge, a reload) without stomping on typing.
      if (existing.text != item.title && !_focusNodes[item.id]!.hasFocus) {
        existing.text = item.title;
      }
      return existing;
    }
    _focusNodes[item.id] = FocusNode();
    return _controllers[item.id] = TextEditingController(text: item.title);
  }

  void _pruneControllers(Set<String> liveIds) {
    for (final id in _controllers.keys.toList()) {
      if (liveIds.contains(id)) continue;
      _controllers.remove(id)!.dispose();
      _focusNodes.remove(id)!.dispose();
    }
  }

  // ── mutations ───────────────────────────────────────────────────────────

  void _toggleDone(WebworkTodo item) => _mutate(
        item.isDone ? 'Reopen todo' : 'Complete todo',
        (list) => list.byId(item.id)!.status = item.isDone
            ? WebworkTodoStatus.notStarted
            : WebworkTodoStatus.completed,
      );

  void _setStatus(WebworkTodo item, WebworkTodoStatus status) =>
      _mutate('Set status', (list) => list.byId(item.id)!.status = status);

  void _setPriority(WebworkTodo item, WebworkTodoPriority? priority) =>
      _mutate('Set priority', (list) => list.byId(item.id)!.priority = priority);

  void _setDue(WebworkTodo item, DateTime? due) =>
      _mutate('Set due date', (list) => list.byId(item.id)!.due = due);

  void _commitTitle(WebworkTodo item, String title) {
    final trimmed = title.trim();
    if (trimmed == item.title) return;
    // An emptied row is removed rather than kept as a blank item (§4) — a
    // checklist entry with no text is not a todo anybody can act on.
    if (trimmed.isEmpty) {
      _mutate('Remove todo', (list) => list.items.removeWhere((i) => i.id == item.id));
      return;
    }
    _mutate('Edit todo', (list) => list.byId(item.id)!.title = trimmed);
  }

  /// Commits [item]'s title and inserts a fresh row below it (§4).
  void _commitAndInsertBelow(WebworkTodo item) {
    final typed = _controllers[item.id]!.text.trim();
    final newId = const Uuid().v4();
    _mutate('Add todo', (list) {
      final current = list.byId(item.id);
      if (current == null) return;
      if (typed.isEmpty) {
        // An empty committed row is removed — including when Enter is what
        // commits it. The new row still appears, in the removed row's place.
        final at = list.items.indexOf(current);
        list.items
          ..removeAt(at)
          ..insert(at, WebworkTodo(id: newId, title: ''));
        return;
      }
      current.title = typed;
      list.items.insert(
        list.items.indexOf(current) + 1,
        WebworkTodo(id: newId, title: ''),
      );
    });
    _pendingFocusId = newId;
  }

  void _appendItem() {
    final newId = const Uuid().v4();
    _mutate('Add todo',
        (list) => list.items.add(WebworkTodo(id: newId, title: '')));
    _pendingFocusId = newId;
  }

  /// Moves [movedId] to sit immediately before [beforeId], or last when it is
  /// null.
  ///
  /// Expressed as ids rather than as indices because the visible list can be a
  /// subset of the stored one (a collapsed done group) — and because two rows
  /// with the same title and status are `==`, so an index round-trip through
  /// `indexOf` would move the wrong one.
  void _reorderById(String movedId, String? beforeId) =>
      _mutate('Reorder todos', (list) {
        final from = list.items.indexWhere((i) => i.id == movedId);
        if (from < 0) return;
        final item = list.items.removeAt(from);
        final to = beforeId == null
            ? -1
            : list.items.indexWhere((i) => i.id == beforeId);
        list.items.insert(to < 0 ? list.items.length : to, item);
      });

  // ── build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final list = _list;
    _pruneControllers({for (final i in list.items) i.id});

    // Build controllers before the frame so a pending focus target exists.
    for (final item in list.items) {
      _controllerFor(item);
    }
    final focusId = _pendingFocusId;
    if (focusId != null && _focusNodes.containsKey(focusId)) {
      _pendingFocusId = null;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _focusNodes[focusId]?.requestFocus(),
      );
    }

    final visible = [
      for (final item in list.items)
        if (!(_doneCollapsed && item.isDone)) item,
    ];
    final doneCount = list.done.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Header(
          total: list.items.length,
          doneCount: doneCount,
          collapsed: _doneCollapsed,
          onToggleCollapse: doneCount == 0
              ? null
              : () => setState(() => _doneCollapsed = !_doneCollapsed),
          onAdd: widget.readOnly ? null : _appendItem,
        ),
        Expanded(
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            itemCount: visible.length,
            // `onReorderItem` reports `newIndex` against the list with the
            // dragged row already removed, so the drop target is read from
            // that same shortened list.
            onReorderItem: (oldIndex, newIndex) {
              final rest = [...visible]..removeAt(oldIndex);
              _reorderById(
                visible[oldIndex].id,
                newIndex >= rest.length ? null : rest[newIndex].id,
              );
            },
            itemBuilder: (context, index) {
              final item = visible[index];
              return _TodoRow(
                key: ValueKey(item.id),
                index: index,
                item: item,
                readOnly: widget.readOnly,
                controller: _controllers[item.id]!,
                focusNode: _focusNodes[item.id]!,
                onToggleDone: () => _toggleDone(item),
                onCommitTitle: (text) => _commitTitle(item, text),
                onSubmitted: () => _commitAndInsertBelow(item),
                onStatus: (s) => _setStatus(item, s),
                onPriority: (p) => _setPriority(item, p),
                onDue: (d) => _setDue(item, d),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.total,
    required this.doneCount,
    required this.collapsed,
    required this.onToggleCollapse,
    required this.onAdd,
  });

  final int total;
  final int doneCount;
  final bool collapsed;
  final VoidCallback? onToggleCollapse;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
        child: Row(
          children: [
            Text('$doneCount of $total done',
                style: Theme.of(context).textTheme.bodySmall),
            const Spacer(),
            if (onToggleCollapse != null)
              TextButton.icon(
                onPressed: onToggleCollapse,
                icon: Icon(collapsed ? Icons.expand_more : Icons.expand_less),
                label: Text(collapsed ? 'Show done' : 'Hide done'),
              ),
            if (onAdd != null)
              IconButton(
                onPressed: onAdd,
                icon: const Icon(Icons.add),
                tooltip: 'Add todo',
              ),
          ],
        ),
      );
}

class _TodoRow extends StatelessWidget {
  const _TodoRow({
    super.key,
    required this.index,
    required this.item,
    required this.readOnly,
    required this.controller,
    required this.focusNode,
    required this.onToggleDone,
    required this.onCommitTitle,
    required this.onSubmitted,
    required this.onStatus,
    required this.onPriority,
    required this.onDue,
  });

  final int index;
  final WebworkTodo item;
  final bool readOnly;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onToggleDone;
  final ValueChanged<String> onCommitTitle;
  final VoidCallback onSubmitted;
  final ValueChanged<WebworkTodoStatus> onStatus;
  final ValueChanged<WebworkTodoPriority?> onPriority;
  final ValueChanged<DateTime?> onDue;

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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Checkbox(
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
                            decoration: TextDecoration.lineThrough)
                        : null,
                    // No rich-text toolbar binds to a title (§2.1) — it is a
                    // plain single-line string, and this is the whole editor
                    // for it.
                    // Exactly two commit paths, and they are disjoint: Enter
                    // commits and inserts below, losing focus commits in
                    // place. There is deliberately no `onEditingComplete` —
                    // it fires *in addition to* `onSubmitted` on a done
                    // action, so one keypress would run two writes and yield
                    // two inverses for a single user action.
                    onSubmitted: (_) => onSubmitted(),
                    onTapOutside: (_) {
                      focusNode.unfocus();
                      onCommitTitle(controller.text);
                    },
                  ),
          ),
          WebworkTodoBadges(item: item),
          if (!readOnly)
            _RowMenu(
              item: item,
              onStatus: onStatus,
              onPriority: onPriority,
              onDue: onDue,
            ),
          if (!readOnly)
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.drag_handle, size: 18),
              ),
            ),
        ],
      ),
    );
  }
}

/// The row's status / priority / due control (§4: "context menu / detail
/// popover"). One menu rather than three inline pickers, because a checklist
/// row is read far more often than its facets are changed.
class _RowMenu extends StatelessWidget {
  const _RowMenu({
    required this.item,
    required this.onStatus,
    required this.onPriority,
    required this.onDue,
  });

  final WebworkTodo item;
  final ValueChanged<WebworkTodoStatus> onStatus;
  final ValueChanged<WebworkTodoPriority?> onPriority;
  final ValueChanged<DateTime?> onDue;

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
              onTap: () => onPriority(
                priority == item.priority ? null : priority,
              ),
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
        ],
      );
}
