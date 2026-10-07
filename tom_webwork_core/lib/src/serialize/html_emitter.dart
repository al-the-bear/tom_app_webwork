import 'package:meta/meta.dart';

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
      final indent = item.indent == 0
          ? ''
          : ' style="margin-left:${item.indent * 2}em"';
      out.writeln('<li$indent>$box${spans(item.runs)}</li>');
    }
    out.writeln('</$tag>');
  }

  void _emitBlock(WebworkSerializedBlock block, StringBuffer out) {
    switch (block) {
      case WebworkHeadingBlock(:final level, :final runs):
        final inline = spans(runs);
        if (level <= 6) {
          out.writeln('<h$level>$inline</h$level>');
        } else {
          out.writeln('<p><strong>$inline</strong></p>');
        }
      case WebworkParagraphBlock(
        :final indent,
        :final strong,
        :final quote,
        :final runs,
      ):
        final inline = spans(runs).replaceAll('\n', '<br>');
        final body = strong ? '<strong>$inline</strong>' : inline;
        final style = indent == 0 ? '' : ' style="margin-left:${indent * 2}em"';
        out.writeln(
          quote
              ? '<blockquote$style><p>$body</p></blockquote>'
              : '<p$style>$body</p>',
        );
      case WebworkListItemBlock():
        _emitList([block], out);
      case WebworkCodeBlock(:final language, :final source):
        // §7: rendered as code, never as executable.
        out.writeln(
          '<pre><code class="language-${escape(language)}">'
          '${escape(source)}</code></pre>',
        );
      case WebworkTableBlock():
        _emitTable(block, out);
      case WebworkDividerBlock():
        out.writeln('<hr>');
      case WebworkImageBlock(:final url, :final assetId, :final kind, :final alt):
        // A reference, never a fetch. §8 makes this document self-contained,
        // and D21 forbids downloading an external image: an `<img src>` would
        // do the first wrong for an asset (the id is not an address) and the
        // second for a URL, the moment the print view loaded. Drawing the
        // bytes is D21 §7's exporter work; until then the reader sees what is
        // there and what it is called.
        out.writeln(
          '<figure class="webwork-image" data-kind="${kind.name}"'
          '${assetId == null ? '' : ' data-asset="${escape(assetId)}"'}'
          '${url == null ? '' : ' data-url="${escape(url)}"'}>'
          '<figcaption>${escape(alt.isEmpty ? '[image]' : '[image: $alt]')}'
          '</figcaption></figure>',
        );
      case WebworkEmbedBlock(:final ref, :final sectionId, :final blocks):
        // The reference survives into the output, so a backend that rewrites
        // refs into links (D29) does not have to re-walk the model (S10).
        out.writeln(
          '<section class="webwork-embed" '
          'data-ref="${escape(ref.encode())}" '
          'data-section="${escape(sectionId)}">',
        );
        _emitAll(blocks, out);
        out.writeln('</section>');
      case WebworkMarkerBlock(:final kind, :final text, :final ref):
        out.writeln(
          '<p class="webwork-marker webwork-${kind.name}"'
          '${ref == null ? '' : ' data-ref="${escape(ref.encode())}"'}>'
          '${escape(text)}</p>',
        );
      case WebworkPageBreakBlock():
        out.writeln('<div class="webwork-page-break"></div>');
      case WebworkWebEmbedBlock(:final mode, :final html, :final caption):
        // D29 §9.4: the fragment verbatim — it is the sanitizer's own output,
        // the only kind of fragment the block can hold — framed with its
        // caption. A non-HTML target never gets here: the visitor handed it
        // the degrade form instead.
        out.writeln(
          '<figure class="webwork-web-embed" data-mode="${mode.wire}">'
          '$html'
          '${caption.isEmpty ? '' : '<figcaption>${escape(caption)}</figcaption>'}'
          '</figure>',
        );
    }
  }

  void _emitTable(WebworkTableBlock table, StringBuffer out) {
    final rows = table.rows;
    if (rows.isEmpty) return;
    // A cell goes through the span renderer every other block uses, so the
    // nesting order is one order. A line break inside a cell is a `<br>`, as
    // it is inside a paragraph.
    String row(int index, String tag) => [
          for (var column = 0; column < rows[index].length; column++)
            '<$tag>'
                '${spans(table.runsAt(index, column)).replaceAll('\n', '<br>')}'
                '</$tag>',
        ].join();
    out.writeln('<table>');
    if (table.hasHeader) {
      out.writeln('<thead><tr>${row(0, 'th')}</tr></thead>');
    }
    out.writeln('<tbody>');
    for (var index = table.hasHeader ? 1 : 0; index < rows.length; index++) {
      out.writeln('<tr>${row(index, 'td')}</tr>');
    }
    out.writeln('</tbody>');
    out.writeln('</table>');
  }

  /// Renders [runs] as inline HTML.
  ///
  /// One nesting order, shared with the plain-text flavor so the two cannot
  /// disagree about which mark wraps which: **link, colors, bold, italic,
  /// underline, strikethrough, code** — link outermost because a link wraps its
  /// styled label, code innermost because its content is literal.
  static String spans(List<WebworkInlineSpan> runs) {
    final out = StringBuffer();
    for (final run in runs) {
      var inner = escape(run.text);
      if (run.code) inner = '<code>$inner</code>';
      if (run.strikethrough) inner = '<s>$inner</s>';
      if (run.underline) inner = '<u>$inner</u>';
      if (run.italic) inner = '<em>$inner</em>';
      if (run.bold) inner = '<strong>$inner</strong>';
      final style = [
        if (run.fontColor != null) 'color:${run.fontColor}',
        if (run.bgColor != null) 'background-color:${run.bgColor}',
      ];
      if (style.isNotEmpty) {
        inner = '<span style="${escape(style.join(';'))}">$inner</span>';
      }
      final href = run.href;
      if (href != null && isSafeHref(href)) {
        inner = '<a href="${escape(href)}">$inner</a>';
      }
      out.write(inner);
    }
    return out.toString();
  }

  /// Whether [href] may be emitted as a link target.
  ///
  /// §8's HTML is self-contained and carries **no script**; a `javascript:`
  /// href is script, so emitting one would make that guarantee false in an
  /// artifact a user mails to someone else. A refused href loses the link and
  /// keeps the text — the reader sees the words, not a live scheme nobody
  /// audited. `data:` is refused on the same grounds.
  @visibleForTesting
  static bool isSafeHref(String href) {
    final trimmed = href.trimLeft().toLowerCase();
    if (trimmed.startsWith('#') || trimmed.startsWith('/')) return true;
    final colon = trimmed.indexOf(':');
    if (colon < 0) return true; // relative
    return const {
      'http',
      'https',
      'mailto',
      'tel',
    }.contains(trimmed.substring(0, colon));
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
