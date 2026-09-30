import 'package:flutter/material.dart';

import '../lifecycle/close_flow.dart';
import 'app_state.dart';
import 'section_editor.dart';

/// A dragged-tab payload: which pane and tab index it came from (§2.2).
class WebworkTabDrag {
  final int fromPaneIndex;
  final int fromTabIndex;
  const WebworkTabDrag(this.fromPaneIndex, this.fromTabIndex);
}

/// One editor pane (spec_app_shell §2.2): a tab row over the pane's tabs plus
/// the active tab's section editor. Tabs reorder within a pane and move between
/// panes by drag-and-drop; the whole pane is a drop target for tabs dragged in
/// from other panes.
class WebworkEditorPane extends StatelessWidget {
  final int paneIndex;

  const WebworkEditorPane({super.key, required this.paneIndex});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final pane = app.workspace.panes[paneIndex];
    final isActive = app.workspace.activePaneIndex == paneIndex;

    return DragTarget<WebworkTabDrag>(
      onAcceptWithDetails: (details) => app.workspace.moveTab(
        fromPaneIndex: details.data.fromPaneIndex,
        fromTabIndex: details.data.fromTabIndex,
        toPaneIndex: paneIndex,
      ),
      builder: (context, candidate, rejected) => Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: isActive
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).dividerColor,
            width: isActive ? 1.5 : 0.5,
          ),
        ),
        child: Column(
          children: [
            _TabRow(paneIndex: paneIndex),
            const Divider(height: 1),
            Expanded(
              child: pane.activeTab == null
                  ? const Center(child: Text('Empty pane'))
                  : GestureDetector(
                      onTap: () => app.workspace.setActivePane(paneIndex),
                      child: WebworkSectionEditor(tab: pane.activeTab!),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabRow extends StatelessWidget {
  final int paneIndex;
  const _TabRow({required this.paneIndex});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final pane = app.workspace.panes[paneIndex];
    return SizedBox(
      height: 36,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < pane.tabs.length; i++)
              _TabChip(paneIndex: paneIndex, tabIndex: i),
            IconButton(
              tooltip: 'Split right',
              icon: const Icon(Icons.splitscreen, size: 16),
              onPressed: () => app.workspace.splitRight(),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  final int paneIndex;
  final int tabIndex;

  const _TabChip({required this.paneIndex, required this.tabIndex});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final pane = app.workspace.panes[paneIndex];
    final tab = pane.tabs[tabIndex];
    final section = app.workspace.sectionFor(tab);
    final title = section?.headline ?? tab.sectionId;
    final selected =
        pane.activeIndex == tabIndex && app.workspace.activePaneIndex == paneIndex;
    final dirty = app.workspace.isDirty(tab.documentLocator);

    return DragTarget<WebworkTabDrag>(
      onAcceptWithDetails: (details) => app.workspace.moveTab(
        fromPaneIndex: details.data.fromPaneIndex,
        fromTabIndex: details.data.fromTabIndex,
        toPaneIndex: paneIndex,
        toTabIndex: tabIndex,
      ),
      builder: (context, candidate, rejected) => Draggable<WebworkTabDrag>(
        data: WebworkTabDrag(paneIndex, tabIndex),
        feedback: Material(
          elevation: 4,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(title),
          ),
        ),
        child: InkWell(
          onTap: () => app.workspace.setActiveTab(paneIndex, tabIndex),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: selected
                  ? Theme.of(context).colorScheme.surfaceContainerHighest
                  : null,
              border: const Border(right: BorderSide(width: 0.5)),
            ),
            child: Row(
              children: [
                if (dirty)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child: Icon(Icons.circle, size: 8),
                  ),
                Text(title),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => runWebworkCloseTab(context, paneIndex, tabIndex),
                  child: const Icon(Icons.close, size: 14),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
