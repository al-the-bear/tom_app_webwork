# tom_webwork_todos

Webwork's **todo (C3) and kanban (C4) content types** — the Flutter half of D8.

The model half is not here, and that is the point. The todo itself,
`TomTodo`, is the shared model of `tom_todo_model`; `WebworkTodoCodec`,
`WebworkTodoIndex`, `WebworkBoard`, `WebworkBoardProjection` and
`WebworkBoardDrop` live in `tom_webwork_core`,
because core's own collaboration codec and search extractor read them and
cannot depend on Flutter, and because the D19/D20 planners that consume the
board grammar are plain Dart (D8 §3.3, decision `D-WONEPRP2-1`). This package
is scoped to exactly what needs a widget tree.

## What is here

- **`WebworkTodoChecklist`** — the §4 checklist editor. One row per item:
  checkbox, inline title field, facet badges, row menu, drag handle. The
  checkbox is the `not-started` ↔ `completed` control *only*; the other five
  statuses (`in-progress`, `blocked`, `decision-needed`, `waiting-for-repeat`,
  `cancelled`) come from
  the details editor and render as badges, so a blocked item's box is
  unchecked and stays that way. **The details editor** (`Details…` in the row
  menu, `Details` on a board card's overlay, the same in the D11 annotation
  panel) edits every field of the workspace todo schema — title, status,
  priority, due date, estimate, tags, description, dependencies, blockers
  (todos and release conditions), decisions, notes, scope and references, with
  author and dates shown read-only — and writes it as one edit through the
  host's own write path. Saving applies the decision rule (an open decision
  makes the todo decision-needed, answering the last moves it back to
  not-started, in the same undo entry) and stamps `updated`. **Who** is
  recorded too: the checklist, the details editor, the board and the
  annotation row are each given the author id of the D3 §1.2 identity
  (`author`, null when none is set). A row added or inserted here is created
  today by that author, and a todo moved to `completed` — by the checkbox, the
  details editor or a board drop — records `completed_date` and
  `completed_by`; reopening clears both. Each in the same undo entry as its
  edit. The row menu is
  otherwise only *Promote* and *Delete* — and *Archive*, where the host has an
  archive to move a todo to (a `*.todo.yaml` file, D36 §7.4; `onArchive` is
  null in every D8 host). The row, its badges and the details editor are
  `tom_reusable_ui`'s (`TomTodoRow`, `TomTodoBadges`, `showTomTodoDetails`),
  so a host outside this package — the D36 todo-file editor — opens the same
  dialog rather than a second form. Rows and cards badge a description or
  notes, dependencies, blockers and open decisions. **Enter** commits a row and opens a fresh
  one below it; leaving the title any other way — a tap outside, Tab,
  Shift+Tab, another control taking the focus — commits it in place, and one
  stay in the field writes at most once; an emptied row is removed. The row *Add* or Enter opens is
  not written until it has a title — leaving it empty closes it with no
  write — so adding one todo is one undo entry. An item is **deleted** from the row
  menu's *Delete todo*, with Backspace in an emptied title, or with
  Cmd/Ctrl+Shift+Backspace — one undo entry each; an item another todo depends
  on or a board pins is deleted only after a confirmation that lists those
  places, which are left untouched (`webworkTodoItemReferences`). The done group renders
  struck-through behind a collapse toggle that is **device-local state, never
  written to the body** (§4).

  The widget keeps no second model of the list: it re-reads the section on
  every build and writes through `WebworkTodoCodec.storeListInSection`, so the
  open document, the `WebworkTodoIndex`, search and print all see the same body
  the editor sees.

  Given `focusItemId` — the §7.2 overlay passes it for an item card — the
  checklist opens **on that item**: the row is marked, scrolled into view and,
  where the list is editable, its title takes the cursor. An id the list does
  not hold marks nothing.

  Where nothing bounds its height — an embedded todo section, or the card's
  section in the board's §7.2 overlay, both drawn through the §3.7 frame — it
  **shrink-wraps** and lets the host scroll (D6 §1): the items are the body, so
  all of them are laid out. It fills the height where there is one.

- **`TomTodoRow`** (`tom_reusable_ui`) — one todo, as the checklist renders
  it, with exactly one implementation. It is deliberately **controlled**: it
  owns no state and reports every change, which is what lets the same widget
  serve a C3 section body (where a write is a body mutation) and a D11
  collaboration bucket (where it is a store call).

- **`WebworkAnnotationTodoRow`** — the adapter that puts that row into the D11
  §8.1 annotation panel's todo slot. The panel lives in `tom_webwork_ui`, which
  seam S26 forbids from naming this package, so the arrow runs the other way:
  the content package fills a slot the shell declared, and the composition root
  registers it. The one behavioural difference from the checklist host is that
  this row reports an **edited copy** and an emptied title does *not* delete —
  an anchored todo is one annotation with its own envelope, and D11 §7.2 keeps
  deletion an explicit act that the panel owns.

- **`WebworkBoardView`** — the §7 board. Columns render a
  `WebworkBoardProjection` recomputed on every build, which is what makes a
  relative `due` window and a condition-directed drop both correct with no
  refresh step (§6). Where nothing bounds its height the columns take a fixed
  band, `WebworkBoardView.embeddedHeight` (D6 §1): a horizontal list of
  vertical lists has no intrinsic height. It reports **no D2 §4.1 block
  selection** and takes no reporter, by decision: a card is a todo that lives
  in another section or in the D11 store, already anchored there by §5.4's
  `#<section>!<item>`, and a report from a tab can only name the tab's own
  section — so a comment about a card is written from the todo's own editor.
  The column list scrolls sideways; a **read-only** board (an embed, a merge
  pane) always draws that scrollbar, so a column cut off at the frame's edge
  is discoverable.

  Dragging a card onto a **condition** column goes through
  `WebworkBoardDrop.plan` first: single-valued `status:`/`priority:` facets
  become the derived edit, every other facet is a precondition, and a drop that
  would still not match is **refused before anything is written** — the user
  gets the reason and the item is untouched. A plan that *is* applicable is
  applied through the **D8 §3.3 write-through**: the board asks
  `WebworkTodoIndex` to change the todo by id and never touches a section body
  itself, which is what lets the same gesture reach a **D11-anchored** todo:
  the projection carries both origins, so a card is a card and the index routes
  the write to whichever store the todo came from. That makes the drop
  asynchronous — the card is unpinned and the board repainted only after the
  write lands. Dragging onto a **manual** column
  pins the card by inserting its `#<uuid>[!<item-uuid>]` anchor, and un-pins it
  from every condition column of the same board (§6.4). A card already pinned
  in another manual column **moves** (`WebworkBoard.pin`): an anchor sits in at
  most one manual column (§5.4), and the move is one body write, so one undo
  entry. Unresolvable anchors render as placeholder cards and are never
  silently removed (§5.4). Every refused drop says why — including a drop
  *inside* a condition column, which its sort orders, and a drop onto a column
  with no condition yet.

  The board projects the §6.1 scope: what the document's tree reaches from the
  root, transcluded sections of other documents included (resolved through the
  render scope's `documents`), orphans excluded. A transcluded item can be
  pinned and opened; a condition-directed drop on it is refused, since its
  write belongs to its own document's history.

  A board created with no content starts with *To do*, *In progress* and
  *Done* condition columns (core's `webworkDefaultBoard`), so a new board
  shows the document's todos at once.

  Column headers carry the reorder gesture and the §7.3 menu — rename, delete,
  per-column sort, the manual↔condition conversion with its warning, **Edit
  condition…** on a condition column (the §5.2 facets as chips, with the scope's
  categories and tags offered) and **Pin section…** on a manual one (a filtered
  list of the board's scope that says when a pick will move a section from
  another column). An empty condition shows no cards, so a converted column
  starts empty. Tapping a card opens its section over the board in the §7.2
  overlay — for an item card, on that item.

  A tapped or right-clicked card is the D12 §3.3 **card focus**: the board
  reports it through `onActionFocus` with the `webwork.board.moveCard` it
  performs — pick a column, then the same drop a drag makes, with the same
  refusals and one undo entry. A right-click or long press opens the card's
  menu (`webwork-card-<id>`), drawn from the shared action table's board
  group, which is also what Forge's card context menu offers.

- **`TomTodoBadges`** (`tom_reusable_ui`) — the priority / due / estimate /
  tag badges, defined
  once and worn by both a checklist row and a board card. Two renderings of one
  fact drift. In a checklist row the badges are capped at half the row and
  wrap inside it — a `Wrap` placed in a `Row` is given no width and never
  wrapped, so a row with a due date, an estimate and three tags ran 450 px
  past a pane — and a single badge wider than its line ellipsizes rather
  than overflowing (woneqrc7). A row narrower than
  520 lp — a phone, the annotation panel — puts its badges on a line of their own under the title instead, so
  the title keeps the row. Each badge keeps its hue and is drawn by
  `tomTintedChip` over the theme's surface, so its text reaches WCAG AA in
  both themes.

- **Promote to section (D8 §3.4)** — the todo-flavoured entrance to the D5 §2
  extraction machinery, and its first caller: `webworkExtractToEmbedded` had existed
  with no callers at all, so the §2 type matrix was a table with no
  implementation behind any row. `webworkPromoteTodoItems` (in
  `tom_webwork_core`) implements the **todo items** row — `todo → todo`
  verbatim, `todo → text` as checkbox blocks carrying the §3.1 projection,
  `todo → calendar` as all-day appointments dated from `due`. The items **move**
  (ids retained) and the host keeps an embedded `$ref`; it is one undo entry.
  The gesture is offered from the §4 row menu and the §7.2 card overlay, and is
  **absent** from the D11 §8 annotation row, where an anchored todo has no
  `content.items` to be moved out of.
- **Undo is the document's, not the editor's.** Neither editor hands an inverse
  out. Every write goes through the D2 §2.3 mutation API, so the owning
  document's recorder — the shell's `WebworkUndoStack` — records it; a second
  handle on the same reversal is the parallel bookkeeping seam S8-R forbids.
  The §7.1 condition-directed drop writes **two** bodies (the item's section and
  the board's) and is still **one** entry, because the board runs both writes
  inside `WebworkDocument.runGroupAsync`. Undoing it cannot leave the card
  unpinned with its facets restored — a state the gesture never produced.

- **Two origins, one card — except twice.** §6.2 projects a C3 body item and a
  D11 todo anchored on a section as the same card, with the same
  `#<uuid>[!<item-uuid>]` anchor: §5.4 has no marker for the store and needs
  none, and a pin resolves by consulting the body first and the sidecar second.
  (Body-first is the collision rule. Nothing forbids an annotation whose id
  equals a body item's on the same section — different subsystems mint them —
  and the anchor cannot say which was meant.)

  A drop on an anchored card also writes the D11 **envelope**, so the board
  takes an `author` beside the store — the two are one capability. Without it
  `WebworkAnnotationEnvelope.editedAt` keeps the author it was not given, so the
  edit goes out under whoever touched the todo last: a *wrong* name rather than
  a missing one, which a §7.2 merge view then shows as the answer to "who
  changed this".

  The card still carries its `WebworkIndexSource`, because two things depend on
  it and neither can be guessed from the section. **Promotion** moves an item
  out of `content.items`, which an anchored todo was never in — and the obvious
  proxy, `section.type == todo`, is wrong for precisely the ordinary case, an
  anchored todo hanging on a todo list. And **where the facet edit is
  recorded**: a collaboration facet edit lands in the annotation store, which
  is not a document mutation and cannot join the document group. It joins the
  history instead — the board records the annotation edit on the document's
  undo stack inside one history group — so a drop is one `Move card` entry
  whichever store the todo lives in, and one Undo reverses pin, facets and
  envelope together. A failure is shown in a dialog that says what was
  attempted, why it failed and what it left behind: a move that could not be
  made, and a move made here that could not be delivered.

## Moving and copying todos (D36 §10)

`todo_transfer_ui.dart` holds the gestures the checklist, the board and the
D36 todo-file editor share, over core's `WebworkTodoTransfer`.

- **Drag.** Each row has a drag handle (`WebworkTodoDragHandle`). A board's
  item card drags as its todo too. A list is a drop target
  (`WebworkTodoDropZone`); Option on macOS, or Control elsewhere, makes the
  drop a copy (`webworkTodoDropIsCopy`). A plain drag within one list is the
  reorder handle's business, not a move.
- **The clipboard** (`WebworkTodoClipboard`) puts the todos on the system
  clipboard as schema-shaped YAML and keeps the full transfer for as long as
  the clipboard holds that text. Other text pastes when it parses as todos.
  A cut removes at once; its first paste is a move and later ones are copies.
- **Selection.** `WebworkTodoTransferBar` toggles a selection mode in which
  rows show a selection control. It also offers Cut, Copy and Paste. The row
  menu offers Cut and Copy of the row, or of the selection when the row is in
  it.
- **The confirmation** (`showWebworkTodoTransferDialog`) shows each todo's
  id → new id. Into a file it asks for the base id; on a board it asks which
  list the todos go into. It names the links and board pins a move leaves
  pointing across, and says a move is one undo step on each side.
- **The board** offers Cut and Copy on an item card's menu and a Paste
  button. Todos dropped or pasted on it go into a C3 list of its document,
  or to `onReceiveTodos` where its host stores them elsewhere — the
  todo-file board, which also names its file as its cards' source
  (`transferSource`). Its own cards keep moving only within it.

## Entry point

`package:tom_webwork_todos/tom_webwork_todos.dart` — the only one. It pulls in
Flutter and `tom_webwork_documents` (for the overlay's section renderer); the
todo model, the board model, the projection and the drop planner are all in
`tom_webwork_core` and need neither.

## Registration

The editors are registered into the shell's `WebworkContentViewRegistry` by the
**composition roots**, through `tom_webwork_views`, not by `tom_webwork_ui` — that seam is
what keeps the shell on `tom_webwork_core` alone.

## Example

Both editors read and write one section body, so hosting either is a matter of
handing it the section — there is no separate list or board object to keep in
step:

```dart
import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  final tasks = WebworkSection(
    id: '11111111-1111-4111-8111-111111111111',
    headline: 'Sprint',
    type: WebworkSectionType.todo,
    content: {
      'items': [
        {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
        {'id': 'i2', 'title': 'Ship it', 'status': 'blocked', 'priority': 'high'},
      ],
    },
  );

  runApp(MaterialApp(
    home: Scaffold(
      // No undo wiring here, and none is needed: every write goes through the
      // D2 §2.3 mutation API, so a `WebworkUndoStack` installed on the owning
      // document records each one. The editor hands nothing out.
      body: WebworkTodoChecklist(section: tasks),
    ),
  ));

  // Every edit lands in the section body, so the index, search and print all
  // observe it without a refresh step:
  // const WebworkTodoCodec().listFromSection(tasks).items.length; // 2
}
```

A board is the same shape plus the document it projects over — a column matches
sections and items the board section does not itself contain — and the §3.7
render scope, which the shell hands every content view
(`WebworkAppState.renderScopeFor`). The scope carries the `$ref` resolver *and*
the one content-view registry, which is what lets a card's overlay draw an
embedded section of any type through the same table that draws it in a tab:

```dart
Widget board(
  WebworkDocument document,
  WebworkSection boardSection,
  WebworkRenderScope scope,
) =>
    WebworkBoardView(
      document: document,
      section: boardSection,
      scope: scope,
    );
```

In the shell the content-view registration also hands the board `todoIndex`,
the shell's converged D8 §3.3 index for the document, so a drop and the Boards
area read one index. A board given none — as above, or rendered on its own —
builds one per drop.

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D8 §4 and §7; strategy §2.3 C3/C4).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
