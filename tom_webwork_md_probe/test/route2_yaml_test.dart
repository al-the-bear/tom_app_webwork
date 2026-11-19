// Probe 3, the rendition way: a TomSpecs YAML document shown as its Markdown
// rendition, a mark decided, a passage commented and a question answered on
// the rendition, each written back into the YAML through the runtime, with
// no rendition file on disk.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_som_dart_runtime/tom_som_dart_runtime.dart';
import 'package:tom_webwork_md_probe/src/route2/md_blocks.dart';
import 'package:tom_webwork_md_probe/src/route2/md_inline.dart';
import 'package:tom_webwork_md_probe/src/route2/md_review_engine.dart';
import 'package:tom_webwork_md_probe/src/route2/md_spec_yaml.dart';

/// The workspace's `tom_ai`, found by walking up to the folder holding it.
Directory? _tomAi() {
  var d = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    final t = Directory('${d.path}/tom_ai/ai_build/tom_som_dart_v0');
    if (t.existsSync()) return Directory('${d.path}/tom_ai');
    d = d.parent;
  }
  return null;
}

void main() {
  final tomAi = _tomAi();
  final skip = tomAi == null ? 'tom_ai is not beside this checkout' : null;
  late SpecModel model;
  late String fixture;

  setUpAll(() {
    if (tomAi == null) return;
    model = SpecModel.fromJson(
      jsonDecode(
            File(
              '${tomAi.path}/ai_build/tom_som_dart_v0/meta/spec_model.meta.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>,
    );
    fixture = mdAnnotatedSpecFixture(
      model,
      File(
        '${tomAi.path}/ai_build/tom_som_dart_v0/documents/'
        'meridian_order_management.tomspecs.yaml',
      ).readAsStringSync(),
    );
  });

  test('ROUTE2-Y1 the YAML shown as its rendition, annotations included', () {
    final d = MdSpecYamlDocument.load(model, fixture);
    final r = d.rendition();
    final blocks = mdParseBlocks(r.markdown);
    expect(blocks.where((b) => b.kind == MdBlockKind.question), hasLength(1));
    expect(
      blocks.where(
        (b) => b.kind == MdBlockKind.comment && b.text.contains('C-1'),
      ),
      hasLength(1),
    );
    expect(blocks.where((b) => b.text.contains('{@bob ')), isNotEmpty);
    // Loading and saving untouched gives the same YAML.
    expect(d.yaml(), fixture);
  }, skip: skip);

  String sectionOf(SpecMarkdownRendition r, MdBlock b) =>
      r.pathAtLine(b.startLine + 1) ?? '';

  /// Every value but [except] is unchanged between [before] and [after].
  void othersUnchanged(String before, String after, MdSpecValue except) {
    final a = MdSpecYamlDocument.load(model, before);
    final b = MdSpecYamlDocument.load(model, after);
    final av = {for (final (w, t) in a.values()) '$w': t};
    final bv = {for (final (w, t) in b.values()) '$w': t};
    expect(bv.keys.toSet(), av.keys.toSet());
    for (final k in av.keys) {
      if (k == '$except') {
        expect(bv[k], isNot(av[k]));
      } else {
        expect(bv[k], av[k], reason: k);
      }
    }
  }

  test('ROUTE2-Y2 a mark decided on the rendition, written into the YAML', () {
    final d = MdSpecYamlDocument.load(model, fixture);
    final r = d.rendition();
    final block = mdParseBlocks(r.markdown).firstWhere(
      (b) => b.kind == MdBlockKind.paragraph && b.text.contains('{@bob '),
    );
    final mark = mdInlineSegments(
      block.text,
    ).firstWhere((s) => s.mark?.isChange ?? false).mark!;
    final where = d.valueOf(block.text, section: sectionOf(r, block))!;
    final result = d.decide(
      block.text,
      (t) => mdDecideMark(t, mark, MdMarkDecision.accept),
      section: sectionOf(r, block),
    );
    expect(result.ok, isTrue);
    final yaml = d.yaml();
    expect(yaml, isNot(contains('{@bob ')));
    othersUnchanged(fixture, yaml, where);
  }, skip: skip);

  test('ROUTE2-Y3 a passage commented on the rendition, in the YAML', () {
    final d = MdSpecYamlDocument.load(model, fixture);
    final r = d.rendition();
    final block = mdParseBlocks(r.markdown).firstWhere(
      (b) =>
          b.kind == MdBlockKind.paragraph &&
          !b.text.contains('{') &&
          b.text.length > 80 &&
          d.valueOf(b.text, section: sectionOf(r, b)) != null,
    );
    final where = d.valueOf(block.text, section: sectionOf(r, block))!;
    final words = block.text.split(' ');
    final passage = words.take(3).join(' ');
    final result = d.decide(
      block.text,
      (t) => mdCommentPassage(
        t,
        start: 0,
        end: passage.length,
        comment: 'Too vague.',
        author: 'alice',
        at: '2026-11-19T11:00+01:00',
      ),
      section: sectionOf(r, block),
    );
    expect(result.ok, isTrue);
    final yaml = d.yaml();
    expect(
      yaml,
      contains('{==$passage==}{>>Too vague.<<}{@alice 2026-11-19T11:00+01:00}'),
    );
    othersUnchanged(fixture, yaml, where);
    final m = MdSpecYamlDocument.load(
      model,
      yaml,
    ).annotations.listMarks().where((m) => m.comment == 'Too vague.');
    expect(m.single.authors, ['alice']);
  }, skip: skip);

  test('ROUTE2-Y4 a question answered on the rendition, in the YAML', () {
    final d = MdSpecYamlDocument.load(model, fixture);
    final r = d.rendition();
    final block = mdParseBlocks(
      r.markdown,
    ).firstWhere((b) => b.kind == MdBlockKind.question);
    final where = d.valueOf(block.text, section: sectionOf(r, block))!;
    final result = d.decide(
      block.text,
      mdAnswerDecision(block.question!.id, '(a) yes'),
      section: sectionOf(r, block),
    );
    expect(result.ok, isTrue);
    final yaml = d.yaml();
    othersUnchanged(fixture, yaml, where);
    final q = MdSpecYamlDocument.load(
      model,
      yaml,
    ).annotations.list().firstWhere((a) => a.id == 'PQ-1');
    expect(q.answer, '(a) yes');
  }, skip: skip);
}
