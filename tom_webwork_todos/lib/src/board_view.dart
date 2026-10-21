/// The C4 board editor (D8 §7).
///
/// The widget renders a [WebworkBoardProjection] and never keeps a card list of
/// its own: the projection is recomputed on every build, which is what makes a
/// relative `due` window and a condition-directed drop both correct without a
/// refresh step (§6).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import 'board_column_dialogs.dart';
import 'promote_flow.dart';
import 'todo_transfer_ui.dart';

/// What a drag carries: the card, plus the column it came from and the
/// board it belongs to.
///
/// A **transfer** as well (D36 §10): an item card stored in a C3 section's
/// body carries that todo, so dropping it on a section or a todo file moves
/// or copies it. A section card and an anchored todo carry none — the first
/// is not a todo, the second lives in the folder's collaboration store — and
/// every list refuses a transfer with nothing in it.
class _CardDrag extends WebworkTodoTransfer {
  _CardDrag(
    this.card,
    this.fromColumn, {
    this.owner,
    WebworkTodoTransferSource? source,
    super.links,
    super.pins,
    super.removeFromSource,
  }) : super(
          todos: _transferable(card) ? [card.item!] : const [],
          source: source ??
              (card.section == null
                  ? const WebworkTodoTransferSource(
                      kind: WebworkTodoTransferSourceKind.board,
                      label: 'a board')
                  : WebworkTodoTransferSource.section(card.section!,
                      board: true)),
          isMove: true,
        );

  final WebworkBoardCard card;
  final int fromColumn;

  /// The board the drag started on; a board's own targets take only its
  /// own cards.
  final Object? owner;

  static bool _transferable(WebworkBoardCard card) =>
      card.kind == WebworkCardKind.item &&
      card.source == WebworkIndexSource.section &&
      card.item != null &&
      card.section != null;
}

/// The kanban board editor.
///
/// **It reports no D2 §4.1 block selection, and takes no reporter** — by
/// decision, not by omission. A card is a todo that lives in another section
/// (a C3 body) or in the D11 store; the board owns its columns and, in a manual
/// column, references *to* those todos. So a selected card already has an
/// anchor — D8 §5.4's `#<section>!<item>` — and it names the todo's section,
/// which the shell's tab wiring cannot express (a report from a tab names the
/// tab's own section). A comment about a card is written from the todo's own
/// editor, which is also where D8 §9.2 puts every edit of one.
/// `webworkSectionHasBlock` answers false for a `kanban` section for the same
/// reason, so even a reporter here would have nothing it was allowed to say.
class WebworkBoardView extends StatefulWidget {
  const WebworkBoardView({
    super.key,
    required this.document,
    required this.section,
    required this.scope,
    this.annotations,
    this.todoIndex,
    this.author = TomIdentity.unknownAuthorId,
    this.readOnly = false,
    this.today,
    this.onChanged,
    this.newSectionId,
    this.onActionFocus,
    this.onContextMenu,
    this.onReceiveTodos,
    this.transferSource,
  });

  /// D36 §10: how a dragged or copied card names where its todo came from;
  /// null names the card's C3 section. The todo-file board names its file,
  /// so a card dropped back on the same file's list is recognised as
  /// already there.
  final WebworkTodoTransferSource Function(WebworkSection section)?
      transferSource;

  /// D36 §10: where todos dropped or pasted on the board go, for a host whose
  /// todos are not C3 sections of [document] — the todo-file board, whose
  /// todos land in its file by the file's id rule. Null puts them in a C3
  /// section of [document] the user picks. Answers whether they landed.
  final Future<bool> Function(WebworkTodoTransfer transfer)? onReceiveTodos;

  final WebworkDocument document;

  /// The folder's D11 store, so the board can project — and edit — the
  /// collaboration todos anchored on this document's sections as well as the
  /// ones in section bodies.
  ///
  /// The **same** store reaches the projection and the index, which is what
  /// makes a drop on an anchored card work: the projection is what put the card
  /// on the board, and the index is what routes the write back to the store it
  /// came from. Passing it to one and not the other would produce cards that
  /// cannot be dropped.
  final WebworkAnnotationStore? annotations;

  /// The D8 §3.3 index a drop routes its write through — the shell's
  /// **converged** one for this document (`WebworkAppState.todoIndexFor`), so
  /// the board and the Boards area read one index and cannot give two answers
  /// about one todo (seam S5).
  ///
  /// Null where there is no shell to hold one — a board rendered on its own,
  /// or in a test — and then a drop builds one over [document] and
  /// [annotations], which is the same answer at the cost of parsing every
  /// todo body once per gesture. It must be converged when supplied: a stale
  /// index would route a drop to a section the todo has left, which is why
  /// `byId` is checked before the write.
  final WebworkTodoIndex? todoIndex;

  /// Who a write to an **anchored** todo is attributed to (D11 §1.2).
  ///
  /// Beside [annotations] for the reason the two are a pair: a drop on an
  /// anchored card writes the D11 envelope, and §7.2 merges on the `updated`
  /// stamp with `author` as the human-readable answer to *who*. A board given
  /// the store and not the author writes an edit nobody can be attributed with
  /// — and because [WebworkAnnotationEnvelope.editedAt] keeps the previous
  /// author when handed none, the edit is silently attributed to whoever
  /// happened to write it last.
  ///
  /// Unused for a **section** card: a C3 body item carries no envelope, which
  /// is the same asymmetry the card's `WebworkIndexSource` exists for.
  final String author;

  /// The `kanban` section holding the board body.
  final WebworkSection section;

  /// Resolves `$ref`s for the §7.2 overlay editor.
  final WebworkRenderScope scope;

  final bool readOnly;

  /// The height the columns take where nothing bounds the board (D6 §1): a
  /// horizontal list of vertical lists has no intrinsic height, so the
  /// unbounded arm is a band rather than a shrink-wrap.
  static const double embeddedHeight = 360;

  /// Fixes the reference date for relative `due` windows; defaults to today.
  final DateTime? today;

  final VoidCallback? onChanged;

  /// Mints the UUID for a §3.4 promotion's new section — injected for the
  /// reason `WebworkTodoChecklist.newSectionId` is.
  final String Function()? newSectionId;

  /// Reports the card the user is on to the D12 §3.3 action table, with the
  /// `webwork.board.moveCard` this board performs for it — or withdraws the
  /// report with null. `WebworkContentViewContext.onActionFocus`.
  final ValueChanged<WebworkBodyFocus?>? onActionFocus;

  /// A host that draws the card's context menu (D12 §3.3), given the card
  /// and the position — or null, and the board draws it itself.
  /// `WebworkContentViewContext.onContextMenu`.
  final WebworkBodyContextMenu? onContextMenu;

  @override
  State<WebworkBoardView> createState() => _WebworkBoardViewState();
}

class _WebworkBoardViewState extends State<WebworkBoardView> {
  static const _boardCodec = WebworkBoardCodec();

  WebworkBoard get _board => _boardCodec.boardFromSection(widget.section);

  /// The horizontal scroll of the column list, shared with its scrollbar.
  final ScrollController _columnScroll = ScrollController();

  @override
  void dispose() {
    // A card focus names this board; it does not outlive it.
    widget.onActionFocus?.call(null);
    _columnScroll.dispose();
    super.dispose();
  }

  /// Writes the board body back through the D2 §2.3 mutation API.
  ///
  /// Board-shape edits (columns, pinning) live in the kanban section; **item**
  /// edits do not — see [_applyDrop]. The write's inverse reaches the
  /// document's recorder on its own; nothing is returned, because a second
  /// handle on the same reversal is the parallel mechanism seam S8 forbids.
  ///
  /// [notify] exists for the one caller that is inside a group: a grouped write
  /// must not announce a change of its own half-way through the gesture, since
  /// the group has not finished happening yet.
  void _mutateBoard(
    String label,
    void Function(WebworkBoard board) mutate, {
    bool notify = true,
  }) {
    if (widget.readOnly) return;
    final board = _board;
    mutate(board);
    final undo = _boardCodec.storeBoardInSection(
      widget.section,
      board,
      label: label,
    );
    if (undo == null) return;
    if (notify) widget.onChanged?.call();
    setState(() {});
  }

  // ── moving and copying todos (D36 §10) ─────────────────────────────────

  /// A drag of [card] from [column]: the board's own card drag, and for a
  /// body item a move of its todo as well.
  _CardDrag _dragOf(WebworkBoardCard card, int column) {
    final section = card.section;
    final item = card.item;
    if (!_CardDrag._transferable(card) || section == null || item == null) {
      return _CardDrag(card, column, owner: this);
    }
    const codec = WebworkTodoCodec();
    final items = codec.listFromSection(section).items;
    return _CardDrag(
      card,
      column,
      owner: this,
      source: widget.transferSource?.call(section),
      links: webworkTodoTransferLinks(
          moved: items.where((t) => t.id == item.id), remaining: items),
      pins: webworkTodoTransferPins(widget.document, section.id, {item.id}),
      removeFromSource: () => _removeItem(section, item.id),
    );
  }

  void _removeItem(WebworkSection section, String itemId) {
    if (!mounted) return;
    webworkRemoveTodosFromSection(section, {itemId}, label: 'Move todo out');
    widget.onChanged?.call();
    setState(() {});
  }

  bool _owns(_CardDrag drag) => identical(drag.owner, this);

  /// The C3 sections of this board's document, the places a todo dropped
  /// or pasted on the board can go.
  List<(String, String)> get _todoSections => [
        for (final s in widget.document.sections.values)
          if (s.type == WebworkSectionType.todo) (s.id, s.headline),
      ];

  Future<void> _copyCard(WebworkBoardCard card, int column, {required bool cut}) async {
    if (!_CardDrag._transferable(card)) return;
    final drag = _dragOf(card, column);
    await WebworkTodoClipboard.instance.put(
        cut ? drag.asMove(links: drag.links, pins: drag.pins) : drag.asCopy());
    if (cut && mounted) _removeItem(card.section!, card.item!.id);
  }

  Future<void> _paste() async {
    final transfer = await WebworkTodoClipboard.instance.read();
    if (!mounted) return;
    if (transfer == null) {
      _refuse('The clipboard holds no todos.');
      return;
    }
    if (await _receive(transfer)) WebworkTodoClipboard.instance.pasted();
  }

  /// Puts [transfer]'s todos into a C3 section of this board's document the
  /// user picks in the confirmation (D36 §10.1: a board shows todos, it does
  /// not hold them).
  Future<bool> _receive(WebworkTodoTransfer transfer) async {
    if (widget.onReceiveTodos case final receive?) {
      final landed = await receive(transfer);
      if (landed && mounted) setState(() {});
      return landed;
    }
    final sections = _todoSections;
    if (sections.isEmpty) {
      _refuse('This document has no todo list to put the todos in. Add a todo '
          'section first.');
      return false;
    }
    List<TomTodo> landed(String? sectionId) {
      final section = widget.document.sections[sectionId ?? sections.first.$1]!;
      const codec = WebworkTodoCodec();
      return webworkTodosIntoSection(
        transfer,
        existingIds: {for (final t in codec.listFromSection(section).items) t.id},
        newId: () => const Uuid().v4(),
      );
    }

    final choice = await showWebworkTodoTransferDialog(
      context,
      transfer: transfer,
      move: transfer.isMove,
      target: 'a list of this board',
      ids: (_, sectionId) => [for (final t in landed(sectionId)) t.id],
      sections: sections,
    );
    if (choice == null || !mounted) return false;
    final section = widget.document.sections[choice.sectionId ?? sections.first.$1]!;
    final todos = landed(section.id);
    webworkInsertTodosIntoSection(section, todos,
        label: '${transfer.isMove ? 'Move' : 'Copy'} '
            '${todos.length == 1 ? 'todo' : '${todos.length} todos'} in');
    transfer.removeFromSource?.call();
    widget.onChanged?.call();
    setState(() {});
    return true;
  }

  // ── §7.1 drag ───────────────────────────────────────────────────────────

  /// Drops [drag] onto column [target] at [at] (an index into that column's
  /// current card list, or null for "append").
  void _drop(_CardDrag drag, int target, int? at) {
    final board = _board;
    final column = board.columns[target];
    if (column.manual) {
      _pin(drag, target, at);
      return;
    }
    if (drag.fromColumn == target) {
      // §7.1: a condition column has no order of its own to drop into — its
      // sort places every card. Said, rather than swallowed: a drop that does
      // nothing silently reads as a drop that failed.
      final sort = column.sort ?? board.sort;
      _refuse('“${column.name}” orders its cards '
          '${sort == null ? 'as they appear in the document' : 'by ${sort.name}'}; '
          'they cannot be reordered by hand. Pin the card into a manual column '
          'to place it yourself.');
      return;
    }
    // Unawaited on purpose: the drop is a fire-and-forget gesture handler, and
    // the write it starts reports its own outcome (a refusal snackbar, or a
    // rebuild). There is nothing for the gesture to do with the future.
    unawaited(_applyDrop(drag, target));
  }

  /// Pins a card into a manual column (§5.4/§7.1) — an anchor insert, not an
  /// item edit. A card already pinned anywhere on this board **moves**: out of
  /// the manual column it was in, or within this one, in the same body write
  /// and so the same undo entry (§5.4: at most one manual column).
  void _pin(_CardDrag drag, int target, int? at) => _mutateBoard(
        'Pin card',
        (board) => board.pin(drag.card.anchor, column: target, at: at),
      );

  /// The non-drag "Pin section…" (§7.1): a picker over the board's scope.
  Future<void> _pinSection(int index) async {
    final board = _board;
    final scope = WebworkBoardProjection.scopeOf(
      document: widget.document,
      boardSection: widget.section,
      documents: widget.scope.documents,
    );
    final picked = await showWebworkBoardPinPicker(
      context,
      column: board.columns[index].name,
      sections: [
        for (final section in scope.values)
          if (section.type != WebworkSectionType.password) section,
      ],
      pinnedIn: (sectionId) {
        final at = board.manualColumnOf(WebworkCardAnchor(sectionId: sectionId));
        return at == null ? null : board.columns[at].name;
      },
    );
    if (picked == null) return;
    _mutateBoard(
      'Pin section',
      (b) => b.pin(WebworkCardAnchor(sectionId: picked), column: index),
    );
  }

  /// Edits a condition column's `match` (§7.3) as facet chips over the §5.2
  /// grammar. One body write, so one undo entry.
  Future<void> _editCondition(int index) async {
    final column = _board.columns[index];
    final scope = WebworkBoardProjection.scopeOf(
      document: widget.document,
      boardSection: widget.section,
      documents: widget.scope.documents,
    );
    // What the chips offer: the effective categories of the board's scope —
    // each with its ancestors, since `category:` expands (D2 §3.2) and `docs`
    // is a meaningful condition when only `docs/api` is assigned — and the
    // tags its todo items carry. Typed values are accepted as well; a
    // condition may name a category nothing carries yet.
    const resolver = WebworkCategoryResolver();
    const todoCodec = WebworkTodoCodec();
    final effective = <WebworkDocument, Map<String, Set<String>>>{};
    final categories = <String>{};
    final tags = <String>{};
    for (final section in scope.values) {
      final owner = section.document ?? widget.document;
      final paths = (effective[owner] ??= resolver.effectiveByPrimaryPath(
            owner,
            documentDefaults: widget.scope.categoryDefaults,
          ))[section.id] ??
          const <String>{};
      for (final path in paths) {
        final parts = path.split('/');
        for (var i = 1; i <= parts.length; i++) {
          categories.add(parts.take(i).join('/'));
        }
      }
      if (section.type == WebworkSectionType.todo) {
        for (final item in todoCodec.listFromSection(section).items) {
          tags.addAll(item.tags);
        }
      }
    }
    final edited = await showWebworkBoardConditionEditor(
      context,
      column: column.name,
      initial: column.match!,
      knownCategories: categories,
      knownTags: tags,
    );
    if (edited == null) return;
    _mutateBoard(
      'Edit column condition',
      (b) => b.columns[index].match = edited,
    );
  }

  /// Applies a condition-directed drop (§7.1): the derived facet edit on the
  /// **item**, and the un-pin from every manual column, as one group.
  ///
  /// The plan is computed before anything is written; a refusal reaches the
  /// user as a message and leaves the item exactly as it was.
  Future<void> _applyDrop(_CardDrag drag, int target) async {
    if (widget.readOnly) return;
    final board = _board;
    final column = board.columns[target];
    final card = drag.card;

    if (card.kind != WebworkCardKind.item) {
      _refuse('Only todo items carry the facets a condition column edits.');
      return;
    }

    final section = card.section;
    if (section == null || section.document == null) {
      _refuse('The card\'s section is no longer in this document.');
      return;
    }
    if (!identical(section.document, widget.document)) {
      // A transcluded section (§6.1) is part of what the board shows, and its
      // items are cards — but its writes belong to its own document's history,
      // and a drop is one gesture with one undo entry here. Edited where it
      // lives instead, which the overlay offers.
      _refuse('“${card.title}” lives in another document that this one '
          'transcludes; change it there. Pinning it into a manual column '
          'works here.');
      return;
    }

    final plan = WebworkBoardDrop.plan(
      column: column,
      item: card.item!,
      section: section,
      categories: card.categories,
      today: widget.today,
    );
    if (!plan.accepted) {
      _refuse(plan.reason!);
      return;
    }

    // The facet edit goes through the D8 §3.3 write-through, not straight into
    // the body: a todo has **one** write path, and only the index knows whether
    // the item behind a card lives in a section body or in the folder's
    // collaboration file. A drop and a checklist row therefore cannot drift.
    final index = widget.todoIndex ??
        WebworkTodoIndex.build(
          sections: widget.document.sections.values.toList(),
          annotations: widget.annotations,
          author: widget.author,
        );
    if (index.byId(card.itemId!) == null) {
      _refuse('The card\'s item is no longer in its section.');
      return;
    }

    // Two sections change: the item's own section (the facet edit) and the
    // board's (the un-pin). One gesture, so **one** undo entry — undoing a drop
    // must not be able to leave the card unpinned with its facets restored.
    //
    // Run inside the document's own async group rather than assembled from the
    // inverses the two writes return. The assembled form was the earlier
    // arrangement and it did not work: both writes go through the §2.3 API, so
    // each had *already* reached the recorder as a top-level entry by the time
    // anything could collect it — the assembled group was a third encoding that
    // only a caller-supplied sink could see, and no production host supplied
    // one. A group the document holds is the only form the undo stack can
    // observe.
    //
    // The objection to an open group across an `await` is that an unrelated
    // mutation landing meanwhile would join it. Measured rather than assumed:
    // the D28 sync loop is the one async mutator in wave 1 and it does **not**
    // touch a live document — `webworkMergeDocuments` returns a new object and the
    // handle is repointed at it (`sync_unit.dart`), so its inverses cannot
    // reach a group opened on the old one. What remains is a script run, which
    // is a user-initiated interleaving that `runGroupAsync` already exposes for
    // its own caller.
    //
    // An anchored card's facet edit lands in the folder's annotation store,
    // which is not a document mutation and so cannot join the document group.
    // It joins the **history** instead: the document's recorder is the undo
    // stack, both kinds of write are recorded on it, and a group opened there
    // commits them as one entry (D2 §7). One Undo then reverses the whole
    // gesture whichever store the todo lives in.
    const label = 'Move card';
    final history = widget.document.recorder;
    WebworkAnnotationEdit? stored;

    Future<void> gesture() => widget.document.runGroupAsync(label, () async {
          // Null when the derived facets were already the card's — dropping a
          // card back onto the column it is already in. Nothing to do and
          // nothing to undo; the un-pin below still runs, because a card
          // *pinned* into a manual column and dropped onto its own condition
          // column is asking to be un-pinned even though its facets do not
          // move.
          // A drop into a `status: completed` column completes the todo as
          // the board's author (D8 §2.1); one that leaves it reopens it.
          final edit = await index.apply(
            card.itemId!,
            (draft) => plan.applyTo(
              draft,
              on: DateTime.now(),
              by: TomIdentity.attributionOf(widget.author),
            ),
            label: label,
          );
          if (edit is WebworkCollaborationTodoEdit) {
            stored = edit.annotationEdit;
            if (history is WebworkUndoStack) history.recordAnnotation(stored!);
          }
          if (!mounted) return;
          _mutateBoard(
            'Unpin card',
            (b) {
              for (final c in b.columns) {
                if (c.manual) c.order.remove(card.anchor);
              }
            },
            notify: false,
          );
        });

    try {
      await (history is WebworkUndoStack
          ? history.group(label, gesture)
          : gesture());
    } catch (error) {
      // The document group rolled itself back, so nothing of the gesture is
      // left in the document. An annotation write that landed before the
      // failure stays, and the message says so rather than implying a clean
      // refusal.
      if (mounted) {
        await _explain(
          title: 'The card was not moved',
          message: 'Moving “${card.item!.title}” to “${column.name}” failed: '
              '$error.\n\n'
              '${stored == null ? 'Nothing was changed.' : 'The task itself '
                  'was updated in the shared annotations before the failure '
                  'and keeps its new value; the board was left as it was. '
                  'Undo reverses the task.'}',
        );
        // The dialog was modal, and the board may have been closed under it.
        if (mounted) setState(() {});
      }
      return;
    }

    // Delivery is a second question (D11 §7.3): the annotation changed here
    // whether or not the change reached the backend.
    final written = stored;
    if (written != null) {
      try {
        await written.store.flush();
      } catch (error) {
        if (mounted) {
          await _explain(
            title: 'Moved here, not yet shared',
            message: '“${card.item!.title}” was moved to “${column.name}” on '
                'this device, and the change could not be sent to the shared '
                'annotations of ${written.store.scope.folder}: $error.\n\n'
                'Other people will not see the move until it is delivered. '
                'It is kept and will be sent again when the backend can be '
                'reached.',
          );
        }
      }
    }
    if (!mounted) return;

    // Announced once, for the whole gesture. It fires even when the document
    // recorded nothing, because the item write may have gone to the annotation
    // store instead — which the document's dirty flag does not cover, and the
    // host still has something to react to.
    widget.onChanged?.call();
    setState(() {});
  }

  /// Promotes [card]'s item out of [section] (D8 §3.4), closing the overlay so
  /// the board re-projects against a list the item has left.
  Future<void> _promoteCard(
    WebworkBoardCard card,
    WebworkSection section,
  ) async {
    Navigator.pop(context);
    await runWebworkPromoteTodoItems(
      context,
      host: section,
      itemIds: [card.itemId!],
      onChanged: widget.onChanged,
      newSectionId: widget.newSectionId,
    );
    if (mounted) setState(() {});
  }

  /// Opens the details editor (D8 §4) for [card]'s todo and writes what it
  /// returns through the D8 §3.3 write-through — the one write path that knows
  /// whether the todo lives in a section body or in the folder's
  /// collaboration file, so a body item and an anchored todo are edited alike
  /// and either is one undo entry.
  Future<void> _editCardDetails(WebworkBoardCard card) async {
    Navigator.pop(context);
    final index = widget.todoIndex ??
        WebworkTodoIndex.build(
          sections: widget.document.sections.values.toList(),
          annotations: widget.annotations,
          author: widget.author,
        );
    final entry = index.byId(card.itemId!);
    if (entry == null) {
      _refuse('The card\'s item is no longer in its section.');
      return;
    }
    final edited = await showTomTodoDetails(
      context,
      todo: entry.payload,
      candidates: [
        for (final e in index.entries)
          TomTodoCandidate(
            id: e.payload.id,
            title: e.payload.title.isEmpty ? '(untitled)' : e.payload.title,
            where: widget.document.sections[e.ownerId]?.headline ?? '',
          ),
      ],
      author: TomIdentity.attributionOf(widget.author),
    );
    if (edited == null || !mounted) return;
    try {
      final edit = await index.apply(
        card.itemId!,
        (draft) => tomCopyTodoDetails(edited, draft),
        label: 'Edit todo details',
      );
      // An anchored todo's write lands in the annotation store, which the
      // document's recorder does not see on its own; recording it there is
      // what puts it in the same history as every other edit (D2 §7).
      final history = widget.document.recorder;
      if (edit is WebworkCollaborationTodoEdit &&
          history is WebworkUndoStack) {
        history.recordAnnotation(edit.annotationEdit);
      }
    } on Object catch (error) {
      if (!mounted) return;
      await _explain(
        title: 'The todo was not changed',
        message: 'Saving the details of "${entry.payload.title}" failed: '
            '$error',
      );
      return;
    }
    widget.onChanged?.call();
    if (mounted) setState(() {});
  }

  /// A failure, as a dialog: what was attempted, why it failed and what it
  /// left behind. A snack bar is for a refusal the user caused and can read
  /// in passing; this is for something they have to know happened.
  Future<void> _explain({required String title, required String message}) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('webwork-board-failure'),
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );

  void _refuse(String reason) {
    tomShowNotice(
      ScaffoldMessenger.maybeOf(context),
      kind: 'board-refused',
      message: reason,
    );
  }

  // ── §7.3 column management ──────────────────────────────────────────────

  Future<void> _addColumn() async {
    final name = await _promptForName(context, title: 'New column');
    if (name == null) return;
    _mutateBoard(
      'Add column',
      (board) => board.columns.add(WebworkBoardColumn.manual(name: name)),
    );
  }

  Future<void> _renameColumn(int index) async {
    final board = _board;
    final name = await _promptForName(
      context,
      title: 'Rename column',
      initial: board.columns[index].name,
    );
    if (name == null) return;
    _mutateBoard('Rename column', (b) => b.columns[index].name = name);
  }

  Future<void> _deleteColumn(int index) async {
    final board = _board;
    final column = board.columns[index];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${column.name}"?'),
        content: Text(
          column.manual
              ? 'The column\'s pinned cards return to the condition columns '
                  'that match them. The sections and items themselves are not '
                  'deleted.'
              : 'The column\'s cards remain in the document; only this view of '
                  'them is removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    _mutateBoard('Delete column', (b) => b.columns.removeAt(index));
  }

  /// Converts a column between manual and condition (§7.3), warning first:
  /// the two carry different state and neither can express the other's.
  Future<void> _convertColumn(int index) async {
    final column = _board.columns[index];
    final toManual = !column.manual;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(toManual ? 'Make manual?' : 'Make condition-driven?'),
        content: Text(
          toManual
              ? 'The column\'s condition is discarded and it starts empty; '
                  'cards are then pinned into it by hand.'
              : 'The column\'s pinned order is discarded and its cards are '
                  'chosen by a condition instead. The default condition matches '
                  'nothing until you edit it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Convert'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    _mutateBoard('Convert column', (b) {
      final old = b.columns[index];
      b.columns[index] = toManual
          ? WebworkBoardColumn.manual(name: old.name)
          : WebworkBoardColumn.condition(
              name: old.name,
              match: const WebworkMatchCondition(),
            );
    });
  }

  void _setColumnSort(int index, WebworkBoardSortKey? sort) =>
      _mutateBoard('Set column sort', (b) => b.columns[index].sort = sort);

  void _moveColumn(int from, int to) => _mutateBoard('Reorder columns', (b) {
        final at = to > from ? to - 1 : to;
        b.columns.insert(at.clamp(0, b.columns.length - 1),
            b.columns.removeAt(from));
      });

  // ── D12 §3.3 card focus and menu ────────────────────────────────────────

  /// The card as the D12 §3.3 focus: its anchor, and the move this board
  /// performs for it.
  WebworkBodyFocus _cardFocus(WebworkBoardCard card, int column) =>
      WebworkBodyFocus(
        kind: WebworkFocusKind.card,
        unit: card.anchor.encode(),
        perform: {
          webworkBoardMoveCardId: () => _moveCardPrompt(card, column),
        },
      );

  /// Makes [card], in column [column], the place the shared actions act on.
  void _focusCard(WebworkBoardCard card, int column) {
    if (widget.readOnly) return;
    widget.onActionFocus?.call(_cardFocus(card, column));
  }

  /// The card's context menu: the board's `webwork.board.*` actions from the
  /// D12 §3.3 table, performed here — what Forge's card context menu runs.
  Future<void> _showCardMenu(
    WebworkBoardCard card,
    int column,
    Offset at,
  ) async {
    if (widget.readOnly) return;
    _focusCard(card, column);
    final host = widget.onContextMenu;
    if (host != null) {
      final drawn = await host(_cardFocus(card, column), at, const []);
      if (drawn || !mounted) return;
    }
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final chosen = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        at & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final action in webworkActionsIn(WebworkActionGroup.board))
          PopupMenuItem(
            key: Key('webwork-card-${action.id}'),
            value: action.id,
            child: Text(action.label),
          ),
        // D36 §10: a body item's todo goes on the todo clipboard.
        if (_CardDrag._transferable(card)) ...[
          const PopupMenuItem(
            key: Key('webwork-card-cut'),
            value: 'cut',
            child: Text('Cut todo'),
          ),
          const PopupMenuItem(
            key: Key('webwork-card-copy'),
            value: 'copy',
            child: Text('Copy todo'),
          ),
        ],
      ],
    );
    if (!mounted) return;
    if (chosen == webworkBoardMoveCardId) {
      await _moveCardPrompt(card, column);
    } else if (chosen == 'cut' || chosen == 'copy') {
      await _copyCard(card, column, cut: chosen == 'cut');
    }
  }

  /// The non-drag move (§7.1): pick a column, then the same drop a drag
  /// makes — the same refusals, the same one undo entry.
  Future<void> _moveCardPrompt(WebworkBoardCard card, int column) async {
    if (widget.readOnly) return;
    final board = _board;
    final target = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const Key('webwork-board-move-dialog'),
        title: Text('Move “${card.title}” to'),
        children: [
          for (final (index, c) in board.columns.indexed)
            SimpleDialogOption(
              key: Key('webwork-board-move-to-$index'),
              onPressed: index == column
                  ? null
                  : () => Navigator.pop(context, index),
              child: Text(index == column ? '${c.name} (here)' : c.name),
            ),
        ],
      ),
    );
    if (target == null || !mounted) return;
    _drop(_dragOf(card, column), target, null);
  }

  // ── §7.2 overlay editor ─────────────────────────────────────────────────

  Future<void> _openCard(WebworkBoardCard card) async {
    if (card.kind == WebworkCardKind.placeholder) {
      _refuse('This card\'s target no longer exists: ${card.rawReference}');
      return;
    }
    final section = card.section;
    if (section == null) return;
    // §7.2: an item card opens its todo section *with the item focused*. Only
    // a body item is a row of that section; an anchored todo hangs on the
    // section from outside and has no row to focus.
    final focus = card.kind == WebworkCardKind.item &&
            card.source == WebworkIndexSource.section
        ? card.itemId
        : null;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 600),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBar(
                title: Text(section.headline.isEmpty
                    ? section.type.name
                    : section.headline),
                automaticallyImplyLeading: false,
                actions: [
                  // D8 §3.4 from the §7.2 overlay, on the same terms as the
                  // §4 row: offered only for an item card **stored in a body**.
                  // A card standing for a whole section has nothing to promote
                  // out of, and an anchored todo lives in the D11 store rather
                  // than in `content.items`.
                  //
                  // Read off the card's own origin, not off `section.type`.
                  // The section test was a proxy and it was wrong for the
                  // ordinary case: an anchored todo hanging on a *todo* section
                  // passes it, and promoting one would move an item out of a
                  // list that never held it.
                  if (!widget.readOnly &&
                      card.kind == WebworkCardKind.item &&
                      card.source == WebworkIndexSource.section)
                    IconButton(
                      key: const Key('webwork-board-promote'),
                      icon: const Icon(Icons.call_split),
                      tooltip: 'Promote to section',
                      onPressed: () => _promoteCard(card, section),
                    ),
                  // The details editor for an item card, whichever store
                  // the item lives in: the write goes through the index.
                  if (!widget.readOnly && card.kind == WebworkCardKind.item)
                    IconButton(
                      key: const Key('webwork-board-details'),
                      icon: const Icon(Icons.edit_note),
                      tooltip: 'Details',
                      onPressed: () => _editCardDetails(card),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: WebworkSectionView(
                    key: Key('webwork-board-overlay-${card.anchor.encode()}'),
                    section: section,
                    depth: 1,
                    scope: widget.scope,
                    focusBlockId: focus,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // The overlay edits the section directly, so the board re-projects on
    // close (§7.2) — that is the whole of "re-project", since the projection
    // is computed in build.
    if (mounted) setState(() {});
  }

  // ── build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final projection = WebworkBoardProjection.build(
      document: widget.document,
      boardSection: widget.section,
      annotations: widget.annotations,
      today: widget.today,
      documentDefaults: widget.scope.categoryDefaults,
      documents: widget.scope.documents,
    );

    // The columns fill what is left where there is a bottom to fill to, and
    // take a fixed band where there is not — a board embedded in a host (the
    // §3.7 frame lays a body out inside a `Column`, which hands a non-flex
    // child an unbounded height). An `Expanded` there is an assertion during
    // layout, not a layout that looks wrong; see the checklist for the same
    // decision and the reason no ancestor can make it instead. A band rather
    // than shrink-wrap because a column's cards scroll vertically inside it,
    // and a horizontal list of vertical lists has no intrinsic height.
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!widget.readOnly)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              // A wrap: at a phone's width with large text the two do not
              // fit one line (woneqrc7).
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: _addColumn,
                    icon: const Icon(Icons.add),
                    label: const Text('Add column'),
                  ),
                  IconButton(
                    key: const Key('webwork-board-paste'),
                    tooltip: 'Paste todos into a list of this board',
                    icon: const Icon(Icons.content_paste, size: 18),
                    onPressed: () => unawaited(_paste()),
                  ),
                ],
              ),
            ),
          _fill(
            bounded: constraints.hasBoundedHeight,
            child: widget.readOnly
                ? _columns(projection)
                : WebworkTodoDropZone(
                    key: Key('webwork-board-drop-${widget.section.id}'),
                    // A card of this board moves within it, column to column.
                    accepts: (t) => t is! _CardDrag || !_owns(t),
                    onDrop: (t, copy) =>
                        unawaited(_receive(copy ? t.asCopy() : t)),
                    child: _columns(projection),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _fill({required bool bounded, required Widget child}) => bounded
      ? Expanded(child: child)
      : SizedBox(height: WebworkBoardView.embeddedHeight, child: child);

  // A read-only board — embedded in a host's frame, or a merge pane — is
  // usually narrower than its columns, and nobody hovers a view to find out
  // it scrolls: its scrollbar is always drawn (wonetestb3), as the grid's is.
  Widget _columns(WebworkBoardProjection projection) => Scrollbar(
        key: const Key('webwork-board-scrollbar'),
        controller: _columnScroll,
        thumbVisibility: widget.readOnly,
        child: _columnList(projection),
      );

  Widget _columnList(WebworkBoardProjection projection) => ListView.builder(
            controller: _columnScroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(8),
            itemCount: projection.columns.length,
            itemBuilder: (context, index) => _BoardColumnView(
              key: ValueKey('column-$index-${projection.columns[index].column.name}'),
              index: index,
              projection: projection.columns[index],
              readOnly: widget.readOnly,
              onDropCard: (drag, at) => _drop(drag, index, at),
              dragOf: (card) => _dragOf(card, index),
              owns: _owns,
              onMoveColumn: (from) => _moveColumn(from, index),
              onRename: () => _renameColumn(index),
              onDelete: () => _deleteColumn(index),
              onConvert: () => _convertColumn(index),
              onEditCondition: () => _editCondition(index),
              onPinSection: () => _pinSection(index),
              onSort: (key) => _setColumnSort(index, key),
              onOpenCard: (card) {
                _focusCard(card, index);
                unawaited(_openCard(card));
              },
              onCardMenu: widget.readOnly
                  ? null
                  : (card, at) => _showCardMenu(card, index, at),
            ),
          );
}

Future<String?> _promptForName(
  BuildContext context, {
  required String title,
  String initial = '',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Column name'),
        onSubmitted: (value) => Navigator.pop(context, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: const Text('OK'),
        ),
      ],
    ),
  ).then((value) => (value == null || value.isEmpty) ? null : value);
}

class _BoardColumnView extends StatelessWidget {
  const _BoardColumnView({
    super.key,
    required this.index,
    required this.projection,
    required this.readOnly,
    required this.onDropCard,
    required this.onMoveColumn,
    required this.onRename,
    required this.onDelete,
    required this.onConvert,
    required this.onEditCondition,
    required this.onPinSection,
    required this.onSort,
    required this.onOpenCard,
    required this.dragOf,
    required this.owns,
    this.onCardMenu,
  });

  /// The drag a card of this column starts.
  final _CardDrag Function(WebworkBoardCard card) dragOf;

  /// Whether a card drag belongs to this board.
  final bool Function(_CardDrag drag) owns;

  final int index;
  final WebworkBoardColumnProjection projection;
  final bool readOnly;
  final void Function(_CardDrag drag, int? at) onDropCard;
  final ValueChanged<int> onMoveColumn;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onConvert;
  final VoidCallback onEditCondition;
  final VoidCallback onPinSection;
  final ValueChanged<WebworkBoardSortKey?> onSort;
  final ValueChanged<WebworkBoardCard> onOpenCard;

  /// Opens a card's context menu at a global position; null when read-only.
  final void Function(WebworkBoardCard card, Offset at)? onCardMenu;

  static const double _width = 280;

  @override
  Widget build(BuildContext context) {
    final column = projection.column;
    final cards = projection.cards;

    return Container(
      width: _width,
      margin: const EdgeInsets.only(right: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, column, cards.length),
          Expanded(
            child: DragTarget<_CardDrag>(
              onWillAcceptWithDetails: (details) => owns(details.data),
              onAcceptWithDetails: (details) =>
                  onDropCard(details.data, null),
              builder: (context, candidate, _) => Container(
                color: candidate.isEmpty
                    ? null
                    : Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.08),
                child: ListView.builder(
                  padding: const EdgeInsets.all(6),
                  itemCount: cards.length,
                  itemBuilder: (context, i) => _CardTile(
                    card: cards[i],
                    columnIndex: index,
                    draggable: !readOnly,
                    drag: () => dragOf(cards[i]),
                    owns: owns,
                    onTap: () => onOpenCard(cards[i]),
                    onMenu: switch (onCardMenu) {
                      final menu? => (at) => menu(cards[i], at),
                      null => null,
                    },
                    onDropBefore: readOnly
                        ? null
                        : (drag) => onDropCard(drag, i),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(
    BuildContext context,
    WebworkBoardColumn column,
    int count,
  ) {
    final label = Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      child: Row(
        children: [
          if (column.manual)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.push_pin_outlined, size: 14),
            ),
          Expanded(
            child: Text(
              column.name,
              style: const TextStyle(fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text('$count', style: Theme.of(context).textTheme.bodySmall),
          if (!readOnly)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert, size: 18),
              tooltip: 'Column options',
              onSelected: (value) => switch (value) {
                'rename' => onRename(),
                'delete' => onDelete(),
                'convert' => onConvert(),
                'condition' => onEditCondition(),
                'pin' => onPinSection(),
                'sort-none' => onSort(null),
                _ => onSort(WebworkBoardSortKey.parse(value)),
              },
              itemBuilder: (context) => [
                const PopupMenuItem(value: 'rename', child: Text('Rename…')),
                if (column.manual)
                  const PopupMenuItem(
                    key: Key('webwork-board-pin-section'),
                    value: 'pin',
                    child: Text('Pin section…'),
                  )
                else
                  const PopupMenuItem(
                    key: Key('webwork-board-edit-condition'),
                    value: 'condition',
                    child: Text('Edit condition…'),
                  ),
                PopupMenuItem(
                  value: 'convert',
                  child: Text(column.manual
                      ? 'Make condition-driven…'
                      : 'Make manual…'),
                ),
                const PopupMenuItem(value: 'delete', child: Text('Delete…')),
                if (!column.manual) ...[
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'sort-none',
                    child: Text('Sort: source order'),
                  ),
                  for (final key in WebworkBoardSortKey.values)
                    PopupMenuItem(
                      value: key.name,
                      child: Text('Sort: ${key.name}'),
                    ),
                ],
              ],
            ),
        ],
      ),
    );

    if (readOnly) return label;

    // The header is both the column's drag handle and its drop target — the
    // gesture that reorders columns (§7.3).
    return DragTarget<int>(
      onAcceptWithDetails: (details) => onMoveColumn(details.data),
      builder: (context, candidate, _) => Draggable<int>(
        data: index,
        feedback: Material(
          elevation: 4,
          child: SizedBox(width: _width, child: label),
        ),
        childWhenDragging: Opacity(opacity: 0.4, child: label),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                width: 3,
                color: candidate.isEmpty
                    ? Colors.transparent
                    : Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
          child: label,
        ),
      ),
    );
  }
}

class _CardTile extends StatelessWidget {
  const _CardTile({
    required this.card,
    required this.columnIndex,
    required this.draggable,
    required this.onTap,
    required this.onDropBefore,
    required this.drag,
    required this.owns,
    this.onMenu,
  });

  final _CardDrag Function() drag;
  final bool Function(_CardDrag drag) owns;

  final WebworkBoardCard card;
  final int columnIndex;
  final bool draggable;
  final VoidCallback onTap;

  /// Opens the card's context menu at a global position.
  final ValueChanged<Offset>? onMenu;
  final void Function(_CardDrag drag)? onDropBefore;

  @override
  Widget build(BuildContext context) {
    final body = _body(context);
    if (!draggable) return body;

    final draggableCard = Draggable<_CardDrag>(
      data: drag(),
      feedback: Material(
        elevation: 6,
        child: SizedBox(width: 260, child: body),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: body),
      child: body,
    );

    final onDrop = onDropBefore;
    if (onDrop == null) return draggableCard;
    return DragTarget<_CardDrag>(
      onWillAcceptWithDetails: (details) => owns(details.data),
      onAcceptWithDetails: (details) => onDrop(details.data),
      builder: (context, candidate, _) => Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              width: 2,
              color: candidate.isEmpty
                  ? Colors.transparent
                  : Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
        child: draggableCard,
      ),
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: ValueKey(card.anchor.encode()),
      margin: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        onTap: onTap,
        onSecondaryTapDown: switch (onMenu) {
          final menu? => (details) => menu(details.globalPosition),
          null => null,
        },
        onLongPress: switch (onMenu) {
          final menu? => () {
              final box = context.findRenderObject() as RenderBox?;
              menu(box == null
                  ? Offset.zero
                  : box.localToGlobal(box.size.center(Offset.zero)));
            },
          null => null,
        },
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: switch (card.kind) {
              // A placeholder is rendered, never removed (§5.4): the anchor may
              // resolve again after the referenced document is opened, and a
              // board that quietly dropped it would lose the user's ordering.
              WebworkCardKind.placeholder => [
                  Row(
                    children: [
                      Icon(Icons.link_off, size: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Unresolved card',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(fontStyle: FontStyle.italic),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    card.rawReference ?? '',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(fontFamily: 'monospace'),
                  ),
                ],
              WebworkCardKind.item => [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        card.item!.isDone
                            ? Icons.check_box
                            : Icons.check_box_outline_blank,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          card.title,
                          style: card.item!.isDone
                              ? const TextStyle(
                                  decoration: TextDecoration.lineThrough)
                              : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  TomTodoBadges(item: card.item!),
                  if (card.originHeadline != null &&
                      card.originHeadline!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        card.originHeadline!,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: theme.hintColor),
                      ),
                    ),
                ],
              WebworkCardKind.section => [
                  Row(
                    children: [
                      Icon(_typeIcon(card.section!.type), size: 16),
                      const SizedBox(width: 6),
                      Expanded(child: Text(card.title)),
                    ],
                  ),
                  if (card.categories.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 4,
                        children: [
                          for (final category in card.categories)
                            Chip(
                              label: Text(category,
                                  style: const TextStyle(fontSize: 10)),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                        ],
                      ),
                    ),
                ],
            },
          ),
        ),
      ),
    );
  }

  static IconData _typeIcon(WebworkSectionType type) => switch (type) {
        WebworkSectionType.text => Icons.article_outlined,
        WebworkSectionType.spreadsheet => Icons.grid_on,
        WebworkSectionType.todo => Icons.checklist,
        WebworkSectionType.kanban => Icons.view_column_outlined,
        WebworkSectionType.calendar => Icons.calendar_month,
        WebworkSectionType.password => Icons.lock_outline,
        WebworkSectionType.container => Icons.folder_outlined,
        WebworkSectionType.script => Icons.code,
        WebworkSectionType.dataset => Icons.table_rows_outlined,
        WebworkSectionType.unknown => Icons.extension_off_outlined,
      };
}
