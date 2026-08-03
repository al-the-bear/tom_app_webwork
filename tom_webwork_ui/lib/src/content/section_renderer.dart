/// The §3.7 scope-aware read-only renderer for a section of **any** type.
///
/// It lives beside `WebworkContentViewRegistry` rather than in a content-type
/// package because of what it does, not where it was first needed: it switches
/// on [WebworkSection.type] and renders whatever it is handed. A renderer that
/// dispatches over the whole type set cannot belong to one member of that set —
/// and while it did (it started in `tom_webwork_documents`, next to the
/// `webwork-embed` block that first called it), three sibling content packages
/// had to import a content-type package to draw an embed, which the package arc
/// forbids outright ("depend on core, never on each other").
///
/// Both directions of that edge are now correct: the shell owns the section
/// frame (D4 §1.2) and the content packages are plug-ins that may reuse it, so
/// `tom_webwork_calendars`, `_spreadsheets` and `_todos` reach the renderer
/// without linking `appflowy_editor`, and `tom_webwork_ui` still depends on
/// `tom_webwork_core` alone.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'embed_ref.dart';

/// A headline rendered at a scope-rebased level (§3.7).
///
/// [level] is the *rendered* level (1..6) after rebasing to the host context —
/// the stored section is unchanged; only the display level is rebased. Tests
/// assert scope-awareness by querying this widget's [level].
class WebworkHeadline extends StatelessWidget {
  const WebworkHeadline({super.key, required this.level, required this.text});

  /// Rendered headline level, already rebased and clamped to 1..6.
  final int level;
  final String text;

  static const List<double> _fontSizes = [28, 24, 20, 18, 16, 14];

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: _fontSizes[level.clamp(1, 6) - 1],
        fontWeight: FontWeight.bold,
      ),
    );
  }
}

/// Webwork's own renderer for a section displayed *inside* a host context
/// (an embedded `$ref` — §3.7 scope-aware rendering).
///
/// [depth] is the headline level at which this section's own headline
/// renders: a section embedded under a host whose headline is level `d`
/// renders its headline at `d + 1`, and a body heading stored at level `L`
/// renders at `depth + L` (clamped to 6). Indentation composes with the host
/// the same way (one indent step per depth level below the root).
class WebworkSectionView extends StatelessWidget {
  const WebworkSectionView({
    super.key,
    required this.section,
    required this.depth,
    required this.resolver,
  });

  final WebworkSection section;

  /// Rendered headline level of this section (host depth + 1 for embeds).
  final int depth;

  /// Resolves `$ref`s for nested embeds.
  final WebworkSectionResolver resolver;

  static const double _indentStep = 16;

  int _rebase(int storedLevel) => (depth + storedLevel).clamp(1, 6);

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[
      if (section.headline.isNotEmpty)
        WebworkHeadline(level: depth.clamp(1, 6), text: section.headline),
      ...switch (section.type) {
        WebworkSectionType.text => _textBlocks(),
        WebworkSectionType.todo => _todoItems(),
        _ => [Text('[${section.type.name} section ${section.id}]')],
      },
    ];
    return Padding(
      // Scope-aware indentation: one step per level below the root headline.
      padding: EdgeInsets.only(left: (depth - 1).clamp(0, 10) * _indentStep),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  List<Widget> _textBlocks() {
    final blocks = (section.content['blocks'] as List?) ?? const [];
    return [for (final block in blocks) _renderBlock(block as Map)];
  }

  Widget _renderBlock(Map block) {
    final type = block['type'] as String?;
    final data = (block['data'] as Map?) ?? const {};
    switch (type) {
      case 'heading':
        final storedLevel = (data['level'] as int?) ?? 1;
        return WebworkHeadline(
          level: _rebase(storedLevel),
          text: _deltaText(data),
        );
      case 'paragraph':
        return Text(_deltaText(data));
      case 'bulleted_list':
        return Text('• ${_deltaText(data)}');
      case 'todo_list':
        return _todoRow(
          checked: (data['checked'] as bool?) ?? false,
          text: _deltaText(data),
        );
      case webworkEmbedBlockType:
        final refString = data[webworkEmbedRefKey] as String?;
        if (refString == null) {
          return const Text('[webwork-embed without ref]');
        }
        return WebworkEmbedView(
          refString: refString,
          resolver: resolver,
          // The nested section renders one level below this one.
          depth: depth + 1,
        );
      default:
        return Text('[${type ?? 'unknown'} block]');
    }
  }

  /// Renders the C3 body through [WebworkTodoCodec] rather than reading the
  /// raw map, so the checkbox follows the shared done group (`completed` /
  /// `cancelled` — D8 §2.2) instead of a renderer-local guess at a status
  /// string. A malformed body surfaces as a diagnostic instead of taking down
  /// the widget tree: the section store decodes `content` as a generic map and
  /// never runs the todo codec, so the renderer is the first place a bad item
  /// is seen.
  List<Widget> _todoItems() {
    const codec = WebworkTodoCodec();
    final WebworkTodoList list;
    try {
      list = codec.listFromContent(section.content);
    } on FormatException catch (e) {
      return [Text('[invalid todo body in ${section.id}: ${e.message}]')];
    }
    return [
      for (final item in list.items)
        _todoRow(checked: item.isDone, text: item.title),
    ];
  }

  Widget _todoRow({required bool checked, required String text}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          checked ? Icons.check_box : Icons.check_box_outline_blank,
          size: 18,
        ),
        const SizedBox(width: 4),
        // Flexible so narrow host contexts (a spreadsheet cell, a board
        // card) truncate instead of overflowing the row.
        Flexible(
          child: Text(text, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }

  static String _deltaText(Map data) {
    final delta = (data['delta'] as List?) ?? const [];
    return delta
        .cast<Map>()
        .map((op) => op['insert']?.toString() ?? '')
        .join();
  }
}

/// Resolves a `$ref` string and renders the referenced section inline, or an
/// unresolved-reference placeholder.
class WebworkEmbedView extends StatelessWidget {
  const WebworkEmbedView({
    super.key,
    required this.refString,
    required this.resolver,
    required this.depth,
  });

  final String refString;
  final WebworkSectionResolver resolver;

  /// Rendered headline level of the embedded section (host depth + 1).
  final int depth;

  @override
  Widget build(BuildContext context) {
    final section = resolver(WebworkRef.parse(refString));
    if (section == null) {
      return Text('[unresolved reference: $refString]');
    }
    return WebworkSectionView(
      section: section,
      depth: depth,
      resolver: resolver,
    );
  }
}
