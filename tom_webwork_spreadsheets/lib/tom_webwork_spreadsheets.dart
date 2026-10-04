/// Webwork's **spreadsheet content type** — the PlutoGrid editor over the §5.3
/// spreadsheet body (strategy §2.3 C2).
///
/// This package is the **Flutter half** of C2 and only that half:
/// [WebworkSheetGrid] / [WebworkSheetCellView] — the PlutoGrid wiring, whose
/// per-cell view renders computed formula results and embeds referenced
/// sections in place via Webwork's own renderer.
///
/// The **model** (`WebworkSheet` / `WebworkSheetCodec`) and the **formula
/// engine** (`FormulaParser` / `FormulaEvaluator` / `SheetEngine`) live in
/// `tom_webwork_core`, per `D-WONEPRP2-1`: the normative model and codec of a
/// type belong to core, only the Flutter-bearing editor belongs here. For the
/// spreadsheet the rule is load-bearing rather than tidy — D5 §7 requires the
/// serialize visitor to project a sheet as **computed values, not formulas**,
/// and that visitor runs headless in export backends, print jobs and agent
/// tools. An evaluator behind a widget package could not be reached from there.
/// D34's "one function library, three callers" needs the same reach for the
/// script `formula` namespace.
///
/// License: GPL-3.0-or-later.
library;

export 'src/formula_bar.dart';
export 'src/sheet_clipboard.dart';
export 'src/sheet_grid.dart';
