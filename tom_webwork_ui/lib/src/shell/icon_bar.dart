import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../controller/workspace_controller.dart';
import '../ical/export_flow.dart';
import '../lifecycle/close_flow.dart';
import '../lifecycle/save_flow.dart';
import '../actions/action_focus.dart';
import '../actions/action_table.dart';
import '../sync/sync_status_binding.dart';
import 'app_state.dart';
import 'formatting_group.dart';

/// The top icon bar of basic editing actions (spec_app_shell §2.4). The
/// document-lifecycle actions (new/open/save) delegate to the host-supplied
/// [WebworkShellActions]; when none is set they are disabled.
///
/// **The §3.1 reduced phone row is a curation, and this is its rule.** A
/// button leaves the row when the phone offers the same action somewhere
/// **anchored**: a place that is where it is, whatever the user has done to
/// the screen. The Explorer's long-press menu is anchored to the tree, so
/// print and copy leave. The §3.2 overlay cluster is not: it is dragged to
/// whichever corner the user likes and dims when left alone, so an action
/// whose only other home is the cluster stays in the row. That is `New` and
/// `Save`, and `Save` is in §3.1's own list besides. `Open` has no second
/// affordance at all. The row scrolls, so the rule is never about width.
class WebworkIconBar extends StatelessWidget {
  /// When true, renders the reduced icon row used on phones (§3.1).
  final bool compact;

  const WebworkIconBar({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final actions = app.actions;
    final tab = app.workspace.activeTab;
    final hasActive = tab != null;
    // D36 §6.2/§6.4: Save, Undo and Redo act on the active tab whatever its
    // kind; a file tab's history and save are its host's.
    final item = app.workspace.activeItem;
    final fileTab = item is WebworkFileTab ? item : null;
    final host = app.workspaceHost;
    // D4 §2.4 group 6, "per-type file actions" (woneqrc6): a bounded, NAMED
    // set of content-type-specific actions that reach a file through the
    // host, listed in the spec, with the iCalendar pair as its only wave-1
    // members. Its rule differs from the shared groups': importing
    // appointments into a container or a spreadsheet — or exporting a
    // spreadsheet as a calendar — is not a thing a user can mean, so a member
    // appears with the type that can mean it rather than sitting permanently
    // disabled; an affordance that is never enabled teaches nothing about
    // when it would be. WONEQRC6-1 pins the set to exactly these two.
    final active = tab == null ? null : app.workspace.sectionFor(tab);
    final onCalendar = active?.type == WebworkSectionType.calendar;
    // The export also appears with a task list, which has items to write and
    // no calendar to import into.
    final canExport =
        active != null && webworkICalExportScopesFor(active).isNotEmpty;
    final undo = tab == null ? null : app.undoFor(tab.documentLocator);
    // D12 §3.3: the Structure group is judged where the user is — the
    // Explorer row last pointed at, or this tab and the unit its body
    // reported — by the same table Forge's commands are generated from.
    final focus = WebworkActionFocus.of(app);
    final structure =
        webworkActionsIn(WebworkActionGroup.structure).toList();

    return SizedBox(
      height: 40,
      // Scrolls rather than overflows. The bar has grown three times — sync,
      // iCalendar, and now print/copy — and each time the question has been
      // "which button leaves", which is the wrong question to have to answer
      // about a *desktop* row that happens to be rendered narrow. A row of
      // fixed-size actions that does not fit is a row you scroll; the phone
      // gets `compact` and the §3.2 overlay cluster for the same problem
      // solved properly.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        // The §3.1 reduced row holds seven buttons and a phone's title area
        // holds about three hundred pixels, so there they are drawn narrower.
        // The desktop row keeps its buttons as they are and scrolls.
        child: IconButtonTheme(
          data: IconButtonThemeData(
            style: compact
                ? IconButton.styleFrom(
                    minimumSize: const Size(36, 40),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  )
                : null,
          ),
          child: Row(
          children: [
            // In the reduced row too. The §3.2 cluster also creates a
            // document, and the cluster is not anchored.
            IconButton(
              key: const Key('webwork-action-new'),
              tooltip: _host('webwork.newDocument').label,
              icon: Icon(_host('webwork.newDocument').icon, size: 18),
              onPressed:
                  actions == null ? null : () => actions.newDocument(context),
            ),
            // The cluster's switch-document moves between documents that are
            // *already* open, so this has no second affordance.
            IconButton(
              key: const Key('webwork-action-open'),
              tooltip: _host('webwork.openDocument').label,
              icon: Icon(_host('webwork.openDocument').icon, size: 18),
              onPressed: actions == null
                  ? null
                  : () => actions.openDocument(context),
            ),
            IconButton(
              key: const Key('webwork-action-save'),
              tooltip: _host('webwork.save').label,
              icon: Icon(_host('webwork.save').icon, size: 18),
              // Enabled on an active tab alone, unlike its neighbours: saving
              // needs no host, so a shell with no [WebworkShellActions] can still
              // save what it has open.
              //
              // In the reduced row although the §3.2 cluster saves too: the
              // cluster is not anchored, and this is the one action whose
              // absence costs work rather than time.
              onPressed: !hasActive && fileTab == null
                  ? null
                  : () => runWebworkSave(context),
            ),
            // D4 §4.4 Save as… (W14). Desktop row only, on the §3.1 rule:
            // the Explorer's row menu carries it, which is anchored. Needs a
            // host, because only a host can say where the copy goes.
            if (!compact)
              IconButton(
                key: const Key('webwork-action-save-as'),
                tooltip: _host('webwork.saveAs').label,
                icon: Icon(_host('webwork.saveAs').icon, size: 18),
                onPressed: actions == null || !hasActive
                    ? null
                    : () => actions.saveDocumentAs(context),
              ),
            // D4 §2.4 save-all. Desktop row only: the reduced phone row has no
            // room, and a phone shows one document at a time, which Save
            // already covers. Enabled exactly when something is dirty.
            if (!compact)
              IconButton(
                key: const Key('webwork-action-save-all'),
                tooltip: _host('webwork.saveAll').label,
                icon: Icon(_host('webwork.saveAll').icon, size: 18),
                onPressed: !app.workspace.hasDirtyDocuments &&
                        (host?.dirtyFiles.isEmpty ?? true)
                    ? null
                    : () => runWebworkSaveAll(context),
              ),
            const VerticalDivider(width: 8, indent: 8, endIndent: 8),
            // Present-but-disabled rather than hidden, unlike the iCalendar
            // import below: undo applies to every document and every section
            // type, so an empty history is a state of *this* document rather
            // than a statement that the action does not apply here.
            IconButton(
              key: const Key('webwork-action-undo'),
              tooltip: _host('webwork.undo').label,
              icon: Icon(_host('webwork.undo').icon, size: 18),
              onPressed: fileTab != null && host != null
                  ? (host.canUndo(fileTab)
                      ? () => host.undo(context, fileTab)
                      : null)
                  : tab == null || undo == null || !undo.canUndo
                  ? null
                  : () => app.undo(tab.documentLocator),
            ),
            IconButton(
              key: const Key('webwork-action-redo'),
              tooltip: _host('webwork.redo').label,
              icon: Icon(_host('webwork.redo').icon, size: 18),
              onPressed: fileTab != null && host != null
                  ? (host.canRedo(fileTab)
                      ? () => host.redo(context, fileTab)
                      : null)
                  : tab == null || undo == null || !undo.canRedo
                  ? null
                  : () => app.redo(tab.documentLocator),
            ),

            // Present-but-disabled rather than hidden, on the undo/redo rule
            // rather than the iCalendar one: printing applies to every section
            // type, so "nothing open" is a state of the workspace and not a
            // statement that the action does not apply here.
            //

            // Both leave the §3.1 reduced phone row: the Explorer's long-press
            // menu carries them at any node, which is anchored, and is also
            // the §8 "invokable at any node of the tree" surface.
            if (!compact) ...[
              IconButton(
                key: const Key('webwork-action-print'),
                tooltip: _host('webwork.print').label,
                icon: Icon(_host('webwork.print').icon, size: 18),
                onPressed: actions == null || !hasActive
                    ? null
                    : () => actions.printSection(context),
              ),
              IconButton(
                key: const Key('webwork-action-copy-formatted'),
                tooltip: _host('webwork.copyFormatted').label,
                icon: Icon(_host('webwork.copyFormatted').icon, size: 18),
                onPressed: actions == null || !hasActive
                    ? null
                    : () => actions.copyWithFormatting(context),
              ),
            ],
            // §2.4 group 3, Formatting: D6 §4's single rich-text toolbar. On
            // the §3.1 reduced row it is one button that opens the group as a
            // sheet, which is what §3.1 asks; it has no other phone
            // affordance, so it does not leave the row.
            if (!compact)
              const VerticalDivider(width: 8, indent: 8, endIndent: 8),
            if (compact)
              IconButton(
                key: const Key('webwork-action-formatting'),
                tooltip: 'Formatting',
                icon: const Icon(Icons.text_format, size: 18),
                onPressed: tab == null ||
                        app.richText.sinkFor(
                                tab.documentLocator, tab.sectionId) ==
                            null
                    ? null
                    : () => showWebworkFormattingSheet(context),
              )
            else
              const WebworkFormattingGroup(),
            // §2.4 group 4, Structure. Present-but-disabled with the reason as
            // the tooltip, on the undo/redo rule: the three apply to sections
            // in general, so "not this one" is a state and the reason is what
            // a reader needs. The §3.1 reduced phone row holds them in its
            // overflow menu instead.
            if (compact)
              PopupMenuButton<WebworkAction>(
                key: const Key('webwork-action-overflow'),
                tooltip: 'More',
                icon: const Icon(Icons.more_vert, size: 18),
                onSelected: (action) => action.invoke(context, app, focus),
                itemBuilder: (context) => [
                  for (final action in structure)
                    PopupMenuItem(
                      key: Key('webwork-action-${action.id}'),
                      value: action,
                      enabled: action.unavailable(app, focus) == null,
                      child: ListTile(
                        dense: true,
                        leading: Icon(action.icon, size: 18),
                        title: Text(action.label),
                        subtitle: switch (action.unavailable(app, focus)) {
                          final reason? => Text(reason),
                          null => null,
                        },
                      ),
                    ),
                ],
              ),
            if (!compact) ...[
              const VerticalDivider(width: 8, indent: 8, endIndent: 8),
              for (final action in structure)
                IconButton(
                  key: Key('webwork-action-${action.id}'),
                  tooltip: action.unavailable(app, focus) ?? action.label,
                  icon: Icon(action.icon, size: 18),
                  onPressed: action.unavailable(app, focus) != null
                      ? null
                      : () => action.invoke(context, app, focus),
                ),
            ],
            if (actions != null && onCalendar)
              IconButton(
                key: const Key('webwork-action-import-ical'),
                tooltip: _host('webwork.importICalendar').label,
                icon: Icon(_host('webwork.importICalendar').icon, size: 18),
                onPressed: () => actions.importICalendar(context),
              ),
            if (actions != null && canExport)
              IconButton(
                key: const Key('webwork-action-export-ical'),
                tooltip: _host('webwork.exportICalendar').label,
                icon: Icon(_host('webwork.exportICalendar').icon, size: 18),
                onPressed: () => actions.exportICalendar(context),
              ),
            // Renders nothing at all in a local-only workspace, so the divider
            // that introduces it is conditional on the same fact.
            if (app.sync.isSyncing) ...[
              const VerticalDivider(width: 8, indent: 8, endIndent: 8),
              const WebworkSyncNowButton(),
            ],
            // §2.4 group 5, View (W5): split-right and the source toggle.
            // Desktop row only — the phone shows one pane, and its frame
            // toggle switches a tab to source full-screen (§1.3).
            if (!compact) ...[
              const VerticalDivider(width: 8, indent: 8, endIndent: 8),
              IconButton(
                key: const Key('webwork-action-split-right'),
                tooltip: _host('webwork.splitRight').label,
                icon: Icon(_host('webwork.splitRight').icon, size: 18),
                onPressed: () => app.workspace.splitRight(),
              ),
              _ToggleSourceButton(tab: tab, section: active),
            ],
          ],
          ),
        ),
      ),
    );
  }
}

/// The table's entry for the host-scoped action [id] — its label and icon.
WebworkHostAction _host(String id) => webworkHostAction(id);

/// The View group's source toggle (D4 §2.4, W5).
///
/// On, it opens the source **beside** the rendered view — the desktop form
/// §1.3 offers — rather than replacing it, so the toggle never hides the
/// editor a user was working in. Off, from either source form, it returns
/// the tab to rendered. The frame's own toggle reaches the source-only mode.
///
/// Present-but-disabled on a password section, with the reason as the
/// tooltip, on the undo/redo rule: source view applies to sections in
/// general, so "not this one" is a state of this section.
class _ToggleSourceButton extends StatelessWidget {
  final WebworkTab? tab;
  final WebworkSection? section;

  const _ToggleSourceButton({required this.tab, required this.section});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = this.tab;
    final section = this.section;
    final password = section?.type == WebworkSectionType.password;
    final showing = tab != null &&
        section != null &&
        webworkEffectiveViewMode(
          tab.viewMode,
          section.type,
          WebworkLayoutMode.desktop,
        ).showsSource;
    return IconButton(
      key: const Key('webwork-action-toggle-source'),
      isSelected: showing,
      tooltip: password
          ? 'A password section has no source view'
          : showing
              ? 'Hide source'
              : 'Show source beside the rendered view',
      icon: const Icon(Icons.code, size: 18),
      onPressed: tab == null || section == null || password
          ? null
          : () => app.workspace.setViewMode(
                tab,
                showing ? WebworkViewMode.rendered : WebworkViewMode.split,
              ),
    );
  }
}
