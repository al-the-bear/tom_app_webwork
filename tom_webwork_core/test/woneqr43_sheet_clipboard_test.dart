/// woneqr43 — the core half of the D7 grid affordances: copy, paste and fill
/// with reference shifting (§2.2, §5.4), clearing a section cell (§5.2), and
/// the row-height and column-width writes (§6). Every write is one undo
/// entry.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _root1 = '00000000-0000-4000-8000-000000430001';
const _sheetA = '00000000-0000-4000-8000-0000004300a1';
const _sheetB = '00000000-0000-4000-8000-0000004300b1';
const _text = '00000000-0000-4000-8000-0000004300c1';
const _root2 = '00000000-0000-4000-8000-000000430002';
const _sheetT = '00000000-0000-4000-8000-0000004300d1';

const _locator1 = 'books/one.webwork';
const _locator2 = 'books/two.webwork';

CellAddress at(String a1) => CellAddress.parse(a1);
CellRect rect(String text) => CellRect.parse(text);

WebworkSection sheet(String id, Map<String, Object?> cells,
        {int columns = 3}) =>
    WebworkSection(
      id: id,
      headline: 'Sheet ${id.substring(id.length - 2)}',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          for (var c = 0; c < columns; c++)
            {'key': CellAddress.lettersFromColumnIndex(c)},
        ],
        'cells': cells,
      },
    );

WebworkSection note() => WebworkSection(
      id: _text,
      headline: 'Note',
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'id': 'p1',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Shared words'},
              ],
            },
          },
        ],
      },
    );

WebworkDocument document(String rootId, List<WebworkSection> sections,
        {Map<String, List<WebworkChild>> children = const {}}) =>
    WebworkDocument.of(rootId: rootId, sections: [
      WebworkSection(
        id: rootId,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: [
          for (final s in sections) WebworkChild(ref: WebworkRef(sectionId: s.id)),
        ],
      ),
      for (final s in sections)
        children.containsKey(s.id)
            ? WebworkSection(
                id: s.id,
                headline: s.headline,
                type: s.type,
                content: s.content,
                children: children[s.id],
              )
            : s,
    ]);

Map<String, Object?>? cellOf(WebworkSection section, String a1) =>
    ((section.content['cells'] as Map?)?[a1] as Map?)?.cast<String, Object?>();

void main() {
  group('§2.2 — shifting a formula', () {
    test('WONEQR43-1: relative parts move by the offset, `\$` parts stay '
        '[1003]', () {
      expect(
        webworkShiftFormula(r'=A1+$B1+C$1+$D$1', columns: 1, rows: 2),
        r'=B3+$B3+D$1+$D$1',
      );
      expect(
        webworkShiftFormula(r'=SUM(A1:B2)*$A$1', columns: 0, rows: 3),
        r'=SUM(A4:B5)*$A$1',
      );
      // Up and left too.
      expect(webworkShiftFormula('=C3', columns: -2, rows: -2), '=A1');
    });

    test('WONEQR43-2: a reference moved off the sheet is #REF!; a range '
        'is #REF! when a corner is [1003]', () {
      expect(webworkShiftFormula('=A1+B2', columns: -1, rows: 0), '=#REF!+A2');
      expect(
        webworkShiftFormula('=SUM(A1:B2)', columns: 0, rows: -1),
        '=SUM(#REF!)',
      );
      expect(webworkShiftFormula(r'=$A1', columns: -1, rows: 0), r'=$A1');
    });

    test('WONEQR43-3: a range turned inside out by one fixed corner is put '
        'back in order with its markers [1003]', () {
      expect(
        webworkShiftFormula(r'=SUM(A1:$B1)', columns: 2, rows: 0),
        r'=SUM($B1:C1)',
      );
    });

    test('WONEQR43-4: a cross-section reference shifts like a local one and '
        'keeps its sheet; an unparseable or unmoved formula is untouched '
        '[1003]', () {
      expect(
        webworkShiftFormula("='#$_sheetA'!A1*2", columns: 0, rows: 1),
        "='#$_sheetA'!A2*2",
      );
      expect(webworkShiftFormula('=SUM(A1', columns: 1, rows: 1), '=SUM(A1');
      expect(webworkShiftFormula('=A1 + 1', columns: 0, rows: 0), '=A1 + 1');
    });
  });

  group('§5.4 — copy', () {
    test('WONEQR43-5: the text flavor is the computed values — one cell bare, '
        'a range as the projection\'s table, a section cell as its text '
        '[1003]', () {
      final doc = document(_root1, [
        sheet(_sheetA, {
          'A1': {'value': 2},
          'B1': {'formula': '=A1*21'},
          'A2': {r'$ref': '#$_text'},
        }),
        note(),
      ]);
      final a = doc.sections[_sheetA]!;
      expect(webworkCopySheetCells(a, rect('B1')).text, '42');
      final range = webworkCopySheetCells(a, rect('A1:B2'));
      expect(range.text, '| 2 | 42 |\n| Shared words |  |');
      expect(range.cells.keys, unorderedEquals([at('A1'), at('B1'), at('A2')]));
      expect(range.cells[at('B1')]!.formula, '=A1*21',
          reason: 'the clip carries the source, not the value');
    });
  });

  group('§5.4 — text from outside', () {
    test('WONEQR43-16: tab-separated text and the copy\'s own table both read '
        'back as typed entries [1003]', () {
      final tsv = webworkSheetClipFromText('1\t=A1*2\nx\t\n', at: at('B2'));
      expect(tsv.source.encode(), 'B2:C3');
      expect(tsv.cells[at('B2')]!.value, 1);
      expect(tsv.cells[at('C2')]!.formula, '=A1*2');
      expect(tsv.cells[at('B3')]!.value, 'x');
      expect(tsv.cells.containsKey(at('C3')), isFalse);

      final table =
          webworkSheetClipFromText('| 2 | a \\| b |\n| --- | --- |\n| 3 |  |',
              at: at('A1'));
      expect(table.source.encode(), 'A1:B2');
      expect(table.cells[at('A1')]!.value, 2);
      expect(table.cells[at('B1')]!.value, 'a | b');
      expect(table.cells[at('A2')]!.value, 3);

      // Pasted where it says it goes, taken as written.
      final doc = document(_root1, [sheet(_sheetA, const {})]);
      final a = doc.sections[_sheetA]!;
      webworkPasteSheetCells(host: a, clip: tsv, at: tsv.source.topLeft);
      expect(cellOf(a, 'C2'), {'formula': '=A1*2'});
    });
  });

  group('§5.4 — paste', () {
    test('WONEQR43-6: formulas shift by the offset, empty sources clear the '
        'target, and the paste is one undo entry [1003]', () {
      final doc = document(_root1, [
        sheet(_sheetA, {
          'A1': {'value': 1},
          'B1': {'formula': r'=A1+$A$1'},
          'B3': {'value': 'overwritten'},
          'C2': {'value': 'kept'},
        }),
      ]);
      final a = doc.sections[_sheetA]!;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      final clip = webworkCopySheetCells(a, rect('A1:B1'));
      // A1 is a value and B1 a formula; A1:B1 lands on A3:B3.
      final written =
          webworkPasteSheetCells(host: a, clip: clip, at: at('A3'));
      expect(written.encode(), 'A3:B3');
      expect(cellOf(a, 'A3'), {'value': 1});
      expect(cellOf(a, 'B3'), {'formula': r'=A3+$A$1'});
      expect(cellOf(a, 'C2'), {'value': 'kept'});
      expect(stack.undoCount, 1);

      final empty = webworkCopySheetCells(a, rect('C1'));
      webworkPasteSheetCells(host: a, clip: empty, at: at('C2'));
      expect(cellOf(a, 'C2'), isNull, reason: 'an empty cell pastes as empty');
      expect(stack.undoCount, 2);
    });

    test('WONEQR43-7: undo takes the whole paste back [1003]', () async {
      final doc = document(_root1, [
        sheet(_sheetA, {'A1': {'formula': '=B1'}, 'A2': {'value': 'x'}}),
      ]);
      final a = doc.sections[_sheetA]!;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      webworkPasteSheetCells(
        host: a,
        clip: webworkCopySheetCells(a, rect('A1:A2')),
        at: at('B1'),
      );
      expect(cellOf(a, 'B1'), {'formula': '=C1'});
      expect(cellOf(a, 'B2'), {'value': 'x'});
      await stack.undo();
      expect(cellOf(a, 'B1'), isNull);
      expect(cellOf(a, 'B2'), isNull);
      expect(stack.undoCount, 0);
    });

    test('WONEQR43-8: a section cell pastes as another transclusion — in the '
        'same sheet no new slot, in another sheet an embedded slot, both in '
        'one undo entry [1003]', () async {
      final doc = document(
        _root1,
        [
          sheet(_sheetA, {'A1': {r'$ref': '#$_text'}}),
          sheet(_sheetB, const {}),
          note(),
        ],
        children: {
          _sheetA: [
            const WebworkChild(ref: WebworkRef(sectionId: _text), embedded: true),
          ],
        },
      );
      final a = doc.sections[_sheetA]!;
      final b = doc.sections[_sheetB]!;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      final clip = webworkCopySheetCells(a, rect('A1'));

      webworkPasteSheetCells(host: a, clip: clip, at: at('B2'));
      expect(cellOf(a, 'B2'), {r'$ref': '#$_text'});
      expect(a.children, hasLength(1));
      expect(doc.sections.length, 4, reason: 'shared, not copied');

      webworkPasteSheetCells(host: b, clip: clip, at: at('C3'));
      expect(cellOf(b, 'C3'), {r'$ref': '#$_text'});
      expect(b.children.single,
          const WebworkChild(ref: WebworkRef(sectionId: _text), embedded: true));
      expect(stack.undoCount, 2);
      await stack.undo();
      expect(cellOf(b, 'C3'), isNull);
      expect(b.children, isEmpty);
    });

    test('WONEQR43-9: a paste that would make the sheet embed itself is '
        'refused and writes nothing [1003]', () {
      // B holds A in a cell; pasting a cell that holds B into A closes the loop.
      final doc = document(
        _root1,
        [
          sheet(_sheetA, const {}),
          sheet(_sheetB, {'A1': {r'$ref': '#$_sheetA'}}),
        ],
        children: {
          _sheetB: [
            const WebworkChild(
                ref: WebworkRef(sectionId: _sheetA), embedded: true),
          ],
        },
      );
      final a = doc.sections[_sheetA]!;
      final b = doc.sections[_sheetB]!;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      final holder = sheet(_sheetT, {'A1': {r'$ref': '#$_sheetB'}});
      final other = document(_root2, [holder]);
      final clip = webworkCopySheetCells(other.sections[_sheetT]!, rect('A1'));
      final before = Map.of(a.content);
      expect(
        () => webworkPasteSheetCells(host: a, clip: clip, at: at('A1')),
        throwsA(isA<WebworkReferenceRefused>().having(
            (r) => r.kind, 'kind', WebworkReferenceRefusal.cycle)),
      );
      expect(a.content, before);
      expect(a.children, isEmpty);
      expect(b.children, hasLength(1));
      expect(stack.undoCount, 0);
    });

    test('WONEQR43-10: into another document, locators are rebased so each '
        'reference names what it named [1003]', () {
      final one = document(_root1, [
        sheet(_sheetA, {
          'A1': {'formula': "='#$_sheetB'!\$A\$1+'two.webwork#$_sheetT'!\$A\$1"},
          'A2': {r'$ref': '#$_text'},
        }),
        sheet(_sheetB, {'A1': {'value': 1}}),
        note(),
      ]);
      final two = document(_root2, [sheet(_sheetT, {'A1': {'value': 2}})]);
      final open =
          WebworkOpenDocuments({_locator1: one, _locator2: two});
      final clip = webworkCopySheetCells(
        one.sections[_sheetA]!,
        rect('A1:A2'),
        resolver: open,
      );
      final target = two.sections[_sheetT]!;
      webworkPasteSheetCells(
        host: target,
        clip: clip,
        at: at('B1'),
        resolver: open,
      );
      expect(cellOf(target, 'B1'), {
        'formula': "='one.webwork#$_sheetB'!\$A\$1+'#$_sheetT'!\$A\$1",
      });
      expect(cellOf(target, 'B2'), {r'$ref': 'one.webwork#$_text'});
      expect(target.children.single.ref.encode(), 'one.webwork#$_text');
      // And it computes what it computed: B in one plus T itself.
      expect(
        webworkSheetEngine(target, resolver: open).valueOf(at('B1')),
        const FormulaNumber(3),
      );
    });

    test('WONEQR43-11: a paste past the last column brings the columns with '
        'it [1003]', () {
      final doc = document(_root1, [
        sheet(_sheetA, {'A1': {'value': 1}, 'B1': {'value': 2}}, columns: 2),
      ]);
      final a = doc.sections[_sheetA]!;
      webworkPasteSheetCells(
        host: a,
        clip: webworkCopySheetCells(a, rect('A1:B1')),
        at: at('D1'),
      );
      expect(
        [for (final c in a.content['columns']! as List) (c as Map)['key']],
        ['A', 'B', 'C', 'D', 'E'],
      );
      expect(cellOf(a, 'E1'), {'value': 2});
    });
  });

  group('§2.2 — fill', () {
    test('WONEQR43-12: fill down and fill right copy the first row or column '
        'with the shift, in one undo entry each [1003]', () async {
      final doc = document(_root1, [
        sheet(_sheetA, {
          'A1': {'value': 5},
          'B1': {'formula': r'=A1*$A$1'},
          'A2': {'value': 'replaced'},
        }),
      ]);
      final a = doc.sections[_sheetA]!;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);

      expect(
        webworkFillSheetCells(
            host: a, range: rect('A1:B3'), direction: WebworkSheetFill.down),
        isTrue,
      );
      expect(cellOf(a, 'A2'), {'value': 5});
      expect(cellOf(a, 'A3'), {'value': 5});
      expect(cellOf(a, 'B2'), {'formula': r'=A2*$A$1'});
      expect(cellOf(a, 'B3'), {'formula': r'=A3*$A$1'});
      expect(stack.undoCount, 1);

      expect(
        webworkFillSheetCells(
            host: a, range: rect('B1:C1'), direction: WebworkSheetFill.right),
        isTrue,
      );
      expect(cellOf(a, 'C1'), {'formula': r'=B1*$A$1'});
      expect(stack.undoCount, 2);

      // Nothing to fill: one row filled down records nothing.
      expect(
        webworkFillSheetCells(
            host: a, range: rect('A1:C1'), direction: WebworkSheetFill.down),
        isFalse,
      );
      expect(stack.undoCount, 2);

      await stack.undo();
      await stack.undo();
      expect(cellOf(a, 'A2'), {'value': 'replaced'});
      expect(cellOf(a, 'B3'), isNull);
    });
  });

  group('§5.2 / §6 — clear, heights and widths', () {
    test('WONEQR43-13: clearing a section cell empties the cell and leaves '
        'the section and its slot [1003]', () async {
      final doc = document(
        _root1,
        [
          sheet(_sheetA, {'A1': {r'$ref': '#$_text'}, 'B1': {'value': 1}}),
          note(),
        ],
        children: {
          _sheetA: [
            const WebworkChild(ref: WebworkRef(sectionId: _text), embedded: true),
          ],
        },
      );
      final a = doc.sections[_sheetA]!;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      expect(webworkClearSheetCells(a, rect('A1')), isTrue);
      expect(cellOf(a, 'A1'), isNull);
      expect(cellOf(a, 'B1'), {'value': 1});
      expect(doc.sections[_text], isNotNull);
      expect(a.children.single.ref, const WebworkRef(sectionId: _text));
      expect(webworkUnplacedEmbeds(a).single.ref.sectionId, _text,
          reason: 'still drawn — after the body, where nothing places it');
      expect(stack.undoCount, 1);
      expect(webworkClearSheetCells(a, rect('C5')), isFalse);
      expect(stack.undoCount, 1);
      await stack.undo();
      expect(cellOf(a, 'A1'), {r'$ref': '#$_text'});
    });

    test('WONEQR43-14: a row is the base height, 4x when it holds a section '
        'cell, and its override when it has one [1003]', () {
      final s = WebworkSheet(
        columns: const [WebworkSheetColumn(key: 'A')],
        cells: {
          at('A2'): FormulaCell.embedded(const WebworkRef(sectionId: _text)),
          at('A3'): FormulaCell.embedded(const WebworkRef(sectionId: _text)),
        },
        rows: [const WebworkSheetRow(row: 3, height: 30)],
      );
      expect(s.heightOf(1, base: 20), 20);
      expect(s.heightOf(2, base: 20), 80);
      expect(s.heightOf(3, base: 20), 30);
    });

    test('WONEQR43-15: a row height and a column width are written to the '
        'body, one undo entry each [1003]', () async {
      final doc = document(_root1, [sheet(_sheetA, {'A1': {'value': 1}})]);
      final a = doc.sections[_sheetA]!;
      final stack = WebworkUndoStack(doc);
      addTearDown(stack.dispose);
      expect(webworkSetSheetRowHeight(a, 2, 64), isTrue);
      expect(a.content['rows'], [
        {'key': '2', 'height': 64.0},
      ]);
      expect(webworkSetSheetColumnWidth(a, 1, 180), isTrue);
      expect((a.content['columns']! as List)[1], {'key': 'B', 'width': 180.0});
      expect(webworkSetSheetColumnWidth(a, 1, 180), isFalse,
          reason: 'the same width is no edit');
      expect(stack.undoCount, 2);
      expect(webworkSetSheetRowHeight(a, 2, null), isTrue);
      expect(a.content.containsKey('rows'), isFalse);
      await stack.undo();
      expect(a.content['rows'], isNotNull);
    });
  });
}
