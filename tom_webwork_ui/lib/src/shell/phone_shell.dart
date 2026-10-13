import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../ai/ai_indicator.dart';
import '../ai/trail/trail_view.dart';
import '../sync/sync_indicator.dart';
import '../sync/sync_presentation.dart';
import '../controller/workspace_controller.dart';
import '../merge/merge_view.dart';
import 'app_state.dart';
import 'editor_pane.dart';
import 'icon_bar.dart';
import 'overlay_cluster.dart';
import 'panels/boards_panel.dart';
import 'panels/categories_panel.dart';
import 'panels/collaboration_panel.dart';
import 'panels/explorer_panel.dart';
import 'panels/search_panel.dart';
import 'panels/settings_panel.dart';
import 'panels/toc_panel.dart';
import 'section_editor.dart';
import 'sign_in_indicator.dart';
import 'status_line.dart';

/// The phone shell (spec_app_shell §3.1, W6): the active section fills the
/// screen, with a reduced icon row, a compact status strip with a details
/// sheet (W7), the activity areas in a drawer, and the floating overlay button
/// cluster (§3.2, W8) — whose hamburger is the drawer's one way in, as W6 draws
/// it: the reduced row is save, undo, redo, formatting and overflow.
class WebworkPhoneShell extends StatelessWidget {
  const WebworkPhoneShell({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final item = app.workspace.activeItem;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 44,
        automaticallyImplyLeading: false,
        // The end drawer would otherwise put a second ☰ in the bar.
        automaticallyImplyActions: false,
        title: const WebworkIconBar(compact: true),
      ),
      endDrawer: const _PhoneDrawer(),
      body: Stack(
        children: [
          Positioned.fill(
            child: item == null
                ? const Center(child: Text('Open or create a document.'))
                : webworkPaneTabBody(context, app, item),
          ),
          const Positioned.fill(child: WebworkOverlayCluster()),
        ],
      ),
      bottomNavigationBar: const _CompactStatus(),
    );
  }
}

/// One drawer tab: the area it shows, its icon and its label.
typedef _DrawerTab = ({String id, IconData icon, String label, Widget body});

/// The §3.1 drawer: the six desktop activity areas, each the **same** area as
/// on the desktop, plus the TOC, which has its own tab here (D4 §6.3) because
/// the phone's Explorer leaves out the sub-panel it has on desktop.
class _PhoneDrawer extends StatelessWidget {
  const _PhoneDrawer();

  static const List<_DrawerTab> _tabs = [
    (
      id: 'explorer',
      icon: Icons.folder_outlined,
      label: 'Explorer',
      body: WebworkExplorerPanel(tocSubPanel: false),
    ),
    (
      id: 'search',
      icon: Icons.search,
      label: 'Search',
      body: WebworkSearchPanel(),
    ),
    (
      id: 'toc',
      icon: Icons.list_alt_outlined,
      label: 'Contents',
      body: WebworkTocPanel(),
    ),
    (
      id: 'categories',
      icon: Icons.label_outline,
      label: 'Categories',
      body: WebworkCategoriesPanel(),
    ),
    // §3.9 puts the advanced surfaces in the hamburger on a phone; boards and
    // annotations are the same areas as on the desktop, not reduced variants.
    (
      id: 'boards',
      icon: Icons.view_kanban_outlined,
      label: 'Boards',
      body: WebworkBoardsPanel(),
    ),
    (
      id: 'collaboration',
      icon: Icons.forum_outlined,
      label: 'Collaboration',
      body: WebworkCollaborationArea(),
    ),
    (
      id: 'settings',
      icon: Icons.settings_outlined,
      label: 'Settings',
      // D4 §5: the page opens full screen; the drawer holds its contents.
      body: WebworkSettingsContents(closesDrawer: true),
    ),
  ];

  /// D36 §3.1: the Workspace area joins the drawer, after Explorer, when a
  /// composition root registered a browser.
  static List<_DrawerTab> _tabsFor(WebworkAppState app) => [
    _tabs.first,
    if (app.workspaceHost case final host?)
      (
        id: 'workspace',
        icon: Icons.account_tree_outlined,
        label: 'Workspace',
        body: Builder(builder: host.buildArea),
      ),
    ..._tabs.skip(1),
  ];

  @override
  Widget build(BuildContext context) {
    final tabs = _tabsFor(WebworkAppState.of(context));
    return Drawer(
      // §3.1: a full-screen drawer — the areas are the desktop's, at the
      // desktop's width as near as a phone allows, not a side strip.
      width: MediaQuery.sizeOf(context).width,
      child: SafeArea(
        child: DefaultTabController(
          length: tabs.length,
          child: Column(
            children: [
              // Full screen leaves no scrim to tap, so the drawer closes
              // from a button of its own.
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Webwork',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      key: const Key('webwork-drawer-close'),
                      tooltip: 'Close',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              // Scrollable: seven icons do not fit a 320 lp screen at the
              // Material minimum touch size, and a tab squeezed below it is
              // one a thumb misses.
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  for (final tab in tabs)
                    Tab(
                      key: Key('webwork-drawer-tab-${tab.id}'),
                      icon: Semantics(label: tab.label, child: Icon(tab.icon)),
                    ),
                ],
              ),
              Expanded(
                child: TabBarView(children: [for (final tab in tabs) tab.body]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The §3.1 reduced status panel: the dirty dot, the section headline, the
/// sync and AI badges, and the details icon that opens W7.
class _CompactStatus extends StatelessWidget {
  const _CompactStatus();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;
    final section = tab == null ? null : app.workspace.sectionFor(tab);
    final dirty = tab != null && app.workspace.isDirty(tab.documentLocator);
    // A floor, not a height: the strip is as tall as its one line of text,
    // which the user's text-scale setting decides (woneqrc7).
    return SafeArea(
      child: Container(
        key: const Key('webwork-compact-status'),
        constraints: const BoxConstraints(minHeight: 32),
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            // A fixed slot, so the headline does not jump sideways the moment
            // the first keystroke lands.
            SizedBox(
              width: 14,
              child: dirty
                  ? const Tooltip(
                      message: 'Unsaved changes',
                      child: Icon(
                        Icons.circle,
                        key: Key('webwork-compact-dirty'),
                        size: 8,
                      ),
                    )
                  : null,
            ),
            Expanded(
              child: Text(
                section?.headline ?? 'No active section',
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            // Icon only: the phone strip has no room for "Offline — 3 pending
            // changes", and the details sheet below carries the full line.
            const WebworkSyncIndicator(iconOnly: true),
            WebworkAiIndicator(controller: app.ai, iconOnly: true),
            // D4 §3.1 (amended): the trail is a bottom sheet here, opened from
            // this chip, which counts the running sessions.
            WebworkAiTrailChip(controller: app.aiTrail, phone: true),
            if (app.signIn case final signIn?)
              WebworkSignInIndicator(controller: signIn, iconOnly: true),
            IconButton(
              key: const Key('webwork-compact-details'),
              tooltip: 'Details',
              // As tall as the strip's floor, not Material's 48 px: the strip
              // is sized by its content now, and this is its tallest child.
              style: IconButton.styleFrom(
                minimumSize: const Size(32, 32),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.info_outline, size: 18),
              onPressed: tab == null
                  ? null
                  : () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (sheetContext) => WebworkAppScope(
                        // The sheet is a separate route, so it needs the app
                        // scope handed to it explicitly.
                        state: app,
                        child: _DetailsSheet(
                          // The merge view opens over the shell, from the
                          // shell's own context: the sheet's route is gone
                          // by then.
                          onResolve: (locator) =>
                              showWebworkMergeView(context, locator: locator),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// W7 — the full §2.3 field list for the phone: document and key state,
/// section with its short id, storage, conflicts with the way to resolve them,
/// the last save, and the view toggle.
///
/// Reads the active tab live rather than a snapshot taken when it opened, so
/// toggling the view or resolving a conflict shows in the sheet at once.
class _DetailsSheet extends StatelessWidget {
  /// Opens the D5 §5 merge view on a document, after the sheet has closed.
  final void Function(String locator) onResolve;

  const _DetailsSheet({required this.onResolve});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final ws = app.workspace;
    final tab = ws.activeTab;
    final open = tab == null ? null : ws.handleFor(tab.documentLocator);
    if (tab == null || open == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('No active section'),
      );
    }
    final locator = tab.documentLocator;
    final section = ws.sectionFor(tab);
    final status = app.sync.statusFor(locator);
    final conflicts = status?.conflicts.length ?? 0;
    final encrypted = open.format.isEncrypted;
    final dirty = open.document.dirty;
    final savedAt = open.savedAt;

    // Scrolls, because a modal sheet is capped at 9/16 of the screen and the
    // screen this one lives on can be 360 px tall in landscape — less than the
    // rows below need. `mainAxisSize: min` sizes the column to its content,
    // which is not the same as fitting.
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              key: const Key('webwork-details-document'),
              title: const Text('Document'),
              subtitle: Text(
                '${webworkDocumentDisplayName(locator)} '
                '(${webworkFormatModeLabel(open.format)})',
              ),
              trailing: Icon(
                encrypted ? Icons.lock_outline : Icons.lock_open_outlined,
              ),
            ),
            ListTile(
              key: const Key('webwork-details-key'),
              title: const Text('Key'),
              subtitle: Text(
                !encrypted
                    ? 'Unlocked — plaintext, not encrypted'
                    : app.keys.provider.hasOverrideFor(locator)
                    ? 'Locked — opened with a per-file key'
                    : 'Locked — opened with the default document key',
              ),
            ),
            ListTile(
              key: const Key('webwork-details-section'),
              title: const Text('Section'),
              subtitle: section == null
                  ? const Text('section unavailable')
                  : Text(
                      '${section.headline} · ${section.type.name}\n'
                      '${webworkStatusShortId(section.id)}',
                    ),
            ),
            if (status != null)
              ListTile(
                key: const Key('webwork-details-sync'),
                title: const Text('Storage'),
                subtitle: Text(
                  WebworkSyncPresentation.forDocument(status).tooltip,
                ),
                trailing: WebworkSyncNowButton(locator: locator),
              ),
            ListTile(
              key: const Key('webwork-details-conflicts'),
              title: const Text('Conflicts'),
              subtitle: Text(conflicts == 0 ? 'None' : '$conflicts'),
              trailing: conflicts == 0
                  ? null
                  : TextButton(
                      key: const Key('webwork-details-resolve'),
                      onPressed: () {
                        // The merge view is a dialog over the shell, not over
                        // this sheet, so the sheet closes first.
                        Navigator.pop(context);
                        onResolve(locator);
                      },
                      child: const Text('Resolve…'),
                    ),
            ),
            ListTile(
              key: const Key('webwork-details-saved'),
              title: const Text('Saved'),
              subtitle: Text(
                savedAt == null
                    ? 'Not saved since it was opened'
                    : webworkStatusClock(savedAt),
              ),
              trailing: dirty
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.circle,
                          key: Key('webwork-details-modified'),
                          size: 8,
                        ),
                        SizedBox(width: 4),
                        Text('modified'),
                      ],
                    )
                  : null,
            ),
            _ViewRow(tab: tab, section: section),
            // D13 §8 (woneprpd106): the phone strip has room for an icon only,
            // so the reason is read here, in the sheet that strip opens.
            if (app.ai.statusReason case final reason?)
              ListTile(
                key: const Key('webwork-details-ai'),
                title: const Text('AI'),
                subtitle: Text(reason),
                trailing: app.ai.retryAvailability == null
                    ? null
                    : TextButton(
                        onPressed: app.ai.isRetrying ? null : app.ai.retry,
                        child: const Text('Try again'),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

/// W7's "View rendered ⇄ source": the phone's two modes (§1.3 — no split on a
/// phone), or the plain mode for a password section, which has no source.
class _ViewRow extends StatelessWidget {
  final WebworkTab tab;
  final WebworkSection? section;

  const _ViewRow({required this.tab, required this.section});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final section = this.section;
    final current = section == null
        ? tab.viewMode
        : webworkEffectiveViewMode(
            tab.viewMode,
            section.type,
            WebworkLayoutMode.phone,
          );
    final toggles =
        section != null && section.type != WebworkSectionType.password;
    // The control sits under the title, not beside it: as a trailing widget
    // it took the whole tile at double text scale, which `ListTile` refuses
    // (woneqrc7). Under the title it has the row's width, and scrolls
    // sideways where even that is not enough.
    return ListTile(
      key: const Key('webwork-details-view'),
      title: const Text('View'),
      subtitle: !toggles
          ? Text(current.label)
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<WebworkViewMode>(
                showSelectedIcon: false,
                segments: [
                  for (final mode in webworkViewModesFor(
                    WebworkLayoutMode.phone,
                  ))
                    ButtonSegment(
                      value: mode,
                      label: Text(
                        mode.label,
                        key: Key('webwork-details-view-${mode.name}'),
                      ),
                    ),
                ],
                selected: {current},
                onSelectionChanged: (modes) =>
                    app.workspace.setViewMode(tab, modes.single),
              ),
            ),
    );
  }
}
