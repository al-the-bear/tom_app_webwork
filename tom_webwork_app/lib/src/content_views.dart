import 'package:flutter/material.dart';
import 'package:tom_webwork_calendars/tom_webwork_calendars.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Wires the production content-type editors (swd21) into the shell's
/// [WebworkContentViewRegistry]. This lives in the standalone **app** — the
/// composition root — so `tom_webwork_ui` stays on `tom_webwork_core` alone and
/// never hard-depends on `appflowy_editor` / `pluto_grid` / `table_calendar`
/// (the §1.2 registry seam).
///
/// Registered types:
///
/// * `text` / `todo` → [WebworkSectionView], the scope-aware §3.7 renderer;
/// * `spreadsheet` → [WebworkSheetGrid], the editing PlutoGrid (edits recalc
///   and write back through the section body);
/// * `calendar` → [WebworkCalendarView] over a [WebworkEventIndex] built from
///   the section's own §5.3 appointments.
///
/// `container`, `kanban`, and `password` keep the read-only fallback until
/// their dedicated editors land (see the swe follow-ups queued by swd21).
///
/// In every case a `source` view mode renders a read-only content dump; the
/// per-type widgets own the `rendered` surface. A `readOnly` context — what the
/// D5 §5 merge view hands in for its base/ours/theirs panes — reaches the one
/// registered body that has an editing mode, the spreadsheet grid; the other
/// two render only and are read-only already. `$ref`s resolve against the
/// open document *and* every other open document (cross-document embeds) via
/// [WebworkDocument.resolveRef].
void registerWebworkContentViews(WebworkAppState app) {
  WebworkSectionResolver resolverFor(WebworkDocument document) =>
      (ref) => document.resolveRef(ref, externalDocs: app.workspace.documents);

  Widget renderedOrSource(
    WebworkContentViewContext data,
    Widget Function() rendered,
  ) =>
      data.mode == WebworkViewMode.source
          ? _SourceBody(section: data.section)
          : rendered();

  Widget documentBody(BuildContext context, WebworkContentViewContext data) =>
      renderedOrSource(
        data,
        () => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: WebworkSectionView(
            section: data.section,
            depth: 1,
            resolver: resolverFor(data.document),
          ),
        ),
      );

  app.registry
    ..register(WebworkSectionType.text, documentBody)
    ..register(WebworkSectionType.todo, documentBody)
    ..register(
      WebworkSectionType.spreadsheet,
      (context, data) => renderedOrSource(
        data,
        () => WebworkSheetGrid(
          // Rebuild the grid when the tab switches to a different section.
          key: ValueKey(data.section.id),
          section: data.section,
          resolver: resolverFor(data.document),
          // The grid is the one registered body with an editing mode, so it is
          // the one that has to honour the flag. `WebworkSectionView` and
          // `WebworkCalendarView` render only.
          readOnly: data.readOnly,
          onContentChanged: (_) => data.onChanged(),
        ),
      ),
    )
    ..register(
      WebworkSectionType.calendar,
      (context, data) => renderedOrSource(
        data,
        () => WebworkCalendarView(
          key: ValueKey(data.section.id),
          index: WebworkEventIndex.build(sections: [data.section]),
          resolver: resolverFor(data.document),
        ),
      ),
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
        : section.content.entries
            .map((e) => '${e.key}: ${e.value}')
            .join('\n');
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SelectableText(
        text,
        style: Theme.of(context)
            .textTheme
            .bodyMedium
            ?.copyWith(fontFamily: 'monospace'),
      ),
    );
  }
}
