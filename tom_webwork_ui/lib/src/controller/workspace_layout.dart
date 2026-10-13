/// The editing area as D4 §2.2 persists it: the open documents, the panes
/// with their proportions and tabs, the side panel's width (§2.1), and the
/// phone overlay cluster's corner and arrangement (§3.2).
///
/// Plain data with an encode/decode pair and no widgets, so the shape written
/// to `device.webwork.yaml` is decided — and tested — in one place. Where it
/// is written is the composition root's decision (S26): the root maps
/// [WebworkWorkspaceLayout.sidePanelWidth] to the device file's
/// `sidePanelWidth` key, [WebworkWorkspaceLayout.overlayCorner] and
/// [WebworkWorkspaceLayout.overlayArrangement] to its `overlayClusterCorner`
/// and `overlayClusterArrangement` keys (by enum name), and
/// [WebworkWorkspaceLayout.encode] to its `workspaceLayout` key.
library;

import 'dart:convert';

import 'workspace_controller.dart';

/// The four corners the phone overlay cluster snaps to (D4 §3.2). The names
/// are the values of the device file's `overlayClusterCorner` key.
enum WebworkOverlayCorner {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight;

  /// The corner named [name], or null for anything else.
  static WebworkOverlayCorner? named(String? name) =>
      values.where((c) => c.name == name).firstOrNull;
}

/// The phone overlay cluster's two arrangements (D4 §3.2). The names are the
/// values of the device file's `overlayClusterArrangement` key.
enum WebworkOverlayArrangement {
  column,
  row;

  /// The arrangement named [name], or null for anything else.
  static WebworkOverlayArrangement? named(String? name) =>
      values.where((a) => a.name == name).firstOrNull;
}

/// One remembered tab, by kind (D36 §5.4 adds files and views to D4 §2.2's
/// sections).
sealed class WebworkTabLayout {
  const WebworkTabLayout();
}

/// A remembered section tab: the document, the section and the view mode.
class WebworkSectionTabLayout extends WebworkTabLayout {
  final String document;
  final String section;
  final WebworkViewMode viewMode;

  const WebworkSectionTabLayout({
    required this.document,
    required this.section,
    this.viewMode = WebworkViewMode.rendered,
  });
}

/// A remembered file tab (D36 §5.4).
class WebworkFileTabLayout extends WebworkTabLayout {
  final String root;
  final String path;
  final WebworkViewMode viewMode;

  const WebworkFileTabLayout({
    required this.root,
    required this.path,
    this.viewMode = WebworkViewMode.rendered,
  });
}

/// A remembered view tab (D36 §11).
class WebworkViewTabLayout extends WebworkTabLayout {
  final String viewId;
  final String root;
  final String path;

  const WebworkViewTabLayout({
    required this.viewId,
    required this.root,
    required this.path,
  });
}

/// A remembered Settings page (D4 §5).
class WebworkSettingsTabLayout extends WebworkTabLayout {
  const WebworkSettingsTabLayout();
}

class WebworkPaneLayout {
  final double weight;
  final int activeIndex;
  final List<WebworkTabLayout> tabs;

  const WebworkPaneLayout({
    required this.weight,
    required this.activeIndex,
    required this.tabs,
  });
}

/// The D4 §2.1/§2.2 arrangement a start restores.
class WebworkWorkspaceLayout {
  /// The side panel's width in logical pixels, or null for the default.
  final double? sidePanelWidth;

  /// The phone overlay cluster's corner, or null for the default.
  final WebworkOverlayCorner? overlayCorner;

  /// The phone overlay cluster's arrangement, or null for the default.
  final WebworkOverlayArrangement? overlayArrangement;

  /// Every open document, in the order the Explorer lists them — including
  /// one with no tab, which is still open.
  final List<String> documents;

  final List<WebworkPaneLayout> panes;
  final int activePane;

  const WebworkWorkspaceLayout({
    this.sidePanelWidth,
    this.overlayCorner,
    this.overlayArrangement,
    this.documents = const [],
    this.panes = const [],
    this.activePane = 0,
  });

  /// The `workspaceLayout` mapping. Weights are rounded to four places: they
  /// come from a drag, and a file that changes in the twelfth digit on every
  /// launch is a file that is never quite saved.
  Map<String, Object?> encode() => {
        'documents': documents,
        'activePane': activePane,
        'panes': [
          for (final pane in panes)
            {
              'weight': double.parse(pane.weight.toStringAsFixed(4)),
              'active': pane.activeIndex,
              'tabs': [
                for (final tab in pane.tabs)
                  switch (tab) {
                    WebworkSectionTabLayout() => {
                        'document': tab.document,
                        'section': tab.section,
                        'view': tab.viewMode.name,
                      },
                    WebworkFileTabLayout() => {
                        'file': tab.path,
                        'root': tab.root,
                        'view': tab.viewMode.name,
                      },
                    WebworkViewTabLayout() => {
                        'viewId': tab.viewId,
                        'root': tab.root,
                        'folder': tab.path,
                      },
                    WebworkSettingsTabLayout() => {'settings': true},
                  },
              ],
            },
        ],
      };

  /// Reads what [encode] wrote. Anything malformed is skipped piece by piece
  /// rather than failing the whole: this is read before the user has seen a
  /// window, the content is reconstructible, and a tab that cannot be read is
  /// no reason to lose the others.
  static WebworkWorkspaceLayout decode(
    Object? arrangement, {
    double? sidePanelWidth,
    WebworkOverlayCorner? overlayCorner,
    WebworkOverlayArrangement? overlayArrangement,
  }) {
    if (arrangement is! Map) {
      return WebworkWorkspaceLayout(
        sidePanelWidth: sidePanelWidth,
        overlayCorner: overlayCorner,
        overlayArrangement: overlayArrangement,
      );
    }
    final documents = <String>[
      for (final locator in _list(arrangement['documents']))
        if (locator is String && locator.isNotEmpty) locator,
    ];
    final panes = <WebworkPaneLayout>[];
    for (final pane in _list(arrangement['panes'])) {
      if (pane is! Map) continue;
      final weight = pane['weight'];
      final active = pane['active'];
      final tabs = <WebworkTabLayout>[];
      for (final tab in _list(pane['tabs'])) {
        if (tab is! Map) continue;
        final view = WebworkViewMode.values
                .where((m) => m.name == tab['view'])
                .firstOrNull ??
            WebworkViewMode.rendered;
        final root = tab['root'];
        if (tab['settings'] == true) {
          tabs.add(const WebworkSettingsTabLayout());
          continue;
        }
        switch ((tab['document'], tab['section'], tab['file'], tab['viewId'],
            tab['folder'])) {
          case (final String document, final String section, _, _, _):
            tabs.add(WebworkSectionTabLayout(
              document: document,
              section: section,
              viewMode: view,
            ));
          case (_, _, final String file, _, _) when root is String:
            tabs.add(WebworkFileTabLayout(root: root, path: file, viewMode: view));
          case (_, _, _, final String viewId, final String folder)
              when root is String:
            tabs.add(
                WebworkViewTabLayout(viewId: viewId, root: root, path: folder));
          default:
            continue;
        }
      }
      panes.add(WebworkPaneLayout(
        weight: weight is num && weight > 0 ? weight.toDouble() : 1,
        activeIndex: active is int ? active : 0,
        tabs: tabs,
      ));
    }
    final active = arrangement['activePane'];
    return WebworkWorkspaceLayout(
      sidePanelWidth: sidePanelWidth,
      overlayCorner: overlayCorner,
      overlayArrangement: overlayArrangement,
      documents: documents,
      panes: panes,
      activePane: active is int ? active : 0,
    );
  }

  static List<Object?> _list(Object? value) =>
      value is List ? value.cast<Object?>() : const [];

  /// Whether [other] would be written as the same file.
  bool sameAs(WebworkWorkspaceLayout other) =>
      sidePanelWidth == other.sidePanelWidth &&
      overlayCorner == other.overlayCorner &&
      overlayArrangement == other.overlayArrangement &&
      jsonEncode(encode()) == jsonEncode(other.encode());
}
