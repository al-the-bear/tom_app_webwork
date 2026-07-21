/// Webwork's **spreadsheet content type** — PlutoGrid over the §5.3
/// spreadsheet body (strategy §2.3 C2, validated by the swb3 experiment):
///
/// - [WebworkSheet] / [WebworkSheetCodec] — the §5.3 body model; each cell is
///   exactly one of value / formula / embedded section, with deterministic
///   YAML-ready serialization.
/// - [FormulaParser] / [FormulaEvaluator] / [SheetEngine] — Excel-style
///   formulas (`=A1*2`, `SUM(A1:B3)`, `IF`, comparisons, `&` concat) with
///   cell-reference dependency tracking, recalculation on edit, and
///   `#DIV/0!` / `#VALUE!` / `#CYCLE!` / `#NAME?` error propagation.
/// - [WebworkSheetGrid] / [WebworkSheetCellView] — the PlutoGrid wiring;
///   the per-cell view renders computed formula results and embeds
///   referenced sections in place via Webwork's own renderer.
///
/// License: GPL-3.0-or-later.
library;

export 'src/formula_engine.dart';
export 'src/sheet_grid.dart';
export 'src/sheet_model.dart';
