/// woneqr42 — the D7 engine gaps woneqr18's conformance pass found: §2.3
/// pairs in the dependency index and a registry that carries an edit to every
/// loaded sheet that reads it, §4.3 downstream-of-cycle, §4.2 text ordering,
/// §1.1 column keys, the §7 tab-separated projection, `#ERROR!` keeping its
/// source through a save, and a linear cold load.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _root1 = '00000000-0000-4000-8000-000000420001';
const _sheetA = '00000000-0000-4000-8000-0000004200a1';
const _sheetB = '00000000-0000-4000-8000-0000004200b1';
const _root2 = '00000000-0000-4000-8000-000000420002';
const _sheetT = '00000000-0000-4000-8000-0000004200d1';

const _locator1 = 'books/one.webwork';
const _locator2 = 'books/two.webwork';

CellAddress at(String a1) => CellAddress.parse(a1);

WebworkSection sheet(String id, Map<String, Object?> cells,
        {List<Object?> columns = const []}) =>
    WebworkSection(
      id: id,
      headline: id.substring(id.length - 4),
      type: WebworkSectionType.spreadsheet,
      content: {'columns': columns, 'cells': cells},
    );

WebworkDocument document(String rootId, List<WebworkSection> sheets) =>
    WebworkDocument.of(rootId: rootId, sections: [
      WebworkSection(
        id: rootId,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: [
          for (final s in sheets) WebworkChild(ref: WebworkRef(sectionId: s.id)),
        ],
      ),
      ...sheets,
    ]);

/// Writes one cell of [section]'s stored body through the D2 §2.3 mutation
/// API — an edit as a script, an undo or a merge makes it.
void store(WebworkSection section, String a1, Map<String, Object?> cell) {
  final content = Map<String, Object?>.from(section.content);
  content['cells'] = {
    ...(content['cells']! as Map).cast<String, Object?>(),
    a1: cell,
  };
  webworkWriteContent(section, content);
}

void main() {
  group('§2.3 / §4.1 — cross-section pairs in the dependency index', () {
    test('WONEQR42-1: the index holds (sectionId, address) pairs; a reference '
        'to the own section is local [1003]', () {
      final doc = document(_root1, [
        sheet(_sheetA, {'A1': {'value': 1}, 'A2': {'value': 2}}),
        sheet(_sheetB, {
          'B1': {'formula': "='#$_sheetA'!A1*2"},
          'B2': {'formula': "=SUM('#$_sheetA'!A1:A2)"},
          'B3': {'formula': "='#$_sheetB'!B1+1"},
        }),
      ]);
      final engine = SheetEngine.forSection(doc.sections[_sheetB]!);
      expect(engine.crossDependenciesOf(at('B1')), {(_sheetA, at('A1'))});
      expect(engine.crossDependenciesOf(at('B2')),
          {(_sheetA, at('A1')), (_sheetA, at('A2'))});
      expect(engine.crossDependenciesOf(at('B3')), isEmpty);
      expect(engine.dependentsOf(at('B1')), {at('B3')});
      expect(engine.readersOf(_sheetA, [at('A2')]), {at('B2')});
      expect(engine.readersOf(_sheetA), {at('B1'), at('B2')});
      expect(engine.valueOf(at('B3')), const FormulaNumber(3));
    });

    test('WONEQR42-2: an edit in one section recalculates exactly the readers '
        'in another section of the same document [1003]', () {
      final a = sheet(_sheetA, {'A1': {'value': 1}, 'A2': {'value': 5}});
      final b = sheet(_sheetB, {
        'B1': {'formula': "='#$_sheetA'!A1*2"},
        'B2': {'formula': '=B1+1'},
        'B3': {'formula': "='#$_sheetA'!A2"},
        'B4': {'value': 7},
      });
      final doc = document(_root1, [a, b]);
      final engines = WebworkSheetEngines()..follow(_locator1, doc);
      final events = <WebworkSheetRecalculation>[];
      engines.recalculated.listen(events.add);
      final engineB = engines.engineFor(doc.sections[_sheetB]!)!;
      expect(engineB.valueOf(at('B2')), const FormulaNumber(3));

      store(doc.sections[_sheetA]!, 'A1', {'value': 10});

      expect(engineB.valueOf(at('B1')), const FormulaNumber(20));
      expect(engineB.valueOf(at('B2')), const FormulaNumber(21));
      expect(engineB.lastRecalculated, [at('B1'), at('B2')],
          reason: 'B3 reads A2, which did not change');
      expect(events.single.sectionId, _sheetB);
      expect(events.single.addresses, {at('B1'), at('B2')});
      engines.dispose();
    });

    test('WONEQR42-3: an edit made through an engine (as the grid makes it) '
        'reaches a sheet in another document, by its relative locator, and on '
        'down a chain of sheets [1003]', () {
      final a = sheet(_sheetA, {'A1': {'value': 1}});
      final b = sheet(_sheetB, {'B1': {'formula': "='#$_sheetA'!A1+1"}});
      final doc1 = document(_root1, [a, b]);
      // The second document reads B — which reads A — by the locator relative
      // to itself (format spec §4.1).
      final t = sheet(_sheetT, {'A1': {'formula': "='one.webwork#$_sheetB'!B1*10"}});
      final doc2 = document(_root2, [t]);
      final open = <String, WebworkDocument>{_locator1: doc1, _locator2: doc2};
      final engines = WebworkSheetEngines(resolver: WebworkOpenDocuments(open))
        ..follow(_locator1, doc1)
        ..follow(_locator2, doc2);
      final engineT = engines.engineFor(doc2.sections[_sheetT]!)!;
      expect(engineT.valueOf(at('A1')), const FormulaNumber(20));

      final engineA = engines.engineFor(doc1.sections[_sheetA]!)!;
      engineA.setRaw(at('A1'), '4');
      // Not yet stored: nothing has been said to the other sheets.
      expect(engineT.valueOf(at('A1')), const FormulaNumber(20));
      const WebworkSheetCodec()
          .storeSheetInSection(doc1.sections[_sheetA]!, engineA.sheet);

      expect(engines.engineFor(doc1.sections[_sheetB]!)!.valueOf(at('B1')),
          const FormulaNumber(5));
      expect(engineT.valueOf(at('A1')), const FormulaNumber(50));
      engines.dispose();
    });

    test('WONEQR42-4: following and unfollowing a document re-reads the sheets '
        'that reference it; a deleted section reads #REF! [1003]', () {
      final t = sheet(_sheetT, {'A1': {'value': 3}});
      final doc2 = document(_root2, [t]);
      final b = sheet(_sheetB, {'B1': {'formula': "='two.webwork#$_sheetT'!A1"}});
      final doc1 = document(_root1, [b]);
      final open = <String, WebworkDocument>{_locator1: doc1};
      final engines = WebworkSheetEngines(resolver: WebworkOpenDocuments(open))
        ..follow(_locator1, doc1);
      final engineB = engines.engineFor(doc1.sections[_sheetB]!)!;
      expect(engineB.valueOf(at('B1')), FormulaError.ref);

      open[_locator2] = doc2;
      engines.follow(_locator2, doc2);
      expect(engineB.valueOf(at('B1')), const FormulaNumber(3));

      open.remove(_locator2);
      engines.unfollow(_locator2);
      expect(engineB.valueOf(at('B1')), FormulaError.ref);

      open[_locator2] = doc2;
      engines.follow(_locator2, doc2);
      doc2.detachSection(_sheetT);
      expect(engineB.valueOf(at('B1')), FormulaError.ref);
      engines.dispose();
    });

    test('WONEQR42-5: a cycle across sections is #CYCLE! in both, and breaking '
        'it recovers both on the same edit [1003]', () {
      final a = sheet(_sheetA, {'A1': {'formula': "='#$_sheetB'!B1+1"}});
      final b = sheet(_sheetB, {'B1': {'formula': "='#$_sheetA'!A1"}});
      final doc = document(_root1, [a, b]);
      final engines = WebworkSheetEngines()..follow(_locator1, doc);
      final engineA = engines.engineFor(doc.sections[_sheetA]!)!;
      final engineB = engines.engineFor(doc.sections[_sheetB]!)!;
      expect(engineA.valueOf(at('A1')), FormulaError.cycle);
      expect(engineB.valueOf(at('B1')), FormulaError.cycle);

      store(doc.sections[_sheetB]!, 'B1', {'value': 4});
      expect(engineA.valueOf(at('A1')), const FormulaNumber(5));
      expect(engineB.valueOf(at('B1')), const FormulaNumber(4));
      engines.dispose();
    });
  });

  group('§4.3 — downstream of a cycle', () {
    test('WONEQR42-6: every cell downstream of a cycle is #CYCLE!, even where '
        'IF skips the branch; a non-member reading none of it is not [1003]',
        () {
      final engine = SheetEngine(WebworkSheet(columns: const [], cells: {
        at('A1'): WebworkSheetCell.formula('=A2+1'),
        at('A2'): WebworkSheetCell.formula('=A1'),
        at('B1'): WebworkSheetCell.formula('=IF(TRUE,1,A1)'),
        at('B2'): WebworkSheetCell.formula('=B1*2'),
        at('C1'): WebworkSheetCell.formula('=IF(TRUE,1,2)'),
        at('C2'): WebworkSheetCell.value(9),
      }));
      for (final a1 in ['A1', 'A2', 'B1', 'B2']) {
        expect(engine.valueOf(at(a1)), FormulaError.cycle, reason: a1);
        expect(engine.isCyclic(at(a1)), isTrue, reason: a1);
      }
      expect(engine.valueOf(at('C1')), const FormulaNumber(1));
      expect(engine.isCyclic(at('C1')), isFalse);

      engine.setValue(at('A2'), 3);
      expect(engine.valueOf(at('A1')), const FormulaNumber(4));
      expect(engine.valueOf(at('B1')), const FormulaNumber(1));
      expect(engine.valueOf(at('B2')), const FormulaNumber(2));
      expect(engine.isCyclic(at('B2')), isFalse);

      engine.setFormula(at('A2'), '=A1');
      expect(engine.valueOf(at('B2')), FormulaError.cycle,
          reason: 'restoring the cycle taints downstream again');
    });

    test('WONEQR42-7: a sheet downstream of a cycle in another sheet is '
        '#CYCLE! even where IF skips the read [1003]', () {
      final a = sheet(_sheetA, {
        'A1': {'formula': '=A2'},
        'A2': {'formula': '=A1'},
        'A3': {'formula': '=IF(TRUE,0,A1)'},
      });
      final b = sheet(_sheetB, {
        'B1': {'formula': "=IF(TRUE,1,'#$_sheetA'!A1)"},
        'B2': {'formula': "='#$_sheetA'!A3"},
        'B3': {'value': 2},
      });
      final doc = document(_root1, [a, b]);
      final engine = SheetEngine.forSection(doc.sections[_sheetB]!);
      expect(engine.valueOf(at('B1')), FormulaError.cycle);
      expect(engine.valueOf(at('B2')), FormulaError.cycle,
          reason: 'A3 is downstream of the cycle in its own sheet');
      expect(engine.valueOf(at('B3')), const FormulaNumber(2));
    });
  });

  group('§4.2 — text comparison', () {
    FormulaValue eval(String formula, [Map<String, Object?> cells = const {}]) {
      final engine = SheetEngine(WebworkSheet(columns: const [], cells: {
        for (final MapEntry(:key, :value) in cells.entries)
          at(key): WebworkSheetCell.value(value),
        at('Z1'): WebworkSheetCell.formula(formula),
      }));
      return engine.valueOf(at('Z1'));
    }

    test('WONEQR42-8: <, <=, >, >= compare text case-insensitively when either '
        'side is non-numeric [1003]', () {
      expect(eval('="apple"<"BANANA"'), FormulaBoolean.yes);
      expect(eval('="Apple">"apple"'), FormulaBoolean.no);
      expect(eval('="Apple">="apple"'), FormulaBoolean.yes);
      expect(eval('="b"<="A"'), FormulaBoolean.no);
      expect(eval('=A1<1', {'A1': 'x'}), FormulaBoolean.no);
      expect(eval('=A1>A2', {'A1': 'x', 'A2': 2}), FormulaBoolean.yes);
      // Numeric strings still compare as numbers.
      expect(eval('=A1>10', {'A1': '7'}), FormulaBoolean.no);
      expect(eval('="10"<"9"'), FormulaBoolean.no);
      // An error still wins.
      expect(eval('=(1/0)<"a"'), FormulaError.div0);
    });

    test('WONEQR42-9: "" escapes a quote inside compared text, and <> is the '
        'case-insensitive negation of = [1003]', () {
      expect(eval('="say ""a"""<"say ""b"""'), FormulaBoolean.yes);
      expect(eval('="a""b"="A""B"'), FormulaBoolean.yes);
      expect(eval('="a""b"<>"A""B"'), FormulaBoolean.no);
      expect(eval('="abc"<>"ABC"'), FormulaBoolean.no);
      expect(eval('="abc"<>"abd"'), FormulaBoolean.yes);
      expect(eval('=LEN("""")'), const FormulaNumber(1));
    });
  });

  group('§1.1 — column keys', () {
    test('WONEQR42-10: column keys are validated against their positions; a '
        'mismatch is a format error naming the section [1003]', () {
      const codec = WebworkSheetCodec();
      final good = sheet(_sheetA, {}, columns: [
        {'key': 'A'},
        {'key': 'B', 'width': 80},
      ]);
      expect(codec.sheetFromSection(good).columns.map((c) => c.key), ['A', 'B']);

      final bad = sheet(_sheetB, {}, columns: [
        {'key': 'A'},
        {'key': 'C'},
      ]);
      expect(
        () => codec.sheetFromSection(bad),
        throwsA(isA<WebworkFormatException>()
            .having((e) => e.sectionId, 'sectionId', _sheetB)
            .having((e) => e.message, 'message', contains('"C"'))),
      );
    });
  });

  group('§7 — plain-text projection', () {
    test('WONEQR42-11: values and formula sources, row-major and '
        'tab-separated; section cells contribute nothing [1003]', () {
      final section = sheet(_sheetA, {
        'B2': {'formula': '=A2*2'},
        'A1': {'value': 'Item'},
        'B1': {'value': 'Cost'},
        'A2': {'value': 'Tea'},
        'A3': {
          r'$ref': '#$_sheetB',
        },
        'C3': {'value': 4.0},
        'A5': {'value': true},
      });
      expect(
        webworkSectionPlainText(section),
        'Item\tCost\nTea\t=A2*2\n\t\t4\n\nTRUE',
      );
    });
  });

  group('§2.1 — #ERROR! keeps its source', () {
    test('WONEQR42-12: a formula reading #ERROR! keeps both sources through a '
        'save and a reload [1003]', () async {
      final doc = document(_root1, [
        sheet(_sheetA, {
          'A1': {'formula': '=(1+'},
          'A2': {'formula': '=A1*2'},
        }),
      ]);
      final engine = SheetEngine.forSection(doc.sections[_sheetA]!);
      expect(engine.valueOf(at('A1')), FormulaError.generic);
      expect(engine.valueOf(at('A2')), FormulaError.generic);

      final medium = TomMemoryBundleMedium();
      await const WebworkBundleStore().save(doc, medium);
      final back = await const WebworkBundleStore().load(medium);
      final cells = back.sections[_sheetA]!.content['cells']! as Map;
      expect((cells['A1']! as Map)['formula'], '=(1+');
      expect((cells['A2']! as Map)['formula'], '=A1*2');
      final reloaded = SheetEngine.forSection(back.sections[_sheetA]!);
      expect(reloaded.valueOf(at('A2')), FormulaError.generic);
      reloaded.setFormula(at('A1'), '=(1+2)');
      expect(reloaded.valueOf(at('A2')), const FormulaNumber(6));
    });
  });

  group('load cost', () {
    test('WONEQR42-13: a chain far deeper than the call stack allows loads, '
        'with the right values — the load is one iterative pass [1003]', () {
      const depth = 30000;
      final cells = <CellAddress, WebworkSheetCell>{
        at('A1'): WebworkSheetCell.value(0),
        for (var row = 2; row <= depth; row++)
          CellAddress(0, row): WebworkSheetCell.formula('=A${row - 1}+1'),
      };
      final engine = SheetEngine(WebworkSheet(columns: const [], cells: cells));
      expect(engine.valueOf(CellAddress(0, depth)),
          const FormulaNumber(depth - 1));
      engine.setValue(at('A1'), 10);
      expect(engine.valueOf(CellAddress(0, depth)),
          const FormulaNumber(depth + 9));
    });
  });
}
