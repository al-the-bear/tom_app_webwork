import 'serialized_block.dart';

/// Renders the D5 §7 IR into the **HTML flavor** — §8's canonical rendering,
/// and therefore what the PDF and printer paths lay out.
///
/// The second of exactly two emitters. It never inspects a section type; it
/// only knows the IR, which is why "print output silently diverging from
/// copy-paste output" has nowhere to happen: both flavors read the same
/// blocks, produced once, by the type.
class WebworkHtmlEmitter {
  const WebworkHtmlEmitter();

  /// The HTML fragment [blocks] render to.
  String emit(List<WebworkSerializedBlock> blocks) {
    final buffer = StringBuffer();
    _emitAll(blocks, buffer);
    return buffer.toString();
  }

  void _emitAll(List<WebworkSerializedBlock> blocks, StringBuffer out) {
    // List items are grouped so a run of them becomes one <ul>/<ol> rather
    // than a list per item.
    var index = 0;
    while (index < blocks.length) {
      final block = blocks[index];
      if (block is WebworkListItemBlock) {
        final run = <WebworkListItemBlock>[];
        while (index < blocks.length && blocks[index] is WebworkListItemBlock) {
          run.add(blocks[index] as WebworkListItemBlock);
          index++;
        }
        _emitList(run, out);
        continue;
      }
      _emitBlock(block, out);
      index++;
    }
  }

  void _emitList(List<WebworkListItemBlock> items, StringBuffer out) {
    final tag = items.first.ordered ? 'ol' : 'ul';
    out.writeln('<$tag>');
    for (final item in items) {
      final box = item.checked == null
          ? ''
          : '<input type="checkbox" disabled'
              '${item.checked! ? ' checked' : ''}> ';
      final indent =
          item.indent == 0 ? '' : ' style="margin-left:${item.indent * 2}em"';
      out.writeln('<li$indent>$box${escape(item.text)}</li>');
    }
    out.writeln('</$tag>');
  }

  void _emitBlock(WebworkSerializedBlock block, StringBuffer out) {
    switch (block) {
      case WebworkHeadingBlock(:final level, :final text):
        if (level <= 6) {
          out.writeln('<h$level>${escape(text)}</h$level>');
        } else {
          out.writeln('<p><strong>${escape(text)}</strong></p>');
        }
      case WebworkParagraphBlock(
          :final text,
          :final indent,
          :final strong,
          :final quote
        ):
        final body = strong
            ? '<strong>${escape(text)}</strong>'
            : escape(text).replaceAll('\n', '<br>');
        final style =
            indent == 0 ? '' : ' style="margin-left:${indent * 2}em"';
        out.writeln(quote
            ? '<blockquote$style><p>$body</p></blockquote>'
            : '<p$style>$body</p>');
      case WebworkListItemBlock():
        _emitList([block], out);
      case WebworkCodeBlock(:final language, :final source):
        // §7: rendered as code, never as executable.
        out.writeln('<pre><code class="language-${escape(language)}">'
            '${escape(source)}</code></pre>');
      case WebworkTableBlock(:final rows, :final hasHeader):
        _emitTable(rows, hasHeader, out);
      case WebworkDividerBlock():
        out.writeln('<hr>');
      case WebworkImageBlock(:final url, :final assetId, :final alt):
        out.writeln('<img src="${escape(url ?? assetId ?? '')}" '
            'alt="${escape(alt)}">');
      case WebworkEmbedBlock(:final ref, :final sectionId, :final blocks):
        // The reference survives into the output, so a backend that rewrites
        // refs into links (D29) does not have to re-walk the model (S10).
        out.writeln('<section class="webwork-embed" '
            'data-ref="${escape(ref.encode())}" '
            'data-section="${escape(sectionId)}">');
        _emitAll(blocks, out);
        out.writeln('</section>');
      case WebworkMarkerBlock(:final kind, :final text, :final ref):
        out.writeln('<p class="webwork-marker webwork-${kind.name}"'
            '${ref == null ? '' : ' data-ref="${escape(ref.encode())}"'}>'
            '${escape(text)}</p>');
      case WebworkPageBreakBlock():
        out.writeln('<div class="webwork-page-break"></div>');
    }
  }

  void _emitTable(List<List<String>> rows, bool hasHeader, StringBuffer out) {
    if (rows.isEmpty) return;
    out.writeln('<table>');
    if (hasHeader) {
      out.writeln('<thead><tr>'
          '${rows.first.map((c) => '<th>${escape(c)}</th>').join()}'
          '</tr></thead>');
    }
    out.writeln('<tbody>');
    for (final row in hasHeader ? rows.skip(1) : rows) {
      out.writeln('<tr>${row.map((c) => '<td>${escape(c)}</td>').join()}</tr>');
    }
    out.writeln('</tbody>');
    out.writeln('</table>');
  }

  /// Escapes the five XML entities. Public because the D23/D29 backends build
  /// on this emitter's output and need the same escaping for their own chrome.
  static String escape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
