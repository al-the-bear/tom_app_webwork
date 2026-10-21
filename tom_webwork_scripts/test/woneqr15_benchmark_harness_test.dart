/// woneqr15 — the D34 §4.5 gate for `D4rtFormulaBackend`, run small.
///
/// The full-scale run is `tool/formula_backend_benchmark.dart`; at 10 000
/// cells it is a measurement, not a test. The harness itself is
/// `tom_core_formula`'s and tested there; this holds that it measures the D4rt
/// backend and that the two backends compute the same answer.
library;

import 'package:test/test.dart';
import 'package:tom_core_formula/testing.dart';
import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

void main() {
  test('WONEQR15-B1: the gate measures both backends and judges G1–G5',
      () async {
    final report = await runFormulaPromotionGate(
      D4rtFormulaBackend(),
      differentialGreen: true,
      workload: const FormulaWorkload(chains: 10, depth: 12, edits: 20),
    );
    expect(report.native.backend, 'native');
    expect(report.candidate.backend, 'd4rt');
    expect(report.candidate.checksum, report.native.checksum);
    expect(report.native.checksum, isA<FormulaNumber>());
    expect(report.candidate.edits, hasLength(20));
    expect(report.gates.map((g) => g.gate), ['G1', 'G2', 'G3', 'G4', 'G5']);
  });
}
