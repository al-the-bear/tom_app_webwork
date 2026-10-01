/// woneqr15 — the D34 §4.5 gate harness, run small.
///
/// The full-scale run is `tool/formula_backend_benchmark.dart`; at 10 000
/// cells it is a measurement, not a test. This keeps the harness honest: it
/// measures both backends, they compute the same answer, and the report judges
/// all five gates.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

import 'support/d34_benchmark.dart';

void main() {
  test('WONEQR15-B1: the gate measures both backends and judges G1–G5',
      () async {
    const small = D34Workload(chains: 10, depth: 12, edits: 20);
    final report = await runD34Gate(
      D4rtFormulaBackend(),
      differentialGreen: true,
      workload: small,
    );
    expect(report.native.backend, 'native');
    expect(report.candidate.backend, 'd4rt');
    expect(report.candidate.checksum, report.native.checksum);
    expect(report.native.checksum, isA<FormulaNumber>());
    expect(report.candidate.edits, hasLength(20));
    expect(report.gates.map((g) => g.gate), ['G1', 'G2', 'G3', 'G4', 'G5']);
    expect(report.render(), contains('Verdict:'));
  });

  test('WONEQR15-B2: G5 fails when the differential suite is not green',
      () async {
    final report = await runD34Gate(
      const NativeFormulaBackend(),
      differentialGreen: false,
      workload: const D34Workload(chains: 2, depth: 3, edits: 2),
    );
    expect(report.gates.last.passed, isFalse);
    expect(report.promotable, isFalse);
  });

  test('WONEQR15-B3: the gate workload is the §4.5 shape', () {
    expect(D34Workload.gate.formulaCells, 10000);
    expect(D34Workload.gate.depth, greaterThanOrEqualTo(100));
    expect(D34Workload.gate.edits, 1000);
  });
}
