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
/// - [WebworkTodoBadges] — the priority/due/estimate/tag badges both surfaces
///   show, defined once.
///
/// Both editors return the per-step inverse of every mutation as a
/// `WebworkContentEdit` from `tom_webwork_core` — the one shape every in-place
/// section editor uses while the D2 §2.3 undo stack is still outstanding
/// (woneprpb27).
///
/// License: GPL-3.0-or-later.
library;

export 'src/board_view.dart';
export 'src/todo_badges.dart';
export 'src/todo_checklist_view.dart';
