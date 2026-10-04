/// woneprpd136 — a script can read a section as a reader sees it.
///
/// `TextView.text` is a section's own words; an embed block carries none, so
/// a section that embeds another read as the prose around a silent hole. The
/// two-section case below is the one that was silently wrong: the host's
/// `expandedText` now carries the embedded section's words, through the §8
/// entry point `webworkRenderText` — the one walk, never a second — and an
/// embed that cannot be expanded is a marker naming it.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000001360';
const idHost = '00000000-0000-4000-8000-000000001361';
const idInner = '00000000-0000-4000-8000-000000001362';
const idChild = '00000000-0000-4000-8000-000000001363';
const idSecret = '00000000-0000-4000-8000-000000001364';
const idMissing = '00000000-0000-4000-8000-000000001365';

Map<String, Object?> paragraph(String id, String text) => {
  'id': id,
  'type': 'paragraph',
  'data': {
    'delta': [
      {'insert': text},
    ],
  },
};

Map<String, Object?> embed(String id, String target) => {
  'id': id,
  'type': webworkEmbedBlockType,
  'data': {webworkEmbedRefKey: '#$target'},
};

WebworkDocument doc({List<Map<String, Object?>>? hostBlocks}) =>
    WebworkDocument(rootId: idRoot)
      ..attachSection(
        WebworkSection(
          id: idRoot,
          headline: 'Root',
          type: WebworkSectionType.container,
          children: const [WebworkChild(ref: WebworkRef.section(idHost))],
        ),
      )
      ..attachSection(
        WebworkSection(
          id: idHost,
          headline: 'Host',
          type: WebworkSectionType.text,
          content: {
            'format': webworkDocFormat,
            'blocks':
                hostBlocks ??
                [
                  paragraph('b1', 'Before the embed.'),
                  embed('e1', idInner),
                  paragraph('b2', 'After the embed.'),
                ],
          },
          children: const [
            WebworkChild(ref: WebworkRef.section(idInner), embedded: true),
            // A sub-section: a page of its own, not part of the host's page.
            WebworkChild(ref: WebworkRef.section(idChild)),
          ],
        ),
      )
      ..attachSection(
        WebworkSection(
          id: idInner,
          headline: 'Inner',
          type: WebworkSectionType.text,
          content: {
            'format': webworkDocFormat,
            'blocks': [
              paragraph('i1', 'Words that live in the inner section.'),
            ],
          },
        ),
      )
      ..attachSection(
        WebworkSection(
          id: idChild,
          headline: 'Child',
          type: WebworkSectionType.text,
          content: {
            'format': webworkDocFormat,
            'blocks': [paragraph('c1', 'A separate page.')],
          },
        ),
      )
      ..attachSection(
        WebworkSection(
          id: idSecret,
          headline: 'Bank',
          type: WebworkSectionType.password,
          content: {'UserName': 'alexis', 'Password': 'hunter2'},
        ),
      );

WebworkTextContentView viewOf(WebworkDocument d) {
  final dom = WebworkDom(d, WebworkLocalDomSink(d));
  return dom.currentDocument.require(idHost).view as WebworkTextContentView;
}

void main() {
  test('WONEPRPD136-1: text is the section\'s own words; expandedText carries '
      'the embedded section\'s, in place', () {
    final view = viewOf(doc());
    expect(
      view.text,
      'Before the embed.\nAfter the embed.',
      reason: 'the section\'s own words, as the search index counts them',
    );
    expect(view.expandedLines, [
      'Before the embed.',
      'Inner',
      'Words that live in the inner section.',
      'After the embed.',
    ]);
    expect(
      view.expandedText,
      isNot(contains('A separate page.')),
      reason: 'a sub-section is a page of its own, not part of this one',
    );
    expect(
      view.expandedText,
      isNot(contains('Host')),
      reason: 'the section\'s own headline is not its text',
    );
  });

  test(
    'WONEPRPD136-2: an embed that cannot be expanded is a marker, not a gap',
    () {
      final view = viewOf(
        doc(
          hostBlocks: [
            paragraph('b1', 'Before.'),
            embed('e1', idMissing),
            paragraph('b2', 'After.'),
          ],
        ),
      );
      // The first three lines are the body in order; the fixture's embedded
      // slot for `Inner` still expands after them, which is the walk's rule.
      final lines = view.expandedLines.take(3).toList();
      expect(lines.first, 'Before.');
      expect(lines.last, 'After.');
      expect(
        lines[1],
        contains(idMissing),
        reason: 'the marker names what is missing, in the place it was',
      );
    },
  );

  test('WONEPRPD136-3: an embedded password section contributes nothing', () {
    final view = viewOf(
      doc(hostBlocks: [paragraph('b1', 'Before.'), embed('e1', idSecret)]),
    );
    final text = view.expandedText;
    expect(text, isNot(contains('hunter2')));
    expect(text, isNot(contains('alexis')));
  });

  test('WONEPRPD136-4: the entry point is the one walk print and copy use', () {
    final d = doc();
    final rendered = webworkRenderText(document: d, rootId: idHost);
    final clipboard = webworkRenderClipboard(
      document: d,
      rootId: idHost,
      scope: WebworkSerializeScope.thisPage,
    );
    for (final line in rendered.lines) {
      expect(
        clipboard.text,
        contains(line),
        reason: 'every word a script reads is in what a paste would carry',
      );
    }
  });
}
