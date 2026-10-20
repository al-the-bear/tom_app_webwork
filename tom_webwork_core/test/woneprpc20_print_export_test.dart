/// D5 §8 print/export and §7 clipboard — the **consumers** of the woneprpb7
/// visitor.
///
/// `woneprpb7` proved the visitor against itself. What it could not prove is
/// the half only a real backend exercises, which is what this file is for: that
/// the HTML target is genuinely standalone, that the page-break rule fires on
/// the sections §8 names and on no others, that the three chrome switches are
/// three switches, and that the two clipboard flavors come out of one walk
/// together rather than one of them winning.
///
/// The password assertions are here rather than in the flow for the reason S9
/// gives: exclusion is the *visitor's*, so what has to be shown is that no
/// backend gets a second chance at it — the emitters receive a stream in which
/// a password body was never present.
library;

import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'c2000000-0000-4a5b-8c6d-000000000001';
const idChildA = 'c2000000-0000-4a5b-8c6d-000000000002';
const idChildB = 'c2000000-0000-4a5b-8c6d-000000000003';
const idGrandchild = 'c2000000-0000-4a5b-8c6d-000000000004';
const idPassword = 'c2000000-0000-4a5b-8c6d-000000000005';
const idEmbedded = 'c2000000-0000-4a5b-8c6d-000000000006';

WebworkSection text(String id, String headline, String body) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': body},
              ],
            },
          },
        ],
      },
    );

/// The document's `<body>`, which is where markup lives.
///
/// Asserting on a bare class name would be asserting on the stylesheet too —
/// `.webwork-break-before` is *always* declared; what varies is whether a
/// section carries it — and a test that passes because a CSS rule exists is a
/// test of nothing.
String bodyOf(String html) =>
    html.substring(html.indexOf('<body>'), html.indexOf('</body>'));

/// The section ids that carry a §8 page break, in document order.
List<String> brokenPages(String html) => [
      for (final page in bodyOf(html).split('<section class="webwork-page'))
        if (page.startsWith(' webwork-break-before"'))
          RegExp(r'data-section="([^"]+)"').firstMatch(page)!.group(1)!,
    ];

WebworkDocument documentWith(List<WebworkSection> sections) {
  final document = WebworkDocument(rootId: sections.first.id);
  for (final section in sections) {
    document.attachSection(section);
  }
  return document;
}

/// Root → two children, the first of which has a child of its own. The shapes
/// §8's break rule has to tell apart: a *top-level* child starts a page, a
/// grandchild does not.
WebworkDocument nestedDocument() => documentWith([
      WebworkSection(
        id: idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idChildA)),
          WebworkChild(ref: WebworkRef(sectionId: idChildB)),
        ],
      ),
      WebworkSection(
        id: idChildA,
        headline: 'Chapter one',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idGrandchild)),
        ],
      ),
      text(idChildB, 'Chapter two', 'The second chapter.'),
      text(idGrandchild, 'Section 1.1', 'A subsection.'),
    ]);

void main() {
  group('§8 the HTML target', () {
    test(
        'WONEPRPC20-1: the output is a standalone document — no external '
        'reference of any kind [0918]', () {
      final rendering = webworkRenderPrint(
        document: nestedDocument(),
        rootId: idRoot,
        request: const WebworkPrintRequest(),
      );
      final html = rendering.html;

      expect(html, startsWith('<!DOCTYPE html>'));
      expect(html, contains('<meta charset="utf-8">'));
      expect(html, contains('<style>'));
      // The whole of "self-contained" is the absence of these. §8 asks for one
      // file because the machine it is sent to is the one machine that has
      // none of the things a reference would point at.
      expect(html, isNot(contains('<link')));
      expect(html, isNot(contains('<script')));
      expect(html, isNot(contains('href="http')));
      expect(html, isNot(contains('src="http')));
      expect(html, isNot(contains('@import')));
      expect(html, contains('Chapter one'));
      expect(html, contains('Chapter two'));
    });

    test(
        'WONEPRPC20-2: a top-level child starts a page; a grandchild and the '
        'first page do not [0918]', () {
      final html = webworkRenderPrint(
        document: nestedDocument(),
        rootId: idRoot,
        request: const WebworkPrintRequest(),
      ).html;

      // Two children, two breaks — and the root is not among them: a break
      // before the first page prints one blank sheet and nothing else.
      expect(brokenPages(html), [idChildA, idChildB]);
    });

    test(
        'WONEPRPC20-3: the shallow cut has nothing to break before, and says '
        'so by producing one page [0918]', () {
      final rendering = webworkRenderPrint(
        document: nestedDocument(),
        rootId: idRoot,
        request: const WebworkPrintRequest(
          scope: WebworkSerializeScope.thisPage,
        ),
      );
      expect(rendering.pageCount, 1);
      expect(brokenPages(rendering.html), isEmpty);
      expect(rendering.html, isNot(contains('Chapter two')));
    });

    test('WONEPRPC20-4: the three chrome switches are three [0918]', () {
      final stamp = DateTime.utc(2026, 9, 18, 10, 30);
      String render(WebworkPrintChrome chrome) => webworkRenderPrint(
            document: nestedDocument(),
            rootId: idRoot,
            request: WebworkPrintRequest(chrome: chrome),
            sectionPath: const ['Handbook'],
            printedAt: stamp,
          ).html;

      const head = '<header class="webwork-running-head">';
      const foot = '<footer class="webwork-running-foot"';

      final all = render(const WebworkPrintChrome());
      expect(bodyOf(all), contains(head));
      expect(bodyOf(all), contains(foot));
      expect(all, contains('@bottom-right'));

      final none = render(WebworkPrintChrome.none);
      expect(bodyOf(none), isNot(contains(head)));
      expect(bodyOf(none), isNot(contains(foot)));
      expect(none, isNot(contains('@bottom-right')));

      // Each one alone, because "suppressible" means individually: a single
      // chrome flag would pass both assertions above and still be wrong.
      final titleOnly =
          render(WebworkPrintChrome.none.copyWith(titleAndPath: true));
      expect(bodyOf(titleOnly), contains(head));
      expect(bodyOf(titleOnly), isNot(contains(foot)));
      expect(titleOnly, isNot(contains('@bottom-right')));

      final dateOnly =
          render(WebworkPrintChrome.none.copyWith(printDate: true));
      expect(dateOnly, contains('Printed 2026-09-18'));
      expect(bodyOf(dateOnly), isNot(contains(head)));

      final pagesOnly =
          render(WebworkPrintChrome.none.copyWith(pageNumbers: true));
      expect(pagesOnly, contains('@bottom-right'));
      expect(bodyOf(pagesOnly), isNot(contains(head)));
      expect(bodyOf(pagesOnly), isNot(contains(foot)));
    });

    test(
        'WONEPRPC20-5: the header carries the document title and the path the '
        'caller supplied [0918]', () {
      final html = webworkRenderPrint(
        document: nestedDocument(),
        rootId: idGrandchild,
        request: const WebworkPrintRequest(),
        sectionPath: const ['Handbook', 'Chapter one', 'Section 1.1'],
      ).html;
      expect(html, contains('<title>Handbook</title>'));
      expect(html, contains('Handbook › Chapter one › Section 1.1'));
    });
  });

  group('S9 — the backends get no second chance at a password', () {
    WebworkDocument documentWithPassword() => documentWith([
          WebworkSection(
            id: idRoot,
            headline: 'Handbook',
            type: WebworkSectionType.container,
            children: const [
              WebworkChild(ref: WebworkRef(sectionId: idPassword)),
            ],
          ),
          WebworkSection(
            id: idPassword,
            headline: 'Mail account',
            type: WebworkSectionType.password,
            content: {'username': 'alexis', 'password': TomProtectedValue.of('hunter2')},
          ),
        ]);

    test(
        'WONEPRPC20-6: a password reached by traversal never reaches the HTML, '
        'and the warning travels with the rendering [0918]', () {
      final rendering = webworkRenderPrint(
        document: documentWithPassword(),
        rootId: idRoot,
        request: const WebworkPrintRequest(),
      );
      expect(rendering.html, isNot(contains('hunter2')));
      expect(rendering.html, isNot(contains('alexis')));
      expect(rendering.html, contains('password section excluded'));
      // Carried, not swallowed: the flow is the only layer that can show it,
      // so a rendering that dropped it would be silent about an exclusion the
      // user needs to know happened.
      expect(rendering.warnings, hasLength(1));
      expect(rendering.warnings.single, contains('Mail account'));
    });

    test(
        'WONEPRPC20-7: the clipboard flavors exclude it too, from the same '
        'walk [0918]', () {
      final rendering = webworkRenderClipboard(
        document: documentWithPassword(),
        rootId: idRoot,
      );
      expect(rendering.html, isNot(contains('hunter2')));
      expect(rendering.text, isNot(contains('hunter2')));
      expect(rendering.warnings, hasLength(1));
    });
  });

  group('§7 the clipboard', () {
    test(
        'WONEPRPC20-8: both flavors come out of one call, in their own syntax '
        '[0918]', () {
      final rendering = webworkRenderClipboard(
        document: nestedDocument(),
        rootId: idRoot,
      );

      // HTML, and a *fragment*: a pasted <!DOCTYPE html> is not a paste, it is
      // an attachment.
      expect(rendering.html, contains('<h1>Handbook</h1>'));
      expect(rendering.html, isNot(contains('<!DOCTYPE')));
      expect(rendering.html, isNot(contains('<style>')));

      // Plain text, with the Markdown-style structure §7 names.
      expect(rendering.text, contains('# Handbook'));
      expect(rendering.text, contains('The second chapter.'));

      // Same walk: every headline in one flavor is in the other.
      for (final headline in ['Handbook', 'Chapter one', 'Chapter two']) {
        expect(rendering.html, contains(headline));
        expect(rendering.text, contains(headline));
      }
    });

    test(
        'WONEPRPC20-9: the shallow cut applies to a copy as much as to a print '
        '[0918]', () {
      final rendering = webworkRenderClipboard(
        document: nestedDocument(),
        rootId: idRoot,
        scope: WebworkSerializeScope.thisPage,
      );
      expect(rendering.text, contains('# Handbook'));
      expect(rendering.text, isNot(contains('Chapter two')));
    });
  });

  group('the rendering reports itself', () {
    test(
        'WONEPRPC20-10: the suggested file name is the section, slugged, not '
        'the document [0918]', () {
      final rendering = webworkRenderPrint(
        document: nestedDocument(),
        rootId: idChildB,
        request: const WebworkPrintRequest(),
      );
      // A user who printed two sections of one document would otherwise be
      // offered the same file name twice.
      expect(rendering.suggestedFileName, 'Chapter-two.html');
      expect(rendering.pageCount, 1);
    });

    test(
        'WONEPRPC20-11: an embedded section travels with its host page in both '
        'cuts [0918]', () {
      final document = documentWith([
        WebworkSection(
          id: idRoot,
          headline: 'Handbook',
          type: WebworkSectionType.container,
          children: const [
            WebworkChild(
              ref: WebworkRef(sectionId: idEmbedded),
              embedded: true,
            ),
            WebworkChild(ref: WebworkRef(sectionId: idChildB)),
          ],
        ),
        text(idEmbedded, 'Boilerplate', 'Transcluded text.'),
        text(idChildB, 'Chapter two', 'The second chapter.'),
      ]);

      // §8: "embedded sections always travel with their host page; children
      // only in subtree scope."
      final shallow = webworkRenderPrint(
        document: document,
        rootId: idRoot,
        request: const WebworkPrintRequest(
          scope: WebworkSerializeScope.thisPage,
        ),
      ).html;
      expect(shallow, contains('Transcluded text.'));
      expect(shallow, isNot(contains('Chapter two')));

      final deep = webworkRenderPrint(
        document: document,
        rootId: idRoot,
        request: const WebworkPrintRequest(),
      ).html;
      expect(deep, contains('Transcluded text.'));
      expect(deep, contains('Chapter two'));
    });
  });
}
