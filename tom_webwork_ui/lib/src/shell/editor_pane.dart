import 'package:flutter/material.dart';

import '../controller/workspace_controller.dart';
import '../lifecycle/close_flow.dart';
import '../navigation/explorer_edits.dart';
import 'app_state.dart';
import 'panels/settings_panel.dart';
import 'section_editor.dart';

/// A dragged-tab payload: which pane and tab index it came from (§2.2).
class WebworkTabDrag {
  final int fromPaneIndex;
  final int fromTabIndex;
  const WebworkTabDrag(this.fromPaneIndex, this.fromTabIndex);
}

/// The open document holding the section an Explorer row stands for, or null
/// when no open document does (an unresolved or hidden-document row).
String? _holderOf(WebworkAppState app, Object? data) =>
    data is WebworkExplorerSlot
    ? app.holderOf(data.locator, data.sectionId)
    : null;

/// One editor pane (spec_app_shell §2.2): a tab row over the pane's tabs plus
/// the active tab's section editor.
///
/// The drag-and-drop matrix of §2.2, all of it here:
///
/// - a tab dropped on a tab of this row is put at that place, on the row or
///   the body at the end of it (reorder within the pane, a move from
///   another);
/// - an **Explorer node** dropped on the row or the body opens as a tab here;
/// - either dropped on the left or right **edge** splits: a new pane is
///   inserted on that side, taking half of this one's width. At four panes
///   the edges accept nothing, so the drop lands in the pane instead — the
///   highlight says which before the button is released.
///
/// An Explorer drag carries a [WebworkExplorerSlot], the same payload the
/// tree's own reorder uses. The two never compete: the tree's rows accept a
/// slot only from their own document and only where it can move, and the
/// panes are elsewhere on the screen, so where the pointer is when it is
/// released says which was meant.
///
/// Given a [documentLocator], the pane shows **one document**: its tab row
/// holds only that document's section tabs, and its body is the one of them
/// last in front ([WebworkWorkspaceController.latestTabFor]) whether or not
/// the pane's own front tab is another document's. That is how a host that
/// gives every document an editor of its own — Forge (D12 §2.2) — renders
/// each over the one session workspace. Splitting is the host's then, so the
/// row offers no split.
class WebworkEditorPane extends StatelessWidget {
  final int paneIndex;

  /// The one document this pane shows, or null for all of the pane's tabs.
  final String? documentLocator;

  const WebworkEditorPane({
    super.key,
    required this.paneIndex,
    this.documentLocator,
  });

  /// How wide an edge drop zone is: a band a pointer can find, never more than
  /// a fifth of the pane, so the pane's own body stays the larger target.
  static double _edgeWidth(double paneWidth) =>
      (paneWidth * 0.2).clamp(0, 48).toDouble();

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final pane = app.workspace.panes[paneIndex];
    final isActive = app.workspace.activePaneIndex == paneIndex;
    final scheme = Theme.of(context).colorScheme;
    final only = documentLocator;
    final WebworkPaneTab? front = only == null
        ? pane.activeItem
        : app.workspace.latestTabFor(only);

    return DragTarget<Object>(
      key: Key('webwork-pane-drop-$paneIndex'),
      onWillAcceptWithDetails: (details) =>
          details.data is WebworkTabDrag ||
          _holderOf(app, details.data) != null,
      onAcceptWithDetails: (details) {
        final data = details.data;
        if (data is WebworkTabDrag) {
          app.workspace.moveTab(
            fromPaneIndex: data.fromPaneIndex,
            fromTabIndex: data.fromTabIndex,
            toPaneIndex: paneIndex,
          );
        } else if (data is WebworkExplorerSlot) {
          final holder = _holderOf(app, data);
          if (holder == null) return;
          app.workspace.openSection(
            locator: holder,
            sectionId: data.sectionId,
            paneIndex: paneIndex,
          );
        }
      },
      builder: (context, candidate, rejected) => Container(
        decoration: BoxDecoration(
          color: candidate.isEmpty
              ? null
              : scheme.primaryContainer.withValues(alpha: 0.25),
          border: Border.all(
            color: isActive || candidate.isNotEmpty
                ? scheme.primary
                : Theme.of(context).dividerColor,
            width: isActive || candidate.isNotEmpty ? 1.5 : 0.5,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final edge = _edgeWidth(constraints.maxWidth);
            return Stack(
              children: [
                Positioned.fill(
                  child: Column(
                    children: [
                      _TabRow(paneIndex: paneIndex, documentLocator: only),
                      const Divider(height: 1),
                      Expanded(
                        child: switch (front) {
                          null => const Center(child: Text('Empty pane')),
                          final item => GestureDetector(
                            onTap: () => item is WebworkTab && only != null
                                ? app.workspace.activateTab(item)
                                : app.workspace.setActivePane(paneIndex),
                            child: webworkPaneTabBody(context, app, item),
                          ),
                        },
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: edge,
                  child: _EdgeZone(paneIndex: paneIndex, right: false),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: edge,
                  child: _EdgeZone(paneIndex: paneIndex, right: true),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The body of the tab in front: a section's editor, a file's editor (D36
/// §5.3, through the registered Workspace host), a registered view (§11) or
/// the Settings page (D4 §5). The desktop pane and the phone draw a tab
/// through this one switch.
Widget webworkPaneTabBody(
  BuildContext context,
  WebworkAppState app,
  WebworkPaneTab item,
) => switch (item) {
  WebworkTab() => WebworkSectionEditor(
    target: item.target,
    viewMode: item.viewMode,
    onViewMode: (mode) =>
        WebworkAppState.of(context).workspace.setViewMode(item, mode),
  ),
  WebworkFileTab() =>
    app.workspaceHost?.buildFileTab(context, item) ??
        const Center(child: Text('No Workspace browser in this build')),
  WebworkViewTab() =>
    app.paneViews[item.viewId]?.build(context, item) ??
        const Center(child: Text('No such view in this build')),
  WebworkSettingsTab() => const WebworkSettingsPanel(),
};

/// A pane's left or right edge as a drop zone (§2.2, W3): a tab or an
/// Explorer node dropped here opens in a new pane on that side.
///
/// Invisible and transparent to the pointer until a drag is over it — a drop
/// target that is not dragged over takes no hits, so the editor under it is
/// clicked as usual.
class _EdgeZone extends StatelessWidget {
  final int paneIndex;
  final bool right;

  const _EdgeZone({required this.paneIndex, required this.right});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final workspace = app.workspace;
    final at = right ? paneIndex + 1 : paneIndex;
    return DragTarget<Object>(
      key: Key('webwork-pane-edge-${right ? 'right' : 'left'}-$paneIndex'),
      onWillAcceptWithDetails: (details) {
        if (workspace.panes.length >= WebworkWorkspaceController.maxPanes) {
          return false;
        }
        final data = details.data;
        if (data is WebworkTabDrag) {
          // A pane's only tab split off its own edge would leave the same
          // arrangement; the drop falls through to the pane, which keeps it.
          return !(data.fromPaneIndex == paneIndex &&
              workspace.panes[paneIndex].tabs.length == 1);
        }
        return _holderOf(app, data) != null;
      },
      onAcceptWithDetails: (details) {
        final data = details.data;
        if (data is WebworkTabDrag) {
          workspace.moveTabToNewPane(
            fromPaneIndex: data.fromPaneIndex,
            fromTabIndex: data.fromTabIndex,
            at: at,
            beside: paneIndex,
          );
        } else if (data is WebworkExplorerSlot) {
          final holder = _holderOf(app, data);
          if (holder == null) return;
          workspace.openSection(
            locator: holder,
            sectionId: data.sectionId,
            paneIndex: paneIndex,
            newPaneAt: at,
          );
        }
      },
      builder: (context, candidate, rejected) => candidate.isEmpty
          ? const SizedBox.expand()
          : Container(
              key: Key(
                'webwork-pane-edge-active-'
                '${right ? 'right' : 'left'}-$paneIndex',
              ),
              color: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: 0.3),
            ),
    );
  }
}

/// The editing area with nothing open in it, as a drop target: an Explorer
/// node dragged onto it opens there (§2.2).
class WebworkEmptyPaneTarget extends StatelessWidget {
  final Widget child;

  const WebworkEmptyPaneTarget({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return DragTarget<WebworkExplorerSlot>(
      key: const Key('webwork-pane-drop-empty'),
      onWillAcceptWithDetails: (details) =>
          _holderOf(app, details.data) != null,
      onAcceptWithDetails: (details) {
        final holder = _holderOf(app, details.data);
        if (holder == null) return;
        app.workspace.openSection(
          locator: holder,
          sectionId: details.data.sectionId,
          paneIndex: 0,
        );
      },
      builder: (context, candidate, rejected) => Container(
        color: candidate.isEmpty
            ? null
            : Theme.of(
                context,
              ).colorScheme.primaryContainer.withValues(alpha: 0.25),
        child: child,
      ),
    );
  }
}

class _TabRow extends StatelessWidget {
  final int paneIndex;
  final String? documentLocator;
  const _TabRow({required this.paneIndex, this.documentLocator});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final pane = app.workspace.panes[paneIndex];
    // A floor, not a height: a chip is one line of text, and at double text
    // scale that line is taller than the 36 px the row used to be (woneqrc7).
    return SingleChildScrollView(
      key: const Key('webwork-tab-row'),
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(
          children: [
            for (var i = 0; i < pane.tabs.length; i++)
              if (documentLocator == null ||
                  switch (pane.tabs[i]) {
                    final WebworkTab tab =>
                      tab.documentLocator == documentLocator,
                    _ => false,
                  })
                _TabChip(
                  paneIndex: paneIndex,
                  tabIndex: i,
                  documentLocator: documentLocator,
                ),
            if (documentLocator == null)
              IconButton(
                tooltip: 'Split right',
                // As tall as the row's floor, not Material's 48 px: the row
                // is sized by its content now, and this is its tallest child.
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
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
  final String? documentLocator;

  const _TabChip({
    required this.paneIndex,
    required this.tabIndex,
    this.documentLocator,
  });

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final pane = app.workspace.panes[paneIndex];
    final tab = pane.tabs[tabIndex];
    final (title, tooltip, dirty) = switch (tab) {
      WebworkTab() => (
        app.workspace.sectionFor(tab)?.headline ?? tab.sectionId,
        null,
        app.workspace.isDirty(tab.documentLocator),
      ),
      // D36 §5.4: titled by the file name, the path in the tooltip.
      WebworkFileTab() => (
        tab.name,
        '${tab.root}/${tab.path}',
        app.workspaceHost?.isDirty(tab) ?? false,
      ),
      WebworkViewTab() => (
        app.paneViews[tab.viewId]?.title(tab) ?? tab.path,
        '${tab.root}/${tab.path}',
        false,
      ),
      WebworkSettingsTab() => ('Settings', null, false),
    };
    final only = documentLocator;
    final selected = only == null
        ? pane.activeIndex == tabIndex &&
              app.workspace.activePaneIndex == paneIndex
        : identical(app.workspace.latestTabFor(only), tab);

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
          child: Padding(padding: const EdgeInsets.all(8), child: Text(title)),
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
                tooltip == null
                    ? Text(title)
                    : Tooltip(message: tooltip, child: Text(title)),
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
