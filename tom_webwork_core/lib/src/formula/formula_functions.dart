/// The shared formula function library (D34 §5) — **one library, three
/// callers**.
///
/// The D7 §3.1 catalog, the operators and the coercion rules are implemented
/// here, exactly once, as plain Dart: no interpreter, no widgets, no I/O. Three
/// callers reach the *same objects*:
///
/// 1. the grid's [FormulaEvaluator], which dispatches through
///    [webworkFormulaCatalog] rather than through a `switch` of its own;
/// 2. a user or agent **script**, through the `formula` namespace the script
///    bridge registers over this same map;
/// 3. the D4rt formula backend (D34 §4.3), when it is built — its lowered
///    expressions name these functions.
///
/// Seam **S28** is the reason it is a map of named functions rather than a
/// `switch`: "the same object the catalog resolves for `SUM`" has to be
/// something a caller can *hold*, or "one library, three callers" is a
/// statement about intent rather than about the code. A `switch` cannot be
/// handed to anybody.
///
/// ## Arguments are thunks
///
/// Every catalog function takes `List<WebworkFormulaArg>` — a list of
/// **thunks** — and most call every one of them immediately. `IF` does not,
/// which is the whole reason for the shape: D34 §5.2 requires the unused branch
/// not to be evaluated, and a uniform eager signature cannot express that
/// without `IF` growing a second, lazy implementation somewhere else.
///
/// A range argument's thunk yields a `List<Object?>` of the range's values. That
/// is the *argument* path only: an operand keeps the D7 rule that a bare range
/// in scalar position is `#VALUE!`, because operands are evaluated rather than
/// marshalled.
library;

import 'dart:math' as math;

import 'formula_engine.dart';

/// One argument, unevaluated.
typedef WebworkFormulaArg = Object? Function();

/// One catalog function.
typedef WebworkFormulaFunction = Object? Function(List<WebworkFormulaArg> args);

/// The D7 §3.1 catalog — all 24, keyed by the name a formula writes.
///
/// `const` so that the entries are canonical: `webworkFormulaCatalog['SUM']` is
/// the same object on every lookup, which is what lets a test assert that the
/// grid and a script reach one function rather than two that agree.
const Map<String, WebworkFormulaFunction> webworkFormulaCatalog = {
  // Aggregate
  'SUM': formulaSum,
  'AVERAGE': formulaAverage,
  'MIN': formulaMin,
  'MAX': formulaMax,
  'COUNT': formulaCount,
  'COUNTA': formulaCountA,
  // Math
  'ROUND': formulaRound,
  'ABS': formulaAbs,
  'INT': formulaIntFloor,
  'MOD': formulaMod,
  'SQRT': formulaSqrt,
  'POWER': formulaPowerFn,
  // Logic
  'IF': formulaIf,
  'AND': formulaAnd,
  'OR': formulaOr,
  'NOT': formulaNot,
  // Text
  'CONCAT': formulaConcat,
  'LEN': formulaLen,
  'UPPER': formulaUpper,
  'LOWER': formulaLower,
  'TRIM': formulaTrim,
  'LEFT': formulaLeft,
  'RIGHT': formulaRight,
  'MID': formulaMid,
};

/// The binary operators (D34 §2.3), keyed by the source token.
///
/// Here rather than in the evaluator for the S28 reason the catalog is: the
/// lowered form of `a + b` is `formula.add(a, b)`, and a second implementation
/// of `+` is the divergence D34 §4.4's differential suite exists to prevent.
const Map<String, Object? Function(Object?, Object?)> webworkFormulaOperators = {
  '+': formulaAdd,
  '-': formulaSubtract,
  '*': formulaMultiply,
  '/': formulaDivide,
  '^': formulaPower,
  '&': formulaConcatenate,
  '=': formulaEq,
  '<>': formulaNe,
  '<': formulaLt,
  '<=': formulaLe,
  '>': formulaGt,
  '>=': formulaGe,
};

/// The unary operators (D34 §2.3).
const Map<String, Object? Function(Object?)> webworkFormulaUnaryOperators = {
  '-': formulaNegate,
  '+': formulaUnaryPlus,
};

// ---------------------------------------------------------------------------
// Coercion — D7 §4.2, in one place
// ---------------------------------------------------------------------------

/// A value in numeric context, or null when it is not a number at all.
///
/// An **empty cell is 0** (D7 §4.2) and a bool is 1/0. Text that parses as a
/// number is that number; text that does not is `null`, which every caller
/// reads as "not numeric" rather than as zero — the distinction aggregates need
/// to skip a text cell instead of averaging it in as nothing.
num? formulaToNum(Object? value) {
  if (value == null) return 0;
  if (value is num) return value;
  if (value is bool) return value ? 1 : 0;
  if (value is String) return num.tryParse(value);
  return null;
}

/// A value in text context (D7 §4.2).
String formulaToText(Object? value) {
  if (value == null) return '';
  if (value is bool) return value ? 'TRUE' : 'FALSE';
  return FormulaEvaluator.displayValue(value);
}

/// Excel truthiness: a non-zero number, `true`, or a non-empty string.
///
/// One implementation, because `IF` needs it eagerly (over an evaluated value)
/// and the evaluator needs it lazily (to pick which branch to evaluate at all).
/// Two spellings of "is this true" is how two branches of one function come to
/// disagree.
bool formulaTruthy(Object? value) =>
    value == true ||
    (value is num && value != 0) ||
    (value is String && value.isNotEmpty);

/// Flattens an argument list, expanding range values, to a flat value list.
///
/// Returns the first [FormulaError] it meets instead of the list: an error
/// propagates through every consuming formula (D7 §4.3), so an aggregate over a
/// range holding one must be that error rather than the aggregate of the rest.
Object formulaFlattenValues(List<Object?> values) {
  final out = <Object?>[];
  void walk(Object? value) {
    if (value is List) {
      for (final entry in value) {
        walk(entry);
      }
    } else {
      out.add(value);
    }
  }

  for (final value in values) {
    walk(value);
  }
  for (final value in out) {
    if (value is FormulaError) return value;
  }
  return out;
}

/// The numbers of an aggregate's arguments, or the [FormulaError] that
/// propagates.
///
/// **A range and a scalar are treated differently on purpose**, and it is the
/// D7 §3.1 rule rather than an inconsistency: a non-numeric cell *inside a
/// range* is skipped (Excel aggregates ignore text), while a non-numeric
/// *scalar* argument is a `#VALUE!` — the author named that cell, so silently
/// dropping it would answer a question they did not ask.
Object formulaAggregateNumbers(List<WebworkFormulaArg> args) {
  final numbers = <num>[];
  for (final arg in args) {
    final value = arg();
    if (value is FormulaError) return value;
    if (value is List) {
      final flat = formulaFlattenValues([value]);
      if (flat is FormulaError) return flat;
      for (final entry in flat as List<Object?>) {
        if (entry is num) numbers.add(entry);
      }
    } else {
      final n = formulaToNum(value);
      if (n == null) return FormulaError.value;
      numbers.add(n);
    }
  }
  return numbers;
}

/// One evaluated argument, or the error that propagates.
Object? _one(List<WebworkFormulaArg> args, int index) => args[index]();

num _asIntIfWhole(num n) =>
    n is double && n == n.roundToDouble() && n.isFinite ? n.toInt() : n;

// ---------------------------------------------------------------------------
// Aggregate
// ---------------------------------------------------------------------------

Object? formulaSum(List<WebworkFormulaArg> args) {
  final numbers = formulaAggregateNumbers(args);
  if (numbers is FormulaError) return numbers;
  return (numbers as List<num>).fold<num>(0, (a, b) => a + b);
}

Object? formulaAverage(List<WebworkFormulaArg> args) {
  final numbers = formulaAggregateNumbers(args);
  if (numbers is FormulaError) return numbers;
  final list = numbers as List<num>;
  // D7 §3.1: an average over zero numbers is #DIV/0!, not 0 — there is no
  // answer, and 0 would be one.
  if (list.isEmpty) return FormulaError.div0;
  return _asIntIfWhole(list.fold<num>(0, (a, b) => a + b) / list.length);
}

Object? formulaMin(List<WebworkFormulaArg> args) {
  final numbers = formulaAggregateNumbers(args);
  if (numbers is FormulaError) return numbers;
  final list = numbers as List<num>;
  if (list.isEmpty) return FormulaError.div0;
  return list.reduce((a, b) => a < b ? a : b);
}

Object? formulaMax(List<WebworkFormulaArg> args) {
  final numbers = formulaAggregateNumbers(args);
  if (numbers is FormulaError) return numbers;
  final list = numbers as List<num>;
  if (list.isEmpty) return FormulaError.div0;
  return list.reduce((a, b) => a > b ? a : b);
}

Object? formulaCount(List<WebworkFormulaArg> args) {
  final numbers = formulaAggregateNumbers(args);
  if (numbers is FormulaError) return numbers;
  return (numbers as List<num>).length;
}

/// COUNTA — every **non-empty, non-section** value (D7 §3.1).
///
/// The section exclusion is D7 §4.4's: a cell holding an embedded section is
/// not a value, so it is neither counted nor an error.
Object? formulaCountA(List<WebworkFormulaArg> args) {
  var count = 0;
  for (final arg in args) {
    final value = arg();
    if (value is FormulaError) return value;
    final flat = formulaFlattenValues([value]);
    if (flat is FormulaError) return flat;
    for (final entry in flat as List<Object?>) {
      if (entry == null) continue;
      if (entry is OpaqueCellValue) continue;
      if (entry is String && entry.isEmpty) continue;
      count++;
    }
  }
  return count;
}

// ---------------------------------------------------------------------------
// Math
// ---------------------------------------------------------------------------

Object? formulaRound(List<WebworkFormulaArg> args) {
  if (args.isEmpty || args.length > 2) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  final n = formulaToNum(value);
  if (n == null) return FormulaError.value;
  var digits = 0;
  if (args.length == 2) {
    final d = _one(args, 1);
    if (d is FormulaError) return d;
    final dn = formulaToNum(d);
    if (dn == null) return FormulaError.value;
    digits = dn.toInt();
  }
  final factor = math.pow(10, digits);
  return _asIntIfWhole((n * factor).roundToDouble() / factor);
}

Object? formulaAbs(List<WebworkFormulaArg> args) {
  if (args.length != 1) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  final n = formulaToNum(value);
  if (n == null) return FormulaError.value;
  return n.abs();
}

/// INT — **floor**, toward negative infinity, not truncation (D34 §5.2).
///
/// `INT(-1.5)` is `-2`. Truncation would give `-1`, which is what a naive
/// `toInt()` does and what Excel does not.
Object? formulaIntFloor(List<WebworkFormulaArg> args) {
  if (args.length != 1) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  final n = formulaToNum(value);
  if (n == null) return FormulaError.value;
  return n.floor();
}

/// MOD — the result takes the **sign of the divisor** (Excel, D34 §5.2).
///
/// `MOD(-1, 3)` is `2`, where Dart's `%` already agrees and `remainder()` would
/// give `-1`.
Object? formulaMod(List<WebworkFormulaArg> args) {
  if (args.length != 2) return FormulaError.value;
  final a = _one(args, 0);
  if (a is FormulaError) return a;
  final b = _one(args, 1);
  if (b is FormulaError) return b;
  final an = formulaToNum(a);
  final bn = formulaToNum(b);
  if (an == null || bn == null) return FormulaError.value;
  if (bn == 0) return FormulaError.div0;
  final result = an - bn * (an / bn).floor();
  return _asIntIfWhole(result);
}

Object? formulaSqrt(List<WebworkFormulaArg> args) {
  if (args.length != 1) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  final n = formulaToNum(value);
  if (n == null) return FormulaError.value;
  // Negative -> #VALUE! (D34 §5.2), not NaN: a NaN would flow into every
  // consuming formula as a number and compare unequal to itself.
  if (n < 0) return FormulaError.value;
  return _asIntIfWhole(math.sqrt(n));
}

Object? formulaPowerFn(List<WebworkFormulaArg> args) {
  if (args.length != 2) return FormulaError.value;
  final a = _one(args, 0);
  if (a is FormulaError) return a;
  final b = _one(args, 1);
  if (b is FormulaError) return b;
  return formulaPower(a, b);
}

// ---------------------------------------------------------------------------
// Logic
// ---------------------------------------------------------------------------

/// IF — the one function that does **not** evaluate all its arguments.
///
/// This is why every catalog function takes thunks. An else-less `IF` whose
/// condition is false yields `false`, which is Excel's behaviour and the one the
/// grid already had.
Object? formulaIf(List<WebworkFormulaArg> args) {
  if (args.length < 2 || args.length > 3) return FormulaError.value;
  final condition = args[0]();
  if (condition is FormulaError) return condition;
  if (formulaTruthy(condition)) return args[1]();
  return args.length == 3 ? args[2]() : false;
}

/// AND / OR are **eager**, matching Excel (D34 §5.2) — unlike `IF`, every
/// argument is evaluated even once the answer is known.
Object? formulaAnd(List<WebworkFormulaArg> args) => _booleanFold(args, and: true);

Object? formulaOr(List<WebworkFormulaArg> args) => _booleanFold(args, and: false);

Object? _booleanFold(List<WebworkFormulaArg> args, {required bool and}) {
  final flat = formulaFlattenValues([for (final arg in args) arg()]);
  if (flat is FormulaError) return flat;
  final values = flat as List<Object?>;
  // Excel: AND()/OR() with nothing to decide over is an error rather than a
  // vacuous truth.
  if (values.isEmpty) return FormulaError.value;
  var any = false;
  var all = true;
  var sawOne = false;
  for (final value in values) {
    if (value == null) continue; // an empty cell inside a range is ignored
    sawOne = true;
    if (formulaTruthy(value)) {
      any = true;
    } else {
      all = false;
    }
  }
  if (!sawOne) return FormulaError.value;
  return and ? all : any;
}

Object? formulaNot(List<WebworkFormulaArg> args) {
  if (args.length != 1) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  return !formulaTruthy(value);
}

// ---------------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------------

Object? formulaConcat(List<WebworkFormulaArg> args) {
  final flat = formulaFlattenValues([for (final arg in args) arg()]);
  if (flat is FormulaError) return flat;
  final buffer = StringBuffer();
  for (final value in flat as List<Object?>) {
    buffer.write(formulaToText(value));
  }
  return buffer.toString();
}

Object? formulaLen(List<WebworkFormulaArg> args) {
  if (args.length != 1) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  return formulaToText(value).length;
}

Object? formulaUpper(List<WebworkFormulaArg> args) =>
    _text1(args, (s) => s.toUpperCase());

Object? formulaLower(List<WebworkFormulaArg> args) =>
    _text1(args, (s) => s.toLowerCase());

Object? formulaTrim(List<WebworkFormulaArg> args) =>
    _text1(args, (s) => s.trim());

Object? _text1(List<WebworkFormulaArg> args, String Function(String) f) {
  if (args.length != 1) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  return f(formulaToText(value));
}

/// LEFT / RIGHT — `n` defaults to 1 (D34 §5.2); a negative `n` is `#VALUE!`,
/// and an `n` past the end yields the whole string rather than an error.
Object? formulaLeft(List<WebworkFormulaArg> args) =>
    _sideText(args, fromLeft: true);

Object? formulaRight(List<WebworkFormulaArg> args) =>
    _sideText(args, fromLeft: false);

Object? _sideText(List<WebworkFormulaArg> args, {required bool fromLeft}) {
  if (args.isEmpty || args.length > 2) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  var n = 1;
  if (args.length == 2) {
    final raw = _one(args, 1);
    if (raw is FormulaError) return raw;
    final rn = formulaToNum(raw);
    if (rn == null) return FormulaError.value;
    n = rn.toInt();
  }
  if (n < 0) return FormulaError.value;
  final text = formulaToText(value);
  if (n >= text.length) return text;
  return fromLeft ? text.substring(0, n) : text.substring(text.length - n);
}

/// MID — `start` is **1-based** (Excel). A start below 1 is `#VALUE!`; a start
/// past the end is the empty string, not an error.
Object? formulaMid(List<WebworkFormulaArg> args) {
  if (args.length != 3) return FormulaError.value;
  final value = _one(args, 0);
  if (value is FormulaError) return value;
  final rawStart = _one(args, 1);
  if (rawStart is FormulaError) return rawStart;
  final rawCount = _one(args, 2);
  if (rawCount is FormulaError) return rawCount;
  final start = formulaToNum(rawStart);
  final count = formulaToNum(rawCount);
  if (start == null || count == null) return FormulaError.value;
  if (start < 1 || count < 0) return FormulaError.value;
  final text = formulaToText(value);
  final from = start.toInt() - 1;
  if (from >= text.length) return '';
  final to = (from + count.toInt()).clamp(from, text.length);
  return text.substring(from, to);
}

// ---------------------------------------------------------------------------
// Operators (D34 §2.3)
// ---------------------------------------------------------------------------

Object? formulaAdd(Object? a, Object? b) => _arith(a, b, (l, r) => l + r);
Object? formulaSubtract(Object? a, Object? b) => _arith(a, b, (l, r) => l - r);
Object? formulaMultiply(Object? a, Object? b) => _arith(a, b, (l, r) => l * r);

Object? formulaDivide(Object? a, Object? b) {
  final l = formulaToNum(a);
  final r = formulaToNum(b);
  if (l == null || r == null) return FormulaError.value;
  if (r == 0) return FormulaError.div0;
  return _asIntIfWhole(l / r);
}

/// `^` and `POWER` are the same function, which is the point: a second
/// implementation of exponentiation is exactly the divergence S28 forbids.
///
/// Fractional exponents work. The previous hand-rolled loop raised on them —
/// `=2^0.5` was `#VALUE!` — because it avoided `dart:math`; there is no reason
/// to, since `dart:math` is platform-neutral and web-linkable.
Object? formulaPower(Object? a, Object? b) {
  final l = formulaToNum(a);
  final r = formulaToNum(b);
  if (l == null || r == null) return FormulaError.value;
  final result = math.pow(l, r);
  // `pow` answers NaN for a negative base with a fractional exponent and
  // infinity on overflow. Both are numbers that would flow into every consuming
  // formula and compare unequal to themselves, so they become the error the D7
  // §4.3 token set already has a name for.
  if (result.isNaN || result.isInfinite) return FormulaError.value;
  return _asIntIfWhole(result);
}

Object? formulaConcatenate(Object? a, Object? b) =>
    formulaToText(a) + formulaToText(b);

Object? formulaEq(Object? a, Object? b) => _equal(a, b);
Object? formulaNe(Object? a, Object? b) => !_equal(a, b);
Object? formulaLt(Object? a, Object? b) => _compare(a, b, (l, r) => l < r);
Object? formulaLe(Object? a, Object? b) => _compare(a, b, (l, r) => l <= r);
Object? formulaGt(Object? a, Object? b) => _compare(a, b, (l, r) => l > r);
Object? formulaGe(Object? a, Object? b) => _compare(a, b, (l, r) => l >= r);

Object? formulaNegate(Object? x) {
  final n = formulaToNum(x);
  return n == null ? FormulaError.value : -n;
}

Object? formulaUnaryPlus(Object? x) => formulaToNum(x) ?? FormulaError.value;

Object? _arith(Object? a, Object? b, num Function(num, num) f) {
  final l = formulaToNum(a);
  final r = formulaToNum(b);
  if (l == null || r == null) return FormulaError.value;
  return f(l, r);
}

Object? _compare(Object? a, Object? b, bool Function(num, num) f) {
  final l = formulaToNum(a);
  final r = formulaToNum(b);
  if (l == null || r == null) return FormulaError.value;
  return f(l, r);
}

/// Excel equality: numeric when both coerce to numbers, else case-insensitive
/// text.
bool _equal(Object? a, Object? b) {
  final l = formulaToNum(a);
  final r = formulaToNum(b);
  if (l != null && r != null) return l == r;
  return formulaToText(a).toUpperCase() == formulaToText(b).toUpperCase();
}

// ---------------------------------------------------------------------------
// The script-facing namespace (D34 §5.4)
// ---------------------------------------------------------------------------

/// Script member name → catalog name (D34 §5.2's rename table).
///
/// Two names differ from their catalog spelling, and both for the same reason:
/// `IF` and `INT` collide with a Dart keyword and a `dart:core` type. The table
/// is **here rather than in the bridge** so there is one mapping, and so that
/// the bridge can be built *from* it — a catalog function added tomorrow
/// appears in the `formula` namespace without anybody editing a bridge.
const Map<String, String> webworkFormulaScriptNames = {
  'sum': 'SUM',
  'average': 'AVERAGE',
  'min': 'MIN',
  'max': 'MAX',
  'count': 'COUNT',
  'countA': 'COUNTA',
  'round': 'ROUND',
  'abs': 'ABS',
  'intFloor': 'INT',
  'mod': 'MOD',
  'sqrt': 'SQRT',
  'power': 'POWER',
  'ifElse': 'IF',
  'and': 'AND',
  'or': 'OR',
  'not': 'NOT',
  'concat': 'CONCAT',
  'len': 'LEN',
  'upper': 'UPPER',
  'lower': 'LOWER',
  'trim': 'TRIM',
  'left': 'LEFT',
  'right': 'RIGHT',
  'mid': 'MID',
};

/// Single-range alias → catalog name (D34 §5.2).
///
/// `rangeSum(r)` is **defined as** `sum([r])` and is not a second
/// implementation — which is why this is a name table and not a set of
/// functions. It exists because it is the literal lowering target of
/// `=SUM(A1:C3)`: `formula.rangeSum(currentSheet.range(0, 0, 2, 2))`.
const Map<String, String> webworkFormulaRangeAliases = {
  'rangeSum': 'SUM',
  'rangeAverage': 'AVERAGE',
  'rangeMin': 'MIN',
  'rangeMax': 'MAX',
  'rangeCount': 'COUNT',
  'rangeCountA': 'COUNTA',
};

/// The `formula` namespace a script reaches (D34 §5.4).
///
/// It **holds no functions of its own**: every call resolves through
/// [webworkFormulaCatalog], so the object a script reaches for `SUM` is the
/// object the grid's evaluator reaches for `SUM` — the same entry in the same
/// map, not two that agree. That is the whole of seam S28's claim, and it is
/// assertable rather than intended because [functionFor] hands the function
/// back.
///
/// It exposes **no scheduler, no dependency graph and no way to write** (§5.4).
/// A script computes with it; it changes the document through the D32 §2.4
/// views.
class WebworkFormulaNamespace {
  const WebworkFormulaNamespace();

  /// The catalog function [catalogName] names, or null.
  ///
  /// The identity door, and the reason it is public: "the same object the
  /// catalog resolves for `SUM`" must be something a caller — or a test — can
  /// hold.
  WebworkFormulaFunction? functionFor(String catalogName) =>
      webworkFormulaCatalog[catalogName];

  /// Every script member name, catalog and range alias alike.
  static Iterable<String> get memberNames =>
      [...webworkFormulaScriptNames.keys, ...webworkFormulaRangeAliases.keys];

  /// Calls the catalog entry [catalogName] with already-evaluated [values].
  ///
  /// The values are wrapped as thunks here rather than at the call site,
  /// because a script has no unevaluated arguments to offer: by the time it
  /// calls `formula.ifElse(a, b, c)` all three exist. The laziness the thunks
  /// buy is the *grid's*, where an argument is an AST node.
  Object? call(String catalogName, List<Object?> values) {
    final function = webworkFormulaCatalog[catalogName];
    if (function == null) return FormulaError.name;
    return function([for (final value in values) () => value]);
  }

  /// Calls by **script** member name, resolving the §5.2 rename table and the
  /// range aliases.
  ///
  /// Returns `#NAME?` for an unknown member, which is the same answer the grid
  /// gives for an unknown function — one vocabulary, one failure.
  Object? invoke(String member, List<Object?> values) {
    final alias = webworkFormulaRangeAliases[member];
    if (alias != null) {
      // `rangeSum(r)` is `sum([r])`: one argument, which is the range.
      return call(alias, [values.isEmpty ? const <Object?>[] : values.first]);
    }
    final catalogName = webworkFormulaScriptNames[member];
    if (catalogName == null) return FormulaError.name;
    return call(catalogName, values);
  }
}
