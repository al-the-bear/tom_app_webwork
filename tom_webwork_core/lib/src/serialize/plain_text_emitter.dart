import 'serialized_block.dart';

/// Renders the D5 §7 IR into the **plain-text flavor**: "Markdown-style
/// structure (`#` headings, `- [ ]` todos, `|` tables)".
///
/// One of exactly two emitters. Everything that is *syntax* lives here;
/// everything that is *content* came from a content type's projection. That is
/// the whole reason a todo line can be `- [x] Ship it (high, due 2026-08-03)`
/// here and a `<li>` with a checked box in HTML without either flavor knowing
/// what a todo is.
///
/// Blocks are emitted one after another with **no inserted blank lines**: a
/// caller that wants paragraph spacing adds it, and a caller comparing a
/// type's projection against the visitor's output gets the same lines either
/// way.
class WebworkPlainTextEmitter {
  const WebworkPlainTextEmitter();

  /// The lines [blocks] render to, in order.
  List<String> emit(List<WebworkSerializedBlock> blocks) {
    final lines = <String>[];
    for (final block in blocks) {
      lines.addAll(_emitBlock(block));
    }
    return lines;
  }

  /// [emit] joined with newlines.
  String emitText(List<WebworkSerializedBlock> blocks) =>
      emit(blocks).join('\n');

  List<String> _emitBlock(WebworkSerializedBlock block) => switch (block) {
    WebworkHeadingBlock(:final level, :final runs) => [
      // §6 clamps at 6; deeper levels render as bold paragraphs, which is
      // the closest Markdown has to "a heading that is not a heading".
      if (level <= 6) '${'#' * level} ${spans(runs)}' else '**${spans(runs)}**',
    ],
    WebworkParagraphBlock(
      :final indent,
      :final strong,
      :final quote,
      :final runs,
    ) =>
      [
        for (final line in _lines(spans(runs)))
          '${_indent(indent)}${quote ? '> ' : ''}'
              '${strong ? '**$line**' : line}',
      ],
    WebworkListItemBlock(
      :final indent,
      :final ordered,
      :final checked,
      :final runs,
    ) =>
      [
        '${_indent(indent)}${ordered ? '1.' : '-'} '
            '${checked == null ? '' : (checked ? '[x] ' : '[ ] ')}'
            '${spans(runs)}',
      ],
    WebworkCodeBlock(:final language, :final source) => [
      '```$language',
      ..._lines(source),
      '```',
    ],
    WebworkTableBlock(:final rows, :final hasHeader) => _table(rows, hasHeader),
    WebworkDividerBlock() => ['---'],
    WebworkImageBlock(:final url, :final assetId, :final alt) => [
      '![$alt](${url ?? assetId ?? ''})',
    ],
    WebworkEmbedBlock(:final blocks) => emit(blocks),
    WebworkMarkerBlock(:final text) => [text],
    // A page break is a print concern with no plain-text spelling. The
    // block stays in the IR for the backends that do honor it.
    WebworkPageBreakBlock() => const [],
  };

  List<String> _table(List<List<String>> rows, bool hasHeader) {
    if (rows.isEmpty) return const [];
    final width = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    String row(List<String> cells) =>
        '| ${[for (var i = 0; i < width; i++) i < cells.length ? cells[i] : ''].join(' | ')} |';
    return [
      row(rows.first),
      if (hasHeader) '| ${List.filled(width, '---').join(' | ')} |',
      for (final r in rows.skip(1)) row(r),
    ];
  }

  /// Renders [runs] as Markdown.
  ///
  /// The same nesting order the HTML flavor uses — link, bold, italic,
  /// strikethrough, code — so the two cannot disagree about which mark wraps
  /// which. **Underline and colors are dropped**, not approximated: Markdown
  /// has no spelling for either, and emitting `<u>` would be HTML leaking into
  /// the flavor whose whole job is not to be HTML. The text survives; only the
  /// mark a reader could not have seen in Markdown anyway does not.
  static String spans(List<WebworkInlineSpan> runs) {
    final out = StringBuffer();
    for (final run in runs) {
      // A code span's content is literal, so no other mark may go inside it.
      var inner = run.code ? _codeSpan(run.text) : run.text;
      if (!run.code) {
        if (run.strikethrough) inner = '~~$inner~~';
        if (run.italic) inner = '*$inner*';
        if (run.bold) inner = '**$inner**';
      }
      final href = run.href;
      if (href != null) inner = '[$inner]($href)';
      out.write(inner);
    }
    return out.toString();
  }

  /// A CommonMark code span around [text].
  ///
  /// The fence is one backtick longer than the longest run of backticks inside,
  /// and the content is padded when it begins or ends with one — both are
  /// CommonMark's own rules, and without them a code span containing a backtick
  /// produces Markdown that does not parse as the author meant. "The plain-text
  /// flavor remains valid Markdown" is a property, not an aspiration.
  static String _codeSpan(String text) {
    var longest = 0;
    var current = 0;
    for (final unit in text.codeUnits) {
      current = unit == 0x60 ? current + 1 : 0;
      if (current > longest) longest = current;
    }
    final fence = '`' * (longest + 1);
    final pad = text.startsWith('`') || text.endsWith('`') ? ' ' : '';
    return '$fence$pad$text$pad$fence';
  }

  static String _indent(int depth) => '  ' * depth;

  static List<String> _lines(String text) => text.split('\n');
}
