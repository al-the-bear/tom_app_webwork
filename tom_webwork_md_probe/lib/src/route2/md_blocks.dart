/// Route 2 of the MD Browser probe: a Markdown document as blocks, each with
/// the source lines it came from, so a decision on one block rewrites only
/// those lines (the guarded line edit of the page protocol, section 6.1,
/// without a page in between).
library;

/// What a block is.
enum MdBlockKind {
  heading,
  paragraph,
  listItem,
  table,
  code,
  comment,
  question,
  rule,
  html,
}

/// One option of a question block.
class MdQuestionOption {
  const MdQuestionOption(this.letter, this.text, {required this.bold});

  final String letter;
  final String text;

  /// The recommended option, written bold.
  final bool bold;
}

/// What a question block holds (SOM section 11.9.2).
class MdQuestion {
  const MdQuestion({
    required this.id,
    required this.topic,
    required this.text,
    required this.options,
    required this.answer,
    required this.hasAnswerLine,
  });

  final String id;
  final String topic;
  final String text;
  final List<MdQuestionOption> options;

  /// The team answer as written, empty while open.
  final String answer;
  final bool hasAnswerLine;

  bool get open => answer.trim().isEmpty;
}

/// A block: its kind and source lines `startLine..endLine` (end exclusive).
class MdBlock {
  MdBlock({
    required this.kind,
    required this.startLine,
    required this.lines,
    this.level = 0,
    this.anchor,
    this.sectionId,
    this.question,
  });

  final MdBlockKind kind;
  int startLine;
  final List<String> lines;

  /// A heading's level (1–6).
  final int level;

  /// A heading's GitHub-style anchor (the link target `#anchor`).
  final String? anchor;

  /// A heading's DocSpecs section id (`<!--[ID]-->`).
  final String? sectionId;
  final MdQuestion? question;

  int get endLine => startLine + lines.length;
  String get text => lines.join('\n');

  /// The heading's title without its section-id comment.
  String get title => lines.first
      .replaceFirst(RegExp(r'^#{1,6}\s+'), '')
      .replaceAll(_sectionIdComment, '')
      .trim();
}

final _heading = RegExp(r'^(#{1,6})\s+(.*)$');
final _sectionIdComment = RegExp(r'<!--\[([^\]]+)\]-->\s*');
final _fence = RegExp(r'^\s{0,3}(```+|~~~+)');
final _listItem = RegExp(r'^\s{0,3}([-*+]|\d+[.)])\s+');
final _rule = RegExp(r'^\s{0,3}([-*_])(\s*\1){2,}\s*$');
final _questionStart = RegExp(r'^\s{0,3}>\s?\*\*❓');
final _quote = RegExp(r'^\s{0,3}>');
final _htmlLine = RegExp(r'^\s*<!--.*-->\s*$');

/// GitHub's heading anchor: lower case, punctuation dropped, spaces as `-`.
String mdHeadingAnchor(String title) => title
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}\s_-]', unicode: true), '')
    .trim()
    .replaceAll(RegExp(r'\s'), '-');

/// The blocks of [text], starting at line [firstLine]. Blank lines separate
/// blocks and belong to none.
List<MdBlock> mdParseBlocks(String text, {int firstLine = 0}) =>
    mdParseLines(text.split('\n'), firstLine: firstLine);

/// The blocks of [lines].
List<MdBlock> mdParseLines(List<String> lines, {int firstLine = 0}) {
  final out = <MdBlock>[];
  final anchors = <String, int>{};
  var i = 0;
  bool blank(int k) => lines[k].trim().isEmpty;
  bool startsOther(int k) {
    final l = lines[k];
    return _heading.hasMatch(l) ||
        _fence.hasMatch(l) ||
        _quote.hasMatch(l) ||
        _listItem.hasMatch(l) ||
        l.trimLeft().startsWith('|') ||
        _rule.hasMatch(l) ||
        _htmlLine.hasMatch(l);
  }

  void add(MdBlockKind kind, int start, int end, {MdBlock Function()? make}) {
    out.add(
      make?.call() ??
          MdBlock(
            kind: kind,
            startLine: firstLine + start,
            lines: lines.sublist(start, end),
          ),
    );
  }

  while (i < lines.length) {
    if (blank(i)) {
      i++;
      continue;
    }
    final l = lines[i];
    final start = i;
    final h = _heading.firstMatch(l);
    if (h != null) {
      final id = _sectionIdComment.firstMatch(l)?.group(1);
      final title = h.group(2)!.replaceAll(_sectionIdComment, '').trim();
      var anchor = mdHeadingAnchor(title);
      final seen = anchors[anchor] ?? 0;
      anchors[anchor] = seen + 1;
      if (seen > 0) anchor = '$anchor-$seen';
      out.add(
        MdBlock(
          kind: MdBlockKind.heading,
          startLine: firstLine + i,
          lines: [l],
          level: h.group(1)!.length,
          anchor: anchor,
          sectionId: id,
        ),
      );
      i++;
      continue;
    }
    if (_fence.hasMatch(l)) {
      final marker = _fence.firstMatch(l)!.group(1)!;
      i++;
      while (i < lines.length && !lines[i].trimLeft().startsWith(marker)) {
        i++;
      }
      if (i < lines.length) i++;
      add(MdBlockKind.code, start, i);
      continue;
    }
    if (_quote.hasMatch(l)) {
      final question = _questionStart.hasMatch(l);
      while (i < lines.length && _quote.hasMatch(lines[i])) {
        i++;
      }
      final block = lines.sublist(start, i);
      add(
        question ? MdBlockKind.question : MdBlockKind.comment,
        start,
        i,
        make: question
            ? () => MdBlock(
                kind: MdBlockKind.question,
                startLine: firstLine + start,
                lines: block,
                question: mdParseQuestion(block),
              )
            : null,
      );
      continue;
    }
    if (_htmlLine.hasMatch(l)) {
      add(MdBlockKind.html, start, ++i);
      continue;
    }
    if (_rule.hasMatch(l)) {
      add(MdBlockKind.rule, start, ++i);
      continue;
    }
    if (l.trimLeft().startsWith('|')) {
      while (i < lines.length && lines[i].trimLeft().startsWith('|')) {
        i++;
      }
      add(MdBlockKind.table, start, i);
      continue;
    }
    if (_listItem.hasMatch(l)) {
      i++;
      // Continuation lines: indented, not a new item.
      while (i < lines.length &&
          !blank(i) &&
          !_listItem.hasMatch(lines[i]) &&
          lines[i].startsWith('  ')) {
        i++;
      }
      add(MdBlockKind.listItem, start, i);
      continue;
    }
    i++;
    while (i < lines.length && !blank(i) && !startsOther(i)) {
      i++;
    }
    add(MdBlockKind.paragraph, start, i);
  }
  return out;
}

final _questionHeader = RegExp(
  r'^\s{0,3}>\s?\*\*❓\s*(\S+?)(?:\s*\([^)]*\))?\s*—\s*(.*?):\*\*\s?(.*)$',
);
final _option = RegExp(r'^\s{0,3}>\s?-\s+(\*\*)?\(([a-z])\)(\*\*)?\s*(.*)$');
final _answer = RegExp(r'^\s{0,3}>\s?\*\*Answer(?:\s*\([^)]*\))?:\*\*\s?(.*)$');

/// A question block's parts, as the page shows them.
MdQuestion mdParseQuestion(List<String> lines) {
  final header = _questionHeader.firstMatch(lines.first);
  final options = <MdQuestionOption>[];
  var answer = StringBuffer();
  var hasAnswer = false;
  var inAnswer = false;
  final text = StringBuffer(header?.group(3) ?? '');
  for (final l in lines.skip(1)) {
    final a = _answer.firstMatch(l);
    if (a != null) {
      hasAnswer = true;
      inAnswer = true;
      answer = StringBuffer(a.group(1)!);
      continue;
    }
    if (inAnswer) {
      final more = l.replaceFirst(RegExp(r'^\s{0,3}>\s?'), '');
      if (more.trim().isNotEmpty) answer.write('\n$more');
      continue;
    }
    final o = _option.firstMatch(l);
    if (o != null) {
      var t = o.group(4)!;
      final boldText = t.startsWith('**') && t.endsWith('**') && t.length > 4;
      if (boldText) t = t.substring(2, t.length - 2);
      options.add(
        MdQuestionOption(o.group(2)!, t, bold: o.group(1) != null || boldText),
      );
      continue;
    }
    final more = l.replaceFirst(RegExp(r'^\s{0,3}>\s?'), '');
    if (options.isEmpty && more.trim().isNotEmpty) text.write(' $more');
  }
  return MdQuestion(
    id: header?.group(1) ?? '?',
    topic: header?.group(2) ?? '',
    text: text.toString().trim(),
    options: options,
    answer: answer.toString().trim(),
    hasAnswerLine: hasAnswer,
  );
}
