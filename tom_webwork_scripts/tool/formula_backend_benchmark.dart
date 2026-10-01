/// The D34 §4.5 promotion gate for `D4rtFormulaBackend`, at full scale.
///
/// ```bash
/// dart run tool/formula_backend_benchmark.dart            # the report
/// dart run tool/formula_backend_benchmark.dart --strict   # exit 1 unless promotable
/// ```
///
/// Measures G1–G4 with the native backend as the same-run control and takes G5
/// from the §4.4 corpus, run here through both backends rather than read from a
/// previous test run — a gate verdict must not depend on which suite somebody
/// ran last. Run it on the D3 reference hardware before proposing a promotion;
/// a number from a faster machine flatters the candidate, which is why the
/// control is measured beside it.
library;

import 'dart:io';

import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

import '../test/support/d34_benchmark.dart';
import '../test/support/d34_corpus.dart';

Future<void> main(List<String> args) async {
  final strict = args.contains('--strict');
  final candidate = D4rtFormulaBackend();

  final corpus = D34Corpus.load(File('test/data/d34_differential_corpus.yaml'));
  final disagreements = [
    for (final row in corpus.cases)
      if (corpus.evaluate(row, const NativeFormulaBackend()) != row.expected ||
          corpus.evaluate(row, candidate) !=
              corpus.evaluate(row, const NativeFormulaBackend()))
        row.id,
  ];
  if (disagreements.isNotEmpty) {
    stdout.writeln('§4.4 disagreements: ${disagreements.join(', ')}');
  }

  final report = await runD34Gate(
    candidate,
    differentialGreen: disagreements.isEmpty,
  );
  stdout.write(report.render());
  if (strict && !report.promotable) exitCode = 1;
}
