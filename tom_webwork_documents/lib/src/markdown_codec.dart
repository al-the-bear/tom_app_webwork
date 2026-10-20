/// D36 §8.2: a Markdown file through the D6 block model and back.
///
/// The D36 Markdown editor offers editing in its rendered view (WYSIWYG) only
/// when a file survives this round trip byte for byte: Markdown → the editor's
/// document → the D6 block body (`WebworkBlocksCodec`) → document → Markdown.
/// When it does not, the rendered view is read-only and says which construct
/// would change, so opening a file never rewrites it.
///
/// **How a file comes back as it was written.** The file is cut into its
/// top-level blocks here, not by the Markdown parser: front matter, an HTML
/// comment, a fenced code block, a table, and runs of prose between blank
/// lines. Each block is parsed on its own, and the first node it produces
/// remembers the block's exact source, the blank lines before it and a
/// signature of the nodes it became ([webworkMarkdownSourceKey]). Writing the
/// document back, a block whose nodes still carry that signature is written
/// as its source, byte for byte — whatever the editor's own encoder would have
/// made of `*emphasis*`, a reference link, a hard line break, an underlined
/// heading or a padded table. Only a block the user changed is encoded anew,
/// and then with what its source used: the fence and language of a code
/// block, the alignment row and padding of a table, the emphasis marker.
///
/// What the editor cannot show — front matter, an HTML comment, or prose the
/// parser makes nothing of — is a `code` block marked
/// [webworkMarkdownVerbatimKey]: shown, never edited, written back as it was.
library;

import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'blocks_codec.dart';
import 'code_block.dart';

/// Node attribute on the first node of a block parsed from a Markdown file:
/// where the block came from (D36 §8.2). Lives only on a document made from a
/// Markdown file; a section body never carries it.
const String webworkMarkdownSourceKey = 'markdown_source';

/// What a block's first node remembers of the block.
class _Memo {
  _Memo(this.map);

  final Map<String, Object?> map;

  String get source => map['source']! as String;
  String get gap => map['gap']! as String;
  int get count => map['count']! as int;
  String get signature => map['sig']! as String;
  String get tail => map['tail']! as String;
  String? get fence => map['fence'] as String?;
  String get emphasis => (map['em'] as String?) ?? '_';
  String? get alignRow => map['align'] as String?;
  bool get padded => map['padded'] == true;

  static _Memo? of(Node node) {
    final raw = node.attributes[webworkMarkdownSourceKey];
    return raw is Map ? _Memo(raw.cast<String, Object?>()) : null;
  }
}

/// [markdown] as the editor's document, every block remembering its source.
Document webworkDocumentFromMarkdown(String markdown) {
  final tail = RegExp(r'\n*$').firstMatch(markdown)!.group(0)!;
  final body = markdown.substring(0, markdown.length - tail.length);
  final document = Document.blank();
  final nodes = <Node>[];
  for (final block in _splitBlocks(body)) {
    final made = _nodesOf(block);
    final first = made.first;
    first.updateAttributes({
      webworkMarkdownSourceKey: <String, Object?>{
        'source': block.source,
        'gap': block.gap,
        'count': made.length,
        'sig': _signature(made),
        'tail': tail,
        ...block.extra,
      },
    });
    nodes.addAll(made);
  }
  document.insert([0], nodes);
  return document;
}

/// [document] as Markdown.
///
/// A block the user did not change is written as it was read; the rest is
/// written in the style most hand-written Markdown already has — a blank line
/// between blocks but none between the items of one list, `-` bullets, and
/// ordered items numbered from one — with what its source used where it
/// remembers one.
String webworkMarkdownFromDocument(Document document) {
  final nodes = document.root.children.toList();
  final out = StringBuffer();
  String? tail;
  var first = true;
  var i = 0;
  while (i < nodes.length) {
    final memo = _Memo.of(nodes[i]);
    if (memo != null) tail ??= memo.tail;
    if (memo != null && _unchanged(nodes, i, memo)) {
      out
        ..write(first ? memo.gap : (memo.gap.isEmpty ? '\n\n' : memo.gap))
        ..write(memo.source);
      i += memo.count;
      first = false;
      continue;
    }
    // A run of nodes the user changed or made, up to the next block that is
    // still as it was read.
    var j = i + 1;
    while (j < nodes.length) {
      final next = _Memo.of(nodes[j]);
      if (next != null && _unchanged(nodes, j, next)) break;
      j++;
    }
    final gap = memo?.gap;
    out
      ..write(first ? (gap ?? '') : ((gap == null || gap.isEmpty) ? '\n\n' : gap))
      ..write(_encodeRun(nodes.sublist(i, j), memo));
    i = j;
    first = false;
  }
  out.write(tail ?? (nodes.isEmpty ? '' : '\n'));
  return out.toString();
}

/// Whether the [memo]'s block, starting at [index], is still the nodes it was
/// parsed into.
bool _unchanged(List<Node> nodes, int index, _Memo memo) =>
    index + memo.count <= nodes.length &&
    _signature(nodes.sublist(index, index + memo.count)) == memo.signature;

/// Node attributes the editor writes for its own layout — a table's
/// measured column and row sizes. appflowy's table block sets them when it is
/// first drawn, so they change without the user touching anything, and
/// Markdown has nothing to say about them: a block that differs only in these
/// is still the block that was read, and is written back as its source.
const Set<String> _layoutKeys = {
  'colDefaultWidth',
  'rowDefaultHeight',
  'colMinimumWidth',
  'borderWidth',
  'colsHeight',
  'height',
  'width',
};

/// The nodes' content, normalized the way a D6 body is stored, without the
/// source memo or the editor's layout attributes — what a round trip through
/// the body must leave unchanged.
String _signature(List<Node> nodes) {
  Map<String, Object?> content(Map<String, Object?> json) {
    final out = Map<String, Object?>.from(json);
    final data = Map<String, Object?>.from(
        (out['data'] as Map?)?.cast<String, Object?>() ?? const {})
      ..remove(webworkMarkdownSourceKey)
      ..removeWhere((key, _) => _layoutKeys.contains(key));
    out['data'] = data;
    final children = out['children'];
    if (children is List) {
      out['children'] = [
        for (final child in children)
          content((child as Map).cast<String, Object?>()),
      ];
    }
    return out;
  }

  final json = [for (final node in nodes) content(node.toJson())];
  return jsonEncode(webworkNormalizeTextBlocks(tomYamlToPlain(json)! as List));
}

// --- Cutting a file into blocks -------------------------------------------

enum _Kind { frontMatter, comment, fence, table, prose }

class _Block {
  _Block(this.kind, this.source, this.gap, [this.extra = const {}]);

  final _Kind kind;

  /// The block's text, from its first character to its last, no newline after.
  final String source;

  /// What separates it from the previous block: its newline and blank lines.
  final String gap;

  /// What else the block remembers: a fence, an alignment row, a marker.
  final Map<String, Object?> extra;
}

final RegExp _fenceOpen = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
final RegExp _alignRow =
    RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');
final RegExp _starEmphasis = RegExp(r'(^|[^*\\])\*(?=\S)[^*\n]*[^*\s]?\*(?!\*)');

List<_Block> _splitBlocks(String body) {
  if (body.isEmpty) return const [];
  final lines = body.split('\n');
  final blocks = <_Block>[];
  var i = 0;
  while (i < lines.length) {
    final blanks = <String>[];
    while (i < lines.length && lines[i].trim().isEmpty) {
      blanks.add(lines[i]);
      i++;
    }
    if (i >= lines.length) break;
    final gap = (blocks.isEmpty ? '' : '\n') + blanks.map((b) => '$b\n').join();
    final start = i;
    final line = lines[i];
    final trimmed = line.trimLeft();
    _Kind kind;
    final extra = <String, Object?>{};
    if (blocks.isEmpty && start == 0 && line.trim() == '---') {
      kind = _Kind.frontMatter;
      i++;
      while (i < lines.length &&
          lines[i].trim() != '---' &&
          lines[i].trim() != '...') {
        i++;
      }
      i = i < lines.length ? i + 1 : i;
    } else if (_fenceOpen.firstMatch(line) case final open?) {
      kind = _Kind.fence;
      final marker = open.group(1)!;
      extra['fence'] = marker;
      i++;
      while (i < lines.length && !_closesFence(lines[i], marker)) {
        i++;
      }
      i = i < lines.length ? i + 1 : i;
    } else if (trimmed.startsWith('<!--')) {
      kind = _Kind.comment;
      while (i < lines.length && !lines[i].contains('-->')) {
        i++;
      }
      i = i < lines.length ? i + 1 : i;
    } else if (trimmed.startsWith('|') &&
        i + 1 < lines.length &&
        _alignRow.hasMatch(lines[i + 1])) {
      kind = _Kind.table;
      extra['align'] = lines[i + 1];
      extra['padded'] = RegExp(r'^\s*\|\s').hasMatch(line);
      i += 2;
      while (i < lines.length && lines[i].trimLeft().startsWith('|')) {
        i++;
      }
    } else {
      kind = _Kind.prose;
      i++;
      while (i < lines.length &&
          lines[i].trim().isNotEmpty &&
          !_fenceOpen.hasMatch(lines[i]) &&
          !lines[i].trimLeft().startsWith('<!--')) {
        i++;
      }
    }
    final source = lines.sublist(start, i).join('\n');
    if (kind == _Kind.prose && _starEmphasis.hasMatch(source)) {
      extra['em'] = '*';
    }
    blocks.add(_Block(kind, source, gap, extra));
  }
  return blocks;
}

bool _closesFence(String line, String marker) {
  final t = line.trim();
  return t.length >= marker.length &&
      t.startsWith(marker[0] * marker.length) &&
      t.split('').every((c) => c == marker[0]);
}

/// The nodes a block becomes — at least one.
List<Node> _nodesOf(_Block block) {
  switch (block.kind) {
    case _Kind.frontMatter:
      return [_verbatim(block.source, 'yaml', 'front matter')];
    case _Kind.comment:
      return [_verbatim(block.source, 'html', 'an HTML comment')];
    case _Kind.fence:
      final lines = block.source.split('\n');
      final open = _fenceOpen.firstMatch(lines.first)!;
      final language = open.group(2)!.trim().split(RegExp(r'\s+')).first;
      final closed =
          lines.length > 1 && _closesFence(lines.last, open.group(1)!);
      final body = lines.sublist(1, closed ? lines.length - 1 : lines.length);
      return [
        Node(
          type: webworkCodeBlockNodeType,
          attributes: {
            webworkCodeBlockLanguageKey: language,
            'delta': (Delta()..insert(body.join('\n'))).toJson(),
          },
        ),
      ];
    case _Kind.table:
    case _Kind.prose:
      final parsed = markdownToDocument(block.source).root.children;
      final nodes = [for (final n in parsed) Node.fromJson(n.toJson())];
      return nodes.isEmpty
          ? [_verbatim(block.source, 'markdown', 'Markdown the editor cannot show')]
          : nodes;
  }
}

Node _verbatim(String source, String language, String what) => Node(
      type: webworkCodeBlockNodeType,
      attributes: {
        webworkCodeBlockLanguageKey: language,
        webworkMarkdownVerbatimKey: what,
        'delta': (Delta()..insert(source)).toJson(),
      },
    );

// --- Writing changed blocks ----------------------------------------------

/// Stands in for a literal `_` while a run is encoded, so the only `_` the
/// encoder writes are its italic markers and those can be re-marked.
const String _underscore = '';

String _encodeRun(List<Node> run, _Memo? memo) {
  final emphasis = memo?.emphasis ?? '_';
  final copies = [
    for (final node in run) _withoutUnderscores(Node.fromJson(node.toJson())),
  ];
  final document = Document.blank()..insert([0], copies);
  var markdown = _listStyle(documentToMarkdown(
    document,
    customParsers: const [_CodeParser(), _TableParser()],
    lineBreak: '\n',
  ));
  if (emphasis != '_') markdown = markdown.replaceAll('_', emphasis);
  return markdown
      .replaceAll(_underscore, '_')
      .replaceFirst(RegExp(r'\n+$'), '');
}

Node _withoutUnderscores(Node node) {
  final delta = node.delta;
  if (delta != null) {
    final ops = <Map<String, dynamic>>[
      for (final op in delta.toJson())
        <String, dynamic>{
          ...op,
          if (op['insert'] is String)
            'insert': (op['insert'] as String).replaceAll('_', _underscore),
          if (op['attributes'] case final Map attributes)
            'attributes': <String, dynamic>{
              for (final e in attributes.entries)
                e.key as String: e.value is String
                    ? (e.value as String).replaceAll('_', _underscore)
                    : e.value,
            },
        },
    ];
    node.updateAttributes({'delta': ops});
  }
  for (final child in node.children) {
    _withoutUnderscores(child);
  }
  return node;
}

/// A code block with the fence its source used, or — for one the editor only
/// shows — its source.
class _CodeParser extends NodeParser {
  const _CodeParser();

  @override
  String get id => webworkCodeBlockNodeType;

  @override
  String transform(Node node, DocumentMarkdownEncoder? encoder) {
    final text = (node.delta?.toPlainText() ?? '').replaceAll(_underscore, '_');
    final suffix = node.next == null ? '' : '\n';
    if (node.attributes[webworkMarkdownVerbatimKey] != null) {
      return '$text$suffix';
    }
    final fence = _Memo.of(node)?.fence ?? '```';
    final language = webworkCodeBlockLanguageOf(node);
    return '$fence$language\n$text\n$fence$suffix';
  }
}

/// A table with the alignment row and padding its source used.
class _TableParser extends NodeParser {
  const _TableParser();

  @override
  String get id => 'table';

  @override
  String transform(Node node, DocumentMarkdownEncoder? encoder) {
    final plain = const TableNodeParser().transform(node, encoder);
    final suffix = plain.endsWith('\n') ? '\n' : '';
    final memo = _Memo.of(node);
    final rows = [
      for (final line in plain.trimRight().split('\n'))
        _cells(line),
    ];
    if (rows.length < 2) return plain;
    final columns = rows.first.length;
    var align = List.filled(columns, '-');
    final source = memo?.alignRow;
    if (source != null) {
      final cells = _cells(source);
      if (cells.length == columns) align = cells;
    }
    final body = [rows.first, ...rows.skip(2)];
    String line(List<String> cells) => memo?.padded == true
        ? '| ${cells.join(' | ')} |'
        : '|${cells.join('|')}|';
    if (memo?.padded == true) {
      final widths = List.generate(columns, (c) {
        var w = align[c].length;
        for (final row in body) {
          if (c < row.length && row[c].length > w) w = row[c].length;
        }
        return w < 3 ? 3 : w;
      });
      String alignCell(String a, int w) {
        final left = a.startsWith(':');
        final right = a.endsWith(':');
        final dashes = w - (left ? 1 : 0) - (right ? 1 : 0);
        return '${left ? ':' : ''}${'-' * dashes}${right ? ':' : ''}';
      }

      final out = [
        line([for (var c = 0; c < columns; c++) body[0][c].padRight(widths[c])]),
        line([for (var c = 0; c < columns; c++) alignCell(align[c], widths[c])]),
        for (final row in body.skip(1))
          line([
            for (var c = 0; c < columns; c++)
              (c < row.length ? row[c] : '').padRight(widths[c]),
          ]),
      ];
      return '${out.join('\n')}$suffix';
    }
    final out = [line(body[0]), line(align), for (final r in body.skip(1)) line(r)];
    return '${out.join('\n')}$suffix';
  }

  static List<String> _cells(String row) {
    var t = row.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|')) t = t.substring(0, t.length - 1);
    return [for (final c in t.split('|')) c.trim()];
  }
}

final RegExp _bullet = RegExp(r'^(\s*)\* (.*)$');
final RegExp _ordered = RegExp(r'^(\s*)\d+\. (.*)$');
final RegExp _listItem = RegExp(r'^\s*([-*]|\d+\.) ');

/// Whether two lines are items of one list: both bullets, or both numbered.
bool _sameList(String a, String b) {
  bool bullet(String l) => RegExp(r'^\s*[-*] ').hasMatch(l);
  bool numbered(String l) => RegExp(r'^\s*\d+\. ').hasMatch(l);
  return (bullet(a) && bullet(b)) || (numbered(a) && numbered(b));
}

String _listStyle(String markdown) {
  final lines = markdown.split('\n');
  final out = <String>[];
  var fenced = false;
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];
    final t = line.trimLeft();
    if (t.startsWith('```') || t.startsWith('~~~')) fenced = !fenced;
    if (!fenced) {
      final bullet = _bullet.firstMatch(line);
      if (bullet != null) line = '${bullet.group(1)}- ${bullet.group(2)}';
      // A blank line between two items of a list is the encoder's block
      // separator, not the author's.
      if (line.isEmpty &&
          out.isNotEmpty &&
          i + 1 < lines.length &&
          _sameList(out.last, lines[i + 1])) {
        continue;
      }
    }
    out.add(line);
  }
  // Ordered items numbered from one within each run at one indentation.
  final counters = <int, int>{};
  for (var i = 0; i < out.length; i++) {
    final m = _ordered.firstMatch(out[i]);
    if (m == null) {
      if (!_listItem.hasMatch(out[i])) counters.clear();
      continue;
    }
    final indent = m.group(1)!.length;
    counters.removeWhere((k, _) => k > indent);
    final n = (counters[indent] ?? 0) + 1;
    counters[indent] = n;
    out[i] = '${m.group(1)}$n. ${m.group(2)}';
  }
  return out.join('\n');
}

// --- The gate ---------------------------------------------------------------

/// What the round trip of one file found.
class WebworkMarkdownRoundTrip {
  const WebworkMarkdownRoundTrip({
    required this.result,
    required this.identical,
    this.line,
    this.construct,
  });

  /// The Markdown the round trip produced.
  final String result;

  /// Whether [result] is the file, byte for byte.
  final bool identical;

  /// The 1-based line of the first difference, when there is one.
  final int? line;

  /// The construct on [line] that would change, named for the user.
  final String? construct;
}

/// Runs [markdown] through the D6 block model and back (D36 §8.2).
WebworkMarkdownRoundTrip webworkMarkdownRoundTrip(String markdown) {
  if (markdown.contains('\r')) {
    final at = markdown.indexOf('\r');
    return WebworkMarkdownRoundTrip(
      result: '',
      identical: false,
      line: '\n'.allMatches(markdown.substring(0, at)).length + 1,
      construct: 'Windows line endings (CRLF)',
    );
  }
  const codec = WebworkBlocksCodec();
  String result;
  try {
    final document = webworkDocumentFromMarkdown(markdown);
    final body = codec.contentFromDocument(document);
    result = webworkMarkdownFromDocument(codec.documentFromContent(body));
  } on Object {
    return const WebworkMarkdownRoundTrip(
      result: '',
      identical: false,
      line: 1,
      construct: 'the file as a whole, which the block model cannot read',
    );
  }
  if (result == markdown) {
    return WebworkMarkdownRoundTrip(result: result, identical: true);
  }
  final (line, construct) = webworkFirstMarkdownChange(markdown, result);
  return WebworkMarkdownRoundTrip(
    result: result,
    identical: false,
    line: line,
    construct: construct,
  );
}

/// The first line on which [before] and [after] differ, and the construct it
/// holds in [before], named the way D36 §8.2 lists them.
(int, String) webworkFirstMarkdownChange(String before, String after) {
  if (before.contains('\r')) {
    final at = before.indexOf('\r');
    return (
      '\n'.allMatches(before.substring(0, at)).length + 1,
      'Windows line endings (CRLF)',
    );
  }
  final a = before.split('\n');
  final b = after.split('\n');
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  if (i >= a.length) {
    return (a.length, 'the end of the file');
  }
  // A difference that starts on a blank line is usually the construct after
  // it — a block the model drops or rewrites — so that is what is named.
  var at = i;
  while (at < a.length && a[at].trim().isEmpty) {
    at++;
  }
  if (at >= a.length) {
    return (i + 1, 'blank-line spacing');
  }
  if (at < b.length && a[at] == b[at] && at > i) {
    return (i + 1, 'blank-line spacing');
  }
  i = at;
  final line = a[i];
  final trimmed = line.trimLeft();
  final inFence = _insideFence(a, i);
  final String construct;
  if ((i == 0 && line.trim() == '---') || _insideFrontMatter(a, i)) {
    // Named where it starts: the block, not the line inside it that moved.
    return (1, 'front matter');
  } else if (inFence || trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
    construct = 'a fenced code block';
  } else if (line.contains('<!--') || line.contains('-->')) {
    construct = 'an HTML comment';
  } else if (RegExp(r'^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$')
      .hasMatch(line)) {
    construct = 'a table\'s alignment row';
  } else if (trimmed.startsWith('|')) {
    construct = 'a table row';
  } else if (RegExp(r'^\s{0,3}\[[^\]]+\]:\s').hasMatch(line) ||
      RegExp(r'\]\[[^\]]*\]').hasMatch(line)) {
    construct = 'a reference-style link';
  } else if (line.endsWith('  ') || line.endsWith(r'\')) {
    construct = 'a hard line break';
  } else if (RegExp(r'^\s*(=+|-+)\s*$').hasMatch(line) && i > 0 &&
      a[i - 1].trim().isNotEmpty) {
    construct = 'a heading underlined with = or -';
  } else if (RegExp(r'^\s*[*+]\s').hasMatch(line)) {
    construct = 'a list item marked with * or +';
  } else if (RegExp(r'^\s*\d+\)\s').hasMatch(line)) {
    construct = 'a numbered list item written 1)';
  } else if (RegExp(r'^\s{2,}([-*+]|\d+[.)])\s').hasMatch(line)) {
    construct = 'a nested list';
  } else if (RegExp(r'^\s*([-*_]\s*){3,}$').hasMatch(line)) {
    construct = 'a horizontal rule';
  } else if (trimmed.startsWith('<')) {
    construct = 'inline HTML';
  } else if (line.trim().isEmpty) {
    construct = 'blank-line spacing';
  } else if (line.contains('__') || RegExp(r'(^|[^*])\*[^*\s]').hasMatch(line)) {
    construct = 'emphasis written with * or __';
  } else if (trimmed.startsWith('>')) {
    construct = 'a block quote';
  } else if (trimmed.startsWith('#')) {
    construct = 'a heading';
  } else {
    construct = 'this line\'s formatting';
  }
  return (i + 1, construct);
}

bool _insideFence(List<String> lines, int index) {
  var open = false;
  for (var i = 0; i < index; i++) {
    final t = lines[i].trimLeft();
    if (t.startsWith('```') || t.startsWith('~~~')) open = !open;
  }
  return open;
}

bool _insideFrontMatter(List<String> lines, int index) {
  if (lines.isEmpty || lines.first.trim() != '---') return false;
  for (var i = 1; i < lines.length; i++) {
    if (lines[i].trim() == '---' || lines[i].trim() == '...') return index <= i;
  }
  return false;
}
