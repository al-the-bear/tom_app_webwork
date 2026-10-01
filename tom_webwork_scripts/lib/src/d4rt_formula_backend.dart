/// D34 §4.3 — the formula backend that interprets the **lowered** expression.
///
/// Here rather than in core because it names an interpreter, and only this
/// package may (arc §5 rule 4, S29): the engine, and everything that reuses
/// it, stays interpreter-free behind the `FormulaEvaluationBackend` port.
///
/// It is **not** the default and is not offered as one until the D34 §4.5 gate
/// holds; a composition root selects it only when device settings ask for the
/// diagnostic backend.
library;

import 'package:tom_d4rt/d4rt.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The import URI the two formula bridges are registered under.
///
/// Distinct from `package:webwork/webwork.dart`: a lowered expression reaches
/// the formula library and its own sheet and nothing else (§7), so it is
/// evaluated against an interpreter that has **only** this library — never the
/// script host's, which carries the DOM, the agent tools and `dart:io`.
const webworkFormulaLibrary = 'package:webwork/formula.dart';

/// Evaluates a formula by interpreting its lowered Dart expression (§4.3).
///
/// One interpreter per **nesting depth**: a D7 §2.3 reference into another
/// sheet evaluates that sheet's formula from inside a bridge call of the
/// outer one, and an interpreter is not re-entrant. Depth is bounded by the
/// cross-section cycle guard, so the pool is bounded too. Every interpreter is
/// furnished with exactly the two bridges and granted nothing.
///
/// Values never leave the sealed `FormulaValue` hierarchy on the way through:
/// the bridges hand the interpreter the library's own results and take them
/// back unchanged, so a `#DIV/0!` inside an interpreted expression is the same
/// object the native backend would have produced. The differential suite
/// (§4.4) is what holds that to be true.
final class D4rtFormulaBackend implements FormulaEvaluationBackend {
  D4rtFormulaBackend();

  static const backendId = 'd4rt';

  @override
  String get id => backendId;

  final List<_FormulaInterpreter> _pool = [];
  int _depth = 0;

  /// How many interpreters exist — one per nesting depth reached.
  int get interpreterCount => _pool.length;

  @override
  FormulaValue evaluate(
    FormulaProgram program,
    FormulaEvaluationContext context,
  ) {
    if (_depth == _pool.length) _pool.add(_FormulaInterpreter());
    final interpreter = _pool[_depth];
    _depth++;
    try {
      return interpreter.evaluate(program.lowered, context);
    } finally {
      _depth--;
    }
  }
}

/// One furnished interpreter and the context its globals read.
class _FormulaInterpreter {
  _FormulaInterpreter() {
    _d4rt
      ..registerBridgedClass(_namespaceBridge(), webworkFormulaLibrary)
      ..registerBridgedClass(_sheetBridge(), webworkFormulaLibrary)
      ..registerBridgedEnum(
        BridgedEnumDefinition<FormulaErrorCode>(
          name: 'FormulaErrorCode',
          values: FormulaErrorCode.values,
        ),
        webworkFormulaLibrary,
      )
      ..registerGlobalGetter(
        'formula',
        () => _D4rtFormulaNamespace(_context!),
        webworkFormulaLibrary,
      )
      ..registerGlobalGetter(
        'currentSheet',
        () => _D4rtSheet(_context!.currentSheet),
        webworkFormulaLibrary,
      )
      // `eval` needs an execution context to evaluate in; this establishes
      // one whose only import is the formula library.
      ..execute(source: "import '$webworkFormulaLibrary';\nvoid main() {}");
  }

  final D4rt _d4rt = D4rt();
  FormulaEvaluationContext? _context;

  FormulaValue evaluate(String lowered, FormulaEvaluationContext context) {
    _context = context;
    try {
      final result = _d4rt.eval(lowered);
      // The bridges return only formula values, so anything else is the
      // interpreter's failure rather than a formula's answer.
      return result is FormulaValue ? result : FormulaError.generic;
    } finally {
      _context = null;
    }
  }
}

/// The `formula` global: the shared library, per evaluation, bound to the
/// context `formula.sheet(…)` resolves through.
class _D4rtFormulaNamespace {
  _D4rtFormulaNamespace(this.context);

  final FormulaEvaluationContext context;
}

/// A sheet as the interpreter holds it. One concrete type whatever the
/// engine's sheet is, so the bridge has one runtime type to match.
class _D4rtSheet {
  _D4rtSheet(this.sheet);

  final WebworkFormulaSheet sheet;
}

/// The `formula` bridge, built **from core's tables** — it holds no catalog
/// function of its own (S28). Every member resolves to the object the native
/// backend calls: a catalog entry, an operator, or a constructor.
BridgedClass _namespaceBridge() => BridgedClass(
      nativeType: _D4rtFormulaNamespace,
      name: 'Formula',
      methods: {
        for (final entry in webworkFormulaScriptNames.entries)
          entry.key: (visitor, target, positional, named, typeArgs) =>
              _callCatalog(visitor, entry.key, entry.value, positional),
        for (final entry in webworkFormulaRangeAliases.entries)
          // `rangeSum(r)` is `sum([r])` (D-D34-8).
          entry.key: (visitor, target, positional, named, typeArgs) =>
              webworkFormulaCatalog[entry.value]!([
            () => positional.isEmpty
                ? const FormulaRange([])
                : _value(positional.first),
          ]),
        for (final entry in webworkFormulaOperatorNames.entries)
          entry.key: (visitor, target, positional, named, typeArgs) =>
              webworkFormulaOperators[entry.value]!(
                _value(positional[0]),
                _value(positional[1]),
              ),
        for (final entry in webworkFormulaUnaryOperatorNames.entries)
          entry.key: (visitor, target, positional, named, typeArgs) =>
              webworkFormulaUnaryOperators[entry.value]!(_value(positional[0])),
        'number': (visitor, target, positional, named, typeArgs) =>
            formulaNumber(positional[0]! as num),
        'text': (visitor, target, positional, named, typeArgs) =>
            formulaText(positional[0]! as String),
        'boolean': (visitor, target, positional, named, typeArgs) =>
            formulaBoolean(positional[0]! as bool),
        'blank': (visitor, target, positional, named, typeArgs) =>
            formulaBlank(),
        'error': (visitor, target, positional, named, typeArgs) =>
            formulaErrorOf(_enum(positional[0]) as FormulaErrorCode),
        'sheet': (visitor, target, positional, named, typeArgs) => _D4rtSheet(
              (target as _D4rtFormulaNamespace)
                  .context
                  .sheet(positional[0]! as String),
            ),
      },
    );

/// A catalog call, in the argument shape the lowerer wrote (§2.5).
///
/// A list member takes one list; a branching function (`IF`) takes its
/// condition and then thunks; every other member takes its values
/// positionally. Each becomes the thunk list the catalog function expects —
/// the same list the native backend builds from AST nodes.
FormulaValue _callCatalog(
  InterpreterVisitor visitor,
  String member,
  String catalogName,
  List<Object?> positional,
) {
  final function = webworkFormulaCatalog[catalogName]!;
  if (webworkFormulaListMembers.contains(member)) {
    final list = positional.isEmpty ? const <Object?>[] : positional.first;
    return function([
      for (final value in list! as List) () => _value(value),
    ]);
  }
  if (webworkFormulaBranchingFunctions.contains(catalogName)) {
    return function([
      for (final (i, value) in positional.indexed)
        i == 0
            ? () => _value(value)
            : () => _value((value! as Callable).call(visitor, const [])),
    ]);
  }
  return function([for (final value in positional) () => _value(value)]);
}

/// The sheet bridge: `cell` and `range`, by 0-based index (§2.2), read-only.
BridgedClass _sheetBridge() => BridgedClass(
      nativeType: _D4rtSheet,
      name: 'FormulaSheet',
      methods: {
        'cell': (visitor, target, positional, named, typeArgs) =>
            (target as _D4rtSheet).sheet.cell(
                  positional[0]! as int,
                  positional[1]! as int,
                ),
        'range': (visitor, target, positional, named, typeArgs) =>
            (target as _D4rtSheet).sheet.range(
                  positional[0]! as int,
                  positional[1]! as int,
                  positional[2]! as int,
                  positional[3]! as int,
                ),
      },
    );

/// A value the interpreter handed back, as the library's own type.
FormulaValue _value(Object? value) => switch (value) {
      FormulaValue() => value,
      // A bridge result the interpreter wrapped; unwrap to the native value.
      BridgedInstance(:final nativeObject) => _value(nativeObject),
      _ => FormulaError.generic,
    };

/// A bridged enum value as its native value.
Object? _enum(Object? value) =>
    value is BridgedEnumValue ? value.nativeValue : value;
