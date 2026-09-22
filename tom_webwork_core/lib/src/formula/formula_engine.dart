import '../model/sheet.dart';
import 'formula_functions.dart';

/// An Excel-style error value (`#DIV/0!`, `#VALUE!`, `#REF!`, `#CYCLE!`,
/// `#NAME?`, `#ERROR!`). Errors propagate through dependent formulas.
class FormulaError {
  final String code;

  const FormulaError(this.code);

  static const div0 = FormulaError('#DIV/0!');
  static const value = FormulaError('#VALUE!');
  static const ref = FormulaError('#REF!');
  static const cycle = FormulaError('#CYCLE!');
  static const name = FormulaError('#NAME?');
  static const generic = FormulaError('#ERROR!');

  @override
  bool operator ==(Object other) => other is FormulaError && other.code == code;

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => code;
}

/// Sentinel a cell lookup returns for a cell with **no scalar value** — a
/// section-in-cell. Excel-like semantics: used as a scalar it is `#VALUE!`
/// (like text in arithmetic); inside an aggregate range it is skipped (like
/// text in `SUM`). The sentinel keeps that case distinguishable from a real
/// `#VALUE!` computed by a formula cell, which must propagate everywhere.
class OpaqueCellValue {
  const OpaqueCellValue();

  @override
  String toString() => '#OPAQUE';
}

/// The shared [OpaqueCellValue] instance.
const opaqueCellValue = OpaqueCellValue();

// ---------------------------------------------------------------------------
// AST
// ---------------------------------------------------------------------------

sealed class FormulaNode {
  const FormulaNode();
}

class NumberLiteral extends FormulaNode {
  final num value;
  const NumberLiteral(this.value);
}

class StringLiteral extends FormulaNode {
  final String value;
  const StringLiteral(this.value);
}

class BoolLiteral extends FormulaNode {
  final bool value;
  const BoolLiteral(this.value);
}

class CellReference extends FormulaNode {
  final CellAddress address;
  const CellReference(this.address);
}

class RangeReference extends FormulaNode {
  final CellAddress start;
  final CellAddress end;
  const RangeReference(this.start, this.end);

  /// All addresses in the rectangle, row-major.
  List<CellAddress> expand() => [
        for (var row = start.row; row <= end.row; row++)
          for (var col = start.column; col <= end.column; col++)
            CellAddress(col, row),
      ];
}

class UnaryOp extends FormulaNode {
  final String op;
  final FormulaNode operand;
  const UnaryOp(this.op, this.operand);
}

class BinaryOp extends FormulaNode {
  final String op;
  final FormulaNode left;
  final FormulaNode right;
  const BinaryOp(this.op, this.left, this.right);
}

class FunctionCall extends FormulaNode {
  final String name;
  final List<FormulaNode> arguments;
  const FunctionCall(this.name, this.arguments);
}

// ---------------------------------------------------------------------------
// Tokenizer + parser (recursive descent, Excel precedence)
// ---------------------------------------------------------------------------

class _Token {
  final String type; // number|string|ident|cell|op|eof
  final String text;
  const _Token(this.type, this.text);
}

class FormulaParser {
  /// Parses a formula (with or without the leading `=`) into an AST.
  ///
  /// Throws [FormatException] on syntax errors.
  static FormulaNode parse(String formula) {
    var source = formula.trim();
    if (source.startsWith('=')) source = source.substring(1);
    final parser = FormulaParser._(_tokenize(source));
    final node = parser._comparison();
    parser._expect('eof');
    return node;
  }

  FormulaParser._(this._tokens);

  final List<_Token> _tokens;
  int _index = 0;

  _Token get _current => _tokens[_index];

  _Token _advance() => _tokens[_index++];

  void _expect(String type) {
    if (_current.type != type) {
      throw FormatException(
        'Expected $type but found "${_current.text}" in formula',
      );
    }
    _index++;
  }

  // comparison: concat (( = | <> | < | <= | > | >= ) concat)*
  FormulaNode _comparison() {
    var node = _concat();
    while (_current.type == 'op' &&
        const {'=', '<>', '<', '<=', '>', '>='}.contains(_current.text)) {
      final op = _advance().text;
      node = BinaryOp(op, node, _concat());
    }
    return node;
  }

  FormulaNode _concat() {
    var node = _additive();
    while (_current.type == 'op' && _current.text == '&') {
      _advance();
      node = BinaryOp('&', node, _additive());
    }
    return node;
  }

  FormulaNode _additive() {
    var node = _multiplicative();
    while (_current.type == 'op' &&
        (_current.text == '+' || _current.text == '-')) {
      final op = _advance().text;
      node = BinaryOp(op, node, _multiplicative());
    }
    return node;
  }

  FormulaNode _multiplicative() {
    var node = _power();
    while (_current.type == 'op' &&
        (_current.text == '*' || _current.text == '/')) {
      final op = _advance().text;
      node = BinaryOp(op, node, _power());
    }
    return node;
  }

  // Right-associative exponentiation.
  FormulaNode _power() {
    final node = _unary();
    if (_current.type == 'op' && _current.text == '^') {
      _advance();
      return BinaryOp('^', node, _power());
    }
    return node;
  }

  FormulaNode _unary() {
    if (_current.type == 'op' &&
        (_current.text == '-' || _current.text == '+')) {
      final op = _advance().text;
      return UnaryOp(op, _unary());
    }
    return _primary();
  }

  FormulaNode _primary() {
    final token = _current;
    switch (token.type) {
      case 'number':
        _advance();
        return NumberLiteral(num.parse(token.text));
      case 'string':
        _advance();
        return StringLiteral(token.text);
      case 'cell':
        _advance();
        final start = CellAddress.parse(token.text);
        if (_current.type == 'op' && _current.text == ':') {
          _advance();
          if (_current.type != 'cell') {
            throw FormatException('Expected cell after ":" in range');
          }
          final end = CellAddress.parse(_advance().text);
          return RangeReference(start, end);
        }
        return CellReference(start);
      case 'ident':
        _advance();
        final upper = token.text.toUpperCase();
        if (upper == 'TRUE') return const BoolLiteral(true);
        if (upper == 'FALSE') return const BoolLiteral(false);
        _expect('(');
        final arguments = <FormulaNode>[];
        if (_current.type != ')') {
          arguments.add(_comparison());
          while (_current.type == 'op' && _current.text == ',') {
            _advance();
            arguments.add(_comparison());
          }
        }
        _expect(')');
        return FunctionCall(upper, arguments);
      case '(':
        _advance();
        final node = _comparison();
        _expect(')');
        return node;
      default:
        throw FormatException('Unexpected "${token.text}" in formula');
    }
  }

  static List<_Token> _tokenize(String source) {
    final tokens = <_Token>[];
    var i = 0;
    while (i < source.length) {
      final char = source[i];
      if (char == ' ' || char == '\t') {
        i++;
        continue;
      }
      // Numbers: 12, 3.5
      final numberMatch = RegExp(r'^[0-9]+(\.[0-9]+)?').firstMatch(
        source.substring(i),
      );
      if (numberMatch != null) {
        tokens.add(_Token('number', numberMatch.group(0)!));
        i += numberMatch.end;
        continue;
      }
      // Strings: "text" with "" escaping the quote (Excel style).
      if (char == '"') {
        final buffer = StringBuffer();
        i++;
        while (i < source.length) {
          if (source[i] == '"') {
            if (i + 1 < source.length && source[i + 1] == '"') {
              buffer.write('"');
              i += 2;
              continue;
            }
            break;
          }
          buffer.write(source[i]);
          i++;
        }
        if (i >= source.length) {
          throw const FormatException('Unterminated string in formula');
        }
        i++; // closing quote
        tokens.add(_Token('string', buffer.toString()));
        continue;
      }
      // Cell references and identifiers (function names, TRUE/FALSE).
      final wordMatch =
          RegExp(r'^[A-Za-z_][A-Za-z0-9_]*').firstMatch(source.substring(i));
      if (wordMatch != null) {
        final word = wordMatch.group(0)!;
        final isCell = RegExp(r'^[A-Z]+[1-9][0-9]*$').hasMatch(word);
        tokens.add(_Token(isCell ? 'cell' : 'ident', word));
        i += wordMatch.end;
        continue;
      }
      // Two-char operators first.
      if (i + 1 < source.length) {
        final pair = source.substring(i, i + 2);
        if (pair == '<>' || pair == '<=' || pair == '>=') {
          tokens.add(_Token('op', pair));
          i += 2;
          continue;
        }
      }
      if ('+-*/^&=<>:,'.contains(char)) {
        tokens.add(_Token('op', char));
        i++;
        continue;
      }
      if (char == '(' || char == ')') {
        tokens.add(_Token(char, char));
        i++;
        continue;
      }
      throw FormatException('Unexpected character "$char" in formula');
    }
    tokens.add(const _Token('eof', ''));
    return tokens;
  }

  /// All cell addresses a formula depends on (ranges expanded).
  static Set<CellAddress> dependencies(FormulaNode node) {
    final out = <CellAddress>{};
    void walk(FormulaNode n) {
      switch (n) {
        case CellReference(:final address):
          out.add(address);
        case RangeReference():
          out.addAll(n.expand());
        case UnaryOp(:final operand):
          walk(operand);
        case BinaryOp(:final left, :final right):
          walk(left);
          walk(right);
        case FunctionCall(:final arguments):
          arguments.forEach(walk);
        default:
          break;
      }
    }

    walk(node);
    return out;
  }
}

// ---------------------------------------------------------------------------
// Evaluator
// ---------------------------------------------------------------------------

/// Evaluates a parsed formula against a cell-value lookup.
///
/// Scalar semantics follow Excel where it is cheap to do so: empty cells act
/// as `0` in numeric context and `""` in string context; error values
/// propagate; a range used as a scalar is `#VALUE!`.
class FormulaEvaluator {
  final Object? Function(CellAddress address) lookup;

  const FormulaEvaluator(this.lookup);

  Object? evaluate(FormulaNode node) {
    switch (node) {
      case NumberLiteral(:final value):
        return value;
      case StringLiteral(:final value):
        return value;
      case BoolLiteral(:final value):
        return value;
      case CellReference(:final address):
        final value = lookup(address);
        // A section cell used as a scalar is #VALUE! (like text in
        // arithmetic).
        return value is OpaqueCellValue ? FormulaError.value : value;
      case RangeReference():
        return FormulaError.value;
      case UnaryOp(:final op, :final operand):
        final v = evaluate(operand);
        if (v is FormulaError) return v;
        final f = webworkFormulaUnaryOperators[op];
        return f == null ? FormulaError.generic : f(v);
      case BinaryOp():
        return _binary(node);
      case FunctionCall():
        return _call(node);
    }
  }

  Object? _binary(BinaryOp node) {
    final left = evaluate(node.left);
    if (left is FormulaError) return left;
    final right = evaluate(node.right);
    if (right is FormulaError) return right;
    final f = webworkFormulaOperators[node.op];
    return f == null ? FormulaError.generic : f(left, right);
  }

  /// Dispatches a call through [webworkFormulaCatalog] — the **one** library
  /// (D34 §5, seam S28).
  ///
  /// The arguments are handed over as **thunks**, which is what lets `IF` leave
  /// a branch unevaluated without needing an implementation of its own here.
  /// A range argument marshals to a `List<Object?>` of its values; that is the
  /// argument path only, and `evaluate` keeps the D7 rule that a bare range in
  /// *scalar* position is `#VALUE!`.
  Object? _call(FunctionCall node) {
    final function = webworkFormulaCatalog[node.name];
    if (function == null) return FormulaError.name;
    return function([
      for (final argument in node.arguments) () => _argument(argument),
    ]);
  }

  /// One argument, evaluated — a range as the list of its values.
  Object? _argument(FormulaNode node) {
    if (node is RangeReference) {
      return [for (final address in node.expand()) lookup(address)];
    }
    return evaluate(node);
  }

  /// Human display form of a computed value (whole doubles shown as ints).
  static String displayValue(Object? value) {
    if (value == null) return '';
    if (value is double && value == value.roundToDouble() && value.isFinite) {
      return value.toInt().toString();
    }
    return value.toString();
  }
}

// ---------------------------------------------------------------------------
// Sheet engine — dependency tracking + recalculation on edit
// ---------------------------------------------------------------------------

/// Computes and caches cell values for a [WebworkSheet], tracking formula
/// dependencies so edits recalculate exactly the transitive dependents.
class SheetEngine {
  final WebworkSheet sheet;

  final Map<CellAddress, Object?> _computed = {};
  final Map<CellAddress, FormulaNode> _asts = {};
  final Map<CellAddress, Set<CellAddress>> _dependsOn = {};
  final Map<CellAddress, Set<CellAddress>> _dependents = {};

  /// Addresses recomputed by the most recent edit (dependency-tracking
  /// evidence for tests; includes the edited cell itself).
  List<CellAddress> lastRecalculated = const [];

  SheetEngine(this.sheet) {
    for (final entry in sheet.cells.entries) {
      _index(entry.key, entry.value);
    }
    _recalculate(sheet.cells.keys.toSet());
  }

  /// The computed value of [address]: literal for value cells, computed
  /// result (or [FormulaError]) for formula cells, `null` for empty cells.
  /// Section cells have no scalar value — a formula reading one as a scalar
  /// sees `#VALUE!`, and aggregates over ranges skip it (like text cells).
  Object? valueOf(CellAddress address) => _computed[address];

  /// Direct + transitive formula dependents of [address].
  Set<CellAddress> dependentsOf(CellAddress address) {
    final out = <CellAddress>{};
    void walk(CellAddress a) {
      for (final dependent in _dependents[a] ?? const <CellAddress>{}) {
        if (out.add(dependent)) walk(dependent);
      }
    }

    walk(address);
    return out;
  }

  /// Sets a literal value and recalculates dependents.
  void setValue(CellAddress address, Object? value) =>
      _edit(address, WebworkSheetCell.value(value));

  /// Sets a formula (leading `=`) and recalculates it plus dependents.
  void setFormula(CellAddress address, String formula) =>
      _edit(address, WebworkSheetCell.formula(formula));

  /// Applies a raw user edit: `=…` becomes a formula, numeric text a number,
  /// anything else a string value.
  void setRaw(CellAddress address, String raw) {
    if (raw.startsWith('=')) {
      setFormula(address, raw);
    } else {
      setValue(address, num.tryParse(raw) ?? raw);
    }
  }

  void _edit(CellAddress address, WebworkSheetCell cell) {
    sheet.cells[address] = cell;
    _unindex(address);
    _index(address, cell);
    final dirty = {address, ...dependentsOf(address)};
    _recalculate(dirty);
    lastRecalculated = dirty.toList()..sort();
  }

  void _index(CellAddress address, WebworkSheetCell cell) {
    if (cell.kind != SheetCellKind.formula) return;
    late final FormulaNode ast;
    try {
      ast = FormulaParser.parse(cell.formula!);
    } on FormatException {
      _computed[address] = FormulaError.generic;
      return;
    }
    _asts[address] = ast;
    final dependencies = FormulaParser.dependencies(ast);
    _dependsOn[address] = dependencies;
    for (final dependency in dependencies) {
      _dependents.putIfAbsent(dependency, () => {}).add(address);
    }
  }

  void _unindex(CellAddress address) {
    _asts.remove(address);
    for (final dependency in _dependsOn.remove(address) ?? const <CellAddress>{}) {
      _dependents[dependency]?.remove(address);
    }
  }

  void _recalculate(Set<CellAddress> dirty) {
    // Non-formula cells first — they are leaves.
    final formulaCells = <CellAddress>{};
    for (final address in dirty) {
      final cell = sheet.cells[address];
      switch (cell?.kind) {
        case null:
          _computed.remove(address);
        case SheetCellKind.value:
          _computed[address] = cell!.value;
        case SheetCellKind.section:
          // A section cell has no scalar value; formulas referencing it
          // see #VALUE! via _lookup.
          _computed.remove(address);
        case SheetCellKind.formula:
          formulaCells.add(address);
      }
    }
    // Formula cells: DFS with cycle detection (white/grey/black).
    final state = <CellAddress, int>{}; // 1 = visiting, 2 = done
    void visit(CellAddress address) {
      if (state[address] == 2) return;
      if (state[address] == 1) return; // cycle — handled by caller marking
      state[address] = 1;
      var inCycle = false;
      for (final dependency in _dependsOn[address] ?? const <CellAddress>{}) {
        if (_asts.containsKey(dependency)) {
          if (state[dependency] == 1) {
            inCycle = true;
          } else {
            visit(dependency);
            if (_computed[dependency] == FormulaError.cycle &&
                state[dependency] == 1) {
              inCycle = true;
            }
          }
        }
      }
      if (inCycle || _detectCycleFrom(address)) {
        _computed[address] = FormulaError.cycle;
      } else {
        _computed[address] = FormulaEvaluator(_lookup).evaluate(_asts[address]!);
      }
      state[address] = 2;
    }

    for (final address in formulaCells) {
      visit(address);
    }
  }

  /// True when [start] can reach itself through formula dependencies.
  bool _detectCycleFrom(CellAddress start) {
    final seen = <CellAddress>{};
    bool walk(CellAddress address) {
      for (final dependency in _dependsOn[address] ?? const <CellAddress>{}) {
        if (dependency == start) return true;
        if (seen.add(dependency) && walk(dependency)) return true;
      }
      return false;
    }

    return walk(start);
  }

  Object? _lookup(CellAddress address) {
    final cell = sheet.cells[address];
    if (cell == null) return null; // empty
    return switch (cell.kind) {
      SheetCellKind.section => opaqueCellValue,
      SheetCellKind.formula => _computed[address],
      SheetCellKind.value => cell.value,
    };
  }
}
