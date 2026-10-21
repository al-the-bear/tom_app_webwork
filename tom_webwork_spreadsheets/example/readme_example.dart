/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
///
/// The example imports `tom_webwork_core` and `tom_core_formula` and not this
/// package, which is the D7/D34 split showing through rather than an
/// oversight: the sheet model lives in core and the formula engine in
/// `tom_core_formula`, so that a headless serialize, print or export can reach
/// them, and this package is the PlutoGrid editor over them.
library;

// ignore_for_file: avoid_print

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  final sheet = WebworkSheet(
    columns: [
      const WebworkSheetColumn(key: 'A'),
      const WebworkSheetColumn(key: 'B'),
    ],
    cells: {
      CellAddress.parse('A1'): FormulaCell.value(10),
      CellAddress.parse('A2'): FormulaCell.value(32),
      CellAddress.parse('B1'): FormulaCell.formula('=SUM(A1:A2)'),
    },
  );

  final engine = SheetEngine(sheet.cells);
  print(engine.valueOf(CellAddress.parse('B1'))); // 42

  // An edit recalculates its dependents.
  engine.setValue(CellAddress.parse('A1'), 8);
  print(engine.valueOf(CellAddress.parse('B1'))); // 40
}
