/// Route 2: the inline text of a block as segments, each knowing the source
/// range it came from — so a selection in the rendered text maps back to the
/// Markdown source (to comment a passage), and a mark is the n-th mark of its
/// block, as the TomSpecs runtime counts them (to decide it).
library;

/// What a segment is.
enum MdInlineKind { text, link, mark }

/// The kinds of inline review marks (SOM section 11.9.3).
enum MdMarkKind { insertion, deletion, substitution, highlight, comment }

/// One inline review mark as written.
class MdInlineMark {
  const MdInlineMark({
    required this.kind,
    required this.index,
    this.oldText = '',
    this.newText = '',
    this.comment,
    this.token,
  });

  final MdMarkKind kind;

  /// Its position among the block's marks (0-based), the runtime's order.
  final int index;

  /// A deletion's or substitution's old text; a highlight's text.
  final String oldText;

  /// An insertion's or substitution's new text.
  final String newText;

  /// A comment's or a commented highlight's comment.
  final String? comment;

  /// The attribution token's inside (`alice 2026-11-19T10:00+01:00`).
  final String? token;

  bool get isChange =>
      kind == MdMarkKind.insertion ||
      kind == MdMarkKind.deletion ||
      kind == MdMarkKind.substitution;
}

/// A run of the rendered text.
class MdInlineSegment {
  const MdInlineSegment({
    required this.kind,
    required this.text,
    required this.sourceStart,
    required this.sourceEnd,
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.href,
    this.mark,
  });

  final MdInlineKind kind;

  /// The text shown (for a [MdInlineKind.text] segment exactly the source
  /// between [sourceStart] and [sourceEnd]).
  final String text;
  final int sourceStart;
  final int sourceEnd;
  final bool bold;
  final bool italic;
  final bool code;
  final String? href;
  final MdInlineMark? mark;
}

const _opens = {
  '{++': MdMarkKind.insertion,
  '{--': MdMarkKind.deletion,
  '{~~': MdMarkKind.substitution,
  '{==': MdMarkKind.highlight,
  '{>>': MdMarkKind.comment,
};
const _closes = {
  MdMarkKind.insertion: '++}',
  MdMarkKind.deletion: '--}',
  MdMarkKind.substitution: '~~}',
  MdMarkKind.highlight: '==}',
  MdMarkKind.comment: '<<}',
};

final _link = RegExp(r'\[([^\]\n]+)\]\(([^)\s]+)\)');

/// The segments of [source] (one block's text, or part of it starting at
/// [offset] in the block).
List<MdInlineSegment> mdInlineSegments(String source, {int offset = 0}) {
  final out = <MdInlineSegment>[];
  var bold = false;
  var italic = false;
  var markIndex = 0;
  final run = StringBuffer();
  var runStart = 0;
  var i = 0;

  void flush(int end) {
    if (run.isNotEmpty) {
      out.add(
        MdInlineSegment(
          kind: MdInlineKind.text,
          text: run.toString(),
          sourceStart: offset + runStart,
          sourceEnd: offset + end,
          bold: bold,
          italic: italic,
        ),
      );
      run.clear();
    }
  }

  (String?, int) token(int at) {
    if (source.startsWith('{@', at)) {
      final close = source.indexOf('}', at);
      if (close > 0) return (source.substring(at + 2, close), close + 1);
    }
    return (null, at);
  }

  while (i < source.length) {
    final three = i + 3 <= source.length ? source.substring(i, i + 3) : '';
    final kind = _opens[three];
    if (kind != null) {
      final close = source.indexOf(_closes[kind]!, i + 3);
      if (close > 0) {
        flush(i);
        final start = i;
        final body = source.substring(i + 3, close);
        var end = close + 3;
        var oldText = '';
        var newText = '';
        String? comment;
        switch (kind) {
          case MdMarkKind.insertion:
            newText = body;
          case MdMarkKind.deletion:
            oldText = body;
          case MdMarkKind.substitution:
            final arrow = body.indexOf('~>');
            oldText = arrow < 0 ? body : body.substring(0, arrow);
            newText = arrow < 0 ? '' : body.substring(arrow + 2);
          case MdMarkKind.highlight:
            oldText = body;
            if (source.startsWith('{>>', end)) {
              final c = source.indexOf('<<}', end + 3);
              if (c > 0) {
                comment = source.substring(end + 3, c).trim();
                end = c + 3;
              }
            }
          case MdMarkKind.comment:
            comment = body.trim();
        }
        final (tok, after) = token(end);
        end = after;
        out.add(
          MdInlineSegment(
            kind: MdInlineKind.mark,
            text: source.substring(start, end),
            sourceStart: offset + start,
            sourceEnd: offset + end,
            mark: MdInlineMark(
              kind: kind,
              index: markIndex++,
              oldText: oldText.trim(),
              newText: newText.trim(),
              comment: comment,
              token: tok,
            ),
          ),
        );
        i = end;
        runStart = i;
        continue;
      }
    }
    if (source.startsWith('**', i)) {
      flush(i);
      bold = !bold;
      i += 2;
      runStart = i;
      continue;
    }
    final c = source[i];
    if (c == '*' && (i + 1 < source.length && source[i + 1] != ' ' || italic)) {
      flush(i);
      italic = !italic;
      i++;
      runStart = i;
      continue;
    }
    if (c == '`') {
      final close = source.indexOf('`', i + 1);
      if (close > 0) {
        flush(i);
        out.add(
          MdInlineSegment(
            kind: MdInlineKind.text,
            text: source.substring(i + 1, close),
            sourceStart: offset + i + 1,
            sourceEnd: offset + close,
            code: true,
          ),
        );
        i = close + 1;
        runStart = i;
        continue;
      }
    }
    if (c == '[') {
      final m = _link.matchAsPrefix(source, i);
      if (m != null) {
        flush(i);
        out.add(
          MdInlineSegment(
            kind: MdInlineKind.link,
            text: m.group(1)!,
            sourceStart: offset + i,
            sourceEnd: offset + m.end,
            href: m.group(2),
          ),
        );
        i = m.end;
        runStart = i;
        continue;
      }
    }
    if (run.isEmpty) runStart = i;
    run.write(c);
    i++;
  }
  flush(i);
  return out;
}

/// The character a widget segment takes in a selectable text.
const String mdPlaceholder = '￼';

/// Maps a [rendered] offset (in the text built from [segments], a widget
/// segment counting as one placeholder) to the source, or null when it falls
/// inside a widget segment (a mark or a link) — a passage across a mark
/// cannot be commented.
int? mdSourceOffset(
  List<MdInlineSegment> segments,
  int rendered, {
  required bool end,
}) {
  var r = 0;
  for (final s in segments) {
    final len = s.kind == MdInlineKind.text ? s.text.length : 1;
    if (s.kind == MdInlineKind.text) {
      // A start at a boundary belongs to the segment after it, an end to the
      // one before it.
      final inside = end
          ? rendered > r && rendered <= r + len
          : rendered >= r && rendered < r + len;
      if (inside) return s.sourceStart + (rendered - r);
    } else if (rendered > r && rendered < r + len) {
      return null;
    } else if (rendered == r && !end) {
      return null;
    } else if (rendered == r + len && end) {
      return null;
    }
    r += len;
  }
  return null;
}
