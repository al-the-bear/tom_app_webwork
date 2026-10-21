/// woneqr15 — D34 §3.3 and S29 in core: a spreadsheet section's body never
/// holds the lowered form, and core names no interpreter. The lowering, the
/// memo and the port are `tom_core_formula`'s and tested there.
library;

import 'dart:io';

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

CellAddress at(String a1) => CellAddress.parse(a1);

void main() {
  group('WONEQR15-L5: the lowered form is never persisted (§3.3)', () {
    test('evaluating and lowering leave the body and its projection alone', () {
      final section = WebworkSection(
        id: '00000000-0000-4000-8000-0000000d1501',
        headline: 'Sheet',
        type: WebworkSectionType.spreadsheet,
        content: {
          'columns': const <Object?>[],
          'cells': {
            'A1': {'value': 2},
            'B1': {'formula': '=SUM(A1:A1)*2'},
          },
        },
      );
      final before = tomEmitCanonicalFragment(section.content);
      final program = FormulaProgram(
        '=SUM(A1:A1)*2',
        FormulaParser.parse('=SUM(A1:A1)*2'),
      );
      expect(program.lowered, contains('formula.rangeSum'));
      expect(
        webworkSheetEngine(section).valueOf(at('B1')),
        const FormulaNumber(4),
      );
      expect(tomEmitCanonicalFragment(section.content), before);
      expect(before, isNot(contains('formula.')));
      expect(webworkSectionPlainText(section), isNot(contains('formula.')));
    });
  });

  group('WONEQR15-P: core names no interpreter (S29)', () {
    test('core does not depend on an interpreter', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, isNot(contains('tom_d4rt')));
    });
  });
}
