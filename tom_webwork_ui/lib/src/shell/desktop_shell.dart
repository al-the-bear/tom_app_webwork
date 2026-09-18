import 'package:flutter/material.dart';

import '../controller/workspace_controller.dart';
import 'app_state.dart';
import 'editor_pane.dart';
import 'icon_bar.dart';
import 'panels/boards_panel.dart';
import 'panels/collaboration_panel.dart';
import 'panels/explorer_panel.dart';
import 'panels/search_panel.dart';
import 'panels/settings_panel.dart';
import 'panels/toc_panel.dart';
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
          child: Row(
            children: [
              const _ActivityBar(),
              const VerticalDivider(width: 1),
              if (!app.workspace.sidePanelCollapsed) ...[
                SizedBox(
                  width: 260,
                  child: _SidePanel(area: app.workspace.activityArea),
                ),
                const VerticalDivider(width: 1),
              ],
              const Expanded(child: _EditingArea()),
            ],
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
            IconButton(
              key: Key('webwork-activity-${area.name}'),
              tooltip: area.name,
              isSelected: app.workspace.activityArea == area &&
                  !app.workspace.sidePanelCollapsed,
              icon: Icon(_icons[area]),
              onPressed: () => app.workspace.setActivityArea(area),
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
      case WebworkActivityArea.search:
        return const WebworkSearchPanel();
      case WebworkActivityArea.categories:
        return const _Placeholder('Categories');
      case WebworkActivityArea.boards:
        return const WebworkBoardsPanel();
      case WebworkActivityArea.collaboration:
        return const WebworkCollaborationArea();
      case WebworkActivityArea.settings:
        return const WebworkSettingsPanel();
    }
  }
}

/// The editing area: the open panes laid out horizontally with draggable
/// separators. The TOC rides along the active pane region on the right when a
/// document is active (§5.3) — here folded into the side panel choices; the
/// panes themselves fill the area.
class _EditingArea extends StatelessWidget {
  const _EditingArea();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final panes = app.workspace.panes;
    if (panes.every((p) => p.isEmpty)) {
      return const _WelcomePane();
    }
    return Row(
      children: [
        for (var i = 0; i < panes.length; i++) ...[
          if (i > 0) const _PaneSeparator(),
          Expanded(child: WebworkEditorPane(paneIndex: i)),
        ],
      ],
    );
  }
}

/// A draggable separator between panes (§2.2). 1.0 renders the affordance;
/// proportional resizing is refined in the app host (equal-share default).
class _PaneSeparator extends StatelessWidget {
  const _PaneSeparator();

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: Container(
          width: 6,
          color: Theme.of(context).dividerColor,
        ),
      );
}

class _WelcomePane extends StatelessWidget {
  const _WelcomePane();

  @override
  Widget build(BuildContext context) => Center(
        child: Text(
          'Open or create a document to begin.',
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(fontStyle: FontStyle.italic),
        ),
      );
}

class _Placeholder extends StatelessWidget {
  final String label;
  const _Placeholder(this.label);

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(label, style: Theme.of(context).textTheme.titleSmall),
          ),
          const Expanded(child: WebworkTocPanel()),
        ],
      );
}
