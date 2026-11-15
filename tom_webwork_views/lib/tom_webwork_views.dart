/// The one registration of Webwork's content-type editors.
///
/// A **composition** package: it names the five content-type packages and the
/// shell, and holds the single function every composition root calls. It is not
/// part of the shell — `tom_webwork_ui` may name none of the editors — and it
/// is not a root: it chooses no storage backend, no key binding and no store.
library;

export 'src/script_editor.dart';

import 'package:flutter/material.dart';
import 'package:tom_calendar_model/tom_calendar_model.dart' show CalendarClock;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_passwords/tom_webwork_passwords.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_calendar_ui/tom_calendar_ui.dart';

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
/// * `calendar` → [WebworkCalendarView], which builds and follows its own
///   [WebworkEventIndex] over the section's §5.3 appointments **and** the
///   folder's D11 §6.1 sidecar appointments, with the D9 §7 editing surface;
/// * `todo` → [WebworkTodoChecklist], the D8 §4 checklist editor;
/// * `kanban` → [WebworkBoardView], the D8 §7 board, projecting body items and
///   anchored D11 todos alike;
/// * `script` → [WebworkScriptSectionBody], the D33 §3.7 editor, which comes
///   from the shell rather than a content package because C9 has none;
/// * `password` → [WebworkPasswordSectionBody], the D10 body — read-only in
///   wave 1 (woneqrc3) — over the shell's protected clipboard, so a copy of a
///   field clears itself and the status line counts it down (D3 §6). It is
///   drawn in the section's own tab and in a merge pane; inside a host the
///   frame draws the D10 §1 projection instead (woneqr49), whatever the
///   registry holds. Both roots register it: the body is KDBX-free, and the
///   browser root — which opens no encrypted document (D3 §5) — never reaches
///   it, structurally rather than by a flag here.
///
/// The two aggregating types take `data.annotations` — the store for the
/// document's folder, resolved once by the shell (D11 §1.1). They are the two
/// that would otherwise show a *partial* answer: a calendar missing the sidecar
/// appointments and a board missing the collaboration todos both look complete
/// while being wrong, which is worse than being empty.
///
/// `container` keeps the read-only fallback.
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
/// Every body here is the *rendered* surface only. The D4 §1.3 source view is
/// the section's canonical fragment, the same text for every type, and the
/// shell's section frame draws it. A `readOnly` context — what the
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
void registerWebworkContentViews(WebworkSectionEditorHost host) {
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
      data.depth == 0
          ? WebworkDocumentEditor(data: data)
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: WebworkTextSectionBody(data: data),
            );

  host.registry
    ..register(WebworkSectionType.text, documentBody)
    // A container's children are its content (D4 §3.7): each through the
    // §3.7 frame, embedded children first, then sub-sections — the D5 §7
    // walk order print uses. The body places the embedded children itself.
    ..register(
      WebworkSectionType.container,
      (context, data) => WebworkContainerBody(
        key: ValueKey(data.section.id),
        data: data,
      ),
      placesEmbeds: true,
    )
    ..register(
      WebworkSectionType.todo,
      (context, data) => WebworkTodoChecklist(
        key: ValueKey(data.section.id),
        onBlockSelected: data.onBlockSelected,
        section: data.section,
        readOnly: data.readOnly,
        onChanged: data.onChanged,
        // The D8 §7.2 overlay's item card: the checklist opens on that row.
        focusItemId: data.focusBlockId,
        // Who adds and completes rows here (D3 §1.2 identity, D8 §2.1).
        author: TomIdentity.attributionOf(data.author),
      ),
    )
    ..register(
      WebworkSectionType.kanban,
      (context, data) => WebworkBoardView(
        key: ValueKey(data.section.id),
        document: data.document,
        section: data.section,
        scope: data.scope,
        annotations: data.annotations,
        // The shell's converged index for the document the board is in, so
        // a drop and the Boards area read one index (D8 §3.3, seam S5).
        todoIndex: switch (data.scope.host) {
          final h? => switch (h.locatorOf(data.document)) {
              final locator? => h.todoIndexFor(locator),
              null => null,
            },
          null => null,
        },
        author: data.author,
        readOnly: data.readOnly,
        onChanged: data.onChanged,
        // D12 §3.3: the card the user is on, and the move it performs.
        onActionFocus: data.onActionFocus,
        onContextMenu: data.onContextMenu,
      ),
    )
    ..register(
      WebworkSectionType.spreadsheet,
      (context, data) => WebworkSheetGrid(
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
        // D7 §5.3: *Embed section in cell…* through the shell's flow, and the
        // grid's commands in the frame's overflow menu — both only in a tab.
        onEmbedSection: data.onEmbedSection,
        onFrameCommands: data.onFrameCommands,
        // D12 §3.3: the current cell and the row and column actions.
        onActionFocus: data.onActionFocus,
        onContextMenu: data.onContextMenu,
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
      (context, data) => WebworkScriptSectionBody(
        key: ValueKey(data.section.id),
        data: data,
      ),
    )
    // C8. The D10 body, read-only in wave 1. The shell's protected clipboard
    // is what every copy goes through — handed in here rather than looked up
    // by the body, so a body drawn outside the shell has no copy at all.
    ..register(
      WebworkSectionType.password,
      (context, data) => WebworkPasswordSectionBody(
        key: ValueKey(data.section.id),
        data: data,
        clipboard: data.scope.host?.protectedClipboard,
      ),
    )
    ..register(
      WebworkSectionType.calendar,
      (context, data) => WebworkCalendarView(
        key: ValueKey(data.section.id),
        onBlockSelected: data.onBlockSelected,
        // The calendar section's own §5.3 appointments *and* the folder's
        // §6.1 sidecar appointments. The view builds that index once and
        // follows both sources itself, so nothing is rebuilt per frame.
        annotations: data.annotations,
        scope: data.scope,
        section: data.section,
        readOnly: data.readOnly,
        onChanged: data.onChanged,
        // D12 §3.3: the new appointment, performed by the calendar.
        onActionFocus: data.onActionFocus,
        // Today and the reader's frame (D9 §3.2) come from the host's clock;
        // with none, the device's.
        clock: data.scope.host?.clock ?? CalendarClock.system,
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
  host.annotationEditors.todoBuilder = (context, data) =>
      WebworkAnnotationTodoRow(key: ValueKey(data.todo.id), data: data);
  host.annotationEditors.appointmentEditor = (context, initial) =>
      showTomAppointmentEditor(
        context,
        initial: initial,
        frame: host.clock.frame,
        heading: 'Appointment',
      );
}
