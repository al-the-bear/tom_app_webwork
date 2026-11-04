/// A Markdown file in a tab — rendered, source, or both side by side, with an
/// outline of its headings in all three.
///
/// Source is the editing surface. Editing in the rendered view is offered
/// only when the host offers rich editing and its check says the file comes
/// back byte for byte; otherwise the rendered view is a reader that says
/// which construct would change and offers the source. Every edit goes
/// through the file's session, as one grouped entry per burst of typing, so a
/// save writes only the bytes that changed.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:tom_file_session/tom_file_session.dart';

import '../file_editor/file_editor_host.dart';
import '../file_editor/session_listenable.dart';
import '../file_editor/text_source.dart';
import 'markdown_highlight.dart';
import 'markdown_outline.dart';
import 'markdown_render.dart';

/// A Markdown file's editor.
class TomMarkdownFileEditor extends StatefulWidget {
  const TomMarkdownFileEditor({super.key, required this.host});

  final TomMarkdownEditorHost host;

  @override
  State<TomMarkdownFileEditor> createState() => _MarkdownEditorState();
}

class _MarkdownEditorState extends State<TomMarkdownFileEditor> {
  final GlobalKey<TomTextSourceState> _source = GlobalKey();
  final TomMarkdownRichController _rich = TomMarkdownRichController();
  final ScrollController _rendered = ScrollController();
  final ScrollController _sourceScroll = ScrollController();
  final List<GlobalKey> _headingKeys = [];

  String? _gateText;
  TomMarkdownRoundTripVerdict? _gate;

  @override
  void initState() {
    super.initState();
    _sourceScroll.addListener(_follow);
    final anchor = widget.host.takeAnchor();
    if (anchor != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => unawaited(_followLink('#$anchor')));
    }
  }

  @override
  void dispose() {
    _sourceScroll.removeListener(_follow);
    _sourceScroll.dispose();
    _rendered.dispose();
    super.dispose();
  }

  ForgeFileSession get _session => widget.host.session;

  TomMarkdownRoundTripVerdict? _gateFor(String text) {
    final rich = widget.host.richEditing;
    if (rich == null) return null;
    if (_gateText != text) {
      _gateText = text;
      _gate = rich.check(text);
    }
    return _gate;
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
      _session.edit(text, 'Edit ${widget.host.name}', group: 'typing');

  void _jump(List<TomMarkdownHeading> outline, int index) {
    final mode = widget.host.viewMode;
    if (mode != TomMarkdownViewMode.rendered) {
      _source.currentState?.jumpToLine(outline[index].line);
    }
    if (mode != TomMarkdownViewMode.source) {
      final jump = _rich.jumpToHeading;
      if (jump != null) {
        jump(index);
      } else if (index < _headingKeys.length) {
        final ctx = _headingKeys[index].currentContext;
        if (ctx != null) {
          unawaited(Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 200)));
        }
      }
    }
  }

  /// An anchor scrolls to its heading; every other link is the host's.
  Future<void> _followLink(String href) async {
    void say(String text) =>
        widget.host.notice(context, text, kind: 'markdown-link');
    final uri = Uri.tryParse(href);
    if (uri == null || href.isEmpty) return;
    final local = !uri.hasScheme || uri.scheme == 'file';
    if (local && uri.path.isEmpty) {
      if (!uri.hasFragment) return;
      final fragment = uri.fragment;
      final outline = tomMarkdownOutline(_session.text);
      final index =
          outline.indexWhere((h) => h.slug == fragment.toLowerCase());
      if (index == -1) {
        say('No heading "#$fragment" in this file.');
      } else {
        _jump(outline, index);
      }
      return;
    }
    final problem = await widget.host.openLink(href);
    if (problem != null && mounted) say(problem);
  }

  /// Reads an image the file names, through its own file system.
  Future<Uint8List?> _image(String src) async {
    final fs = _session.fileSystem;
    final Uri uri;
    if (p.posix.isAbsolute(src)) {
      uri = Uri.file(src);
    } else {
      final path = p.posix.normalize(
          p.posix.join(p.posix.dirname(_session.path), src));
      if (path.startsWith('..')) return null;
      uri = fs.uriOf(path);
    }
    if (await fs.stat(uri) == null) return null;
    return (await fs.read(uri)).bytes;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: TomFileSessionListenable(_session),
        builder: (context, _) => _build(context),
      );

  Widget _build(BuildContext context) {
    final session = _session;
    final text = session.text;
    final readOnly = session.readOnlyReason != null;
    final mode = widget.host.viewMode;
    final outline = tomMarkdownOutline(text);
    // The check re-encodes the whole file; only the rendered view needs its
    // answer, so the source view does not pay for it per keystroke.
    final gate = mode == TomMarkdownViewMode.rendered ? _gateFor(text) : null;
    final rich = widget.host.richEditing;
    Widget reader() => TomMarkdownRendered(
          markdown: text,
          images: _image,
          onLink: (href) => unawaited(_followLink(href)),
          controller: _rendered,
          headingKeys: _headingKeys,
        );
    Widget source() => TomTextSource(
          key: _source,
          highlighter: tomMarkdownHighlight,
          text: text,
          readOnly: readOnly,
          onChanged: _edit,
          onUndo: () => unawaited(widget.host.undo(context)),
          onRedo: () => unawaited(widget.host.redo(context)),
          onSelectionMoved: widget.host.session.endGesture,
          verticalController: _sourceScroll,
        );
    if (mode != TomMarkdownViewMode.rendered || rich == null) {
      _rich.jumpToHeading = null;
    }
    final Widget body = switch (mode) {
      TomMarkdownViewMode.source => source(),
      TomMarkdownViewMode.split => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: source()),
            const VerticalDivider(width: 1),
            Expanded(child: reader()),
          ],
        ),
      TomMarkdownViewMode.rendered => !readOnly &&
              rich != null &&
              gate != null &&
              gate.identical
          ? rich.build(
              markdown: text,
              onChanged: (next) => _session.edit(
                  next, 'Edit ${widget.host.name}',
                  group: 'wysiwyg'),
              // Cmd/Ctrl-click follows a link as the reader's click does.
              onOpenLink: (href) => unawaited(_followLink(href)),
              // The file's history is the only one.
              onUndo: () => unawaited(widget.host.undo(context)),
              onRedo: () => unawaited(widget.host.redo(context)),
              controller: _rich,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!readOnly && gate != null) _readOnlyBanner(context, gate),
                Expanded(child: reader()),
              ],
            ),
    };
    return Column(
      key: const Key('tom-markdown-editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _toolbar(context, mode, outline, session.readOnlyReason),
        const Divider(height: 1),
        Expanded(child: body),
      ],
    );
  }

  Widget _readOnlyBanner(
    BuildContext context,
    TomMarkdownRoundTripVerdict gate,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const Key('tom-markdown-readonly'),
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
                key: const Key('tom-markdown-readonly-reason'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            TextButton.icon(
              key: const Key('tom-markdown-edit-source'),
              onPressed: () =>
                  widget.host.setViewMode(TomMarkdownViewMode.source),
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
    TomMarkdownViewMode mode,
    List<TomMarkdownHeading> outline,
    String? readOnlyReason,
  ) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Row(
          children: [
            SegmentedButton<TomMarkdownViewMode>(
              key: const Key('tom-markdown-mode'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: TomMarkdownViewMode.rendered,
                  label: Text('Rendered'),
                ),
                ButtonSegment(
                  value: TomMarkdownViewMode.source,
                  label: Text('Source'),
                ),
                ButtonSegment(
                  value: TomMarkdownViewMode.split,
                  label: Text('Split'),
                ),
              ],
              selected: {mode},
              onSelectionChanged: (v) => widget.host.setViewMode(v.first),
            ),
            const SizedBox(width: 8),
            PopupMenuButton<int>(
              key: const Key('tom-markdown-outline'),
              enabled: outline.isNotEmpty,
              tooltip: 'Outline',
              onSelected: (i) => _jump(outline, i),
              itemBuilder: (context) => [
                for (var i = 0; i < outline.length; i++)
                  PopupMenuItem(
                    key: Key('tom-markdown-outline-$i'),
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
            if (mode != TomMarkdownViewMode.rendered)
              IconButton(
                key: const Key('tom-markdown-find'),
                tooltip: 'Find in file',
                onPressed: () => _source.currentState?.openSearch(),
                icon: const Icon(Icons.search, size: 18),
              ),
            const Spacer(),
            if (readOnlyReason != null)
              Text(readOnlyReason,
                  style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      );
}
