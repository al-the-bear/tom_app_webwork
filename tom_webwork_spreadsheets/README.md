# tom_webwork_spreadsheets

Webwork's **spreadsheet content type** — PlutoGrid over the §5.3 spreadsheet
body, with Webwork's own Excel-style formula engine (D7, strategy §2.3 C2):

- **`WebworkSheet` / `WebworkSheetCodec`** — the §5.3 body model. A cell holds
  **exactly one** of a literal value, a formula, or a `$ref` to an embedded
  section; the codec enforces that rule on read and emits deterministically, so
  re-encoding an untouched sheet is byte-identical.
- **`FormulaParser` / `FormulaEvaluator` / `SheetEngine`** — Excel-style
  formulas (`=A1*2`, `=SUM(A1:B3)`, `IF`, comparisons, `&` concatenation) with
  cell-reference dependency tracking, exact transitive recalculation on edit,
  and `#DIV/0!` / `#VALUE!` / `#CYCLE!` / `#NAME?` error propagation (D7 §3,
  §4).
- **`WebworkSheetGrid` / `WebworkSheetCellView`** — the PlutoGrid wiring. The
  per-cell view renders computed formula results, and a `$ref` cell renders the
  referenced **section in place** through `WebworkSectionView` — the same
  scope-aware renderer text embeds use, not a second one (§3.7).

**D34 (formula lowering)** governs the path from a parsed formula to Dart
behind a `FormulaEvaluationBackend` port. That port is not built yet: the
shipped engine is the native evaluator D34 names as the 1.0 default, and the
`D4rtFormulaBackend` sits behind D34's numbered gates G1–G5.

## Entry point

`package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart` — the only
one. It pulls in `pluto_grid` and Flutter; a consumer that just wants the model
should stay on `tom_webwork_core`.

## Example

```dart
import 'package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart';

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
```

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D7, D34; strategy §2.3 C2, §5.3).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
