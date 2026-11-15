/// D36 §8: a Markdown file in a tab, in two views over one history.
///
/// **Rich text** (the default): Webwork's rich editor over the D6 block
/// model, for a file that comes back from it byte for byte; any other file is
/// read there, rendered, with the construct the rich editor would rewrite
/// named and the Markdown editor offered. **Markdown editor**: Forge's
/// (`tom_md_editor`) — outline, rendered preview, the raw text and reviews.
/// Both edit the file through one [MdEditorController], which keeps its
/// history; the file's session holds the text and saves it.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:tom_md_editor/tom_md_editor.dart';
import 'package:tom_file_editors/tom_file_editors.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'editor_file.dart';
import 'file_tab_host.dart';

/// The Markdown file of [tab], over [file].
class WebworkMarkdownFileView extends StatefulWidget {
  const WebworkMarkdownFileView({
    super.key,
    required this.host,
    required this.file,
  });

  /// The tab's host: its view mode, links, notices.
  final WebworkFileTabHost host;

  final WebworkEditorFile<MdEditorController> file;

  @override
  State<WebworkMarkdownFileView> createState() => _MarkdownFileViewState();
}

class _MarkdownFileViewState extends State<WebworkMarkdownFileView> {
  final GlobalKey<WebworkMarkdownWysiwygState> _rich = GlobalKey();
  final List<GlobalKey> _headingKeys = [];
  final ScrollController _reader = ScrollController();

  String? _checked;
  WebworkMarkdownRoundTrip? _trip;

  WebworkFileTab get _tab => widget.host.tab;

  /// The Markdown editor for `source` and `split`; the rich view otherwise.
  bool get _inEditor => _tab.viewMode != WebworkViewMode.rendered;

  @override
  void initState() {
    super.initState();
    final anchor = widget.host.takeAnchor();
    if (anchor != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => unawaited(_follow('#$anchor')));
    }
  }

  @override
  void dispose() {
    _reader.dispose();
    super.dispose();
  }

  WebworkMarkdownRoundTrip _tripFor(String text) {
    if (_checked != text) {
      _checked = text;
      _trip = webworkMarkdownRoundTrip(text);
    }
    return _trip!;
  }

  void _setView(WebworkViewMode mode) =>
      WebworkAppState.of(context).workspace.setViewMode(_tab, mode);

  void _say(String text) =>
      widget.host.notice(context, text, kind: 'markdown-link');

  /// An anchor scrolls the rich view to its heading; any other link is the
  /// host's (D36 §8.1).
  Future<void> _follow(String href) async {
    final uri = Uri.tryParse(href);
    if (uri == null || href.isEmpty) return;
    final local = !uri.hasScheme || uri.scheme == 'file';
    if (local && uri.path.isEmpty) {
      if (!uri.hasFragment) return;
      final outline = tomMarkdownOutline(widget.file.text);
      final index = outline
          .indexWhere((h) => h.slug == uri.fragment.toLowerCase());
      if (index == -1) {
        _say('No heading "#${uri.fragment}" in this file.');
        return;
      }
      final rich = _rich.currentState;
      if (rich != null) {
        rich.jumpToHeading(index);
      } else if (index < _headingKeys.length) {
        final target = _headingKeys[index].currentContext;
        if (target != null) {
          unawaited(Scrollable.ensureVisible(target,
              duration: const Duration(milliseconds: 200)));
        }
      }
      return;
    }
    final problem = await widget.host.openLink(href);
    if (problem != null && mounted) _say(problem);
  }

  /// Reads an image the file names, through the file's own file system.
  Future<Uint8List?> _image(String src) async {
    final session = widget.file.session;
    final fs = session.fileSystem;
    final Uri uri;
    if (p.posix.isAbsolute(src)) {
      uri = Uri.file(src);
    } else {
      final path = p.posix
          .normalize(p.posix.join(p.posix.dirname(session.path), src));
      if (path.startsWith('..')) return null;
      uri = fs.uriOf(path);
    }
    if (await fs.stat(uri) == null) return null;
    return (await fs.read(uri)).bytes;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.file.controller,
        builder: (context, _) => Column(
          key: const Key('webwork-markdown-file'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _toolbar(context),
            const Divider(height: 1),
            Expanded(child: _inEditor ? _editor(context) : _richView(context)),
          ],
        ),
      );

  Widget _toolbar(BuildContext context) {
    final readOnly = widget.file.session.readOnlyReason;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Row(
        children: [
          SegmentedButton<bool>(
            key: const Key('webwork-markdown-view'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Rich text')),
              ButtonSegment(value: true, label: Text('Markdown editor')),
            ],
            selected: {_inEditor},
            onSelectionChanged: (v) => _setView(
                v.first ? WebworkViewMode.source : WebworkViewMode.rendered),
          ),
          const Spacer(),
          if (readOnly != null)
            Flexible(
              child: Text(readOnly,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall),
            ),
        ],
      ),
    );
  }

  Widget _editor(BuildContext context) => KeyedSubtree(
        key: const Key('webwork-markdown-editor'),
        child: MdEditor(
          controller: widget.file.controller,
          theme: MdEditorTheme.fromThemeData(Theme.of(context)),
          readOnly: widget.file.session.readOnlyReason != null,
          onLinkTap: (href) => unawaited(_follow(href)),
        ),
      );

  Widget _richView(BuildContext context) {
    final text = widget.file.text;
    final readOnly = widget.file.session.readOnlyReason != null;
    final trip = readOnly ? null : _tripFor(text);
    if (trip != null && trip.identical) {
      return WebworkMarkdownWysiwyg(
        key: _rich,
        markdown: text,
        onChanged: widget.file.controller.applyEdit,
        onOpenLink: (href) => unawaited(_follow(href)),
        // The controller's history is the file's only one.
        onUndo: widget.file.undo,
        onRedo: widget.file.redo,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (trip != null) _rewriteBanner(context, trip),
        Expanded(
          child: TomMarkdownRendered(
            key: const Key('webwork-markdown-reader'),
            markdown: text,
            images: _image,
            onLink: (href) => unawaited(_follow(href)),
            controller: _reader,
            headingKeys: _headingKeys,
          ),
        ),
      ],
    );
  }

  Widget _rewriteBanner(BuildContext context, WebworkMarkdownRoundTrip trip) {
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
                'Read here: rich editing would rewrite '
                '${trip.construct ?? 'the file'} on line ${trip.line ?? 1}.',
                key: const Key('webwork-markdown-readonly-reason'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            TextButton.icon(
              key: const Key('webwork-markdown-open-editor'),
              onPressed: () => _setView(WebworkViewMode.source),
              icon: const Icon(Icons.edit_note, size: 16),
              label: const Text('Markdown editor'),
            ),
          ],
        ),
      ),
    );
  }
}
