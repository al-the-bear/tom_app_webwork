/// D12 §3.3 / §4.1: **one** `webwork.*` action vocabulary, read by both
/// hosts.
///
/// Every command a Webwork document offers beyond the standard editing set —
/// the D5 structure group, creating a section, the per-type commands (a sheet's
/// rows and columns, a board's cards, a calendar's appointments), the D11
/// annotations and the Explorer's fold — is one [WebworkAction] here: its id,
/// label, icon, the places it applies, why it is unavailable, and what it
/// runs over a [WebworkAppState]. The standalone shell draws its icon bar, its
/// overflow menus and the Explorer's row menu from this list, and
/// `WebworkForgeModule` generates its `ForgeAction`s, shortcuts and context
/// menus from it — so the two hosts cannot offer different commands at the
/// same place, and an enablement check written once is the check in both.
///
/// What a host does with its own capabilities is **named here too**, in
/// [webworkHostActions], rather than left silently missing: opening, saving,
/// printing, the clipboard and the iCalendar files are each host's, and the
/// list says which host offers which and why the other does not.
library;

import 'package:tom_formula/tom_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../collaboration/section_annotation_panel.dart';
import 'sheet_shift_flow.dart';
import '../shell/app_state.dart';
import '../structure/structure_dialogs.dart';
import '../structure/structure_flow.dart';
import 'action_focus.dart';
import 'new_section_flow.dart';

/// The family an action belongs to; menus put a divider between families.
enum WebworkActionGroup {
  /// D5 §1–§3 — the D4 §2.4 Structure group.
  structure,

  /// Creating a section.
  create,

  /// D11 annotations.
  annotation,

  /// The Explorer's fold.
  fold,

  /// D7 §6 — a sheet's rows and columns.
  sheet,

  /// D8 §7 — a board's cards.
  board,

  /// D9 — a calendar's appointments.
  calendar,
}

/// A keyboard accelerator, with the platform's primary modifier (Cmd on
/// macOS, Ctrl elsewhere) implied — how Forge binds module shortcuts.
class WebworkActionShortcut {
  const WebworkActionShortcut(this.key, {this.alt = false, this.shift = false});

  final LogicalKeyboardKey key;
  final bool alt;
  final bool shift;
}

/// One command of the shared vocabulary.
class WebworkAction {
  const WebworkAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.group,
    required this.focuses,
    required this.unavailable,
    required this.run,
    this.sectionType,
    this.shortcut,
  });

  /// `webwork.<name>` — the Forge action id and the standalone widget key's
  /// suffix (`webwork-action-<id>`, `webwork-frame-command-<id>`,
  /// `webwork-tree-<id>`).
  final String id;
  final String label;
  final IconData icon;
  final WebworkActionGroup group;

  /// The kinds of place the action is offered at. Elsewhere it is absent from
  /// a menu rather than disabled in it.
  final Set<WebworkFocusKind> focuses;

  /// The one section type the action belongs to, or null for any.
  final WebworkSectionType? sectionType;

  /// Why the action cannot run at [focus], or null when it can. Shown as the
  /// disabled entry's explanation.
  final String? Function(WebworkAppState app, WebworkActionFocus focus)
  unavailable;

  /// Runs the action at [focus], from [context] — a context inside the
  /// rendering of [app], which is where a flow's dialogs are shown from.
  final Future<void> Function(
    BuildContext context,
    WebworkAppState app,
    WebworkActionFocus focus,
  )
  run;

  /// The host-neutral accelerator, when the action has one.
  final WebworkActionShortcut? shortcut;

  /// Whether [focus] is a place this action is offered at.
  bool appliesTo(WebworkActionFocus focus) =>
      focuses.contains(focus.kind) &&
      (sectionType == null || focus.section?.type == sectionType);

  /// Whether it is offered at [focus] **and** can run there.
  bool offeredAt(WebworkAppState app, WebworkActionFocus focus) =>
      appliesTo(focus) && unavailable(app, focus) == null;

  /// Runs it: what the focused body performs itself when it registered this
  /// id ([WebworkBodyFocus.perform]), [run] otherwise.
  Future<void> invoke(
    BuildContext context,
    WebworkAppState app,
    WebworkActionFocus focus,
  ) {
    final performed = focus.perform[id];
    return performed != null ? performed() : run(context, app, focus);
  }
}

/// The host that offers a host-scoped action.
enum WebworkActionHost {
  /// The standalone D4 shell (`tom_webwork_app`, `tom_webwork_web`).
  standalone,

  /// The D12 Forge module.
  forge,
}

/// An action that belongs to a host: named so that its absence from the
/// other host is a stated decision, with the reason, and so that both hosts
/// draw it with the same id, label and icon.
class WebworkHostAction {
  const WebworkHostAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.hosts,
    required this.why,
  });

  final String id;
  final String label;
  final IconData icon;
  final Set<WebworkActionHost> hosts;

  /// Why it is host-scoped.
  final String why;
}

// ── Predicates shared by entries ────────────────────────────────────────────

const _editorFocuses = {
  WebworkFocusKind.section,
  WebworkFocusKind.treeNode,
  WebworkFocusKind.cell,
  WebworkFocusKind.card,
};

String? _nothingOpen(WebworkActionFocus focus) =>
    focus.section == null ? 'Nothing is open.' : null;

/// Runs a structure flow, which acts on the active tab, after making the
/// focused tree row's section the active tab.
Future<void> _structure(
  BuildContext context,
  WebworkAppState app,
  WebworkActionFocus focus,
  Future<Object?> Function(BuildContext context) flow,
) async {
  final section = focus.section;
  final locator = focus.locator;
  if (focus.kind == WebworkFocusKind.treeNode &&
      section != null &&
      locator != null) {
    app.workspace.openSection(locator: locator, sectionId: section.id);
  }
  await flow(context);
}

/// D7 §6's operation for a sheet action at [cell], or null for an id that is
/// not one of the six. Above and left insert at the cell's own index.
WebworkSheetShift? webworkSheetShiftFor(String id, CellAddress cell) {
  final row = cell.row - 1;
  final column = cell.column;
  return switch (id) {
    webworkSheetInsertRowAbove => WebworkSheetShift.insertRows(row),
    webworkSheetInsertRowBelow => WebworkSheetShift.insertRows(row + 1),
    webworkSheetDeleteRow => WebworkSheetShift.deleteRows(row),
    webworkSheetInsertColumnLeft => WebworkSheetShift.insertColumns(column),
    webworkSheetInsertColumnRight => WebworkSheetShift.insertColumns(
      column + 1,
    ),
    webworkSheetDeleteColumn => WebworkSheetShift.deleteColumns(column),
    _ => null,
  };
}

/// The label of a sheet action at [cell]: the delete commands name the row
/// or column they remove.
String webworkSheetActionLabel(WebworkAction action, CellAddress? cell) {
  if (cell == null) return action.label;
  return switch (action.id) {
    webworkSheetDeleteRow => 'Delete row ${cell.row}',
    webworkSheetDeleteColumn =>
      'Delete column ${CellAddress.lettersFromColumnIndex(cell.column)}',
    _ => action.label,
  };
}

WebworkAction _sheet(String id, String label, IconData icon) => WebworkAction(
  id: id,
  label: label,
  icon: icon,
  group: WebworkActionGroup.sheet,
  focuses: const {WebworkFocusKind.cell},
  sectionType: WebworkSectionType.spreadsheet,
  unavailable: (app, focus) =>
      focus.cell == null ? 'Select a cell first.' : null,
  run: (context, app, focus) async {
    final section = focus.section;
    final cell = focus.cell;
    if (section == null || cell == null) return;
    await runWebworkSheetShift(app, section, webworkSheetShiftFor(id, cell)!);
  },
);

// ── Ids ─────────────────────────────────────────────────────────────────────

const webworkExtractId = 'webwork.extract';
const webworkInlineId = 'webwork.inline';
const webworkInsertReferenceId = 'webwork.insertReference';
const webworkNewSectionId = 'webwork.newSection';
const webworkAnnotateId = 'webwork.annotate';
const webworkToggleFoldId = 'webwork.toggleFold';
const webworkSheetInsertRowAbove = 'webwork.sheet.insertRowAbove';
const webworkSheetInsertRowBelow = 'webwork.sheet.insertRowBelow';
const webworkSheetDeleteRow = 'webwork.sheet.deleteRow';
const webworkSheetInsertColumnLeft = 'webwork.sheet.insertColumnLeft';
const webworkSheetInsertColumnRight = 'webwork.sheet.insertColumnRight';
const webworkSheetDeleteColumn = 'webwork.sheet.deleteColumn';
const webworkBoardMoveCardId = 'webwork.board.moveCard';
const webworkCalendarAddAppointmentId = 'webwork.calendar.addAppointment';

// ── The table ───────────────────────────────────────────────────────────────

/// The shared vocabulary, in menu order.
final List<WebworkAction> webworkActions = List.unmodifiable(<WebworkAction>[
  // D4 §2.4 group 4 / D5 §1–§3.
  WebworkAction(
    id: webworkExtractId,
    label: 'Extract to section',
    icon: Icons.call_split,
    group: WebworkActionGroup.structure,
    focuses: _editorFocuses,
    shortcut: const WebworkActionShortcut(LogicalKeyboardKey.keyE, alt: true),
    unavailable: (app, focus) => webworkExtractUnavailable(focus.section),
    run: (context, app, focus) =>
        _structure(context, app, focus, runWebworkExtract),
  ),
  WebworkAction(
    id: webworkInlineId,
    label: 'Inline section',
    icon: Icons.call_merge,
    group: WebworkActionGroup.structure,
    focuses: _editorFocuses,
    shortcut: const WebworkActionShortcut(LogicalKeyboardKey.keyI, alt: true),
    unavailable: (app, focus) => webworkInlineUnavailable(focus.section),
    run: (context, app, focus) =>
        _structure(context, app, focus, runWebworkInline),
  ),
  WebworkAction(
    id: webworkInsertReferenceId,
    label: 'Insert reference',
    icon: Icons.add_link,
    group: WebworkActionGroup.structure,
    focuses: _editorFocuses,
    shortcut: const WebworkActionShortcut(LogicalKeyboardKey.keyR, alt: true),
    unavailable: (app, focus) => webworkReferenceUnavailable(focus.section),
    run: (context, app, focus) =>
        _structure(context, app, focus, runWebworkInsertReference),
  ),
  // Creating a section inside a container (D2 §2.3 `createSection`).
  WebworkAction(
    id: webworkNewSectionId,
    label: 'New section…',
    icon: Icons.add_box_outlined,
    group: WebworkActionGroup.create,
    focuses: const {WebworkFocusKind.section, WebworkFocusKind.treeNode},
    shortcut: const WebworkActionShortcut(LogicalKeyboardKey.keyN, alt: true),
    unavailable: (app, focus) =>
        _nothingOpen(focus) ?? webworkNewSectionUnavailable(focus.section!),
    run: (context, app, focus) async {
      final section = focus.section;
      final locator = focus.locator;
      if (section == null || locator == null) return;
      await runWebworkNewSection(
        context,
        app: app,
        locator: locator,
        parent: section,
      );
    },
  ),
  // D11 §8: the section's comments, anchored todos and sidecar appointments.
  WebworkAction(
    id: webworkAnnotateId,
    label: 'Annotations…',
    icon: Icons.forum_outlined,
    group: WebworkActionGroup.annotation,
    focuses: _editorFocuses,
    unavailable: (app, focus) {
      final open = _nothingOpen(focus);
      if (open != null) return open;
      if (app.annotationsFor(focus.locator!) == null) {
        return 'Collaboration is not configured for this folder.';
      }
      return null;
    },
    run: (context, app, focus) async {
      final section = focus.section;
      final locator = focus.locator;
      if (section == null || locator == null) return;
      await showWebworkAnnotationsDialog(
        context,
        app: app,
        locator: locator,
        section: section,
      );
    },
  ),
  // D4 §2.2: the Explorer's fold, on the row the user is on.
  WebworkAction(
    id: webworkToggleFoldId,
    label: 'Fold or unfold',
    icon: Icons.unfold_less,
    group: WebworkActionGroup.fold,
    focuses: const {WebworkFocusKind.treeNode},
    shortcut: const WebworkActionShortcut(
      LogicalKeyboardKey.bracketLeft,
      alt: true,
    ),
    unavailable: (app, focus) {
      final node = focus.node;
      if (node == null) return 'Nothing is selected in the Explorer.';
      if (!node.hasChildren) return 'This section has nothing to fold.';
      return null;
    },
    run: (context, app, focus) async {
      final node = focus.node;
      final tree = focus.treeLocator;
      if (node == null || tree == null) return;
      app.explorer.toggleFold(tree, node);
    },
  ),
  // D7 §6 / §5.3.
  _sheet(webworkSheetInsertRowAbove, 'Insert row above', Icons.north),
  _sheet(webworkSheetInsertRowBelow, 'Insert row below', Icons.south),
  _sheet(webworkSheetDeleteRow, 'Delete row', Icons.horizontal_rule),
  _sheet(webworkSheetInsertColumnLeft, 'Insert column left', Icons.west),
  _sheet(webworkSheetInsertColumnRight, 'Insert column right', Icons.east),
  _sheet(webworkSheetDeleteColumn, 'Delete column', Icons.more_vert),
  // D8 §7.1: the drag's non-drag form — the board performs it.
  WebworkAction(
    id: webworkBoardMoveCardId,
    label: 'Move card…',
    icon: Icons.drive_file_move_outline,
    group: WebworkActionGroup.board,
    focuses: const {WebworkFocusKind.card},
    sectionType: WebworkSectionType.kanban,
    unavailable: (app, focus) {
      if (focus.unit == null) return 'Select a card first.';
      if (!focus.perform.containsKey(webworkBoardMoveCardId)) {
        return 'The board is not on screen.';
      }
      return null;
    },
    run: (context, app, focus) => _notOnScreen(context, 'board'),
  ),
  // D9 §5.3 — the calendar performs it, on the day it shows.
  WebworkAction(
    id: webworkCalendarAddAppointmentId,
    label: 'Add appointment…',
    icon: Icons.event_outlined,
    group: WebworkActionGroup.calendar,
    focuses: const {WebworkFocusKind.section},
    sectionType: WebworkSectionType.calendar,
    unavailable: (app, focus) =>
        focus.perform.containsKey(webworkCalendarAddAppointmentId)
        ? null
        : 'The calendar is not on screen.',
    run: (context, app, focus) => _notOnScreen(context, 'calendar'),
  ),
]);

/// What a body-performed action does when no body registered it — which its
/// predicate already reports, so this is reached only by a caller that ran it
/// anyway.
Future<void> _notOnScreen(BuildContext context, String what) =>
    showWebworkStructureNotice(
      context,
      title: 'Not available',
      message: 'Open the $what in a tab to use this command.',
    );

/// The host-scoped actions, named.
const List<WebworkHostAction> webworkHostActions = [
  WebworkHostAction(
    id: 'webwork.newDocument',
    label: 'New document',
    icon: Icons.note_add_outlined,
    hosts: {WebworkActionHost.standalone},
    why:
        'A new document needs a place to be written, which only the host '
        'can pick; a hosted Webwork says to create it in the Webwork app.',
  ),
  WebworkHostAction(
    id: 'webwork.openDocument',
    label: 'Open document',
    icon: Icons.folder_open_outlined,
    hosts: {WebworkActionHost.standalone, WebworkActionHost.forge},
    why:
        'Each host opens files its own way: the standalone shell into its '
        'workspace, Forge into one editor tab per document.',
  ),
  WebworkHostAction(
    id: 'webwork.openBundle',
    label: 'Open folder bundle',
    icon: Icons.folder_outlined,
    hosts: {WebworkActionHost.forge},
    why:
        "Forge's file picker picks files or folders, not both; the "
        'standalone open dialog takes either.',
  ),
  WebworkHostAction(
    id: 'webwork.save',
    label: 'Save',
    icon: Icons.save_outlined,
    hosts: {WebworkActionHost.standalone},
    why: "Forge owns save: its forge.edit.save reaches the hosted editor.",
  ),
  WebworkHostAction(
    id: 'webwork.saveAs',
    label: 'Save as…',
    icon: Icons.drive_file_move_outlined,
    hosts: {WebworkActionHost.standalone},
    why:
        'The copy becomes the open document, and moving a Forge tab to '
        'another file is Forge\'s to do.',
  ),
  WebworkHostAction(
    id: 'webwork.saveAll',
    label: 'Save all',
    icon: Icons.save_as_outlined,
    hosts: {WebworkActionHost.standalone},
    why: 'Forge saves its tabs itself.',
  ),
  WebworkHostAction(
    id: 'webwork.undo',
    label: 'Undo',
    icon: Icons.undo,
    hosts: {WebworkActionHost.standalone},
    why: "Forge's forge.edit.undo reaches the same D2 stack (D12 §3.1).",
  ),
  WebworkHostAction(
    id: 'webwork.redo',
    label: 'Redo',
    icon: Icons.redo,
    hosts: {WebworkActionHost.standalone},
    why: "Forge's forge.edit.redo reaches the same D2 stack (D12 §3.1).",
  ),
  WebworkHostAction(
    id: 'webwork.print',
    label: 'Print or export',
    icon: Icons.print_outlined,
    hosts: {WebworkActionHost.standalone, WebworkActionHost.forge},
    why:
        'A printer and a written file are host capabilities '
        '(WebworkShellActions).',
  ),
  WebworkHostAction(
    id: 'webwork.copyFormatted',
    label: 'Copy with formatting',
    icon: Icons.copy_all_outlined,
    hosts: {WebworkActionHost.standalone, WebworkActionHost.forge},
    why: 'The two-flavor clipboard is a host capability.',
  ),
  WebworkHostAction(
    id: 'webwork.importICalendar',
    label: 'Import iCalendar (.ics)',
    icon: Icons.event_available_outlined,
    hosts: {WebworkActionHost.standalone},
    why:
        'Reading a picked file is a host capability; the Forge module '
        'contributes the export only (woneqr28).',
  ),
  WebworkHostAction(
    id: 'webwork.exportICalendar',
    label: 'Export iCalendar (.ics)',
    icon: Icons.ios_share_outlined,
    hosts: {WebworkActionHost.standalone, WebworkActionHost.forge},
    why: 'Writing a file is a host capability.',
  ),
  WebworkHostAction(
    id: 'webwork.openSectionTab',
    label: 'Open section in its own tab',
    icon: Icons.tab,
    hosts: {WebworkActionHost.forge},
    why:
        'In Forge a section can be a tab of its own in any application '
        '(D37 §2.3); the standalone shell opens sections as its own tabs.',
  ),
  WebworkHostAction(
    id: 'webwork.showConflicts',
    label: 'Show merge conflicts',
    icon: Icons.merge_type,
    hosts: {WebworkActionHost.forge},
    why:
        "The standalone status line opens the D5 merge view; Forge's status "
        'bar has no such control, so the module contributes a command.',
  ),
  WebworkHostAction(
    id: 'webwork.splitRight',
    label: 'Split right',
    icon: Icons.splitscreen,
    hosts: {WebworkActionHost.standalone},
    why: 'Forge owns panes and tabs (D12 §4.2).',
  ),
  WebworkHostAction(
    id: 'webwork.toggleSource',
    label: 'Show source beside the rendered view',
    icon: Icons.code,
    hosts: {WebworkActionHost.standalone},
    why:
        "The section frame's own toggle does this in both hosts; the icon "
        'bar button is the D4 shell\'s.',
  ),
];

/// The shared action [id].
WebworkAction webworkAction(String id) =>
    webworkActions.firstWhere((a) => a.id == id);

/// The host-scoped action [id].
WebworkHostAction webworkHostAction(String id) =>
    webworkHostActions.firstWhere((a) => a.id == id);

/// The shared actions in [group], in table order.
Iterable<WebworkAction> webworkActionsIn(WebworkActionGroup group) =>
    webworkActions.where((a) => a.group == group);

/// The shared actions offered at [focus], applicable ones only.
Iterable<WebworkAction> webworkActionsAt(WebworkActionFocus focus) =>
    webworkActions.where((a) => a.appliesTo(focus));

/// D11 §8's annotation panel for [section], as a dialog — what
/// [webworkAnnotateId] opens in both hosts.
Future<void> showWebworkAnnotationsDialog(
  BuildContext context, {
  required WebworkAppState app,
  required String locator,
  required WebworkSection section,
}) => showDialog<void>(
  context: context,
  builder: (context) => WebworkAppScope(
    state: app,
    child: Dialog(
      key: const Key('webwork-annotations-dialog'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(
                section.headline.isEmpty
                    ? 'Annotations'
                    : 'Annotations — ${section.headline}',
                // Two lines: a long headline at double text scale on a phone
                // wrapped to twelve and left the panel below no room
                // (woneqrc7). The headline is the frame's; this is a label.
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Flexible(
              child: WebworkSectionAnnotationPanel(
                documentLocator: locator,
                sectionId: section.id,
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);
