/// The one registration of Webwork's content-type editors.
///
/// A **composition** package: it names the four content-type packages and the
/// shell, and holds the single function every composition root calls. It is not
/// part of the shell — `tom_webwork_ui` may name none of the editors — and it
/// is not a root: it chooses no storage backend, no key binding and no store.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Wires the production content-type editors into the shell's
/// [WebworkContentViewRegistry].
///
/// Called by every composition root — the desktop one and the browser one make
/// the same call — so `tom_webwork_ui` stays on `tom_webwork_core` alone and
/// never hard-depends on `appflowy_editor` / `pluto_grid` / `table_calendar`
/// (the §1.2 registry seam), and so the set of registered editors is stated
/// once. A root that registered its own copy could ship a build quietly
/// missing an editor, which is the failure a second root exists to detect.
///
/// Registered types:
///
/// * `text` → [WebworkDocumentEditor], the D6 `appflowy_editor` body, at
///   depth 0 (a tab, a merge pane); [WebworkTextSectionBody] inside a host,
///   where the blocks are drawn as widgets so their heading levels can rebase
///   by the context's §3.7 depth — which an `AppFlowyEditor` cannot do;
/// * `spreadsheet` → [WebworkSheetGrid], the editing PlutoGrid (edits recalc
///   and write back through the section body);
/// * `calendar` → [WebworkCalendarView] over a [WebworkEventIndex] built from
///   the section's own §5.3 appointments **and** the folder's D11 §6.1 sidecar
///   appointments, with the D9 §7 editing surface;
/// * `todo` → [WebworkTodoChecklist], the D8 §4 checklist editor;
/// * `kanban` → [WebworkBoardView], the D8 §7 board, projecting body items and
///   anchored D11 todos alike;
/// * `script` → [WebworkScriptSectionBody], the D33 §3.7 editor, which comes
///   from the shell rather than a content package because C9 has none.
///
/// The two aggregating types take `data.annotations` — the store for the
/// document's folder, resolved once by the shell (D11 §1.1). They are the two
/// that would otherwise show a *partial* answer: a calendar missing the sidecar
/// appointments and a board missing the collaboration todos both look complete
/// while being wrong, which is worse than being empty.
///
/// `container` and `password` keep the read-only fallback until their
/// dedicated editors land (C8 is D10).
///
/// **Block anchors (D2 §4.1).** Four registrations hand the body
/// `data.onBlockSelected`: the D6 editor reports the caret's block, the grid
/// its selected cell, the checklist its focused row, the calendar the tapped
/// appointment of the section's own. The rest report nothing, and each for a
/// stated reason rather than a missing argument: the **board** has no unit of
/// its own (a card is another section's todo, anchored there by D8 §5.4), the
/// **script** body is one block scalar with no unit, the **text body** at
/// depth ≥ 1 is an embed and D2 §4.1 keeps it on the discarding default, and
/// the fallback that draws `container`, `password` and `dataset` has no
/// selection — the first two have no unit, the dataset's record is a unit its
/// wave-2 editor will offer. `webworkSectionHasBlock` is total over the enum
/// and is where each type's answer is decided.
///
/// It also fills the D11 §8 annotation panel's two editor slots
/// ([WebworkAnnotationEditorRegistry]) — the todo row and the appointment
/// dialog — for the same reason and through the same kind of seam. A panel with
/// empty slots degrades quietly (its add buttons are simply disabled), so the
/// registration is asserted in
/// this package's `test/woneprpb19_annotation_editor_wiring_test.dart` rather
/// than trusted.
///
/// In every case a `source` view mode renders a read-only content dump; the
/// per-type widgets own the `rendered` surface. A `readOnly` context — what the
/// D5 §5 merge view hands in for its base/ours/theirs panes — is passed to
/// every registered body that has an editing mode: the spreadsheet grid, the
/// checklist, the board and the calendar. [WebworkTextSectionBody] renders
/// only and is read-only already.
///
/// Every body is handed `data.scope` rather than a resolver a root builds:
/// the shell owns `renderScopeFor`, so "resolve against this document, then
/// against every other open one" is decided once instead of once per root, and
/// the registry travels into an embed's recursion with it.
///
/// None of the editing bodies hands a root an inverse, and there is nothing
/// to bind. Every one of those writes goes through the D2 §2.3 mutation API,
/// which records its own inverse on the owning document, so a sink wired up
/// here would hold a second copy of the same fact — the double bookkeeping seam
/// S8 exists to prevent. What a gesture spanning two bodies needs is a *group*
/// on the document (`runGroupAsync`), not a collector in the host: a group is
/// the only form the undo stack can observe.
void registerWebworkContentViews(WebworkAppState app) {
  Widget renderedOrSource(
    WebworkContentViewContext data,
    Widget Function() rendered,
  ) => data.mode == WebworkViewMode.source
      ? _SourceBody(section: data.section)
      : rendered();

  // The D6 editor at depth 0; the §3.7 read-only body inside a host.
  //
  // That an embed is read-only is D6 §3.3 as amended: an embed is a view, and
  // the frame's "open in a tab" control is where it is edited.
  //
  // Not a second type dispatch — `depth` is exactly the fact this branch reads,
  // and it is on the context for this kind of decision. The split is forced by
  // the rebasing: `AppFlowyEditor` renders a heading at the level the block
  // says, and an embed needs it rendered at `depth + level` (D5 §6). A single
  // editor at every depth would silently drop scope-aware rebasing the moment
  // a section was embedded, which is the one thing §3.7 is for.
  Widget documentBody(BuildContext context, WebworkContentViewContext data) =>
      renderedOrSource(
        data,
        () => data.depth == 0
            ? WebworkDocumentEditor(data: data)
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: WebworkTextSectionBody(data: data),
              ),
      );

  app.registry
    ..register(WebworkSectionType.text, documentBody)
    ..register(
      WebworkSectionType.todo,
      (context, data) => renderedOrSource(
        data,
        () => WebworkTodoChecklist(
          key: ValueKey(data.section.id),
          onBlockSelected: data.onBlockSelected,
          section: data.section,
          readOnly: data.readOnly,
          onChanged: data.onChanged,
        ),
      ),
    )
    ..register(
      WebworkSectionType.kanban,
      (context, data) => renderedOrSource(
        data,
        () => WebworkBoardView(
          key: ValueKey(data.section.id),
          document: data.document,
          section: data.section,
          scope: data.scope,
          annotations: data.annotations,
          // The shell's converged index for the document the board is in, so
          // a drop and the Boards area read one index (D8 §3.3, seam S5).
          todoIndex: switch (app.workspace.locatorOf(data.document)) {
            final locator? => app.todoIndexFor(locator),
            null => null,
          },
          author: data.author,
          readOnly: data.readOnly,
          onChanged: data.onChanged,
        ),
      ),
    )
    ..register(
      WebworkSectionType.spreadsheet,
      (context, data) => renderedOrSource(
        data,
        () => WebworkSheetGrid(
          // Rebuild the grid when the tab switches to a different section.
          key: ValueKey(data.section.id),
          onBlockSelected: data.onBlockSelected,
          section: data.section,
          scope: data.scope,
          // The grid is the one registered body with an editing mode, so it is
          // the one that has to honour the flag. `WebworkSectionView` and
          // `WebworkCalendarView` render only.
          readOnly: data.readOnly,
          onChanged: data.onChanged,
        ),
      ),
    )
    // C9. The D33 §3.7 **degraded** editor — monospaced with line numbers, no
    // analyzer — which §3.7 calls "part of C9, not an outage": editing,
    // saving, extraction, serialization and execution all work, and only
    // authoring assistance is missing. §3's analyzer-backed `tom_dart_editor`
    // is a separate mount. Unlike every other body here it comes from
    // `tom_webwork_ui`, because C9 has no Flutter package and cannot have one
    // — `tom_webwork_scripts` is plain Dart so a run can happen in a worker
    // isolate — so D33's UI already lives in the shell beside the §5.4 panel.
    ..register(
      WebworkSectionType.script,
      (context, data) => renderedOrSource(
        data,
        () => WebworkScriptSectionBody(
          key: ValueKey(data.section.id),
          data: data,
        ),
      ),
    )
    ..register(
      WebworkSectionType.calendar,
      (context, data) => renderedOrSource(
        data,
        () => WebworkCalendarView(
          key: ValueKey(data.section.id),
          onBlockSelected: data.onBlockSelected,
          // The calendar section's own §5.3 appointments *and* the folder's
          // §6.1 sidecar appointments, which is the whole point of the index
          // being an aggregation rather than a codec call.
          index: WebworkEventIndex.build(
            sections: [data.section],
            annotations: data.annotations,
          ),
          scope: data.scope,
          section: data.section,
          readOnly: data.readOnly,
          onChanged: data.onChanged,
        ),
      ),
    );

  // The D11 §8 annotation panel's two injected slots. Same seam, same reason:
  // the panel edits a todo and an appointment, and both editors live in
  // packages `tom_webwork_ui` may not name. They are separately shaped because
  // the two surfaces are — a todo is a row inside a 260 px panel, an
  // appointment is a form too large for one, so it is a dialog that returns a
  // value.
  // Two statements, not a cascade: a trailing `..` after an arrow body binds to
  // the expression the arrow returns, so the second assignment would land on
  // the widget instead of the registry.
  app.annotationEditors.todoBuilder = (context, data) =>
      WebworkAnnotationTodoRow(key: ValueKey(data.todo.id), data: data);
  app.annotationEditors.appointmentEditor = (context, initial) =>
      showWebworkAppointmentEditor(
        context,
        initial: initial,
        heading: 'Appointment',
      );
}

/// The read-only `source` view shared by every registered type: the section's
/// content map shown verbatim. Password fields never reach here — the shell
/// forces password sections to `rendered` mode (§1.3).
class _SourceBody extends StatelessWidget {
  const _SourceBody({required this.section});

  final WebworkSection section;

  @override
  Widget build(BuildContext context) {
    final text = section.content.isEmpty
        ? '(empty section)'
        : section.content.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SelectableText(
        text,
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
      ),
    );
  }
}
