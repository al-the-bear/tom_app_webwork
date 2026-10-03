# tom_webwork_spreadsheets

The **Flutter half of Webwork's spreadsheet content type**, and only that half
(D7, strategy §2.3 C2):

- **`WebworkSheetGrid` / `WebworkSheetCellView`** — the PlutoGrid wiring. The
  per-cell view renders computed formula results, and a `$ref` cell renders the
  referenced **section in place** through `WebworkSectionView` — the same
  scope-aware frame text embeds use, not a second one (§3.7), so the body comes
  from the one content-view registry. The grid takes a `WebworkRenderScope`
  rather than a bare resolver: the frame needs the registry and the rooting
  document too, and §3.7 rendering recurses. A formula that reads a cell of
  **another sheet** (D7 §2.3, `='#<uuid>'!B2`) is resolved through the
  section's own document, which is what keeps a sheet extracted out of
  another computing what it computed before. A PlutoGrid lays itself out to
  fill its constraints, so where nothing bounds the grid's height — an
  embedded sheet, or a sheet in another sheet's cell — it takes its rows' own
  height, `WebworkSheetGrid.embeddedHeight(rows)`, capped at
  `maxEmbeddedHeight` above which it scrolls on its own (D6 §1).
- **Row and column commands** (D7 §5.3) — the cell's context menu: insert a
  row above or below, delete the row, insert a column left or right, delete
  the column. Each is a D7 §6 operation, handed to the render scope's
  `restructureSheet` where there is a shell (so other open documents and the
  annotation anchors follow, as one Undo) and to core's
  `webworkRestructureSheet` where there is not. A read-only grid offers none.
- **Show as Dart** (D34 §3.4) — on a formula cell the same menu offers its
  lowered Dart expression in a copyable, read-only panel
  (`showWebworkFormulaAsDart`), on read-only grids too. It is diagnostic only:
  the formula bar keeps the source and nothing is stored.
  The grid **reloads** when its section's body is rewritten by anything else —
  an undo, a merge, a script, a row operation — rather than writing back the
  copy it held.
- **Cross-sheet recalculation** (D7 §2.3) — where the render scope carries the
  shell's `WebworkSheetEngines`, the grid takes its engine from it, so an edit
  here recalculates the cells of every open sheet that reads this one, and the
  grid repaints when an edit elsewhere changed one of its own cells. Without a
  registry it builds its own engine, resolving a cross-document reference
  through the scope's open set.
- **Malformed bodies** — a body the codec refuses (a column key that is not its
  position's letters, D7 §1.1) shows the reason instead of a grid.

The **model** (`WebworkSheet` / `WebworkSheetCodec`) and the **formula engine**
(`FormulaParser` / `FormulaEvaluator` / `SheetEngine`) live in
`tom_webwork_core`, per `D-WONEPRP2-1`: a type's normative model, codec and
cross-cutting index belong to core, and only the Flutter-bearing editor belongs
to the type package.

For the spreadsheet that rule is load-bearing rather than tidy. D5 §7 requires
the serialize visitor to project a sheet as **computed values, not formulas**,
and that visitor runs headless — in export backends, print jobs and D35 agent
tools. An evaluator parked behind a widget package could not be reached from any
of them. D34's "one function library, three callers" (the sheet catalog, the
script `formula` namespace, the lowering targets) needs the identical reach.

**D34 (formula lowering)** governs the path from a parsed formula to Dart behind
a `FormulaEvaluationBackend` port. The native evaluator is the 1.0 default; the
`D4rtFormulaBackend` in `tom_webwork_scripts` sits behind D34's numbered gates
G1–G5.

## Entry point

`package:tom_webwork_spreadsheets/tom_webwork_spreadsheets.dart` — the only one,
and it exports the grid alone. It pulls in `pluto_grid` and Flutter; anything
that wants the sheet model or the formula engine imports `tom_webwork_core`
directly, on any platform, with no Flutter in reach.

## Example

```dart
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
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

Rendering that sheet — into a printed page, a PDF, an HTML file or the
clipboard — goes through `WebworkSerializeVisitor` in core, which prints `42`,
never `=SUM(A1:A2)`.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D7, D34; strategy §2.3 C2, §5.3).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.
