/// woneprpd63 — a heading that had to be clamped is not a level-6 heading.
///
/// D5 §6: `min(H + n, 6)`, and a heading deeper than that renders as a bold
/// paragraph. The two are one rule, and the second half is the only signal a
/// reader has that the hierarchy went deeper than it could be shown.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

String id(int n) => 'd6300000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

/// A chain: section 1 holds section 2 holds section 3 … [depth] deep, each a
/// container named `Level <n>`.
WebworkDocument chain(int depth) {
  final doc = WebworkDocument(rootId: id(1));
  for (var n = 1; n <= depth; n++) {
    doc.attachSection(WebworkSection(
      id: id(n),
      headline: 'Level $n',
      type: WebworkSectionType.container,
      children: [
        if (n < depth) WebworkChild(ref: WebworkRef(sectionId: id(n + 1))),
      ],
    ));
  }
  return doc;
}

void main() {
  group('WONEPRPD63 the rule, as one value', () {
    test('1: up to six a heading is a heading at its level [0930]', () {
      for (var level = 1; level <= 6; level++) {
        final rebased = WebworkRebasedHeading.at(level);
        expect(rebased.level, level);
        expect(rebased.clamped, isFalse);
      }
    });

    test('2: past six it is clamped, whatever it was clamped from [0930]', () {
      for (final level in [7, 8, 9, 40]) {
        final rebased = WebworkRebasedHeading.at(level);
        expect(rebased.level, 6);
        expect(rebased.clamped, isTrue);
      }
    });

    test(
        '3: an honest six and a clamped six are different values, with the '
        'same level [0930]', () {
      final honest = WebworkRebasedHeading.under(3, 3);
      final clamped = WebworkRebasedHeading.under(3, 6);
      expect(honest.level, clamped.level);
      expect(honest, isNot(clamped));
      expect('$honest', 'heading 6');
      expect('$clamped', 'bold paragraph (clamped to 6)');
    });

    test('4: host and local level add [0930]', () {
      expect(WebworkRebasedHeading.under(0, 1), WebworkRebasedHeading.at(1));
      expect(WebworkRebasedHeading.under(2, 3), WebworkRebasedHeading.at(5));
      expect(WebworkRebasedHeading.under(5, 2).clamped, isTrue);
    });
  });

  group('WONEPRPD63 what is exported', () {
    late String html;
    late String text;

    setUpAll(() {
      final doc = chain(8);
      html = webworkRenderPrint(
        document: doc,
        rootId: id(1),
        request: const WebworkPrintRequest(),
        printedAt: DateTime.utc(2026, 9, 30),
      ).html;
      text = webworkRenderClipboard(document: doc, rootId: id(1)).text;
    });

    test('5: levels one to six are headings at their level [0930]', () {
      for (var n = 1; n <= 6; n++) {
        expect(html, contains('<h$n>Level $n</h$n>'));
      }
    });

    test(
        '6: the seventh and eighth are bold paragraphs, and are not level-6 '
        'headings [0930]', () {
      for (final n in [7, 8]) {
        expect(html, contains('<p><strong>Level $n</strong></p>'));
        expect(html, isNot(contains('<h6>Level $n</h6>')));
      }
      expect('<h6>'.allMatches(html), hasLength(1),
          reason: 'one heading landed on six; two were deeper');
    });

    test('7: the plain-text flavor draws the same line [0930]', () {
      expect(text, contains('###### Level 6'));
      expect(text, contains('**Level 7**'));
      expect(text, contains('**Level 8**'));
      expect(text, isNot(contains('# Level 7')));
    });
  });
}
