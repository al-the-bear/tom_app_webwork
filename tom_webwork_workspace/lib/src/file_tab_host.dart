/// D36 §8, §9: Webwork as the host of `tom_reusable_ui`'s file editors — one
/// file tab, its session, the shell's undo and notices, the protected
/// clipboard, the tab's view mode, links into the workspace, and Markdown
/// editing in the rendered view through the D6 block model.
library;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:tom_file_session/tom_file_session.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'reveal.dart';
import 'workspace_host.dart';

/// The host of the file editor drawing [tab].
class WebworkFileTabHost
    implements TomMarkdownEditorHost, TomYamlEditorHost {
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

  @override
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

  @override
  TomMarkdownViewMode get viewMode => switch (tab.viewMode) {
        WebworkViewMode.rendered => TomMarkdownViewMode.rendered,
        WebworkViewMode.source => TomMarkdownViewMode.source,
        WebworkViewMode.split => TomMarkdownViewMode.split,
      };

  @override
  void setViewMode(TomMarkdownViewMode mode) => _app.workspace.setViewMode(
        tab,
        switch (mode) {
          TomMarkdownViewMode.rendered => WebworkViewMode.rendered,
          TomMarkdownViewMode.source => WebworkViewMode.source,
          TomMarkdownViewMode.split => WebworkViewMode.split,
        },
      );

  @override
  TomMarkdownRichEditing? get richEditing =>
      const WebworkMarkdownRichEditing();

  @override
  String? takeAnchor() => workspace.takeSelection(tab);

  /// D36 §8.1: a relative file opens in a tab — at a todo when the link
  /// names one — a folder is revealed in the tree, a web address opens
  /// outside.
  @override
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

/// D36 §8.2: editing a Markdown file in its rendered view, through the D6
/// block model, for a file that comes back from it byte for byte.
class WebworkMarkdownRichEditing implements TomMarkdownRichEditing {
  const WebworkMarkdownRichEditing();

  @override
  TomMarkdownRoundTripVerdict check(String markdown) {
    final trip = webworkMarkdownRoundTrip(markdown);
    return trip.identical
        ? const TomMarkdownRoundTripVerdict.identical()
        : TomMarkdownRoundTripVerdict.changes(
            trip.construct ?? 'the file', trip.line ?? 1);
  }

  @override
  Widget build({
    required String markdown,
    required ValueChanged<String> onChanged,
    required ValueChanged<String> onOpenLink,
    required VoidCallback onUndo,
    required VoidCallback onRedo,
    required TomMarkdownRichController controller,
  }) =>
      _RichEditor(
        markdown: markdown,
        onChanged: onChanged,
        onOpenLink: onOpenLink,
        onUndo: onUndo,
        onRedo: onRedo,
        controller: controller,
      );
}

/// The block-model editor, handing the Markdown editor its heading jump.
class _RichEditor extends StatefulWidget {
  const _RichEditor({
    required this.markdown,
    required this.onChanged,
    required this.onOpenLink,
    required this.onUndo,
    required this.onRedo,
    required this.controller,
  });

  final String markdown;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onOpenLink;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final TomMarkdownRichController controller;

  @override
  State<_RichEditor> createState() => _RichEditorState();
}

class _RichEditorState extends State<_RichEditor> {
  final GlobalKey<WebworkMarkdownWysiwygState> _editor = GlobalKey();

  void _jump(int index) => _editor.currentState?.jumpToHeading(index);

  @override
  void initState() {
    super.initState();
    widget.controller.jumpToHeading = _jump;
  }

  @override
  void didUpdateWidget(_RichEditor old) {
    super.didUpdateWidget(old);
    widget.controller.jumpToHeading = _jump;
  }

  @override
  void dispose() {
    if (widget.controller.jumpToHeading == _jump) {
      widget.controller.jumpToHeading = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WebworkMarkdownWysiwyg(
        key: _editor,
        markdown: widget.markdown,
        onChanged: widget.onChanged,
        onOpenLink: widget.onOpenLink,
        onUndo: widget.onUndo,
        onRedo: widget.onRedo,
      );
}
