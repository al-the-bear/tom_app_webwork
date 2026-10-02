import '../model/document.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import 'formula_backend.dart';
import 'formula_functions.dart';
import 'formula_value.dart';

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

/// One cell, D7 §2.2 — with its `$` markers — optionally in another sheet
/// (§2.3).
///
/// The `$` flags are carried and never evaluated: §2.2 makes them matter to
/// structural rewriting and copy/fill only. They are on the node because a
/// rewrite that re-emitted `$A$1` as `A1` would silently change what the next
/// fill does.
class CellReference extends FormulaNode {
  final CellAddress address;
  final bool absoluteColumn;
  final bool absoluteRow;

  /// The §2.3 quoted reference string of the sheet this cell lives in, or null
  /// for the formula's own sheet.
  final String? sheet;

  const CellReference(
    this.address, {
    this.absoluteColumn = false,
    this.absoluteRow = false,
    this.sheet,
  });
}

class RangeReference extends FormulaNode {
  final CellAddress start;
  final CellAddress end;
  final bool startAbsoluteColumn;
  final bool startAbsoluteRow;
  final bool endAbsoluteColumn;
  final bool endAbsoluteRow;

  /// See [CellReference.sheet].
  final String? sheet;

  const RangeReference(
    this.start,
    this.end, {
    this.startAbsoluteColumn = false,
    this.startAbsoluteRow = false,
    this.endAbsoluteColumn = false,
    this.endAbsoluteRow = false,
    this.sheet,
  });

  /// All addresses in the rectangle, row-major.
  List<CellAddress> expand() => [
        for (var row = start.row; row <= end.row; row++)
          for (var col = start.column; col <= end.column; col++)
            CellAddress(col, row),
      ];
}

/// An error written into a formula as a literal — in practice `#REF!`, which
/// D7 §2.2's row/column delete puts where a reference to a deleted cell was.
/// It evaluates to itself, so it propagates like any error.
class ErrorLiteral extends FormulaNode {
  final FormulaError error;
  const ErrorLiteral(this.error);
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
      case 'error':
        _advance();
        return ErrorLiteral(
          FormulaError(FormulaErrorCode.fromToken(token.text)!),
        );
      case 'sheet':
        _advance();
        if (_current.type != 'cell') {
          throw const FormatException(
              'Expected a cell after the sheet reference in formula');
        }
        return _reference(_advance().text, token.text);
      case 'cell':
        _advance();
        return _reference(token.text, null);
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

  /// A cell or a range starting at [first], in [sheet] when that is set.
  FormulaNode _reference(String first, String? sheet) {
    final start = _Cell.parse(first);
    if (_current.type == 'op' && _current.text == ':') {
      _advance();
      if (_current.type != 'cell') {
        throw const FormatException('Expected cell after ":" in range');
      }
      final end = _Cell.parse(_advance().text);
      return RangeReference(
        start.address,
        end.address,
        startAbsoluteColumn: start.absoluteColumn,
        startAbsoluteRow: start.absoluteRow,
        endAbsoluteColumn: end.absoluteColumn,
        endAbsoluteRow: end.absoluteRow,
        sheet: sheet,
      );
    }
    return CellReference(
      start.address,
      absoluteColumn: start.absoluteColumn,
      absoluteRow: start.absoluteRow,
      sheet: sheet,
    );
  }

  static final RegExp _cellToken =
      RegExp(r'^\$?[A-Z]+\$?[1-9][0-9]*(?![A-Za-z0-9_$])');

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
      // §4.3 error literals (`#REF!` and its siblings), matched exactly: a
      // `#` that begins none of them is not a token.
      if (char == '#') {
        final code = FormulaErrorCode.values
            .where((c) => source.startsWith(c.token, i))
            .firstOrNull;
        if (code == null) {
          throw FormatException('Unexpected character "#" in formula');
        }
        tokens.add(_Token('error', code.token));
        i += code.token.length;
        continue;
      }
      // §2.3: a quoted reference string, then `!`, names another sheet.
      if (char == "'") {
        final close = source.indexOf("'", i + 1);
        if (close < 0) {
          throw const FormatException(
              'Unterminated sheet reference in formula');
        }
        if (close + 1 >= source.length || source[close + 1] != '!') {
          throw const FormatException(
              'Expected "!" after the sheet reference in formula');
        }
        tokens.add(_Token('sheet', source.substring(i + 1, close)));
        i = close + 2;
        continue;
      }
      // Cell references (§2.2, `$` included), then identifiers.
      final cellMatch = _cellToken.firstMatch(source.substring(i));
      if (cellMatch != null) {
        tokens.add(_Token('cell', cellMatch.group(0)!));
        i += cellMatch.end;
        continue;
      }
      final wordMatch =
          RegExp(r'^[A-Za-z_][A-Za-z0-9_]*').firstMatch(source.substring(i));
      if (wordMatch != null) {
        tokens.add(_Token('ident', wordMatch.group(0)!));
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

  /// All cell addresses **of its own sheet** a formula depends on (ranges
  /// expanded). A §2.3 reference into another sheet is not one of them.
  static Set<CellAddress> dependencies(FormulaNode node) {
    final out = <CellAddress>{};
    void walk(FormulaNode n) {
      switch (n) {
        case CellReference(:final address, :final sheet):
          if (sheet == null) out.add(address);
        case RangeReference(:final sheet):
          if (sheet == null) out.addAll(n.expand());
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

/// A cell token split into its address and its two `$` markers.
class _Cell {
  final CellAddress address;
  final bool absoluteColumn;
  final bool absoluteRow;

  const _Cell(this.address, this.absoluteColumn, this.absoluteRow);

  static final RegExp _pattern = RegExp(r'^(\$?)([A-Z]+)(\$?)([1-9][0-9]*)$');

  static _Cell parse(String token) {
    final match = _pattern.firstMatch(token);
    if (match == null) throw FormatException('Not a cell reference: "$token"');
    return _Cell(
      CellAddress.parse('${match.group(2)}${match.group(4)}'),
      match.group(1)!.isNotEmpty,
      match.group(3)!.isNotEmpty,
    );
  }
}

// ---------------------------------------------------------------------------
// Printer — the inverse of the parser
// ---------------------------------------------------------------------------

/// Emits a formula AST as D7 §2 source, with the leading `=`.
///
/// The inverse of [FormulaParser.parse] up to whitespace and redundant
/// parentheses: the AST keeps neither, so the printer re-derives the
/// parentheses an expression **needs** from operator precedence. It exists for
/// structural rewriting — a reference can only be moved by parsing the
/// formula, changing the node and printing it again; doing it on the string
/// rewrites the `A1` inside `"see A1"` too.
String webworkFormulaSource(FormulaNode node) => '=${_print(node, 0)}';

/// The reference text of one cell — `$A$1`, `B2` — without any sheet prefix.
String webworkCellReferenceText(
  CellAddress address, {
  bool absoluteColumn = false,
  bool absoluteRow = false,
}) =>
    '${absoluteColumn ? r'$' : ''}'
    '${CellAddress.lettersFromColumnIndex(address.column)}'
    '${absoluteRow ? r'$' : ''}${address.row}';

const Map<String, int> _precedence = {
  '=': 1, '<>': 1, '<': 1, '<=': 1, '>': 1, '>=': 1,
  '&': 2,
  '+': 3, '-': 3,
  '*': 4, '/': 4,
  '^': 5,
};

String _print(FormulaNode node, int parent) {
  switch (node) {
    case NumberLiteral(:final value):
      return FormulaNumber(value).display;
    case StringLiteral(:final value):
      return '"${value.replaceAll('"', '""')}"';
    case BoolLiteral(:final value):
      return value ? 'TRUE' : 'FALSE';
    case ErrorLiteral(:final error):
      return error.token;
    case CellReference():
      final prefix = node.sheet == null ? '' : "'${node.sheet}'!";
      return '$prefix${webworkCellReferenceText(
        node.address,
        absoluteColumn: node.absoluteColumn,
        absoluteRow: node.absoluteRow,
      )}';
    case RangeReference():
      final prefix = node.sheet == null ? '' : "'${node.sheet}'!";
      final start = webworkCellReferenceText(
        node.start,
        absoluteColumn: node.startAbsoluteColumn,
        absoluteRow: node.startAbsoluteRow,
      );
      final end = webworkCellReferenceText(
        node.end,
        absoluteColumn: node.endAbsoluteColumn,
        absoluteRow: node.endAbsoluteRow,
      );
      return '$prefix$start:$end';
    case UnaryOp(:final op, :final operand):
      // Unary binds tighter than every binary operator, so its operand needs
      // parentheses whenever it is one.
      final text = '$op${_print(operand, 6)}';
      return parent > 6 ? '($text)' : text;
    case BinaryOp(:final op, :final left, :final right):
      final own = _precedence[op] ?? 0;
      // `^` is right-associative; every other operator is left-associative.
      // The side an equal-precedence child would *not* have parsed on is the
      // side that needs the parentheses.
      final rightAssociative = op == '^';
      final l = _print(left, rightAssociative ? own + 1 : own);
      final r = _print(right, rightAssociative ? own : own + 1);
      final text = '$l$op$r';
      return own < parent ? '($text)' : text;
    case FunctionCall(:final name, :final arguments):
      return '$name(${arguments.map((a) => _print(a, 0)).join(',')})';
  }
}

// ---------------------------------------------------------------------------
// Evaluator
// ---------------------------------------------------------------------------

/// The native backend's AST walk (D34 §4.2).
///
/// Scalar semantics follow Excel where it is cheap to do so: empty cells act
/// as `0` in numeric context and `""` in string context; error values
/// propagate; a range used as a scalar is `#VALUE!`. Every cell is read
/// through [context]'s sheets — the same two accessors a lowered expression
/// calls — so a section cell's scalar rule and a §2.3 reference's `#REF!` are
/// decided once, by the sheet, for both backends.
class FormulaEvaluator {
  final FormulaEvaluationContext context;

  const FormulaEvaluator(this.context);

  WebworkFormulaSheet _sheetOf(String? reference) =>
      reference == null ? context.currentSheet : context.sheet(reference);

  FormulaValue evaluate(FormulaNode node) {
    switch (node) {
      case NumberLiteral(:final value):
        return FormulaNumber(value);
      case StringLiteral(:final value):
        return FormulaText(value);
      case BoolLiteral(:final value):
        return FormulaBoolean(value);
      case ErrorLiteral(:final error):
        return error;
      case CellReference(:final address, :final sheet):
        return _sheetOf(sheet).cell(address.row - 1, address.column);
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

  FormulaValue _binary(BinaryOp node) {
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
  /// A range argument marshals to a [FormulaRange] of its values; that is the
  /// argument path only, and `evaluate` keeps the D7 rule that a bare range in
  /// *scalar* position is `#VALUE!`.
  FormulaValue _call(FunctionCall node) {
    final function = webworkFormulaCatalog[node.name];
    if (function == null) return FormulaError.name;
    return function([
      for (final argument in node.arguments) () => _argument(argument),
    ]);
  }

  /// One argument, evaluated — a range as the list of its values.
  FormulaValue _argument(FormulaNode node) {
    if (node is RangeReference) {
      return _sheetOf(node.sheet).range(
        node.start.row - 1,
        node.start.column,
        node.end.row - 1,
        node.end.column,
      );
    }
    return evaluate(node);
  }
}

// ---------------------------------------------------------------------------
// Sheet engine — dependency tracking + recalculation on edit
// ---------------------------------------------------------------------------

/// Computes and caches cell values for a [WebworkSheet], tracking formula
/// dependencies so edits recalculate exactly the transitive dependents.
class SheetEngine implements WebworkFormulaSheet {
  final WebworkSheet sheet;

  final Map<CellAddress, FormulaValue> _computed = {};
  final Map<CellAddress, FormulaProgram> _asts = {};
  final Map<CellAddress, Set<CellAddress>> _dependsOn = {};
  final Map<CellAddress, Set<CellAddress>> _dependents = {};

  /// Addresses recomputed by the most recent edit (dependency-tracking
  /// evidence for tests; includes the edited cell itself).
  List<CellAddress> lastRecalculated = const [];

  /// Resolves a D7 §2.3 reference to the section it names, or null.
  final WebworkSection? Function(WebworkRef ref)? resolveSection;

  /// The id of the section [sheet] is the body of, when it has one. Needed
  /// only to recognise a cross-section cycle that comes back to it.
  final String? selfId;

  /// How a reference read **inside another sheet** finds its target, once a
  /// §2.3 read has crossed into a section [resolveSection] returned.
  ///
  /// [resolveSection] is bound to the origin's document, and a reference is
  /// relative to the document that holds it (format spec §4.1) — so a remote
  /// sheet's own references resolve through its own document and this port,
  /// never through the origin's closure.
  final WebworkDocumentResolver resolver;

  /// The D34 §4 backend every formula cell of this sheet is evaluated by.
  /// The scheduler — this class — owns the graph and the order; the backend
  /// only evaluates.
  final FormulaEvaluationBackend backend;

  /// [resolveSection] is what makes a §2.3 reference evaluate; without it every
  /// one is `#REF!`. [backend] defaults to the process's one
  /// ([webworkFormulaBackend]).
  SheetEngine(
    this.sheet, {
    this.resolveSection,
    this.selfId,
    this.resolver = const WebworkNoExternalDocuments(),
    FormulaEvaluationBackend? backend,
  }) : backend = backend ?? webworkFormulaBackend {
    for (final entry in sheet.cells.entries) {
      _index(entry.key, entry.value);
    }
    _recalculate(sheet.cells.keys.toSet());
  }

  /// The computed value of [address]: the literal for a value cell, the
  /// result (or [FormulaError]) for a formula cell, [FormulaSection] for a
  /// section cell and [FormulaBlank] for an empty one.
  FormulaValue valueOf(CellAddress address) =>
      _computed[address] ?? _lookup(address);

  /// A cell by **0-based** row and column (D34 §5.2) — what a lowered formula
  /// reads. A **scalar** read: a section cell is `#VALUE!` (D7 §4.4).
  @override
  FormulaValue cell(int row, int column) =>
      webworkScalarCellValue(valueOf(CellAddress(column, row + 1)));

  /// A rectangle by 0-based, inclusive indices, as the range argument an
  /// aggregate takes.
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
            valueOf(CellAddress(c, r + 1)),
      ]);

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
    if (cell.kind != WebworkSheetCellKind.formula) return;
    late final FormulaNode ast;
    try {
      ast = FormulaParser.parse(cell.formula!);
    } on FormatException {
      _computed[address] = FormulaError.generic;
      return;
    }
    _asts[address] = FormulaProgram(cell.formula!, ast);
    // D34 §1.3: dependencies come from the AST, before — and independent of —
    // any lowering.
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
        case WebworkSheetCellKind.value:
          _computed[address] = formulaValueOfLiteral(cell!.value);
        case WebworkSheetCellKind.section:
          // A section cell has no scalar value; formulas referencing it
          // see #VALUE! via _lookup.
          _computed.remove(address);
        case WebworkSheetCellKind.formula:
          formulaCells.add(address);
      }
    }
    // Formula cells: DFS with cycle detection (white/grey/black).
    final state = <CellAddress, int>{}; // 1 = visiting, 2 = done
    void visit(CellAddress address) {
      if (state[address] == 2) return;
      if (state[address] == 1) return; // cycle — handled by caller marking
      final program = _asts[address];
      if (program == null) {
        // A formula D7 §2.1 rejects: `#ERROR!`, which [_index] already wrote.
        // It has no program, so there is nothing to evaluate — and nothing
        // depends on it either way, since it extracted no dependencies.
        _computed[address] = FormulaError.generic;
        state[address] = 2;
        return;
      }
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
        _computed[address] = webworkFormulaCellResult(backend.evaluate(
          program,
          FormulaEvaluationContext(
            currentSheet: WebworkLookupSheet(_lookup),
            sheet: (reference) => _crossSheet(address, reference),
          ),
        ));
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

  /// The engine over a `spreadsheet` section's body, resolving §2.3
  /// references through the section's own document and [resolver].
  factory SheetEngine.forSection(
    WebworkSection section, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
    FormulaEvaluationBackend? backend,
  }) {
    final WebworkDocument? document = section.document;
    return SheetEngine(
      const WebworkSheetCodec().sheetFromSection(section),
      resolveSection: document == null
          ? null
          : (ref) => document.resolveRef(ref, resolver: resolver),
      selfId: section.id,
      resolver: resolver,
      backend: backend,
    );
  }

  /// Another sheet (§2.3), as read while evaluating [from].
  WebworkFormulaSheet _crossSheet(CellAddress from, String reference) {
    final resolve = resolveSection;
    if (resolve == null) return const WebworkUnresolvedSheet();
    return _CrossSheets(this, resolve)
        .sheet(reference, resolve, {(selfId ?? '', from)});
  }

  FormulaValue _lookup(CellAddress address) {
    final cell = sheet.cells[address];
    if (cell == null) return FormulaBlank.instance;
    return switch (cell.kind) {
      WebworkSheetCellKind.section => FormulaSection.instance,
      // Not yet computed only while a cycle is being walked.
      WebworkSheetCellKind.formula => _computed[address] ?? FormulaBlank.instance,
      WebworkSheetCellKind.value => formulaValueOfLiteral(cell.value),
    };
  }
}


/// Evaluation that follows §2.3 references from sheet to sheet.
///
/// Cell by cell and on demand, because a cycle across sections is a cycle of
/// **cells** (§4.3): two sheets that read each other are not one, and a sheet
/// extracted out of another reads its host as a matter of course. Every remote
/// formula is evaluated by the origin's backend, so a cross-section read never
/// mixes two backends.
class _CrossSheets {
  final SheetEngine _origin;
  final WebworkSection? Function(WebworkRef ref) _resolve;
  final Map<String, WebworkSheet> _sheets = {};

  _CrossSheets(this._origin, this._resolve);

  /// The sheet [reference] names, resolved through [resolve], read with the
  /// cells in [active] already on the evaluation path.
  WebworkFormulaSheet sheet(
    String reference,
    WebworkSection? Function(WebworkRef ref) resolve,
    Set<(String, CellAddress)> active,
  ) {
    final WebworkRef ref;
    try {
      ref = WebworkRef.parse(reference);
    } on FormatException {
      return const WebworkUnresolvedSheet();
    }
    final target = resolve(ref);
    if (target == null || target.type != WebworkSectionType.spreadsheet) {
      return const WebworkUnresolvedSheet();
    }
    return WebworkLookupSheet((address) => _cell(target, address, active));
  }

  FormulaValue _cell(
    WebworkSection section,
    CellAddress address,
    Set<(String, CellAddress)> active,
  ) {
    // The origin's own sheet is the live one, edits and all.
    final sheet = section.id == _origin.selfId
        ? _origin.sheet
        : _sheets.putIfAbsent(
            section.id,
            () => const WebworkSheetCodec().sheetFromSection(section),
          );
    final cell = sheet.cells[address];
    if (cell == null) return FormulaBlank.instance;
    switch (cell.kind) {
      case WebworkSheetCellKind.section:
        return FormulaSection.instance;
      case WebworkSheetCellKind.value:
        return formulaValueOfLiteral(cell.value);
      case WebworkSheetCellKind.formula:
        final key = (section.id, address);
        if (active.contains(key)) return FormulaError.cycle;
        final FormulaNode ast;
        try {
          ast = FormulaParser.parse(cell.formula!);
        } on FormatException {
          return FormulaError.generic;
        }
        final within = {...active, key};
        final document = section.document;
        // The reference is written in [section]'s document: resolved from
        // there, relative to its locator, not from the origin's.
        WebworkSection? resolve(WebworkRef ref) => document == null
            ? _resolve(ref)
            : document.resolveRef(ref, resolver: _origin.resolver);
        return webworkFormulaCellResult(_origin.backend.evaluate(
          FormulaProgram(cell.formula!, ast),
          FormulaEvaluationContext(
            currentSheet: WebworkLookupSheet(
              (local) => _cell(section, local, within),
            ),
            sheet: (reference) => this.sheet(reference, resolve, within),
          ),
        ));
    }
  }
}
