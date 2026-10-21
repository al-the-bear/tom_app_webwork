/// woneqr15 — the D34 §4.4 differential conformance suite.
///
/// Every row of `tom_core_formula`'s conformance corpus is evaluated by the
/// native backend and by `D4rtFormulaBackend`, through the real scheduler
/// (`SheetEngine`), and the two results must be **structurally** equal — the
/// variant and the error code, not the displayed text. The native result must
/// equal the row's `expected`: the native backend defines the D7 semantics.
///
/// It is also gate G5 of §4.5, which is why the benchmark reads this suite's
/// verdict rather than re-running the corpus. The corpus's own coverage, and
/// the lowered form of every row, are `tom_core_formula`'s tests.
library;

import 'package:test/test.dart';
import 'package:tom_core_formula/testing.dart';
import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

void main() {
  final corpus = FormulaCorpus.load();
  final d4rt = D4rtFormulaBackend();

  group('WONEQR15-D1: native and D4rt agree on every corpus row', () {
    for (final row in corpus.cases) {
      test('${row.id} (${row.cls})', () {
        final native = corpus.evaluate(row, const NativeFormulaBackend());
        final interpreted = corpus.evaluate(row, d4rt);
        expect(
          native,
          row.expected,
          reason: 'the native backend defines the D7 semantics',
        );
        expect(
          interpreted,
          native,
          reason:
              'a disagreement is a conformance failure of the D4rt '
              'backend (D34 §4.4)',
        );
      });
    }
  });
}
