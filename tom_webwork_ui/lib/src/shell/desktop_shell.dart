import 'package:flutter/material.dart';
import 'package:tom_ai_trail_ui/tom_ai_trail_ui.dart';

import '../controller/workspace_controller.dart';
import 'app_state.dart';
import 'editor_pane.dart';
import 'icon_bar.dart';
import 'panels/boards_panel.dart';
import 'panels/categories_panel.dart';
import 'panels/collaboration_panel.dart';
import 'panels/explorer_panel.dart';
import 'panels/search_panel.dart';
import 'panels/settings_panel.dart';
import 'status_line.dart';

/// The desktop/tablet shell (spec_app_shell §2): activity bar + collapsible
/// side panel + editing area of 1–4 side-by-side panes with draggable
/// separators, a top icon bar, and a bottom status line.
class WebworkDesktopShell extends StatelessWidget {
  const WebworkDesktopShell({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return Column(
      children: [
        const WebworkIconBar(),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                const _ActivityBar(),
                const VerticalDivider(width: 1),
                if (!app.workspace.sidePanelCollapsed) ...[
                  SizedBox(
                    key: const Key('webwork-side-panel'),
                    // The device setting, but never more than half the
                    // window: a width dragged out on a wide monitor must not
                    // leave the editing area a sliver on a laptop.
                    width: webworkSidePanelWidth(
                      app.workspace.sidePanelWidth,
                      constraints.maxWidth,
                    ),
                    child: _SidePanel(area: app.workspace.activityArea),
                  ),
                  const _SidePanelSeparator(),
                ],
                const Expanded(child: _EditingAreaWithTrail()),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        const WebworkStatusLine(),
      ],
    );
  }
}

class _ActivityBar extends StatelessWidget {
  const _ActivityBar();

  static const _icons = {
    WebworkActivityArea.explorer: Icons.folder_outlined,
    WebworkActivityArea.workspace: Icons.account_tree_outlined,
    WebworkActivityArea.search: Icons.search,
    WebworkActivityArea.categories: Icons.label_outline,
    WebworkActivityArea.boards: Icons.view_kanban_outlined,
    WebworkActivityArea.collaboration: Icons.forum_outlined,
    WebworkActivityArea.settings: Icons.settings_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return Container(
      width: 48,
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Column(
        children: [
          for (final area in WebworkActivityArea.values)
            // D36 §3.1: Workspace only where a root registered a browser.
            if (area != WebworkActivityArea.workspace ||
                app.workspaceHost != null)
              IconButton(
                key: Key('webwork-activity-${area.name}'),
                tooltip: area.name,
                isSelected:
                    app.workspace.activityArea == area &&
                    !app.workspace.sidePanelCollapsed,
                icon: Icon(_icons[area]),
                onPressed: () {
                  app.workspace.setActivityArea(area);
                  // D4 §5: Settings is a page in the editing area; the side
                  // panel shows its contents.
                  if (area == WebworkActivityArea.settings) {
                    app.workspace.openSettings();
                  }
                },
              ),
        ],
      ),
    );
  }
}

class _SidePanel extends StatelessWidget {
  final WebworkActivityArea area;
  const _SidePanel({required this.area});

  @override
  Widget build(BuildContext context) {
    switch (area) {
      case WebworkActivityArea.explorer:
        return const WebworkExplorerPanel();
      case WebworkActivityArea.workspace:
        final host = WebworkAppState.of(context).workspaceHost;
        return host == null
            ? const WebworkExplorerPanel()
            : Builder(builder: host.buildArea);
      case WebworkActivityArea.search:
        return const WebworkSearchPanel();
      case WebworkActivityArea.categories:
        return const WebworkCategoriesPanel();
      case WebworkActivityArea.boards:
        return const WebworkBoardsPanel();
      case WebworkActivityArea.collaboration:
        return const WebworkCollaborationArea();
      case WebworkActivityArea.settings:
        return const WebworkSettingsContents();
    }
  }
}

/// The side panel's drawn width: [stored], but at most half of [window].
double webworkSidePanelWidth(double stored, double window) {
  final cap = window / 2;
  return stored > cap
      ? cap.clamp(0, WebworkWorkspaceController.maxSidePanelWidth).toDouble()
      : stored;
}

/// The separator between the side panel and the editing area (§2.1): dragging
/// it sets the side panel's width, which the workspace keeps as a device
/// setting.
class _SidePanelSeparator extends StatelessWidget {
  const _SidePanelSeparator();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return _Separator(
      key: const Key('webwork-side-panel-separator'),
      onDrag: (dx) =>
          app.workspace.setSidePanelWidth(app.workspace.sidePanelWidth + dx),
    );
  }
}

/// The editing area with the D13 §12.5 trail panel docked below it, across
/// every pane (D4 §2.2). The panel is absent on a root with no AI transport
/// and no docked run, and closed until opened — by its status-line chip, or by
/// a run starting.
class _EditingAreaWithTrail extends StatelessWidget {
  const _EditingAreaWithTrail();

  @override
  Widget build(BuildContext context) {
    final trail = WebworkAppState.of(context).aiTrail;
    // One shape whether or not the panel shows, so the editing area keeps
    // its state when a build with no trails gains the panel because a run
    // started from the shell was docked (§12.5).
    return ListenableBuilder(
      listenable: trail,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            const Expanded(child: _EditingArea()),
            if (trail.isAvailable && trail.isOpen)
              TomAiTrailPanel(
                controller: trail,
                available: constraints.maxHeight,
              ),
          ],
        ),
      ),
    );
  }
}

/// The editing area: the open panes laid out horizontally, each as wide as
/// its share of the panes' weights, with a draggable separator between each
/// two (§2.2).
class _EditingArea extends StatelessWidget {
  const _EditingArea();

  /// The separator's width, which is also its grab area.
  static const double separatorWidth = 6;

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final panes = app.workspace.panes;
    if (panes.every((p) => p.isEmpty)) {
      // Still a drop target: an Explorer node dragged onto an empty editing
      // area opens there (§2.2).
      return const WebworkEmptyPaneTarget(child: _WelcomePane());
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            constraints.maxWidth - separatorWidth * (panes.length - 1);
        return Row(
          children: [
            for (var i = 0; i < panes.length; i++) ...[
              if (i > 0)
                _Separator(
                  key: Key('webwork-pane-separator-$i'),
                  onDrag: (dx) => app.workspace.resizePanes(i, dx, width),
                ),
              Expanded(
                // Flex is an integer; a thousand steps per unit of weight is
                // finer than a pixel at any window size.
                flex: (panes[i].weight * 1000).round().clamp(1, 1 << 30),
                child: WebworkEditorPane(paneIndex: i),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// A vertical separator a mouse or a finger drags sideways.
class _Separator extends StatelessWidget {
  final ValueChanged<double> onDrag;

  const _Separator({super.key, required this.onDrag});

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (details) => onDrag(details.delta.dx),
      child: SizedBox(
        width: _EditingArea.separatorWidth,
        child: Center(
          child: Container(width: 1, color: Theme.of(context).dividerColor),
        ),
      ),
    ),
  );
}

class _WelcomePane extends StatelessWidget {
  const _WelcomePane();

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      'Open or create a document to begin.',
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic),
    ),
  );
}
