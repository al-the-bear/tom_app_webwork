import 'package:flutter/material.dart';

import '../ai/ai_indicator.dart';
import '../sync/sync_indicator.dart';
import '../sync/sync_presentation.dart';
import 'app_state.dart';
import 'icon_bar.dart';
import 'overlay_cluster.dart';
import 'panels/boards_panel.dart';
import 'panels/collaboration_panel.dart';
import 'panels/explorer_panel.dart';
import 'panels/search_panel.dart';
import 'panels/toc_panel.dart';
import 'section_editor.dart';

/// The phone shell (spec_app_shell §3.1): the active section fills the screen,
/// with a reduced icon row, a compact status strip with a details sheet, a
/// hamburger drawer for the activity areas, and a floating overlay button
/// cluster (§3.2).
class WebworkPhoneShell extends StatelessWidget {
  const WebworkPhoneShell({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 44,
        title: const WebworkIconBar(compact: true),
        actions: [
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu),
              onPressed: () => Scaffold.of(context).openEndDrawer(),
            ),
          ),
        ],
      ),
      endDrawer: const _PhoneDrawer(),
      body: Stack(
        children: [
          Positioned.fill(
            child: tab == null
                ? const Center(child: Text('Open or create a document.'))
                : WebworkSectionEditor(tab: tab),
          ),
          const Positioned.fill(child: WebworkOverlayCluster()),
        ],
      ),
      bottomNavigationBar: const _CompactStatus(),
    );
  }
}

class _PhoneDrawer extends StatelessWidget {
  const _PhoneDrawer();

  @override
  Widget build(BuildContext context) => Drawer(
        child: SafeArea(
          child: DefaultTabController(
            length: 5,
            child: Column(
              children: [
                const TabBar(
                  tabs: [
                    Tab(icon: Icon(Icons.folder_outlined)),
                    Tab(icon: Icon(Icons.search)),
                    Tab(icon: Icon(Icons.list_alt_outlined)),
                    Tab(icon: Icon(Icons.view_kanban_outlined)),
                    Tab(icon: Icon(Icons.forum_outlined)),
                  ],
                ),
                const Expanded(
                  child: TabBarView(
                    children: [
                      // The TOC has its own tab here (D4 §6.3), so the
                      // Explorer leaves out the sub-panel it has on desktop.
                      WebworkExplorerPanel(tocSubPanel: false),
                      WebworkSearchPanel(),
                      WebworkTocPanel(),
                      // §3.9 puts the advanced surfaces in the hamburger on a
                      // phone; boards and annotations are the same areas as on
                      // the desktop, not reduced variants of them. The D8 §9
                      // panel is a list either way — there is nothing in it
                      // that a narrow screen has to drop.
                      WebworkBoardsPanel(),
                      WebworkCollaborationArea(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class _CompactStatus extends StatelessWidget {
  const _CompactStatus();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final tab = app.workspace.activeTab;
    final section = tab == null ? null : app.workspace.sectionFor(tab);
    return SafeArea(
      child: Container(
        height: 32,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                section?.headline ?? 'No active section',
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            // Icon only: the phone strip has no room for "Offline — 3 pending
            // changes", and the details sheet below carries the full line.
            const WebworkSyncIndicator(iconOnly: true),
            WebworkAiIndicator(controller: app.ai, iconOnly: true),
            IconButton(
              tooltip: 'Details',
              icon: const Icon(Icons.info_outline, size: 18),
              onPressed: tab == null
                  ? null
                  : () => showModalBottomSheet<void>(
                        context: context,
                        builder: (sheetContext) => WebworkAppScope(
                          // The sheet is a separate route, so it needs the app
                          // scope handed to it explicitly to reach the sync
                          // state.
                          state: app,
                          child: _DetailsSheet(
                            locator: tab.documentLocator,
                            headline: section?.headline ?? tab.sectionId,
                            type: section?.type.name ?? '?',
                            dirty: app.workspace.isDirty(tab.documentLocator),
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

class _DetailsSheet extends StatelessWidget {
  final String locator;
  final String headline;
  final String type;
  final bool dirty;

  const _DetailsSheet({
    required this.locator,
    required this.headline,
    required this.type,
    required this.dirty,
  });

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final status = app.sync.statusFor(locator);
    // Scrolls, because a modal sheet is capped at 9/16 of the screen and the
    // screen this one lives on can be 360 px tall in landscape — less than the
    // five tiles below need. `mainAxisSize: min` sizes the column to its
    // content, which is not the same as fitting: it still overflows when the
    // content is taller than the cap.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(title: const Text('Document'), subtitle: Text(locator)),
          ListTile(title: const Text('Section'), subtitle: Text(headline)),
          ListTile(title: const Text('Type'), subtitle: Text(type)),
          ListTile(
            title: const Text('Unsaved changes'),
            subtitle: Text(dirty ? 'Yes' : 'No'),
          ),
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
          if (status != null)
            ListTile(
              key: const Key('webwork-details-sync'),
              title: const Text('Sync'),
              subtitle: Text(
                WebworkSyncPresentation.forDocument(status).tooltip,
              ),
              trailing: WebworkSyncNowButton(locator: locator),
            ),
        ],
      ),
    );
  }
}
