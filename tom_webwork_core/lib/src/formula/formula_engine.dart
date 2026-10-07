import 'package:meta/meta.dart';

import '../model/document.dart';
import '../model/errors.dart';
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

  /// The D7 §2.3 cells a formula reads **in other sheets**, as the quoted
  /// reference string each is written with and the address read (ranges
  /// expanded) — the other half of [dependencies], taken from the same AST.
  ///
  /// The reference is returned as written, because what it names depends on
  /// the document holding the formula (format spec §4.1); the engine turns it
  /// into a `(sectionId, address)` pair for its index.
  static Set<(String, CellAddress)> sheetDependencies(FormulaNode node) {
    final out = <(String, CellAddress)>{};
    void walk(FormulaNode n) {
      switch (n) {
        case CellReference(:final address, :final sheet):
          if (sheet != null) out.add((sheet, address));
        case RangeReference(:final sheet):
          if (sheet != null) {
            for (final address in n.expand()) {
              out.add((sheet, address));
            }
          }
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

/// One cell of one section: what a D7 §2.3 dependency names (§4.1).
///
/// Keyed by the section's **id**, not by the reference string a formula wrote,
/// because one section is written differently from every document that reads
/// it (`#<uuid>` at home, `../budget.webwork#<uuid>` from a neighbour) and the
/// index has to meet an edit in the section under one name.
typedef FormulaCellKey = (String sectionId, CellAddress address);

/// Computes and caches cell values for a [WebworkSheet], tracking formula
/// dependencies so edits recalculate exactly the transitive dependents.
///
/// The index holds both halves of D7 §4.1: the cells of this sheet a formula
/// reads, and the `(sectionId, address)` pairs it reads in **other** sheets
/// (§2.3). The second half is what [readersOf] and [recalculateReaders] answer
/// from; a [WebworkSheetEngines] registry uses them to carry an edit in one
/// sheet to every loaded sheet that reads it.
///
/// Cycles (§4.3) are found structurally, by one Tarjan pass over the formula
/// graph per recalculation — across sheets where a formula reads another
/// one — so every cell **on or downstream of** a cycle is `#CYCLE!`, including
/// one whose `IF` would not have taken the branch that reaches it. The pass is
/// linear in the cells it visits, which is what keeps a cold load linear.
class SheetEngine implements WebworkFormulaSheet {
  final WebworkSheet sheet;

  final Map<CellAddress, FormulaValue> _computed = {};
  final Map<CellAddress, FormulaProgram> _asts = {};
  final Map<CellAddress, Set<CellAddress>> _dependsOn = {};
  final Map<CellAddress, Set<CellAddress>> _dependents = {};

  /// Per formula cell, the §2.3 cells it reads in other sheets: the reference
  /// as parsed (what it is resolved through) and the address.
  final Map<CellAddress, Set<(WebworkRef, CellAddress)>> _crossReads = {};

  /// The reverse of [_crossReads]: section id → address there → the formula
  /// cells of this sheet that read it.
  final Map<String, Map<CellAddress, Set<CellAddress>>> _crossReaders = {};

  /// The formula cells on or downstream of a dependency cycle (§4.3).
  final Set<CellAddress> _cyclic = {};

  /// Cells whose value an edit changed since [synchronize] last reported.
  final Set<CellAddress> _unsynchronized = {};

  /// Addresses recomputed by the most recent edit (dependency-tracking
  /// evidence for tests; includes the edited cell itself).
  @visibleForTesting
  List<CellAddress> lastRecalculated = const [];

  /// Resolves a D7 §2.3 reference to the section it names, or null.
  final WebworkSection? Function(WebworkRef ref)? resolveSection;

  /// The id of the section [sheet] is the body of, when it has one. A §2.3
  /// reference to it is a local reference in all but spelling (§6 amendment),
  /// and a cross-section cycle is recognised by coming back to it.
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
    _recalculate(sheet.cells.keys.toSet(), report: false);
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

  /// Direct + transitive formula dependents of [address] in this sheet.
  @visibleForTesting
  Set<CellAddress> dependentsOf(CellAddress address) {
    final out = <CellAddress>{};
    final pending = [address];
    while (pending.isNotEmpty) {
      for (final dependent
          in _dependents[pending.removeLast()] ?? const <CellAddress>{}) {
        if (out.add(dependent)) pending.add(dependent);
      }
    }
    return out;
  }

  /// The §2.3 cells [address]'s formula reads in other sections, as
  /// `(sectionId, address)` pairs.
  @visibleForTesting
  Set<FormulaCellKey> crossDependenciesOf(CellAddress address) => {
        for (final (ref, target)
            in _crossReads[address] ?? const <(WebworkRef, CellAddress)>{})
          (ref.sectionId, target),
      };

  /// The formula cells of this sheet that read [sectionId] — at [addresses],
  /// or anywhere in it when that is null.
  @visibleForTesting
  Set<CellAddress> readersOf(
    String sectionId, [
    Iterable<CellAddress>? addresses,
  ]) {
    final bySection = _crossReaders[sectionId];
    if (bySection == null) return const {};
    if (addresses == null) {
      return {for (final readers in bySection.values) ...readers};
    }
    return {
      for (final address in addresses) ...?bySection[address],
    };
  }

  /// Whether [address] is on or downstream of a dependency cycle (§4.3).
  @visibleForTesting
  bool isCyclic(CellAddress address) => _cyclic.contains(address);

  /// Recalculates the cells of this sheet that read [sectionId] (at
  /// [addresses], or anywhere when null) plus their transitive dependents,
  /// because that section changed. Returns the cells whose **value** changed.
  Set<CellAddress> recalculateReaders(
    String sectionId, [
    Iterable<CellAddress>? addresses,
  ]) {
    final readers = readersOf(sectionId, addresses);
    if (readers.isEmpty) return const {};
    final dirty = {
      ...readers,
      for (final reader in readers) ...dependentsOf(reader),
    };
    lastRecalculated = dirty.toList()..sort();
    return _recalculate(dirty);
  }

  /// Brings [sheet]'s cells in line with [fresh] — the body as the section now
  /// stores it — recalculating exactly what differs and what depends on it.
  ///
  /// Returns every cell whose value changed since the previous call: the ones
  /// this call recalculated and the ones edits through [setValue], [setFormula]
  /// and [setRaw] changed in between. That is the shape a writer needs: an
  /// editor changes [sheet] in place and then stores it, so by the time the
  /// stored body arrives here there is nothing left to apply, and what changed
  /// is what the edit recorded.
  Set<CellAddress> synchronize(WebworkSheet fresh) {
    final changed = {..._unsynchronized};
    _unsynchronized.clear();
    final differing = <CellAddress>{
      for (final address in {...sheet.cells.keys, ...fresh.cells.keys})
        if (!_sameCell(sheet.cells[address], fresh.cells[address])) address,
    };
    if (differing.isEmpty) return changed;
    for (final address in differing) {
      final cell = fresh.cells[address];
      _unindex(address);
      if (cell == null) {
        sheet.cells.remove(address);
      } else {
        sheet.cells[address] = cell;
        _index(address, cell);
      }
    }
    final dirty = {
      ...differing,
      for (final address in differing) ...dependentsOf(address),
    };
    lastRecalculated = dirty.toList()..sort();
    return changed..addAll(_recalculate(dirty));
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
    _unsynchronized.addAll(_recalculate(dirty));
    lastRecalculated = dirty.toList()..sort();
  }

  void _index(CellAddress address, WebworkSheetCell cell) {
    if (cell.kind != WebworkSheetCellKind.formula) return;
    final FormulaNode ast;
    try {
      ast = FormulaParser.parse(cell.formula!);
    } on FormatException {
      _computed[address] = FormulaError.generic;
      return;
    }
    _asts[address] = FormulaProgram(cell.formula!, ast);
    // D34 §1.3: dependencies come from the AST, before — and independent of —
    // any lowering.
    final local = FormulaParser.dependencies(ast);
    final cross = <(WebworkRef, CellAddress)>{};
    for (final (reference, target) in FormulaParser.sheetDependencies(ast)) {
      final ref = _parseRef(reference);
      // A reference that does not parse names no section: it is `#REF!` and
      // reads nothing.
      if (ref == null) continue;
      if (_isSelf(ref)) {
        local.add(target);
      } else {
        cross.add((ref, target));
      }
    }
    _dependsOn[address] = local;
    for (final dependency in local) {
      _dependents.putIfAbsent(dependency, () => {}).add(address);
    }
    if (cross.isEmpty) return;
    _crossReads[address] = cross;
    for (final (ref, target) in cross) {
      _crossReaders
          .putIfAbsent(ref.sectionId, () => {})
          .putIfAbsent(target, () => {})
          .add(address);
    }
  }

  void _unindex(CellAddress address) {
    _asts.remove(address);
    for (final dependency
        in _dependsOn.remove(address) ?? const <CellAddress>{}) {
      _dependents[dependency]?.remove(address);
    }
    for (final (ref, target)
        in _crossReads.remove(address) ?? const <(WebworkRef, CellAddress)>{}) {
      final bySection = _crossReaders[ref.sectionId];
      if (bySection == null) continue;
      final readers = bySection[target];
      readers?.remove(address);
      if (readers != null && readers.isEmpty) bySection.remove(target);
      if (bySection.isEmpty) _crossReaders.remove(ref.sectionId);
    }
  }

  /// Whether [ref] names this engine's own section from inside it.
  bool _isSelf(WebworkRef ref) =>
      ref.isInternal && selfId != null && ref.sectionId == selfId;

  /// Recomputes [dirty] — which must be closed under [dependentsOf] — and
  /// returns the cells whose value changed (when [report]).
  Set<CellAddress> _recalculate(Set<CellAddress> dirty, {bool report = true}) {
    final before = report
        ? {for (final address in dirty) address: valueOf(address)}
        : const <CellAddress, FormulaValue>{};
    final formulaCells = <CellAddress>[];
    for (final address in dirty) {
      _cyclic.remove(address);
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
          if (_asts.containsKey(address)) {
            formulaCells.add(address);
          } else {
            // A formula D7 §2.1 rejects: `#ERROR!`, with its source kept. It
            // has no program and extracted no dependencies.
            _computed[address] = FormulaError.generic;
          }
      }
    }
    if (formulaCells.isNotEmpty) {
      final pass = _RecalculationPass(this, dirty);
      for (final address in formulaCells) {
        pass.run(address);
      }
    }
    if (!report) return const {};
    return {
      for (final MapEntry(:key, :value) in before.entries)
        if (!_sameValue(value, valueOf(key))) key,
    };
  }

  FormulaValue _lookup(CellAddress address) {
    final cell = sheet.cells[address];
    if (cell == null) return FormulaBlank.instance;
    return switch (cell.kind) {
      WebworkSheetCellKind.section => FormulaSection.instance,
      // Not yet computed only while a pass is running, for a cell it has not
      // reached — which the evaluation order never reads.
      WebworkSheetCellKind.formula => _computed[address] ?? FormulaBlank.instance,
      WebworkSheetCellKind.value => formulaValueOfLiteral(cell.value),
    };
  }
}

WebworkRef? _parseRef(String reference) {
  try {
    return WebworkRef.parse(reference);
  } on FormatException {
    return null;
  }
}

/// Whether two values are the same for the purpose of "did this cell change"
/// — `==`, except that a number that is not equal to itself (NaN) is the same
/// as itself, or a recalculation could report it changed forever.
bool _sameValue(FormulaValue a, FormulaValue b) =>
    a == b || (a.runtimeType == b.runtimeType && a.display == b.display);

bool _sameCell(WebworkSheetCell? a, WebworkSheetCell? b) {
  if (a == null || b == null) return a == null && b == null;
  if (a.kind != b.kind) return false;
  return switch (a.kind) {
    WebworkSheetCellKind.value =>
      a.value == b.value && a.value.runtimeType == b.value.runtimeType,
    WebworkSheetCellKind.formula => a.formula == b.formula,
    WebworkSheetCellKind.section => a.ref == b.ref,
  };
}

/// One recalculation: the order, the cycles and the §2.3 reads of one call to
/// `_recalculate`.
///
/// The formula graph it walks has a node per formula cell — of this sheet, and
/// of every other sheet a formula reaches through §2.3 — and an edge from a
/// formula to each formula it reads. One Tarjan walk finds its strongly
/// connected components and emits them **dependencies first**, which is the
/// evaluation order; a component with more than one member, or one that reads
/// itself, is a cycle, and a component that reads a cyclic one is downstream
/// of it. Both are `#CYCLE!` (§4.3), decided from the graph and never from
/// which branch an `IF` took.
///
/// Only this sheet's **dirty** formula cells are nodes to evaluate. A clean
/// cell of this sheet is a leaf: an edit reaches every cell whose inputs it
/// changed through the dependents index, so a cell outside the dirty set kept
/// both its value and its cycle status. Another sheet's formula cells are
/// nodes too — for their cycle status only; their values are computed on
/// demand, once per pass, when a formula of this sheet reads them.
final class _RecalculationPass {
  _RecalculationPass(this.engine, this.dirty);

  final SheetEngine engine;
  final Set<CellAddress> dirty;

  String get _self => engine.selfId ?? '';

  /// Every section this pass has resolved, by id.
  final Map<String, WebworkSection> _sections = {};

  /// Bodies of other sheets read this pass. Null for one that does not parse,
  /// which reads as unresolved (`#REF!`).
  final Map<String, WebworkSheet?> _sheets = {};

  final Map<FormulaCellKey, FormulaNode?> _remoteAsts = {};
  final Map<FormulaCellKey, FormulaValue> _remoteValues = {};

  /// Finished nodes: on or downstream of a cycle, or not.
  final Map<FormulaCellKey, bool> _cyclic = {};

  /// Evaluates the dirty formula cell [address] and everything it waits on.
  void run(CellAddress address) {
    final key = (_self, address);
    if (!_cyclic.containsKey(key)) _walk(key);
  }

  bool _isLocal(FormulaCellKey key) => key.$1 == _self;

  /// Whether [key] is a node of this pass's graph.
  bool _isNode(FormulaCellKey key) {
    if (_isLocal(key)) {
      return dirty.contains(key.$2) && engine._asts.containsKey(key.$2);
    }
    return _remoteAst(key) != null;
  }

  /// The cycle status of a cell that is not a node: a clean formula of this
  /// sheet keeps the one it had; anything else is a value, a blank, a section
  /// cell or a formula that does not parse, none of which is on a cycle.
  bool _leafCyclic(FormulaCellKey key) =>
      _isLocal(key) && engine._cyclic.contains(key.$2);

  bool _cyclicOf(FormulaCellKey key) {
    final known = _cyclic[key];
    if (known != null) return known;
    if (!_isNode(key)) return _leafCyclic(key);
    _walk(key);
    return _cyclic[key]!;
  }

  /// The cells [key]'s formula reads, as keys.
  List<FormulaCellKey> _successors(FormulaCellKey key) {
    final (sectionId, address) = key;
    final out = <FormulaCellKey>[];
    if (_isLocal(key)) {
      for (final dependency
          in engine._dependsOn[address] ?? const <CellAddress>{}) {
        out.add((_self, dependency));
      }
      for (final (ref, target) in engine._crossReads[address] ??
          const <(WebworkRef, CellAddress)>{}) {
        final section = _resolve(ref, null);
        if (section != null) out.add((_keyOf(section), target));
      }
      return out;
    }
    final ast = _remoteAst(key)!;
    for (final dependency in FormulaParser.dependencies(ast)) {
      out.add((sectionId, dependency));
    }
    final holder = _sections[sectionId]!;
    for (final (reference, target) in FormulaParser.sheetDependencies(ast)) {
      final ref = _parseRef(reference);
      final section = ref == null ? null : _resolve(ref, holder);
      if (section != null) out.add((_keyOf(section), target));
    }
    return out;
  }

  String _keyOf(WebworkSection section) =>
      section.id == engine.selfId ? _self : section.id;

  /// The spreadsheet section [ref] names, written in [holder] — or in the
  /// engine's own section when [holder] is null — or null.
  WebworkSection? _resolve(WebworkRef ref, WebworkSection? holder) {
    final WebworkSection? section;
    if (holder == null) {
      section = engine.resolveSection?.call(ref);
    } else {
      // The reference is written in [holder]'s document: resolved from there,
      // relative to its locator, not from the origin's.
      final document = holder.document;
      section = document == null
          ? engine.resolveSection?.call(ref)
          : document.resolveRef(ref, resolver: engine.resolver);
    }
    if (section == null || section.type != WebworkSectionType.spreadsheet) {
      return null;
    }
    if (section.id != engine.selfId && _sheetOf(section) == null) return null;
    _sections[section.id] ??= section;
    return section;
  }

  WebworkSheet? _sheetOf(WebworkSection section) =>
      _sheets.putIfAbsent(section.id, () {
        try {
          return const WebworkSheetCodec().sheetFromSection(section);
        } on WebworkFormatException {
          return null;
        } on FormatException {
          return null;
        }
      });

  /// The AST of another sheet's formula cell, or null when [key] holds no
  /// formula that parses.
  FormulaNode? _remoteAst(FormulaCellKey key) =>
      _remoteAsts.putIfAbsent(key, () {
        final section = _sections[key.$1];
        final cell = section == null ? null : _sheetOf(section)?.cells[key.$2];
        if (cell == null || cell.kind != WebworkSheetCellKind.formula) {
          return null;
        }
        try {
          return FormulaParser.parse(cell.formula!);
        } on FormatException {
          return null;
        }
      });

  /// Tarjan's algorithm from [root], iteratively — a chain of formulas is as
  /// deep as a sheet is long, and the walk must not be bounded by the stack.
  void _walk(FormulaCellKey root) {
    final index = <FormulaCellKey, int>{};
    final low = <FormulaCellKey, int>{};
    final successors = <FormulaCellKey, List<FormulaCellKey>>{};
    final stack = <FormulaCellKey>[];
    final onStack = <FormulaCellKey>{};
    final frames = <_Frame>[];
    var counter = 0;

    void open(FormulaCellKey key) {
      index[key] = counter;
      low[key] = counter;
      counter++;
      stack.add(key);
      onStack.add(key);
      final next = _successors(key);
      successors[key] = next;
      frames.add(_Frame(key, next));
    }

    open(root);
    while (frames.isNotEmpty) {
      final frame = frames.last;
      if (frame.next < frame.successors.length) {
        final successor = frame.successors[frame.next++];
        if (_cyclic.containsKey(successor) || !_isNode(successor)) continue;
        final seen = index[successor];
        if (seen == null) {
          open(successor);
        } else if (onStack.contains(successor) && seen < low[frame.key]!) {
          low[frame.key] = seen;
        }
        continue;
      }
      frames.removeLast();
      final key = frame.key;
      if (frames.isNotEmpty) {
        final parent = frames.last.key;
        if (low[key]! < low[parent]!) low[parent] = low[key]!;
      }
      if (low[key] != index[key]) continue;
      final members = <FormulaCellKey>[];
      FormulaCellKey member;
      do {
        member = stack.removeLast();
        onStack.remove(member);
        members.add(member);
      } while (member != key);
      _finish(members, successors);
    }
  }

  /// Settles one strongly connected component, whose successors outside it
  /// are all settled already.
  void _finish(
    List<FormulaCellKey> members,
    Map<FormulaCellKey, List<FormulaCellKey>> successors,
  ) {
    final memberSet = members.toSet();
    var cyclic = members.length > 1 ||
        successors[members.single]!.contains(members.single);
    if (!cyclic) {
      search:
      for (final member in members) {
        for (final successor in successors[member]!) {
          if (memberSet.contains(successor)) continue;
          if (_cyclic[successor] ?? _leafCyclic(successor)) {
            cyclic = true;
            break search;
          }
        }
      }
    }
    for (final member in members) {
      _cyclic[member] = cyclic;
      if (!_isLocal(member)) continue;
      final address = member.$2;
      if (cyclic) {
        engine._cyclic.add(address);
        engine._computed[address] = FormulaError.cycle;
      } else {
        engine._computed[address] = _evaluateLocal(address);
      }
    }
  }

  FormulaValue _evaluateLocal(CellAddress address) =>
      webworkFormulaCellResult(engine.backend.evaluate(
        engine._asts[address]!,
        FormulaEvaluationContext(
          currentSheet: WebworkLookupSheet(engine._lookup),
          sheet: (reference) => _sheet(reference, null),
        ),
      ));

  /// The sheet [reference] names, written in [holder] (null: the engine's own
  /// section).
  WebworkFormulaSheet _sheet(String reference, WebworkSection? holder) {
    final ref = _parseRef(reference);
    if (ref == null) return const WebworkUnresolvedSheet();
    if (holder == null && engine._isSelf(ref)) {
      return WebworkLookupSheet(engine._lookup);
    }
    final section = _resolve(ref, holder);
    if (section == null) return const WebworkUnresolvedSheet();
    // The origin's own sheet is the live one, edits and all — and every cell
    // of it a formula here can reach is settled before that formula runs.
    if (section.id == engine.selfId) return WebworkLookupSheet(engine._lookup);
    return WebworkLookupSheet((address) => _remoteCell(section, address));
  }

  FormulaValue _remoteCell(WebworkSection section, CellAddress address) {
    final cell = _sheetOf(section)?.cells[address];
    if (cell == null) return FormulaBlank.instance;
    switch (cell.kind) {
      case WebworkSheetCellKind.section:
        return FormulaSection.instance;
      case WebworkSheetCellKind.value:
        return formulaValueOfLiteral(cell.value);
      case WebworkSheetCellKind.formula:
        final key = (section.id, address);
        final known = _remoteValues[key];
        if (known != null) return known;
        final ast = _remoteAst(key);
        final FormulaValue value;
        if (ast == null) {
          value = FormulaError.generic;
        } else if (_cyclicOf(key)) {
          value = FormulaError.cycle;
        } else {
          // Evaluated by the origin's backend, so a cross-section read never
          // mixes two backends.
          value = webworkFormulaCellResult(engine.backend.evaluate(
            FormulaProgram(cell.formula!, ast),
            FormulaEvaluationContext(
              currentSheet: WebworkLookupSheet(
                (local) => _remoteCell(section, local),
              ),
              sheet: (reference) => _sheet(reference, section),
            ),
          ));
        }
        return _remoteValues[key] = value;
    }
  }
}

final class _Frame {
  _Frame(this.key, this.successors);

  final FormulaCellKey key;
  final List<FormulaCellKey> successors;
  int next = 0;
}
