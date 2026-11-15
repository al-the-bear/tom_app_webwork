/// D36 §9: Webwork as the host of `tom_file_editors`' file editors — one
/// file tab, its session, the shell's undo and notices, the protected
/// clipboard — and of the Markdown view's links into the workspace (§8.1).
library;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:tom_file_session/tom_file_session.dart';
import 'package:tom_file_editors/tom_file_editors.dart';
import 'package:tom_ui_support/tom_ui_support.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'reveal.dart';
import 'workspace_host.dart';

/// The host of the file editor drawing [tab].
class WebworkFileTabHost implements TomFileEditorHost {
  WebworkFileTabHost({required this.workspace, required this.tab});

  final WebworkLocalWorkspaceHost workspace;
  final WebworkFileTab tab;

  WebworkAppState get _app => workspace.app;

  @override
  ForgeFileSession get session => workspace.fileSessionFor(tab);

  @override
  String get name => tab.name;

  @override
  String get filePath => workspace.absolutePath(tab);

  /// The schemas the files it opens name.
  TomSchemaCache get schemas => workspace.schemas;

  @override
  Future<void> undo(BuildContext context) => workspace.undo(context, tab);

  @override
  Future<void> redo(BuildContext context) => workspace.redo(context, tab);

  @override
  void notice(BuildContext context, String message, {required String kind}) =>
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: kind,
        message: message,
      );

  @override
  Future<void> copyProtected(String value) =>
      _app.protectedClipboard.copy(value);

  /// A heading anchor or todo a link named, to show once the tab draws;
  /// taken once.
  String? takeAnchor() => workspace.takeSelection(tab);

  /// D36 §8.1: a relative file opens in a tab — at a todo when the link
  /// names one — a folder is revealed in the tree, a web address opens
  /// outside. Answers a sentence for the user when the link leads nowhere.
  Future<String?> openLink(String href) async {
    final uri = Uri.tryParse(href);
    if (uri == null || href.isEmpty) return null;
    if (uri.hasScheme && uri.scheme != 'file') {
      return await webworkOpenExternal(href) ? null : 'Could not open $href.';
    }
    final path = Uri.decodeFull(uri.path);
    final target = p.posix.normalize(p.posix.join(
      p.posix.dirname(tab.path),
      path,
    ));
    if (target.startsWith('..') || p.posix.isAbsolute(target)) {
      return '$path is outside ${tab.root}.';
    }
    final tree = workspace.treeFor(tab.root);
    final entry = await tree.stat(tree.uriOf(target == '.' ? '' : target));
    if (entry == null) return 'Not found: $target';
    if (entry.isDirectory &&
        webworkFileKindOf(entry.name, isDirectory: true) == null) {
      workspace.browser.revealFolder(target);
      _app.workspace.setActivityArea(WebworkActivityArea.workspace);
      return null;
    }
    if (uri.hasFragment) {
      workspace.openTodo(tab.root, target, uri.fragment);
    } else {
      _app.workspace.openFile(root: tab.root, path: target);
    }
    return null;
  }
}
