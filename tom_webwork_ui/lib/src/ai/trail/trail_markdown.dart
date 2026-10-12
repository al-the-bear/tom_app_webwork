/// D13 §12.5: a model's answer text, rendered as Markdown in the trail view.
///
/// A compact renderer over `package:markdown`'s AST — headings, paragraphs,
/// lists, quotes, code blocks, rules, tables as rows, and the inline marks.
/// It is not the Workspace browser's file renderer: that one resolves links
/// and images against a folder on disk, which a trail has none of, and it
/// reaches `dart:io`, which the shell may not (the browser root links it).
///
/// Text is selectable, so a reader can lift a sentence out of an answer
/// without copying the whole entry.
library;

import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

/// [markdown] rendered as widgets.
class WebworkTrailMarkdown extends StatelessWidget {
  final String markdown;

  const WebworkTrailMarkdown(this.markdown, {super.key});

  @override
  Widget build(BuildContext context) {
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parse(markdown);
    final painter = _Painter(Theme.of(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final node in nodes) ...painter.block(node)],
    );
  }
}

class _Painter {
  final ThemeData theme;
  _Painter(this.theme);

  TextStyle get _body => theme.textTheme.bodyMedium!;

  TextStyle get _mono => _body.copyWith(
        fontFamily: 'monospace',
        fontSize: (_body.fontSize ?? 14) * 0.92,
      );

  Iterable<Widget> block(md.Node node) sync* {
    if (node is md.Text) {
      if (node.text.trim().isNotEmpty) yield _paragraph([node], _body);
      return;
    }
    if (node is! md.Element) return;
    switch (node.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final level = int.parse(node.tag.substring(1));
        final style = switch (level) {
          1 => theme.textTheme.titleLarge,
          2 => theme.textTheme.titleMedium,
          _ => theme.textTheme.titleSmall,
        };
        yield Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: _paragraph(node.children ?? const [], style!),
        );
      case 'p':
        yield Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: _paragraph(node.children ?? const [], _body),
        );
      case 'ul' || 'ol':
        final ordered = node.tag == 'ol';
        final start = int.tryParse(node.attributes['start'] ?? '') ?? 1;
        var index = 0;
        for (final item in node.children ?? const <md.Node>[]) {
          if (item is! md.Element || item.tag != 'li') continue;
          final marker = ordered ? '${start + index}.' : '•';
          index++;
          yield Padding(
            padding: const EdgeInsets.only(left: 4, top: 1, bottom: 1),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 22, child: Text(marker, style: _body)),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _listItem(item),
                )),
              ],
            ),
          );
        }
      case 'blockquote':
        yield Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.only(left: 8),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: theme.colorScheme.outlineVariant, width: 3),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final child in node.children ?? const <md.Node>[])
                ...block(child),
            ],
          ),
        );
      case 'pre':
        yield Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(4),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(
              node.textContent.replaceAll(RegExp(r'\n$'), ''),
              style: _mono,
            ),
          ),
        );
      case 'hr':
        yield const Divider(height: 12);
      case 'table':
        yield _table(node);
      default:
        yield _paragraph(node.children ?? const [], _body);
    }
  }

  /// A list item's children: loose items hold paragraphs, tight ones inline
  /// content directly.
  List<Widget> _listItem(md.Element item) {
    final children = item.children ?? const <md.Node>[];
    final inline = <md.Node>[];
    final out = <Widget>[];
    void flush() {
      if (inline.isEmpty) return;
      out.add(_paragraph(List.of(inline), _body));
      inline.clear();
    }

    for (final child in children) {
      if (child is md.Element &&
          const {'p', 'ul', 'ol', 'pre', 'blockquote', 'table', 'h1', 'h2',
                  'h3', 'h4', 'h5', 'h6', 'hr'}.contains(child.tag)) {
        flush();
        out.addAll(block(child));
      } else {
        inline.add(child);
      }
    }
    flush();
    return out;
  }

  Widget _table(md.Element table) {
    final rows = <md.Element>[];
    void collect(md.Node node) {
      if (node is! md.Element) return;
      if (node.tag == 'tr') {
        rows.add(node);
      } else {
        node.children?.forEach(collect);
      }
    }

    collect(table);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder.all(color: theme.colorScheme.outlineVariant),
        children: [
          for (final row in rows)
            TableRow(children: [
              for (final cell in row.children ?? const <md.Node>[])
                if (cell is md.Element)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: _paragraph(
                      cell.children ?? const [],
                      cell.tag == 'th'
                          ? _body.copyWith(fontWeight: FontWeight.bold)
                          : _body,
                    ),
                  ),
            ]),
        ],
      ),
    );
  }

  Widget _paragraph(List<md.Node> nodes, TextStyle style) =>
      SelectableText.rich(TextSpan(
        style: style,
        children: [for (final node in nodes) _inline(node, style)],
      ));

  InlineSpan _inline(md.Node node, TextStyle style) {
    if (node is md.Text) return TextSpan(text: node.text);
    if (node is! md.Element) return const TextSpan();
    final children = node.children ?? const <md.Node>[];
    TextSpan wrap(TextStyle next) => TextSpan(
          style: next,
          children: [for (final child in children) _inline(child, next)],
        );
    return switch (node.tag) {
      'strong' => wrap(style.copyWith(fontWeight: FontWeight.bold)),
      'em' => wrap(style.copyWith(fontStyle: FontStyle.italic)),
      'del' => wrap(style.copyWith(decoration: TextDecoration.lineThrough)),
      'code' => TextSpan(
          text: node.textContent,
          style: _mono.copyWith(
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
        ),
      'a' => wrap(style.copyWith(
          color: theme.colorScheme.primary,
          decoration: TextDecoration.underline,
        )),
      'br' => const TextSpan(text: '\n'),
      'img' => TextSpan(text: node.attributes['alt'] ?? ''),
      _ => wrap(style),
    };
  }
}
