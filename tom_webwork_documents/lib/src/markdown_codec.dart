/// D36 §8.2: a Markdown file through the D6 block model and back.
///
/// The D36 Markdown editor offers editing in its rendered view (WYSIWYG) only
/// when a file survives this round trip byte for byte: Markdown → the editor's
/// document → the D6 block body (`WebworkBlocksCodec`) → document → Markdown.
/// When it does not, the rendered view is read-only and says which construct
/// would change, so opening a file never rewrites it.
library;

import 'package:appflowy_editor/appflowy_editor.dart';

import 'blocks_codec.dart';

/// [markdown] as the editor's document.
Document webworkDocumentFromMarkdown(String markdown) =>
    markdownToDocument(markdown);

/// [document] as Markdown.
///
/// Written in the style most hand-written Markdown already has, so that more
/// files round-trip: a blank line between blocks but none between the items
/// of one list, `-` bullets, and ordered items numbered from one.
String webworkMarkdownFromDocument(Document document) =>
    _listStyle(documentToMarkdown(document, lineBreak: '\n'));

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
