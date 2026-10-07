/// woneprpd27 — a table cell's inline formatting reaches both flavors.
///
/// `WebworkTableBlock` was the one text-carrying block of the D5 §7 stream
/// whose payload was strings, so a D6 §2.2 `table` lost in its cells what
/// every paragraph around it kept. It now carries runs per cell, on the terms
/// the other three blocks do: a plain constructor that stays `const` and costs
/// a projection of *values* nothing, and a `.rich` factory for the one
/// projection whose cells are prose.
///
/// The second half is what a cell may not contain. A Markdown table row is one
/// line and a `|` ends a cell, so the plain-text flavor escapes the pipe and
/// folds the line break — for every table, whichever projection built it.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const codec = WebworkRichTextCodec();
const html = WebworkHtmlEmitter();
const plain = WebworkPlainTextEmitter();

Map<String, Object?> run(String text, [Map<String, Object?>? attributes]) => {
      'insert': text,
      'attributes': ?attributes,
    };

/// A `text` body holding one table. Each cell is a list of paragraphs, each
/// paragraph a delta — the editor's dialect.
Map<String, Object?> table(
  List<List<List<List<Map<String, Object?>>>>> rows,
) =>
    {
      'format': webworkDocFormat,
      'blocks': [
        {
          'type': 'table',
          'data': {'colsLen': rows.first.length, 'rowsLen': rows.length},
          'children': [
            for (var r = 0; r < rows.length; r++)
              for (var c = 0; c < rows[r].length; c++)
                {
                  'type': 'table_cell',
                  'data': {'rowPosition': r, 'colPosition': c},
                  'children': [
                    for (final paragraph in rows[r][c])
                      {
                        'type': 'paragraph',
                        'data': {'delta': paragraph},
                      },
                  ],
                },
          ],
        },
      ],
    };

/// A table of one-paragraph cells.
Map<String, Object?> simple(List<List<List<Map<String, Object?>>>> rows) =>
    table([
      for (final row in rows) [for (final cell in row) [cell]],
    ]);

WebworkTableBlock blockOf(Map<String, Object?> content) =>
    codec.project(content).single as WebworkTableBlock;

String htmlOf(Map<String, Object?> content) => html.emit(codec.project(content));
String textOf(Map<String, Object?> content) =>
    plain.emitText(codec.project(content));

WebworkSection section(
  WebworkSectionType type,
  Map<String, Object?> content,
) =>
    WebworkSection(
      id: '7f3c9e21-1111-4a5b-8c6d-000000000001',
      headline: 'Figures',
      type: type,
      created: DateTime.utc(2026, 9, 29),
      modified: DateTime.utc(2026, 9, 29),
      content: content,
    );

void main() {
  group('a cell keeps its formatting', () {
    final content = simple([
      [
        [run('Name', {'bold': true})],
        [run('Source')],
      ],
      [
        [run('see '), run('the '), run('docs', {'href': 'https://e.test/d'})],
        [
          run('a'),
          run('b', {'italic': true}),
          run('c', {'code': true}),
          run('d', {'strikethrough': true}),
        ],
      ],
    ]);

    test(
        'WONEPRPD27-01: a bold phrase and a link inside a cell survive into '
        'the HTML flavor [0929]', () {
      final out = htmlOf(content);
      expect(out, contains('<td><strong>Name</strong></td><td>Source</td>'));
      expect(
        out,
        contains('<td>see the <a href="https://e.test/d">docs</a></td>'),
      );
      expect(out, contains('<td>a<em>b</em><code>c</code><s>d</s></td>'));
    });

    test(
        'WONEPRPD27-02: …and into the plain-text flavor, through the span '
        'renderer every other block uses [0929]', () {
      expect(
        textOf(content),
        '| **Name** | Source |\n'
        '| see the [docs](https://e.test/d) | a*b*`c`~~d~~ |',
      );
    });

    test(
        'WONEPRPD27-03: `rows` is still the words — the concatenation of each '
        'cell\'s runs, which is what extraction and search read [0929]', () {
      final block = blockOf(content);
      expect(block.rows, [
        ['Name', 'Source'],
        ['see the docs', 'abcd'],
      ]);
      expect(webworkSerializedBlockText(block), 'Name Source see the docs abcd');
      expect(block.runsAt(0, 0).single.bold, isTrue);
      expect(block.runsAt(1, 0).last.href, 'https://e.test/d');
    });

    test(
        'WONEPRPD27-04: adjacent runs with the same marks are one run in a '
        'cell, as they are in a paragraph (S20) [0929]', () {
      final block = blockOf(simple([
        [
          [run('a', {'bold': true}), run('b', {'bold': true}), run('c')],
        ],
      ]));
      expect(block.runsAt(0, 0).map((r) => r.text), ['ab', 'c']);
      expect(htmlOf(simple([
        [
          [run('a', {'bold': true}), run('b', {'bold': true}), run('c')],
        ],
      ])), contains('<td><strong>ab</strong>c</td>'));
    });

    test(
        'WONEPRPD27-05: two paragraphs in one cell are joined by a space that '
        'carries neither one\'s formatting [0929]', () {
      final content = table([
        [
          [
            [run('first', {'bold': true})],
            [run('second', {'italic': true})],
          ],
        ],
      ]);
      expect(blockOf(content).rows, [
        ['first second'],
      ]);
      expect(htmlOf(content),
          contains('<td><strong>first</strong> <em>second</em></td>'));
      expect(textOf(content), '| **first** *second* |');
    });

    test(
        'WONEPRPD27-06: an empty cell and a cell the body never wrote are '
        'both empty, and the grid keeps its shape [0929]', () {
      final content = <String, Object?>{
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'table',
            'data': const {'colsLen': 2},
            'children': [
              {
                'type': 'table_cell',
                'data': {
                  'rowPosition': 1,
                  'colPosition': 1,
                  'delta': [
                    run('B2', {'bold': true}),
                  ],
                },
              },
              {
                'type': 'table_cell',
                'data': {'rowPosition': 0, 'colPosition': 0, 'delta': []},
              },
            ],
          },
        ],
      };
      final block = blockOf(content);
      expect(block.rows, [
        ['', ''],
        ['', 'B2'],
      ]);
      expect(block.runsAt(0, 0), isEmpty);
      expect(block.runsAt(5, 5), isEmpty, reason: 'outside the grid');
      expect(textOf(content), '|  |  |\n|  | **B2** |');
      expect(htmlOf(content), contains('<tr><td></td><td></td></tr>'));
    });

    test(
        'WONEPRPD27-07: a header row renders its runs in <th> [0929]', () {
      final block = WebworkTableBlock.rich(
        const [
          [
            [WebworkInlineSpan('Name', bold: true)],
          ],
          [
            [WebworkInlineSpan('x')],
          ],
        ],
        hasHeader: true,
      );
      expect(
        html.emit([block]),
        contains('<thead><tr><th><strong>Name</strong></th></tr></thead>'),
      );
      expect(plain.emitText([block]), '| **Name** |\n| --- |\n| x |');
    });

    test(
        'WONEPRPD27-08: what a cell says is escaped in HTML, inside a mark '
        'as outside one [0929]', () {
      final out = htmlOf(simple([
        [
          [run('a < b', {'bold': true}), run(' & c')],
        ],
      ]));
      expect(out, contains('<td><strong>a &lt; b</strong> &amp; c</td>'));
    });
  });

  group('through the entry points a user reaches', () {
    WebworkDocument documentWith(Map<String, Object?> content) {
      final doc = WebworkDocument(rootId: '7f3c9e21-1111-4a5b-8c6d-000000000001');
      doc.attachSection(section(WebworkSectionType.text, content));
      return doc;
    }

    final content = simple([
      [
        [run('Owner', {'bold': true})],
        [run('spec', {'href': 'https://e.test/spec'})],
      ],
    ]);

    test(
        'WONEPRPD27-17: copy with formatting carries a cell\'s bold and its '
        'link in both flavors [0929]', () {
      final copied = webworkRenderClipboard(
        document: documentWith(content),
        rootId: '7f3c9e21-1111-4a5b-8c6d-000000000001',
      );
      expect(copied.html, contains('<td><strong>Owner</strong></td>'));
      expect(copied.html,
          contains('<td><a href="https://e.test/spec">spec</a></td>'));
      expect(copied.text,
          contains('| **Owner** | [spec](https://e.test/spec) |'));
    });

    test(
        'WONEPRPD27-18: print renders the same cells, and a model\'s context '
        'reads them as Markdown [0929]', () {
      final printed = webworkRenderPrint(
        document: documentWith(content),
        rootId: '7f3c9e21-1111-4a5b-8c6d-000000000001',
        request: const WebworkPrintRequest(),
      );
      expect(printed.html, contains('<td><strong>Owner</strong></td>'));
      final context = webworkRenderContext(
        document: documentWith(content),
        rootId: '7f3c9e21-1111-4a5b-8c6d-000000000001',
      );
      expect(
        context.pages.map((page) => page.text).join('\n'),
        contains('| **Owner** | [spec](https://e.test/spec) |'),
      );
    });
  });

  group('what a Markdown cell may not contain', () {
    test(
        'WONEPRPD27-09: a pipe is escaped, so a cell that contains one is '
        'still one cell [0929]', () {
      final content = simple([
        [
          [run('a | b')],
          [run('c')],
        ],
      ]);
      expect(textOf(content), r'| a \| b | c |');
      // The HTML flavor has no such rule, and the words are untouched.
      expect(htmlOf(content), contains('<td>a | b</td><td>c</td>'));
      expect(blockOf(content).rows.single, ['a | b', 'c']);
    });

    test(
        'WONEPRPD27-10: …including inside a code span and a link target, '
        'because a row is split on pipes before its inline content is read '
        '[0929]', () {
      final content = simple([
        [
          [run('a|b', {'code': true})],
          [run('x', {'href': 'https://e.test/?q=1|2'})],
        ],
      ]);
      expect(textOf(content), r'| `a\|b` | [x](https://e.test/?q=1\|2) |');
    });

    test(
        'WONEPRPD27-11: a line break becomes a space in Markdown and a <br> '
        'in HTML — never a <br> in Markdown [0929]', () {
      for (final breakAs in ['\n', '\r\n', '\r']) {
        final content = simple([
          [
            [run('one${breakAs}two', {'bold': true})],
            [run('c')],
          ],
        ]);
        final text = textOf(content);
        expect(text, '| **one two** | c |', reason: breakAs.codeUnits.toString());
        expect(text, isNot(contains('<br>')));
        expect(text.split('\n'), hasLength(1), reason: 'a row is one line');
      }
      expect(
        htmlOf(simple([
          [
            [run('one\ntwo')],
          ],
        ])),
        contains('<td>one<br>two</td>'),
      );
    });

    test(
        'WONEPRPD27-12: every row of a table has the same number of cells '
        'whatever its cells hold [0929]', () {
      final lines = textOf(simple([
        [
          [run('a|b|c')],
          [run('d\ne')],
        ],
        [
          [run('f')],
          [run('|')],
        ],
      ])).split('\n');
      // Unescaped pipes: two at the ends, one between the two cells.
      int separators(String line) =>
          RegExp(r'(?<!\\)\|').allMatches(line).length;
      expect(lines.map(separators), [3, 3]);
    });
  });

  group('the projections of values are unchanged', () {
    test(
        'WONEPRPD27-13: a sheet still projects plain cells, and its table '
        'carries no runs of its own [0929]', () {
      const codec = WebworkSheetCodec();
      final blocks = codec.project(
        codec.sheetFromSection(
          section(WebworkSectionType.spreadsheet, {
            'cells': {
              'A1': {'value': 'Item'},
              'B1': {'value': 2},
              'A2': {'value': 'Total'},
              'B2': {'formula': '=B1*21'},
            },
          }),
        ),
      );
      final block = blocks.single as WebworkTableBlock;
      expect(block.cells, isEmpty);
      expect(block.rows, [
        ['Item', '2'],
        ['Total', '42'],
      ]);
      expect(
          block.runsAt(0, 0).single.sameMarks(const WebworkInlineSpan('')),
          isTrue);
      expect(plain.emitText(blocks), '| Item | 2 |\n| Total | 42 |');
      expect(html.emit(blocks), contains('<td>Total</td><td>42</td>'));
    });

    test(
        'WONEPRPD27-14: a dataset still projects plain cells under a header '
        '[0929]', () {
      final blocks = const WebworkDatasetCodec().project(
        WebworkDataset.fromSection(
          section(WebworkSectionType.dataset, {
            'schema': [
              {'name': 'title', 'type': 'text'},
              {'name': 'count', 'type': 'number'},
            ],
            'records': [
              {'id': '00000000-0000-4000-8000-0000000000e1', 'title': 'Alpha', 'count': 3},
            ],
          }),
        ),
        headline: 'Figures',
      );
      final block = blocks.single as WebworkTableBlock;
      expect(block.cells, isEmpty);
      expect(block.hasHeader, isTrue);
      expect(plain.emitText(blocks),
          '| title | count |\n| --- | --- |\n| Alpha | 3 |');
    });

    test(
        'WONEPRPD27-15: the pipe and line-break rules are the emitter\'s, so '
        'a sheet cell holding either is made safe too [0929]', () {
      const block = WebworkTableBlock([
        ['a | b', 'two\nlines'],
      ]);
      expect(plain.emitText(const [block]), r'| a \| b | two lines |');
      expect(
        html.emit(const [block]),
        contains('<td>a | b</td><td>two<br>lines</td>'),
      );
    });

    test(
        'WONEPRPD27-16: text → spreadsheet extraction still takes the words '
        'of a formatted cell [0929]', () {
      final block = blockOf(simple([
        [
          [run('Bold', {'bold': true})],
          [run('link', {'href': 'https://e.test'})],
        ],
      ]));
      expect(block.rows.single, ['Bold', 'link']);
    });
  });
}
