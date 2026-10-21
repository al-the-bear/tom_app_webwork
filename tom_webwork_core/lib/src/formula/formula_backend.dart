/// D34 §4 — the evaluation port, and the native backend that is its default.
///
/// The recalculation scheduler (`SheetEngine`, D7 §4.1) owns the dependency
/// graph and the order, and calls [FormulaEvaluationBackend.evaluate] once per
/// formula cell. A backend never schedules, never walks dependencies and never
/// writes. Two exist: [NativeFormulaBackend] here, which walks the AST, and
/// `D4rtFormulaBackend` in `tom_webwork_scripts`, which interprets the lowered
/// expression — kept out of core so that the engine, and everything that
/// reuses it, never links an interpreter (S29).
library;

import '../model/sheet.dart';
import 'formula_engine.dart';
import 'formula_lowering.dart';
import 'formula_value.dart';

/// One formula, as a backend receives it: the source, its AST, and — on
/// demand — the memoised lowered expression (§4.1).
///
/// The AST is parsed once by the scheduler, which needed it for dependency
/// extraction anyway (§1.3: extraction runs on the AST, before lowering). The
/// lowered string is computed only when a backend asks, so the native backend
/// never forces lowering (§3.2).
final class FormulaProgram {
  /// The `=…` source the formula bar shows.
  final String source;

  /// The D7 §2.1 AST of [source].
  final FormulaNode ast;

  final WebworkFormulaLowering _lowering;

  FormulaProgram(this.source, this.ast, {WebworkFormulaLowering? lowering})
      : _lowering = lowering ?? webworkFormulaLowering;

  /// The lowered Dart expression, through the §3.2 memo.
  ///
  /// Never null for a program: a program exists only for a source that
  /// parsed, and lowering is total over parsed sources.
  String get lowered => _lowering.lower(source)!;
}

/// What a backend evaluates against (§4.1): the formula's own sheet, and the
/// resolver behind `formula.sheet(…)`.
///
/// `currentSheet` **is** S7's `resolveIdentifier` for C2 — an A1 identifier
/// resolves to a cell of it — which is why the context carries the sheet rather
/// than a second, string-keyed lookup that would say the same thing. D25 §7.1's
/// record scope is the reservation that would add a different one.
///
/// Both sheets are read-only: [WebworkFormulaSheet] has no writer.
final class FormulaEvaluationContext {
  /// The sheet the formula lives in. `cell` is a **scalar** read — a section
  /// cell answers `#VALUE!` (D7 §4.4) — and `range` keeps every value, the
  /// section sentinel included, for an aggregate to skip.
  final WebworkFormulaSheet currentSheet;

  /// The sheet a D7 §2.3 unified reference names. Never throws: a reference
  /// that does not resolve to a spreadsheet answers a sheet every cell of
  /// which is `#REF!`.
  final WebworkFormulaSheet Function(String unifiedReference) sheet;

  const FormulaEvaluationContext({
    required this.currentSheet,
    required this.sheet,
  });
}

/// The D34 §4.1 port.
abstract interface class FormulaEvaluationBackend {
  /// Stable identifier for settings and diagnostics: `native` or `d4rt`.
  String get id;

  /// Evaluates one formula in one cell context. MUST NOT mutate anything.
  FormulaValue evaluate(FormulaProgram program, FormulaEvaluationContext context);
}

/// The default backend in 1.0 (§4.2): walks the AST and calls the shared
/// function library directly. Defines the D7 semantics — a disagreement with
/// any other backend is that backend's failure (§4.4).
final class NativeFormulaBackend implements FormulaEvaluationBackend {
  const NativeFormulaBackend();

  static const backendId = 'native';

  @override
  String get id => backendId;

  @override
  FormulaValue evaluate(
    FormulaProgram program,
    FormulaEvaluationContext context,
  ) =>
      FormulaEvaluator(context).evaluate(program.ast);
}

/// The process's backend. Exactly one is active (§4.1), chosen at
/// composition time with [webworkUseFormulaBackend]; native until then.
FormulaEvaluationBackend get webworkFormulaBackend => _active;

FormulaEvaluationBackend _active = const NativeFormulaBackend();

/// Makes [backend] the process's backend.
///
/// For a composition root, before the first sheet is evaluated: a sheet keeps
/// the backend it was built with, so switching later would leave two answering
/// at once.
void webworkUseFormulaBackend(FormulaEvaluationBackend backend) {
  _active = backend;
}

/// A [WebworkFormulaSheet] over a raw cell lookup — 1-based A1 addresses in,
/// values out.
///
/// The one place a cell read becomes a **scalar** read: a section cell is
/// `#VALUE!` through [cell] and stays the sentinel through [range] (D7 §4.4).
/// Both backends read cells only through a sheet, so the rule cannot be
/// applied by one and forgotten by the other.
final class WebworkLookupSheet implements WebworkFormulaSheet {
  final FormulaValue Function(CellAddress address) _lookup;

  const WebworkLookupSheet(this._lookup);

  @override
  FormulaValue cell(int row, int column) =>
      webworkScalarCellValue(_lookup(CellAddress(column, row + 1)));

  @override
  FormulaValue range(
    int topRow,
    int leftColumn,
    int bottomRow,
    int rightColumn,
  ) =>
      FormulaRange([
        for (var r = topRow; r <= bottomRow; r++)
          for (var c = leftColumn; c <= rightColumn; c++)
            _lookup(CellAddress(c, r + 1)),
      ]);
}

/// A sheet every cell of which is `#REF!` — D7 §2.3's answer for a reference
/// that names no spreadsheet.
final class WebworkUnresolvedSheet implements WebworkFormulaSheet {
  const WebworkUnresolvedSheet();

  @override
  FormulaValue cell(int row, int column) => FormulaError.ref;

  @override
  FormulaValue range(
    int topRow,
    int leftColumn,
    int bottomRow,
    int rightColumn,
  ) =>
      FormulaError.ref;
}

/// A cell's value read as a scalar: a section cell is `#VALUE!` (D7 §4.4).
FormulaValue webworkScalarCellValue(FormulaValue value) =>
    value is FormulaSection ? FormulaError.value : value;

/// What a formula's result becomes as a **cell's** value.
///
/// A range is only ever an argument (D7): a formula whose result is one — `=A1:A3`,
/// or an `IF` that picked a range — is `#VALUE!` in its cell. Applied by the
/// scheduler to whatever a backend returns, so it is one rule over both.
FormulaValue webworkFormulaCellResult(FormulaValue value) => switch (value) {
      FormulaRange() || FormulaSection() => FormulaError.value,
      FormulaNumber() ||
      FormulaText() ||
      FormulaBoolean() ||
      FormulaBlank() ||
      FormulaError() =>
        value,
    };
