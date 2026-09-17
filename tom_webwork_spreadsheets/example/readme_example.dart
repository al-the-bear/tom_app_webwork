/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
///
/// The example imports `tom_webwork_core` and not this package, which is the
/// D7/D34 split showing through rather than an oversight: the sheet model and
/// the formula engine live in core so that a headless serialize, print or
/// export can reach them, and this package is the PlutoGrid editor over them.
library;

// ignore_for_file: avoid_print

import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  final sheet = WebworkSheet(
    columns: [
      const WebworkSheetColumn(key: 'A'),
      const WebworkSheetColumn(key: 'B'),
    ],
    cells: {
      CellAddress.parse('A1'): WebworkSheetCell.value(10),
      CellAddress.parse('A2'): WebworkSheetCell.value(32),
      CellAddress.parse('B1'): WebworkSheetCell.formula('=SUM(A1:A2)'),
    },
  );

  final engine = SheetEngine(sheet);
  print(engine.valueOf(CellAddress.parse('B1'))); // 42

  // An edit recalculates exactly the dependents, and nothing else.
  engine.setValue(CellAddress.parse('A1'), 8);
  print(engine.valueOf(CellAddress.parse('B1'))); // 40
  print(engine.lastRecalculated); // [A1, B1] — the edit and its dependents
}
