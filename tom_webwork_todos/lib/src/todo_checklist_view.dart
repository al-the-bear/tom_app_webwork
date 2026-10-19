/// The C3 checklist editor (D8 §4).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'promote_flow.dart';
import 'todo_details.dart';
import 'todo_references.dart';
import 'todo_row.dart';
import 'todo_transfer_ui.dart';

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
    this.newSectionId,
    this.onBlockSelected,
    this.focusItemId,
    this.author,
  });

  final WebworkSection section;

  /// The item the checklist opens on (D8 §7.2: the board overlay for an item
  /// card shows the owning section "with the item focused"), or null.
  ///
  /// The row is marked and scrolled into view once, when the checklist first
  /// shows it; an editable checklist also puts the cursor in its title. An id
  /// that names no item of this list — the item was promoted away while the
  /// board was open — marks nothing.
  final String? focusItemId;

  /// Who this editor's edits are made as (D3 §1.2 identity, through
  /// `WebworkIdentity.attributionOf`), or null when no identity is set. A row
  /// added here records it as `author`, and a row completed here records it
  /// as `completed_by` (D8 §2.1).
  final String? author;

  /// D5 §5 renders base/ours/theirs through this same builder. Read-only means
  /// no checkbox, no editable title, no reorder handle — not a greyed-out copy
  /// of the editing surface.
  final bool readOnly;

  /// Called after every applied mutation; the shell marks the document dirty.
  final VoidCallback? onChanged;

  /// Reports the focused row as a D2 §4.1 block anchor, or clears it.
  ///
  /// The id is the **todo item's** id, which is what
  /// `webworkSectionPlainText` resolves against `content.items`.
  final ValueChanged<String?>? onBlockSelected;

  /// Mints the UUID for a §3.4 promotion's new section.
  ///
  /// Injected rather than called inline so a test can name the section it is
  /// about to assert on — the same reason `WebworkCalendarView` takes
  /// `newAppointmentId`. Production leaves it null and gets a v4.
  final String Function()? newSectionId;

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

  /// The row *Add* or Enter opened and nobody has given a title yet (D8 §4).
  ///
  /// It is drawn and focused like any row but is not in the body: it is
  /// written when it gets a title — one entry, "Add todo" — and dropped
  /// without a write when it is left empty. Writing it on opening made adding
  /// one todo three history entries (the empty row, the title with Enter's
  /// next empty row, and that row's removal), so the first Undo brought back
  /// an invisible blank row.
  WebworkTodo? _draft;

  /// The item [_draft] sits after; null for the top of the list. An item that
  /// is no longer there puts it at the end.
  String? _draftAfter;

  /// The row [WebworkTodoChecklist.focusItemId] names, so it can be scrolled
  /// to; and which id that was last done for, so it is done once.
  final GlobalKey _focusedRowKey = GlobalKey();
  String? _revealed;

  /// The id last reported to the shell, so a rebuild that re-focuses the same
  /// row does not report it twice.
  String? _reported;

  /// D36 §10: whether rows show their selection control, and which are in it.
  bool _selecting = false;
  final Set<String> _selection = {};

  @override
  void dispose() {
    widget.onBlockSelected?.call(null);
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final f in _focusNodes.values) {
      f.dispose();
    }
    super.dispose();
  }

  /// Reports [id] as the selected block, once.
  ///
  /// **Losing focus does not clear it**, which is the one rule here worth
  /// stating: writing a comment about the focused row means typing into the
  /// annotation panel, and that takes focus away from the row. An editor that
  /// cleared on blur would therefore retract the anchor at the exact moment it
  /// is needed — the defect this reporting exists to remove, reintroduced one
  /// listener lower down. The anchor is cleared when the row is *gone* or the
  /// editor is.
  void _report(String? id) {
    if (id == _reported) return;
    _reported = id;
    widget.onBlockSelected?.call(id);
  }

  WebworkTodoList get _list => _codec.listFromSection(widget.section);

  /// Applies [mutate] to the section's list and notifies. Every mutation in
  /// this editor goes through here — that is what makes "each edit is undoable
  /// and marks the document dirty" a property of the editor rather than of each
  /// call site.
  ///
  /// The inverse the §2.3 write produces reaches the document's recorder on its
  /// own; this editor neither captures one nor hands one out. The same write
  /// owns the `modified` stamp.
  void _mutate(String label, void Function(WebworkTodoList list) mutate) {
    if (widget.readOnly) return;
    final list = _list;
    mutate(list);
    final undo = _codec.storeListInSection(widget.section, list, label: label);
    // Null means the mutation produced the body that was already there —
    // re-committing a title unchanged, or ticking a box back to where it was.
    if (undo == null) return;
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
    final node = FocusNode();
    final id = item.id;
    node.addListener(() {
      if (node.hasFocus) _report(id);
    });
    // The two keyboard deletes (D8 §4). Handled on the title's own focus node,
    // which sees a key before the text field's editing shortcuts do — Backspace
    // in an empty field would otherwise be consumed as a no-op character
    // delete and never reach the row.
    node.onKeyEvent = (node, event) {
      if (widget.readOnly || event is! KeyDownEvent) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey != LogicalKeyboardKey.backspace) {
        return KeyEventResult.ignored;
      }
      final keyboard = HardwareKeyboard.instance;
      final command = keyboard.isMetaPressed || keyboard.isControlPressed;
      final shortcut = command && keyboard.isShiftPressed;
      final emptied = _controllers[id]?.text.isEmpty ?? false;
      if (!shortcut && !emptied) return KeyEventResult.ignored;
      if (id == _draft?.id) {
        _dropDraft(focusNeighbour: true);
        return KeyEventResult.handled;
      }
      final item = _list.byId(id);
      if (item == null) return KeyEventResult.ignored;
      unawaited(_delete(item, fromKeyboard: true));
      return KeyEventResult.handled;
    };
    _focusNodes[id] = node;
    return _controllers[id] = TextEditingController(text: item.title);
  }

  void _pruneControllers(Set<String> liveIds) {
    for (final id in _controllers.keys.toList()) {
      if (liveIds.contains(id)) continue;
      // The anchored row has been deleted (or moved out by a §3.4 promotion),
      // so the id names nothing in this section any more.
      if (id == _reported) _report(null);
      _controllers.remove(id)!.dispose();
      _focusNodes.remove(id)!.dispose();
    }
  }

  // ── mutations ───────────────────────────────────────────────────────────

  void _toggleDone(WebworkTodo item) {
    if (_isDraft(item)) {
      // Ticking the open row writes it, completed, as one entry — when it has
      // a title; a row with none is not a todo yet.
      final title = _controllers[item.id]!.text.trim();
      if (title.isEmpty) return;
      _writeDraft(
        title,
        (draft) => draft.changeStatus(
          WebworkTodoStatus.completed,
          on: DateTime.now(),
          by: widget.author,
        ),
      );
      return;
    }
    // The checkbox's tap takes the focus from the title field, whose commit
    // runs first: an empty open row has just closed, and a typed one has just
    // been written. [item] is the row as it was drawn, so the stored one decides.
    final stored = _list.byId(item.id);
    if (stored == null) return;
    _mutate(
      stored.isDone ? 'Reopen todo' : 'Complete todo',
      (list) => list.byId(item.id)!.changeStatus(
        stored.isDone
            ? WebworkTodoStatus.notStarted
            : WebworkTodoStatus.completed,
        on: DateTime.now(),
        by: widget.author,
      ),
    );
  }

  bool _isDraft(WebworkTodo item) => item.id == _draft?.id;

  /// [list]'s items with the open row in its place.
  List<WebworkTodo> _shown(WebworkTodoList list) {
    final draft = _draft;
    if (draft == null) return list.items;
    return [...list.items]..insert(_draftIndex(list.items, _draftAfter), draft);
  }

  /// Where the open row goes in [items]: after [after], at the top for null,
  /// at the end when [after] is gone.
  static int _draftIndex(List<WebworkTodo> items, String? after) {
    if (after == null) return 0;
    final i = items.indexWhere((item) => item.id == after);
    return i < 0 ? items.length : i + 1;
  }

  /// Opens a new, empty row after [after] (null for the top) and focuses it.
  /// Nothing is written.
  void _openDraft(String? after) {
    final draft = _newItem(const Uuid().v4());
    setState(() {
      _draft = draft;
      _draftAfter = after;
    });
    _pendingFocusId = draft.id;
  }

  /// Closes the open row without writing anything; with [focusNeighbour],
  /// the row above it takes the cursor, as a deleted row's neighbour does.
  void _dropDraft({bool focusNeighbour = false}) {
    final after = _draftAfter;
    setState(() => _draft = null);
    if (focusNeighbour && after != null) _pendingFocusId = after;
  }

  /// Writes the open row with [title] in its place — one entry, "Add todo" —
  /// after [also] has been applied to it, and returns its id.
  String _writeDraft(String title, [void Function(WebworkTodo draft)? also]) {
    final draft = _draft!..title = title;
    also?.call(draft);
    final after = _draftAfter;
    _draft = null;
    _mutate(
      'Add todo',
      (list) => list.items.insert(_draftIndex(list.items, after), draft),
    );
    return draft.id;
  }

  /// A new, empty row: created today by this editor's author (D8 §2.1).
  WebworkTodo _newItem(String id) => WebworkTodo(id: id, title: '')
    ..recordCreation(on: DateTime.now(), author: widget.author);

  /// Opens the details editor (D8 §4) for [item] and writes what it returns
  /// as one edit — one undo entry however many fields changed.
  Future<void> _editDetails(WebworkTodo item) async {
    final edited = await showWebworkTodoDetails(
      context,
      todo: item,
      candidates: webworkTodoCandidates(widget.section.document),
      author: widget.author,
    );
    if (edited == null || !mounted) return;
    _mutate('Edit todo details', (list) {
      final current = list.byId(item.id);
      if (current != null) webworkCopyTodoDetails(edited, current);
    });
  }

  /// D8 §3.4: promote [item] into its own section (D5 §2 extraction).
  ///
  /// The controllers for the promoted row are pruned on the next build, as they
  /// are for any removed item — a promotion is a removal from this list plus an
  /// arrival elsewhere, and this editor only has to know the first half.
  Future<void> _promote(WebworkTodo item) async {
    await runWebworkPromoteTodoItems(
      context,
      host: widget.section,
      itemIds: [item.id],
      onChanged: widget.onChanged,
      newSectionId: widget.newSectionId,
    );
    if (mounted) setState(() {});
  }

  /// Deletes [item] from the list (D8 §4): one undo entry, through the same
  /// §2.3 write as every other edit here.
  ///
  /// When something else in the document names the item — another todo's
  /// dependency, a board's pin — the user is asked first, with those places
  /// listed; they are left as they are, pointing at nothing, because rewriting
  /// other sections is not what a delete asked for. From the keyboard the
  /// cursor moves to the row above (or the next one), so deleting several in
  /// a row is a run of keypresses rather than a hunt for the next field.
  Future<void> _delete(WebworkTodo item, {bool fromKeyboard = false}) async {
    final references = webworkTodoItemReferences(widget.section, item.id);
    if (references.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete todo?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('"${item.title.isEmpty ? 'Untitled' : item.title}" is '
                  'named elsewhere in this document:'),
              const SizedBox(height: 8),
              for (final reference in references)
                Text('• ${reference.description}'),
              const SizedBox(height: 8),
              const Text('Those references stay and will point at nothing.'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('webwork-todo-delete-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final items = _list.items;
    final at = items.indexWhere((i) => i.id == item.id);
    if (at < 0) return;
    final neighbour = at > 0
        ? items[at - 1].id
        : (at + 1 < items.length ? items[at + 1].id : null);
    _mutate(
      'Delete todo',
      (list) => list.items.removeWhere((i) => i.id == item.id),
    );
    if (fromKeyboard && neighbour != null) _pendingFocusId = neighbour;
  }

  void _commitTitle(WebworkTodo item, String title) {
    final trimmed = title.trim();
    if (_isDraft(item)) {
      // The open row is written when it has a title and closed when it has
      // none — either way one act, at most one entry.
      if (trimmed.isEmpty) {
        _dropDraft();
      } else {
        _writeDraft(trimmed);
      }
      return;
    }
    // An emptied row is removed rather than kept as a blank item (§4) — a
    // checklist entry with no text is not a todo anybody can act on. Checked
    // before the unchanged test: a row inserted by Enter or Add is stored with
    // an empty title, so leaving it untouched is "unchanged" and would keep it.
    if (trimmed.isEmpty) {
      _mutate(
        'Remove todo',
        (list) => list.items.removeWhere((i) => i.id == item.id),
      );
      return;
    }
    if (trimmed == item.title) return;
    _mutate('Edit todo', (list) => list.byId(item.id)!.title = trimmed);
  }

  /// Commits [item]'s title and opens a fresh row below it (§4). The new
  /// row is the open row, so Enter writes at most the title.
  void _commitAndInsertBelow(WebworkTodo item) {
    final typed = _controllers[item.id]!.text.trim();
    if (_isDraft(item)) {
      // Enter on an empty open row leaves it where it is.
      if (typed.isEmpty) return;
      _openDraft(_writeDraft(typed));
      return;
    }
    if (typed.isEmpty) {
      // An emptied row is removed — including when Enter is what commits it —
      // and the new row opens in its place.
      final items = _list.items;
      final at = items.indexWhere((i) => i.id == item.id);
      final before = at > 0 ? items[at - 1].id : null;
      _mutate(
        'Remove todo',
        (list) => list.items.removeWhere((i) => i.id == item.id),
      );
      _openDraft(before);
      return;
    }
    if (typed != item.title) {
      _mutate('Edit todo', (list) => list.byId(item.id)!.title = typed);
    }
    _openDraft(item.id);
  }

  /// *Add*: an open row at the end of the list. Nothing is written until it
  /// has a title.
  void _appendItem() {
    final items = _list.items;
    _openDraft(items.isEmpty ? null : items.last.id);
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

  // ── moving and copying (D36 §10) ────────────────────────────────────────

  WebworkTodoTransferSource get _source =>
      WebworkTodoTransferSource.section(widget.section);

  /// The ids a gesture on [item] acts on: the selection when the item is in
  /// it, the item alone otherwise.
  List<String> _idsFor(WebworkTodo? item) {
    final items = _list.items;
    if (item == null || (_selection.contains(item.id) && _selection.isNotEmpty)) {
      return [for (final t in items) if (_selection.contains(t.id)) t.id];
    }
    return [item.id];
  }

  /// [ids] as a move out of this section, with what it would leave behind.
  WebworkTodoTransfer _moveOf(List<String> ids, {bool drag = false}) {
    final items = _list.items;
    final moved = [for (final t in items) if (ids.contains(t.id)) t];
    final document = widget.section.document;
    final idSet = ids.toSet();
    return WebworkTodoTransfer(todos: moved, source: _source).asMove(
      links: webworkTodoTransferLinks(moved: moved, remaining: items),
      pins: document == null
          ? const []
          : webworkTodoTransferPins(document, widget.section.id, idSet),
      removeFromSource: drag ? () => _removeMoved(idSet) : null,
    );
  }

  void _removeMoved(Set<String> ids) {
    if (!mounted) return;
    webworkRemoveTodosFromSection(widget.section, ids,
        label: ids.length == 1 ? 'Move todo out' : 'Move ${ids.length} todos out');
    _selection.removeAll(ids);
    widget.onChanged?.call();
    setState(() {});
  }

  Future<void> _copy(List<String> ids) async {
    if (ids.isEmpty) return;
    final items = _list.items;
    await WebworkTodoClipboard.instance.put(WebworkTodoTransfer(
      todos: [for (final t in items) if (ids.contains(t.id)) t],
      source: _source,
    ));
  }

  Future<void> _cut(List<String> ids) async {
    if (ids.isEmpty || widget.readOnly) return;
    await WebworkTodoClipboard.instance.put(_moveOf(ids));
    if (!mounted) return;
    _mutate(ids.length == 1 ? 'Cut todo' : 'Cut ${ids.length} todos',
        (list) => list.items.removeWhere((t) => ids.contains(t.id)));
    _selection.removeAll(ids);
  }

  Future<void> _paste() async {
    final transfer = await WebworkTodoClipboard.instance.read();
    if (!mounted) return;
    if (transfer == null) {
      webworkShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'todo-clipboard',
        message: 'The clipboard holds no todos.',
      );
      return;
    }
    if (await _receive(transfer, after: _reported)) {
      WebworkTodoClipboard.instance.pasted();
    }
  }

  /// Puts [transfer]'s todos into this section after [after], once the user
  /// confirmed: one history entry here, and for a dragged move one in the
  /// source as well. Answers whether it landed.
  Future<bool> _receive(WebworkTodoTransfer transfer, {String? after}) async {
    final existing = {for (final t in _list.items) t.id};
    final landed = webworkTodosIntoSection(transfer,
        existingIds: existing, newId: () => const Uuid().v4());
    final choice = await showWebworkTodoTransferDialog(
      context,
      transfer: transfer,
      move: transfer.isMove,
      target: _source.label,
      ids: (_, _) => [for (final t in landed) t.id],
    );
    if (choice == null || !mounted) return false;
    final n = landed.length;
    webworkInsertTodosIntoSection(widget.section, landed,
        after: after,
        label: '${transfer.isMove ? 'Move' : 'Copy'} '
            '${n == 1 ? 'todo' : '$n todos'} in');
    transfer.removeFromSource?.call();
    widget.onChanged?.call();
    setState(() {});
    return true;
  }

  void _onDrop(WebworkTodoTransfer transfer, bool copy) {
    // Within one list — or from a board card of this list — a plain drag is
    // not a move: the todo is already here. Only a copy lands.
    if (transfer.source.sectionId == widget.section.id && !copy) return;
    unawaited(_receive(copy ? transfer.asCopy() : transfer,
        after: _reported));
  }

  // ── build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final shown = _shown(list);
    _pruneControllers({for (final i in shown) i.id});

    // Build controllers before the frame so a pending focus target exists.
    for (final item in shown) {
      _controllerFor(item);
    }
    final focusId = _pendingFocusId;
    if (focusId != null && _focusNodes.containsKey(focusId)) {
      _pendingFocusId = null;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _focusNodes[focusId]?.requestFocus(),
      );
    }

    final target = widget.focusItemId;
    if (target != null && target != _revealed && list.byId(target) != null) {
      _revealed = target;
      // A collapsed done group would hide the very row being asked for.
      if (list.byId(target)!.isDone) _doneCollapsed = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final row = _focusedRowKey.currentContext;
        if (row == null || !mounted) return;
        unawaited(Scrollable.ensureVisible(row, alignment: 0.3));
        if (!widget.readOnly) _focusNodes[target]?.requestFocus();
      });
    }

    final visible = [
      for (final item in shown)
        if (!(_doneCollapsed && item.isDone)) item,
    ];
    final doneCount = list.done.length;

    // The list fills what is left where there is a bottom to fill to, and
    // takes only what it needs where there is not. The §3.7 frame lays a body
    // out inside a `Column`, which hands a non-flex child an unbounded height
    // — an embedded todo section, and the card's section drawn in the board's
    // §7.2 overlay, both reach `build` with `maxHeight == infinity`. An
    // `Expanded` there is not a layout that looks wrong but an assertion
    // during layout, and no ancestor can correct it because the frame's own
    // `Column` re-unbounds whatever an ancestor decided. Same decision, and
    // for the same reason, as the D9 day list and the D33 editor. The items
    // are the body, so the unbounded arm shows all of them and lets the host
    // scroll — a capped slice is right for a *view* of one day, not for the
    // content itself.
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _Header(
            total: list.items.length,
            doneCount: doneCount,
            collapsed: _doneCollapsed,
            onToggleCollapse: doneCount == 0
                ? null
                : () => setState(() => _doneCollapsed = !_doneCollapsed),
            onAdd: widget.readOnly ? null : _appendItem,
            transfer: widget.readOnly
                ? null
                : WebworkTodoTransferBar(
                    selecting: _selecting,
                    selectedCount: _selection.length,
                    onToggleSelecting: () => setState(() {
                      _selecting = !_selecting;
                      if (!_selecting) _selection.clear();
                    }),
                    onCut: _selection.isEmpty
                        ? null
                        : () => unawaited(_cut(_idsFor(null))),
                    onCopy: _selection.isEmpty
                        ? null
                        : () => unawaited(_copy(_idsFor(null))),
                    onPaste: () => unawaited(_paste()),
                  ),
          ),
          _fill(
            bounded: constraints.hasBoundedHeight,
            child: widget.readOnly
                ? _rows(visible, shrinkWrap: !constraints.hasBoundedHeight)
                : WebworkTodoDropZone(
                    key: Key('webwork-todo-drop-${widget.section.id}'),
                    onDrop: _onDrop,
                    child: _rows(visible,
                        shrinkWrap: !constraints.hasBoundedHeight),
                  ),
          ),
        ],
      ),
    );
  }

  /// [child] fills the remaining height when there is one, and takes what it
  /// needs when there is not.
  Widget _fill({required bool bounded, required Widget child}) =>
      bounded ? Expanded(child: child) : child;

  Widget _rows(List<WebworkTodo> visible, {required bool shrinkWrap}) =>
      ReorderableListView.builder(
        shrinkWrap: shrinkWrap,
        // Shrink-wrapped, the list is one element of the host's flow and
        // the host scrolls; a list that scrolled on its own inside one
        // would swallow the host's gesture.
        physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
        buildDefaultDragHandles: false,
        itemCount: visible.length,
        // `onReorderItem` reports `newIndex` against the list with the
        // dragged row already removed, so the drop target is read from
        // that same shortened list.
        onReorderItem: (oldIndex, newIndex) {
          final rest = [...visible]..removeAt(oldIndex);
          // The open row is not in the body, so the target is the first
          // stored row from the drop position on.
          final before = [
            for (var i = newIndex; i < rest.length; i++)
              if (!_isDraft(rest[i])) rest[i].id,
          ];
          _reorderById(
            visible[oldIndex].id,
            before.isEmpty ? null : before.first,
          );
        },
        itemBuilder: (context, index) {
          final item = visible[index];
          // The open row offers typing, its checkbox and nothing else: it is
          // not in the body yet, so there is nothing to detail, promote,
          // delete, select or move.
          if (_isDraft(item)) {
            return KeyedSubtree(
              key: ValueKey(item.id),
              child: WebworkTodoRow(
                index: index,
                item: item,
                readOnly: widget.readOnly,
                controller: _controllers[item.id]!,
                focusNode: _focusNodes[item.id]!,
                onToggleDone: () => _toggleDone(item),
                onCommitTitle: (text) => _commitTitle(item, text),
                onSubmitted: () => _commitAndInsertBelow(item),
              ),
            );
          }
          final Widget row = WebworkTodoRow(
            index: index,
            item: item,
            readOnly: widget.readOnly,
            controller: _controllers[item.id]!,
            focusNode: _focusNodes[item.id]!,
            onToggleDone: () => _toggleDone(item),
            onCommitTitle: (text) => _commitTitle(item, text),
            onSubmitted: () => _commitAndInsertBelow(item),
            onDetails: widget.readOnly ? null : () => _editDetails(item),
            onPromote: widget.readOnly ? null : () => _promote(item),
            onDelete: widget.readOnly ? null : () => _delete(item),
            selected: _selecting ? _selection.contains(item.id) : null,
            onSelectedChanged: (on) => setState(() {
              if (on) {
                _selection.add(item.id);
              } else {
                _selection.remove(item.id);
              }
            }),
            onCut: widget.readOnly ? null : () => unawaited(_cut(_idsFor(item))),
            onCopy: () => unawaited(_copy(_idsFor(item))),
            dragHandle: widget.readOnly
                ? null
                : WebworkTodoDragHandle(
                    key: Key('webwork-todo-drag-${item.id}'),
                    transfer: () => _moveOf(_idsFor(item), drag: true),
                    label: _idsFor(item).length == 1
                        ? (item.title.isEmpty ? 'Todo' : item.title)
                        : '${_idsFor(item).length} todos',
                  ),
          );
          return KeyedSubtree(
            key: ValueKey(item.id),
            child: item.id == widget.focusItemId
                ? _FocusedRow(key: _focusedRowKey, itemId: item.id, child: row)
                : row,
          );
        },
      );
}

/// The row the checklist was opened on, marked so the eye lands on it.
class _FocusedRow extends StatelessWidget {
  const _FocusedRow({super.key, required this.itemId, required this.child});

  final String itemId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      key: Key('webwork-todo-focused-$itemId'),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        border: Border(left: BorderSide(width: 3, color: color)),
      ),
      child: child,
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
    this.transfer,
  });

  /// D36 §10: select, cut, copy, paste.
  final Widget? transfer;

  final int total;
  final int doneCount;
  final bool collapsed;
  final VoidCallback? onToggleCollapse;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
    // A wrap rather than a row: the count, the transfer bar and the two
    // buttons do not fit one line on a phone, and less so with large text
    // (woneqrc7). At the full width, so `spaceBetween` puts the controls at
    // the right edge; the column would lay it out at its own width.
    child: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 2,
        children: [
          Text(
            '$doneCount of $total done',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ?transfer,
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
        ],
      ),
    ),
  );
}
