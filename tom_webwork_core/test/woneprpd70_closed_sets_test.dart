/// woneprpd70 — D6 §2.2's blocks and §2.3's inline attributes are two closed
/// sets, and the projection is total over the first (seams S20, S33).
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

Map<String, Object?> block(String type, [String text = 'words']) => {
      'type': type,
      'data': {
        'ref': '#d7000000-0000-4000-8000-000000000009',
        'delta': [
          {'insert': text},
        ],
      },
    };

/// A `webwork_image` block D21 §2.2's one-of rule accepts. The generic
/// [block] names neither an asset nor a URL, which projects as the §2.2
/// placeholder — a different kind of block, held by woneqr11's suite.
Map<String, Object?> get validImage => {
      'type': WebworkBlockType.image.wire,
      'data': {'url': 'https://example.org/a.png', 'kind': 'bitmap'},
    };

/// A `web_embed` block D29 §9.2 accepts; the generic [block] carries no
/// mode and projects as the invalid-embed marker (woneqr57's suite).
Map<String, Object?> get validWebEmbed => {
      'type': WebworkBlockType.webEmbed.wire,
      'data': {'mode': 'iframe', 'src': 'https://www.youtube.com/embed/x'},
    };

void main() {
  const codec = WebworkRichTextCodec();

  test(
      'WONEPRPD70-C1: every block of the set reaches the projection as a '
      'block of its own kind [0930]', () {
    final kinds = {
      for (final type in WebworkBlockType.values)
        type: codec
            .project({
              'blocks': [
                switch (type) {
                  WebworkBlockType.image => validImage,
                  WebworkBlockType.webEmbed => validWebEmbed,
                  _ => block(type.wire),
                },
              ],
            })
            .map((b) => b.runtimeType)
            .toList(),
    };
    expect(kinds[WebworkBlockType.paragraph], [WebworkParagraphBlock]);
    expect(kinds[WebworkBlockType.heading], [WebworkHeadingBlock]);
    expect(kinds[WebworkBlockType.bulletedList], [WebworkListItemBlock]);
    expect(kinds[WebworkBlockType.numberedList], [WebworkListItemBlock]);
    expect(kinds[WebworkBlockType.todoList], [WebworkListItemBlock]);
    expect(kinds[WebworkBlockType.quote], [WebworkParagraphBlock]);
    expect(kinds[WebworkBlockType.divider], [WebworkDividerBlock]);
    expect(kinds[WebworkBlockType.code], [WebworkCodeBlock]);
    expect(kinds[WebworkBlockType.table], [WebworkTableBlock]);
    expect(kinds[WebworkBlockType.embed], [WebworkEmbedBlock]);
    expect(kinds[WebworkBlockType.pageBreak], [WebworkPageBreakBlock]);
    expect(kinds[WebworkBlockType.image], [WebworkImageBlock]);
    expect(kinds[WebworkBlockType.webEmbed], [WebworkWebEmbedBlock]);
    // Nothing was left out of the table above.
    expect(kinds.keys.toSet(), WebworkBlockType.values.toSet());
  });

  test(
      'WONEPRPD70-C2: a block outside the set keeps what it says, and one '
      'that says nothing contributes nothing [0930]', () {
    final blocks = codec.project({
      'blocks': [
        block('hologram', 'From a later build'),
        {'type': 'image', 'data': {'url': 'https://example.org/a.png'}},
      ],
    });
    expect(blocks, hasLength(1));
    expect(webworkSerializedBlockText(blocks.single), 'From a later build');
  });

  test(
      'WONEPRPD70-C3: the two reserved blocks are the two the specification '
      'reserves, and there is no script member in either set [0930]', () {
    expect(
      [
        for (final type in WebworkBlockType.values)
          if (type.reserved) type.wire,
      ],
      ['webwork_image', 'web_embed'],
    );
    for (final wire in [
      ...WebworkBlockType.values.map((t) => t.wire),
      ...WebworkDeltaAttribute.values.map((a) => a.wire),
    ]) {
      expect(wire, isNot(contains('script')));
    }
    expect(WebworkBlockType.tryParse('script'), isNull);
    expect(WebworkDeltaAttribute.tryParse('script'), isNull);
  });

  test(
      'WONEPRPD70-C4: an attribute of the set is read into the span, and one '
      'outside it is kept beside it [0930]', () {
    final blocks = codec.project({
      'blocks': [
        {
          'type': 'paragraph',
          'data': {
            'delta': [
              {
                'insert': 'a',
                'attributes': {
                  for (final attribute in WebworkDeltaAttribute.values)
                    attribute.wire: switch (attribute) {
                      WebworkDeltaAttribute.href => 'https://example.org',
                      WebworkDeltaAttribute.fontColor => '#112233',
                      WebworkDeltaAttribute.bgColor => '#445566',
                      _ => true,
                    },
                  'sparkle': 3,
                },
              },
            ],
          },
        },
      ],
    });
    final run = (blocks.single as WebworkParagraphBlock).runs.single;
    expect(
      [run.bold, run.italic, run.underline, run.strikethrough, run.code],
      everyElement(isTrue),
    );
    expect(run.href, 'https://example.org');
    expect(run.fontColor, '#112233');
    expect(run.bgColor, '#445566');
    expect(run.extra, {'sparkle': 3});
  });
}
