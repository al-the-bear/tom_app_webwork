// Route 2's block parser, inline segments and review engine, held to the
// TomSpecs runtime: the marks the view counts are the runtime's marks, and
// every decision's text is the runtime's.
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_som_dart_runtime/tom_som_dart_runtime.dart';
import 'package:tom_webwork_md_probe/src/decisions.dart';
import 'package:tom_webwork_md_probe/src/fixtures.dart';
import 'package:tom_webwork_md_probe/src/route2/md_blocks.dart';
import 'package:tom_webwork_md_probe/src/route2/md_browser_view.dart';
import 'package:tom_webwork_md_probe/src/route2/md_inline.dart';
import 'package:tom_webwork_md_probe/src/route2/md_review_engine.dart';

List<MdInlineMark> marksOf(String text) => [
  for (final s in mdInlineSegments(text))
    if (s.mark != null) s.mark!,
];

void main() {
  test('ROUTE2-1 the large document parses into its blocks', () {
    final blocks = mdParseBlocks(largeSomDocument());
    int count(MdBlockKind k) => blocks.where((b) => b.kind == k).length;
    expect(count(MdBlockKind.heading), 1 + 300 + 900);
    expect(count(MdBlockKind.question), 60);
    expect(count(MdBlockKind.table), 900);
    expect(count(MdBlockKind.code), 900);
    expect(count(MdBlockKind.comment), 900);
    expect(count(MdBlockKind.listItem), 2700);
    final q = blocks
        .firstWhere((b) => b.kind == MdBlockKind.question)
        .question!;
    expect(q.id, 'LQ-5');
    expect(q.options.map((o) => o.letter), ['a', 'b']);
    expect(q.options.first.bold, isTrue);
    expect(q.open, isTrue);
    // The source lines are kept exactly.
    expect(
      blocks.last.endLine,
      lessThanOrEqualTo('\n'.allMatches(largeSomDocument()).length + 1),
    );
  });

  test('ROUTE2-2 the view counts the marks the runtime counts', () {
    for (final doc in [reviewDocument, largeSomDocument(sections: 20)]) {
      for (final b in mdParseBlocks(doc)) {
        if (b.kind != MdBlockKind.paragraph && b.kind != MdBlockKind.listItem) {
          continue;
        }
        final ours = marksOf(b.text);
        final runtime = mdRuntimeMarks(b.text);
        expect(ours.length, runtime.length, reason: b.text);
        for (var i = 0; i < ours.length; i++) {
          expect(ours[i].kind.name, runtime[i].markKind.name, reason: b.text);
        }
      }
    }
  });

  test('ROUTE2-3 a decided mark gives the runtime text', () {
    const text = 'Line one {++added++} and {~~old~>new~~} here.';
    final marks = marksOf(text);
    final accepted = mdDecideMark(text, marks[0], MdMarkDecision.accept);
    expect(
      accepted.text,
      decideMark(text, markup: '{++added++}', occurrence: 0, accept: true).text,
    );
    final rejected = mdDecideMark(text, marks[1], MdMarkDecision.reject);
    expect(rejected.text, 'Line one {++added++} and old here.');
    // The text changed underneath: refused.
    expect(
      mdDecideMark('No marks.', marks[1], MdMarkDecision.accept).ok,
      isFalse,
    );
  });

  test('ROUTE2-4 a passage commented as a highlight with the token', () {
    const text = 'The store answers within the bound.';
    final r = mdCommentPassage(
      text,
      start: 4,
      end: 9,
      comment: 'Which store?',
      author: 'alice',
      at: '2026-11-19T10:00+01:00',
    );
    expect(r.ok, isTrue);
    expect(
      r.text,
      'The {==store==}{>>Which store?<<}{@alice 2026-11-19T10:00+01:00} '
      'answers within the bound.',
    );
    final m = mdRuntimeMarks(r.text!).single;
    expect(m.markKind, SpecMarkKind.highlight);
    expect(m.comment, 'Which store?');
    expect(m.authors, ['alice']);
    expect(m.changedAt, '2026-11-19T10:00+01:00');
    // Across a mark: refused.
    final across = mdCommentPassage(
      'a {++b++} c',
      start: 0,
      end: 11,
      comment: 'x',
      author: 'alice',
    );
    expect(across.ok, isFalse);
  });

  test('ROUTE2-5 a typed edit tracked as a marked change', () {
    const text = 'The store answers within the bound.';
    final r = mdTrackedEdit(
      text,
      'The store answers within one second.',
      author: 'bob',
      at: '2026-11-19T10:00+01:00',
    );
    expect(r.ok, isTrue);
    final marks = mdRuntimeMarks(r.text!);
    expect(marks, isNotEmpty);
    expect(marks.every((m) => m.authors.contains('bob')), isTrue);
    expect(
      decideAllChanges(r.text!, accept: true).$1,
      'The store answers within one second.',
    );
    expect(decideAllChanges(r.text!, accept: false).$1, text);
  });

  test('ROUTE2-6 an answer written to a question block', () {
    final block = mdParseBlocks(
      largeSomDocument(sections: 5),
    ).firstWhere((b) => b.kind == MdBlockKind.question);
    final r = mdAnswer(
      block.text,
      'LQ-5',
      '(a) yes',
      at: '2026-11-19T10:00+01:00',
    );
    expect(r.ok, isTrue);
    expect(mdParseQuestion(r.text!.split('\n')).answer, '(a) yes');
  });

  test('ROUTE2-7 a selection maps back to the source', () {
    const text = 'A **bold** word and {++x++} then more.';
    final segments = mdInlineSegments(text);
    // Rendered: "A bold word and ￼ then more."
    final rendered = segments
        .map((s) => s.kind == MdInlineKind.text ? s.text : mdPlaceholder)
        .join();
    final b = rendered.indexOf('bold');
    expect(mdSourceOffset(segments, b, end: false), text.indexOf('bold'));
    expect(
      mdSourceOffset(segments, b + 4, end: true),
      text.indexOf('bold') + 4,
    );
    // Inside the mark's placeholder: no source offset.
    final at = rendered.indexOf(mdPlaceholder);
    expect(mdSourceOffset(segments, at + 1, end: true), isNull);
  });

  test('ROUTE2-8 the controller rewrites only the block it changes', () {
    final c = MdBrowserController(author: 'probe');
    c.load(largeSomDocument(sections: 10));
    final before = c.text.split('\n');
    final para = c.blocks.firstWhere(
      (b) => b.kind == MdBlockKind.paragraph && b.text.contains('{++'),
    );
    final mark = c.inline(para).firstWhere((s) => s.mark != null).mark!;
    final next = c.blocks.indexOf(para) + 1;
    final followingStart = c.blocks[next].startLine;
    expect(c.decide(para, mark, MdMarkDecision.accept).ok, isTrue);
    final after = c.text.split('\n');
    expect(after.length, before.length);
    var changed = 0;
    for (var i = 0; i < after.length; i++) {
      if (after[i] != before[i]) changed++;
    }
    expect(changed, 1);
    expect(c.blocks[next].startLine, followingStart);
    // The document as a whole still parses to the same blocks.
    expect(mdParseBlocks(c.text).length, c.blocks.length);
  });
}
