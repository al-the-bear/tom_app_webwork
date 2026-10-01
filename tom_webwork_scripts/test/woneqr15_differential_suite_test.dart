/// woneqr15 — the D34 §4.4 differential conformance suite.
///
/// Every row of `test/data/d34_differential_corpus.yaml` is evaluated by the
/// native backend and by `D4rtFormulaBackend`, through the real scheduler
/// (`SheetEngine`), and the two results must be **structurally** equal — the
/// variant and the error code, not the displayed text. The native result must
/// equal the row's `expected`: the native backend defines the D7 semantics.
///
/// It is also gate G5 of §4.5, which is why the benchmark reads this suite's
/// verdict rather than re-running the corpus.
///
/// The corpus's own coverage is asserted too (WONEQR15-D3): a suite that runs
/// every row is only as good as the rows, and a deleted row would otherwise
/// thin the check silently.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:yaml/yaml.dart';

import 'support/d34_corpus.dart';

void main() {
  final corpus = D34Corpus.load(File('test/data/d34_differential_corpus.yaml'));
  final d4rt = D4rtFormulaBackend();

  group('WONEQR15-D1: native and D4rt agree on every corpus row', () {
    for (final row in corpus.cases) {
      test('${row.id} (${row.cls})', () {
        final native = corpus.evaluate(row, const NativeFormulaBackend());
        final interpreted = corpus.evaluate(row, d4rt);
        expect(native, row.expected,
            reason: 'the native backend defines the D7 semantics');
        expect(interpreted, native,
            reason: 'a disagreement is a conformance failure of the D4rt '
                'backend (D34 §4.4)');
      });
    }
  });

  group('WONEQR15-D2: the lowered form of every row', () {
    for (final row in corpus.cases) {
      final formula = row.formula;
      if (formula == null) continue;
      test('${row.id} lowers over exactly `formula` and `currentSheet`', () {
        final lowered = webworkFormulaLowering.lower(formula);
        if (lowered == null) {
          // D34 §1.2: a source the grammar rejects is never lowered.
          expect(row.expected, const FormulaError(FormulaErrorCode.syntax));
          return;
        }
        // Strip string literals, then every identifier that is not a member
        // access must be one of the two free names (§2.1, §7).
        final code = lowered.replaceAll(RegExp(r"'(?:[^'\\]|\\.)*'"), "''");
        final free = RegExp(r'(?<![.\w])([A-Za-z_]\w*)')
            .allMatches(code)
            .map((m) => m.group(1)!)
            .where((name) => name != 'true' && name != 'false')
            .toSet();
        expect(free.difference({'formula', 'currentSheet', 'FormulaErrorCode'}),
            isEmpty,
            reason: '$formula lowered to $lowered');
      });
    }
  });

  group('WONEQR15-D3: the corpus covers what §4.4 requires', () {
    test('every one of the seven classes has rows', () {
      expect(corpus.cases.map((c) => c.cls).toSet(), {
        'catalog',
        'operator',
        'error',
        'coercion',
        'section',
        'reference',
        'short-circuit',
      });
    });

    test('every catalog function is called by a catalog row', () {
      final called = <String>{
        for (final row in corpus.cases.where((c) => c.cls == 'catalog'))
          for (final m in RegExp(r'([A-Za-z]+)\(').allMatches(row.formula!))
            m.group(1)!.toUpperCase(),
      };
      expect(webworkFormulaCatalog.keys.toSet().difference(called), isEmpty);
    });

    test('every single-range alias is exercised', () {
      final lowered = [
        for (final row in corpus.cases)
          if (row.formula != null) webworkFormulaLowering.lower(row.formula!),
      ].whereType<String>().join('\n');
      for (final alias in webworkFormulaRangeAliases.keys) {
        expect(lowered, contains('formula.$alias('), reason: alias);
      }
    });

    test('every operator is exercised by an operator row', () {
      final lowered = [
        for (final row in corpus.cases.where((c) => c.cls == 'operator'))
          webworkFormulaLowering.lower(row.formula!)!,
      ].join('\n');
      for (final member in [
        ...webworkFormulaOperatorNames.keys,
        ...webworkFormulaUnaryOperatorNames.keys,
        'power',
      ]) {
        expect(lowered, contains('formula.$member('), reason: member);
      }
    });

    test('every error token both originates and propagates', () {
      for (final code in FormulaErrorCode.values) {
        final kinds = {
          for (final row in corpus.cases.where((c) => c.cls == 'error'))
            if (row.expected == FormulaError(code)) row.kind,
        };
        expect(kinds, containsAll(['originates', 'propagates']),
            reason: code.token);
      }
    });

    test('the corpus is a data file, one row per case', () {
      final raw = loadYaml(
        File('test/data/d34_differential_corpus.yaml').readAsStringSync(),
      ) as YamlMap;
      expect((raw['cases'] as YamlList).length, corpus.cases.length);
      expect(corpus.cases.map((c) => c.id).toSet().length,
          corpus.cases.length,
          reason: 'row ids are unique');
    });
  });
}
