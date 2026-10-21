/// D36 §8: a Markdown file in a tab — rendered, source, or both side by side,
/// with an outline of its headings in all three.
///
/// Source is the editing surface. Editing in the rendered view is offered
/// only when the file survives the round trip through the D6 block model
/// byte for byte (`webworkMarkdownRoundTrip`); otherwise the rendered view is
/// a reader that says which construct would change and offers the source.
/// Every edit goes through the file's session, as one grouped entry per burst
/// of typing, so a save writes only the bytes that changed.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:tom_forge_files/tom_forge_files.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import '../file_tab_view.dart';
import '../reveal.dart';
import '../text/text_source.dart';
import '../workspace_host.dart';
import 'markdown_outline.dart';
import 'markdown_render.dart';
import 'markdown_highlight.dart';

/// A Markdown file's editor, inside its file tab.
class WebworkMarkdownFileEditor extends StatefulWidget {
  const WebworkMarkdownFileEditor({
    super.key,
    required this.host,
    required this.tab,
  });

  final WebworkLocalWorkspaceHost host;
  final WebworkFileTab tab;

  @override
  State<WebworkMarkdownFileEditor> createState() => _MarkdownEditorState();
}

class _MarkdownEditorState extends State<WebworkMarkdownFileEditor> {
  final GlobalKey<WebworkTextSourceState> _source = GlobalKey();
  final GlobalKey<WebworkMarkdownWysiwygState> _wysiwyg = GlobalKey();
  final ScrollController _rendered = ScrollController();
  final ScrollController _sourceScroll = ScrollController();
  final List<GlobalKey> _headingKeys = [];

  String? _gateText;
  WebworkMarkdownRoundTrip? _gate;

  @override
  void initState() {
    super.initState();
    _sourceScroll.addListener(_follow);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final anchor = widget.host.takeSelection(widget.tab);
    if (anchor != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _followLink('#$anchor'));
    }
  }

  @override
  void dispose() {
    _sourceScroll.removeListener(_follow);
    _sourceScroll.dispose();
    _rendered.dispose();
    super.dispose();
  }

  ForgeFileSession get _session => WebworkFileSessionScope.of(context);

  WebworkMarkdownRoundTrip _gateFor(String text) {
    if (_gateText != text) {
      _gateText = text;
      _gate = webworkMarkdownRoundTrip(text);
    }
    return _gate!;
  }

  /// The split view's rendered pane follows the source's scroll position.
  void _follow() {
    if (!_rendered.hasClients || !_sourceScroll.hasClients) return;
    final source = _sourceScroll.position;
    if (source.maxScrollExtent <= 0) return;
    final fraction = source.pixels / source.maxScrollExtent;
    final target = _rendered.position;
    target.jumpTo(fraction * target.maxScrollExtent);
  }

  void _edit(String text) =>
      _session.edit(text, 'Edit ${widget.tab.name}', group: 'typing');

  void _setMode(WebworkViewMode mode) {
    WebworkAppState.of(context).workspace.setViewMode(widget.tab, mode);
  }

  void _jump(List<WebworkMarkdownHeading> outline, int index) {
    final mode = widget.tab.viewMode;
    if (mode != WebworkViewMode.rendered) {
      _source.currentState?.jumpToLine(outline[index].line);
    }
    if (mode != WebworkViewMode.source) {
      final wysiwyg = _wysiwyg.currentState;
      if (wysiwyg != null) {
        wysiwyg.jumpToHeading(index);
      } else if (index < _headingKeys.length) {
        final ctx = _headingKeys[index].currentContext;
        if (ctx != null) {
          unawaited(Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 200)));
        }
      }
    }
  }

  /// D36 §8.1: an anchor scrolls, a relative file opens in a tab, a folder
  /// is revealed in the tree, a web address opens outside.
  Future<void> _followLink(String href) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    void say(String text) =>
        webworkShowNotice(messenger, kind: 'markdown-link', message: text);
    final uri = Uri.tryParse(href);
    if (uri == null || href.isEmpty) return;
    if (uri.hasScheme && uri.scheme != 'file') {
      if (!await webworkOpenExternal(href)) say('Could not open $href.');
      return;
    }
    final path = Uri.decodeFull(uri.path);
    final fragment = uri.hasFragment ? uri.fragment : null;
    if (path.isEmpty) {
      if (fragment == null) return;
      final outline = webworkMarkdownOutline(_session.text);
      final index = outline.indexWhere(
          (h) => h.slug == fragment.toLowerCase());
      if (index == -1) {
        say('No heading "#$fragment" in this file.');
      } else {
        _jump(outline, index);
      }
      return;
    }
    final target = p.posix.normalize(p.posix.join(
      p.posix.dirname(widget.tab.path),
      path,
    ));
    if (target.startsWith('..') || p.posix.isAbsolute(target)) {
      say('$path is outside ${widget.tab.root}.');
      return;
    }
    final tree = widget.host.treeFor(widget.tab.root);
    final entry = await tree.stat(tree.uriOf(target == '.' ? '' : target));
    if (!mounted) return;
    if (entry == null) {
      say('Not found: $target');
      return;
    }
    if (entry.isDirectory &&
        webworkFileKindOf(entry.name, isDirectory: true) == null) {
      final app = WebworkAppState.of(context);
      widget.host.browser.revealFolder(target);
      app.workspace.setActivityArea(WebworkActivityArea.workspace);
      return;
    }
    if (fragment != null) {
      widget.host.openTodo(widget.tab.root, target, fragment);
    } else {
      WebworkAppState.of(context)
          .workspace
          .openFile(root: widget.tab.root, path: target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final text = session.text;
    final readOnly = session.readOnlyReason != null;
    final mode = widget.tab.viewMode;
    final outline = webworkMarkdownOutline(text);
    // The round trip re-encodes the whole file; only the rendered view needs
    // its answer, so the source view does not pay for it per keystroke.
    final gate = mode == WebworkViewMode.rendered ? _gateFor(text) : null;
    final directory = p.dirname(widget.host.absolutePath(widget.tab));
    Widget reader() => WebworkMarkdownRendered(
          markdown: text,
          directory: directory,
          onLink: (href) => unawaited(_followLink(href)),
          controller: _rendered,
          headingKeys: _headingKeys,
        );
    Widget source() => WebworkTextSource(
          key: _source,
          highlighter: webworkMarkdownHighlight,
          text: text,
          readOnly: readOnly,
          onChanged: _edit,
          onUndo: () => unawaited(widget.host.undo(context, widget.tab)),
          onRedo: () => unawaited(widget.host.redo(context, widget.tab)),
          verticalController: _sourceScroll,
        );
    final Widget body = switch (mode) {
      WebworkViewMode.source => source(),
      WebworkViewMode.split => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: source()),
            const VerticalDivider(width: 1),
            Expanded(child: reader()),
          ],
        ),
      WebworkViewMode.rendered => !readOnly && gate!.identical
          ? WebworkMarkdownWysiwyg(
              key: _wysiwyg,
              markdown: text,
              onChanged: (next) => _session.edit(
                  next, 'Edit ${widget.tab.name}',
                  group: 'wysiwyg'),
              // Cmd/Ctrl-click follows a link as the reader's click does.
              onOpenLink: (href) => unawaited(_followLink(href)),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!readOnly) _readOnlyBanner(context, gate!),
                Expanded(child: reader()),
              ],
            ),
    };
    return Column(
      key: const Key('webwork-markdown-editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _toolbar(context, mode, outline, readOnly),
        const Divider(height: 1),
        Expanded(child: body),
      ],
    );
  }

  Widget _readOnlyBanner(BuildContext context, WebworkMarkdownRoundTrip gate) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const Key('webwork-markdown-readonly'),
      color: scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            Icon(Icons.lock_outline, size: 16, color: scheme.outline),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Read-only here: editing in this view would rewrite '
                '${gate.construct} on line ${gate.line}.',
                key: const Key('webwork-markdown-readonly-reason'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            TextButton.icon(
              key: const Key('webwork-markdown-edit-source'),
              onPressed: () => _setMode(WebworkViewMode.source),
              icon: const Icon(Icons.code, size: 16),
              label: const Text('Edit source'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(
    BuildContext context,
    WebworkViewMode mode,
    List<WebworkMarkdownHeading> outline,
    bool readOnly,
  ) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Row(
          children: [
            SegmentedButton<WebworkViewMode>(
              key: const Key('webwork-markdown-mode'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: WebworkViewMode.rendered,
                  label: Text('Rendered'),
                ),
                ButtonSegment(
                  value: WebworkViewMode.source,
                  label: Text('Source'),
                ),
                ButtonSegment(
                  value: WebworkViewMode.split,
                  label: Text('Split'),
                ),
              ],
              selected: {mode},
              onSelectionChanged: (v) => _setMode(v.first),
            ),
            const SizedBox(width: 8),
            PopupMenuButton<int>(
              key: const Key('webwork-markdown-outline'),
              enabled: outline.isNotEmpty,
              tooltip: 'Outline',
              onSelected: (i) => _jump(outline, i),
              itemBuilder: (context) => [
                for (var i = 0; i < outline.length; i++)
                  PopupMenuItem(
                    key: Key('webwork-markdown-outline-$i'),
                    value: i,
                    child: Padding(
                      padding: EdgeInsets.only(
                          left: 12.0 * (outline[i].level - 1)),
                      child: Text(outline[i].text,
                          overflow: TextOverflow.ellipsis),
                    ),
                  ),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.toc, size: 18),
                    SizedBox(width: 4),
                    Text('Outline'),
                  ],
                ),
              ),
            ),
            if (mode != WebworkViewMode.rendered)
              IconButton(
                key: const Key('webwork-markdown-find'),
                tooltip: 'Find in file',
                onPressed: () => _source.currentState?.openSearch(),
                icon: const Icon(Icons.search, size: 18),
              ),
            const Spacer(),
            if (readOnly)
              Text(WebworkFileSessionScope.of(context).readOnlyReason!,
                  style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      );
}
