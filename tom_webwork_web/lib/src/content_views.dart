/// Wires the production content-type editors into the shell's
/// [WebworkContentViewRegistry] for the **web** root.
///
/// Deliberately parallel to `tom_webwork_app/lib/src/content_views.dart` rather
/// than shared with it. Registering the same set is the point of this root
/// existing — a content view that does not build for web is exactly the finding
/// a web build is supposed to produce — but the registration is *composition*,
/// and a composition root states what its own build contains. Extracting the
/// two into one place would need a package both roots can depend on, and the
/// desktop root is out of scope here; the duplication is recorded rather than
/// left to be discovered.
///
/// The registered set is identical to the desktop one, and that is the
/// assertion: `text`, `todo`, `kanban`, `spreadsheet`, `calendar`, plus the
/// D11 §8 annotation panel's two injected editor slots. `container` and
/// `password` keep the read-only fallback — and on web `password` can never be
/// more than that anyway, since P7 puts password sections in KDBX and KDBX does
/// not run here.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void registerWebworkWebContentViews(WebworkAppState app) {
  Widget renderedOrSource(
    WebworkContentViewContext data,
    Widget Function() rendered,
  ) => data.mode == WebworkViewMode.source
      ? _SourceBody(section: data.section)
      : rendered();

  // The D6 editor at depth 0; the §3.7 read-only body inside a host.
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
