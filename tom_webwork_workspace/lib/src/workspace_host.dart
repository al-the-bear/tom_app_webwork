/// The workspace package's side of the shell seam (D36 §1.3): the host a
/// composition root registers, over one [WebworkWorkspaceBrowser].
library;

import 'package:flutter/widgets.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'area/workspace_area.dart';
import 'file_tab_view.dart';
import 'file_tree.dart';
import 'workspace_browser.dart';

/// The [WebworkWorkspaceHost] over a local [browser].
class WebworkLocalWorkspaceHost implements WebworkWorkspaceHost {
  WebworkLocalWorkspaceHost({
    required this.browser,
    this.pickFolder,
    WebworkFileTree Function(String root)? treeFor,
  }) : _treeFor = treeFor ?? WebworkLocalFileTree.new;

  final WebworkWorkspaceBrowser browser;

  /// The platform's folder picker; null leaves *Add folder…* out.
  final Future<String?> Function()? pickFolder;

  final WebworkFileTree Function(String root) _treeFor;
  final Map<String, WebworkFileTree> _trees = {};

  WebworkFileTree _tree(String root) {
    final shown = browser.tree;
    if (shown != null && shown.root == root) return shown;
    return _trees.putIfAbsent(root, () => _treeFor(root));
  }

  @override
  Widget buildArea(BuildContext context) =>
      WebworkWorkspaceArea(browser: browser, pickFolder: pickFolder);

  @override
  Widget buildFileTab(BuildContext context, WebworkFileTab tab) =>
      WebworkFileTabView(
        key: ValueKey('${tab.root}/${tab.path}'),
        tab: tab,
        tree: _tree(tab.root),
        changes: browser,
      );

  @override
  bool exists(String root, String path) => _tree(root).exists(path);

  /// No editor of this build holds unsaved changes: the read-only view is
  /// all a file tab shows until the D36 §7–§9 editors register.
  @override
  bool isDirty(WebworkFileTab tab) => false;

  @override
  Future<bool> mayClose(BuildContext context, WebworkFileTab tab) async =>
      !isDirty(tab);
}

/// Gives [app] a Workspace area over [browser] (D36 §1.3): what a composition
/// root that has a local file system calls. A root that does not call it — the
/// browser root, the Forge host — has no Workspace area (D36 §12).
WebworkLocalWorkspaceHost registerWebworkWorkspace(
  WebworkAppState app, {
  required WebworkWorkspaceBrowser browser,
  Future<String?> Function()? pickFolder,
}) {
  final host = WebworkLocalWorkspaceHost(
    browser: browser,
    pickFolder: pickFolder,
  );
  app.workspaceHost = host;
  return host;
}
