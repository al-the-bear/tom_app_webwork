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
  height, `WebworkSheetGrid.embeddedHeight(rows, sheet:)` — the rows at
  their §6 heights — capped at
  `maxEmbeddedHeight` above which it scrolls on its own (D6 §1).
- **A grid to type into** (D7 §5.1) — an editable grid shows every declared
  column and every column a cell uses, at least A–J, plus one empty column,
  and the rows the cells use, at least 1–30, plus one empty row — so a new,
  empty sheet has cells to click. The extra columns and rows are not written:
  a cell written into an undeclared column declares it through the codec,
  which emits `columns` through the widest cell. A read-only grid shows only
  what the body has. `rowCount` fixes the row count instead.
- **The grid draws in the app's theme** (D7 §5.1, wonetesta2) —
  `webworkSheetGridStyle` builds PlutoGrid's style from the colour scheme, so
  surfaces, borders and cell text follow both brightnesses. PlutoGrid's own
  style is light whatever the theme, and under the dark theme the cells
  inherited the theme's light text colour on white.
- **Formula bar** (D7 §5.1, `WebworkFormulaBar`) — above the grid wherever it
  is the section's editor (editable, with a bounded height: a tab; never in an
  embed). It shows the active cell's address and **raw form** — a literal, the
  `=` source, or a section cell's reference — and an Enter in it is the same
  `setRaw` edit as typing in the cell, one undo entry. Its *Insert reference*
  button runs the render scope's `pickSheetReference` — the shell's section
  picker restricted to spreadsheets of every open document — and inserts the
  answer as `'<ref>'!A1` with the `A1` selected. A cross-section reference
  shows its target's headline as a tooltip, in the bar and on the cell (§2.3);
  the stored form is always the UUID reference.
- **Section cells are never text** (D7 §5.2) — the PlutoCell of a `$ref` cell
  holds no raw value, PlutoGrid's editor is never opened over it, and
  `applyRawEdit` refuses an edit aimed at one whoever sends it. The bar shows
  the reference read-only with an *Open section* button.
- **Copy, paste and fill** (D7 §2.2, §5.4) — Ctrl/Cmd+C, V, D (fill down) and
  R (fill right) over the selection, and the same as menu commands. A copy
  puts the computed values on the system clipboard as plain text (what a
  target that is not a spreadsheet receives) and holds the cell **sources** in
  `WebworkSheetClipboard`; a paste while the system clipboard still holds that
  text pastes the sources, with relative references shifted and `$` parts
  kept, and a section cell as another transclusion of the same section. Text
  copied anywhere else pastes as typed entries. The shifting, the writes and
  the cycle refusal are core's (`webworkPasteSheetCells`,
  `webworkFillSheetCells`); each paste or fill is one undo entry. Fill is a
  command over a selection; there is no drag handle.
- **Row heights and column widths** (D7 §6) — a row-number column leads the
  grid. Every row is **drawn** at its §6 height (its `rows.height`
  override, else 4× base for a row holding a section cell, else base —
  `WebworkSheet.heightOf`), through the grid's per-row `PlutoRow.height`; a
  section cell renders its section inside the taller row, clipped and
  scrolling within it. Dragging the divider under a row number redraws the
  row at the height the pointer reaches and writes it as the row's
  `rows.height` when the pointer lifts; the number's tooltip shows the row's
  height. A column resize writes `columns.width` when the pointer lifts.
  Each is one undo entry. The stored heights are document state either way.
- **The grid package** is `pluto_grid` 8.1.0 from the
  `al-the-bear/tom_pluto_grid` fork, branch `tom/8.1.0-row-heights`:
  upstream lays every row out at one fixed extent, and the fork adds the
  per-row height. What the branch carries is recorded in
  `pluto_grid_fork.yaml` and held by
  `test/woneqrb11_fork_conformance_test.dart` (modelled on the documents
  package's `appflowy_editor` fork record); the change is offered upstream as
  a pull-request candidate, and the dependency goes back to pub.dev once a
  release draws per-row heights.
- **Commands** (D7 §5.3, `WebworkSheetGridState.commandsAt`) — one list, drawn
  both as the cell's context menu and, through
  `WebworkContentViewContext.onFrameCommands`, as the section frame's overflow
  menu (the touch path; a tablet has no right-click): Copy, Paste, Fill down,
  Fill right; *Embed section in cell…* (the shell's picker and cycle refusal),
  *Open section*, *Clear cell* (removes the `$ref` and leaves the section in
  the document); insert a row above or below, delete the row, insert a column
  left or right, delete the column; *Show as Dart*. The six row and column
  commands are the D12 §3.3 table's `webwork.sheet.*` actions — their ids and
  labels come from `webworkActionsIn(WebworkActionGroup.sheet)`, so Forge's
  cell menu offers the same six — and the grid reports its current cell
  (A1 until one is chosen) through `onActionFocus`, performing them itself.
  Each row and column command is a D7 §6 operation, handed to the render scope's
  `restructureSheet` where there is a shell (so other open documents and the
  annotation anchors follow, as one Undo) and to core's
  `webworkRestructureSheet` where there is not. A read-only grid offers only
  what changes nothing, and **always draws its scrollbars** — an embed or a
  merge pane is usually narrower than its columns, and nobody hovers a view to
  find out it scrolls. The horizontal thumb depends on the PlutoGrid fork's
  second commit (recorded in `pluto_grid_fork.yaml`), which paints it before
  the first sideways scroll.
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

The **model** (`WebworkSheet` / `WebworkSheetCodec`) lives in
`tom_webwork_core`, per `D-WONEPRP2-1`: a type's normative model, codec and
cross-cutting index belong to core, and only the Flutter-bearing editor belongs
to the type package. The **formula engine** (`FormulaParser` /
`FormulaEvaluator` / `SheetEngine`, the cells `FormulaCell` and `CellAddress`)
is the shared `tom_core_formula`, and core binds it to sections through
`WebworkSheetReferences` and `webworkSheetEngine`.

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
and it exports the grid, its formula bar and its clipboard. It pulls in `pluto_grid` and Flutter; anything
that wants the sheet model imports `tom_webwork_core`, and the formula engine
`tom_core_formula`, directly, on any platform, with no Flutter in reach.

## Example

```dart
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
