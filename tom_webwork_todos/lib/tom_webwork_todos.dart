/// Webwork's **todo (C3) and kanban (C4) content types** — the Flutter half.
///
/// The model half is deliberately absent from this package. `WebworkTodo`,
/// `WebworkTodoCodec`, `WebworkTodoIndex`, `WebworkBoard`,
/// `WebworkBoardProjection` and `WebworkBoardDrop` all live in
/// `tom_webwork_core`, because core's own collaboration codec and search
/// extractor read them and cannot depend on Flutter, and because the D19/D20
/// planners that consume the board grammar are plain-Dart (D8 §3.3,
/// D-WONEPRP2-1). This package is scoped to exactly what needs a widget tree:
///
/// - [WebworkTodoChecklist] — the D8 §4 checklist editor: one row per item,
///   checkbox (`not-started` ↔ `completed` only), inline title, facet badges,
///   Enter-inserts-below, drag reorder, and a collapsible done group whose
///   collapse state is device-local rather than stored in the body.
/// - [WebworkBoardView] — the D8 §7 board: condition and manual columns over
///   [WebworkBoardProjection], condition-directed drag through
///   [WebworkBoardDrop] (planned, then applied — a refused drop mutates
///   nothing), manual-column pinning, column reorder/rename/delete/convert,
///   and the §7.2 overlay editor.
/// - [WebworkTodoRow] — the one todo row every surface that shows a todo as a
///   line draws, extracted from the checklist when the D11 §8 annotation panel
///   needed the same row rather than a second todo form.
/// - [WebworkAnnotationTodoRow] — the thin adapter that satisfies the shell's
///   `WebworkAnnotationTodoBuilder` slot. It differs from a checklist row in
///   exactly one respect, and only because its host differs: it reports an
///   edited *copy* for `WebworkAnnotationStore.updateTodo` to write, instead of
///   editing a section body in place.
/// - [WebworkTodoBadges] — the priority/due/estimate/tag badges both surfaces
///   show, defined once.
/// - [showWebworkTodoDetails] — the details editor every host opens (D8 §4):
///   it edits a copy and returns it, and the host writes it. A todo section,
///   an anchored todo, a board card and a `*.todo.yaml` file (D36 §7.2) are
///   its hosts.
///
/// Neither editor hands an inverse out. Every write goes through the D2 §2.3
/// mutation API, so the owning document's recorder — the shell's
/// `WebworkUndoStack` — already holds it; a §7.1 condition-directed drop, which
/// writes two bodies, is one entry because the board runs both writes inside
/// `WebworkDocument.runGroupAsync`.
///
/// License: GPL-3.0-or-later.
library;

export 'src/annotation_todo_row.dart';
export 'src/board_view.dart';
export 'src/promote_flow.dart';
export 'src/todo_badges.dart';
export 'src/todo_checklist_view.dart';
export 'src/todo_details.dart'
    show WebworkTodoCandidate, showWebworkTodoDetails;
export 'src/todo_row.dart';
export 'src/todo_transfer_ui.dart';
