/// woneprpd135 — the sealed `FormulaValue` hierarchy (D34 §5.3) is the
/// engine's value type, and the §5.2 surface is complete.
///
/// What each group holds, and why it is worth holding:
/// * the engine answers **kinds**, not `Object?` — a section cell is
///   [FormulaSection], never the `#VALUE!` a formula reading it computes;
/// * the D7 §4.3 tokens are written in **one** place, which a source scan
///   holds rather than a comment promising it;
/// * the namespace carries the whole §5.2 list, operators and constructors
///   included, and an operator propagates an error it is handed.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000001350';
const idSheet = '00000000-0000-4000-8000-000000001351';
const idOther = '00000000-0000-4000-8000-000000001352';

WebworkDocument doc() => WebworkDocument(rootId: idRoot)
  ..attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idSheet)),
        WebworkChild(ref: WebworkRef(sectionId: idOther)),
      ],
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idSheet,
      headline: 'Sheet',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'},
          {'key': 'B'},
        ],
        'cells': {
          'A1': {'value': 2},
          'A2': {'value': 'two'},
          'A3': {'value': true},
          'B1': {'formula': '=A1/0'},
          'B2': {'\$ref': '#$idOther'},
          'B3': {'formula': '=B2+1'},
        },
      },
    ),
  )
  ..attachSection(
    WebworkSection(
      id: idOther,
      headline: 'Other',
      type: WebworkSectionType.text,
    ),
  );

FormulaValue at(SheetEngine engine, String a1) =>
    engine.valueOf(CellAddress.parse(a1));

void main() {
  group('WONEPRPD135 — the engine computes over FormulaValue', () {
    final engine = SheetEngine.forSection(doc().sections[idSheet]!);

    test('WONEPRPD135-1: every cell answers its kind', () {
      expect(at(engine, 'A1'), const FormulaNumber(2));
      expect(at(engine, 'A2'), const FormulaText('two'));
      expect(at(engine, 'A3'), FormulaBoolean.yes);
      expect(at(engine, 'C9'), FormulaBlank.instance);
      expect(at(engine, 'B1'), FormulaError.div0);
    });

    test('WONEPRPD135-2: a section cell is FormulaSection, distinct from the '
        '#VALUE! a formula reading it computes (D7 §4.4)', () {
      expect(at(engine, 'B2'), FormulaSection.instance);
      expect(at(engine, 'B3'), FormulaError.value);
      expect(at(engine, 'B2'), isNot(FormulaError.value));
    });

    test('WONEPRPD135-3: a range skips the section cell and COUNTA agrees', () {
      final e = SheetEngine.forSection(doc().sections[idSheet]!)
        ..setFormula(CellAddress.parse('C1'), '=COUNTA(A1:B2)');
      // A1, A2, A3, B1 (an error is a value), and B2 is not.
      expect(
        at(e, 'C1'),
        FormulaError.div0,
        reason: 'an error in the range propagates through COUNTA',
      );
      // Inside a range a section cell is skipped; named as a scalar it is
      // read as a value, which it is not — D7 §4.4's two halves.
      e.setFormula(CellAddress.parse('C2'), '=COUNTA(A1:A3, B2:B2)');
      expect(at(e, 'C2'), const FormulaNumber(3));
      e.setFormula(CellAddress.parse('C3'), '=COUNTA(A1:A3, B2)');
      expect(at(e, 'C3'), FormulaError.value);
    });

    test('WONEPRPD135-4: displays are the cell display forms (D7 §1.2)', () {
      expect(const FormulaNumber(3.0).display, '3');
      expect(const FormulaNumber(2.5).display, '2.5');
      expect(FormulaBoolean.yes.display, 'TRUE');
      expect(FormulaBlank.instance.display, '');
      expect(FormulaError.ref.display, '#REF!');
    });
  });

  group('WONEPRPD135 — the D7 §4.3 tokens', () {
    test('WONEPRPD135-5: one mapping, both ways', () {
      expect(
        [for (final c in FormulaErrorCode.values) c.token],
        ['#DIV/0!', '#VALUE!', '#REF!', '#NAME?', '#CYCLE!', '#ERROR!'],
      );
      for (final c in FormulaErrorCode.values) {
        expect(FormulaErrorCode.fromToken(c.token), c);
      }
      expect(FormulaErrorCode.fromToken('#NOPE!'), isNull);
    });

    test('WONEPRPD135-6: no lib/ file but formula_value.dart writes a token as '
        'a string literal', () {
      final literal = RegExp(
        r'''['"]#(DIV/0!|VALUE!|REF!|NAME\?|CYCLE!|ERROR!)['"]''',
      );
      final holders = <String>{};
      for (final file
          in Directory('lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        if (literal.hasMatch(file.readAsStringSync())) holders.add(file.path);
      }
      expect(holders, hasLength(1), reason: 'found in: $holders');
      expect(holders.single, endsWith('formula_value.dart'));
    });
  });

  group('WONEPRPD135 — the §5.2 surface is complete', () {
    const namespace = WebworkFormulaNamespace();

    test('WONEPRPD135-7: every §5.2 member is in the namespace', () {
      const spec = {
        // catalog, under the rename table
        'sum', 'average', 'min', 'max', 'count', 'countA', 'round', 'abs',
        'intFloor', 'mod', 'sqrt', 'power', 'ifElse', 'and', 'or', 'not',
        'concat', 'len', 'upper', 'lower', 'trim', 'left', 'right', 'mid',
        // single-range aliases
        'rangeSum', 'rangeAverage', 'rangeMin', 'rangeMax', 'rangeCount',
        'rangeCountA',
        // operators
        'add', 'subtract', 'multiply', 'divide', 'concatenate', 'eq', 'ne',
        'lt', 'le', 'gt', 'ge', 'negate', 'unaryPlus',
        // literal constructors
        'number', 'text', 'boolean', 'blank', 'error',
      };
      expect(WebworkFormulaNamespace.memberNames.toSet(), spec);
    });

    test(
      'WONEPRPD135-8: operators are the library\'s, and propagate errors',
      () {
        expect(namespace.invoke('add', [1, 2]), const FormulaNumber(3));
        expect(namespace.invoke('divide', [1, 0]), FormulaError.div0);
        expect(namespace.invoke('negate', [4]), const FormulaNumber(-4));
        expect(namespace.invoke('ge', [2, 2]), FormulaBoolean.yes);
        expect(
          namespace.invoke('concatenate', ['a', true]),
          const FormulaText('aTRUE'),
        );
        // An error handed to an operator comes out as itself — not as the
        // #VALUE! a coercion of it would give.
        expect(
          namespace.invoke('add', [FormulaError.ref, 1]),
          FormulaError.ref,
        );
        expect(
          namespace.invoke('concatenate', [FormulaError.name, 'x']),
          FormulaError.name,
        );
        expect(
          namespace.invoke('add', [1]),
          FormulaError.value,
          reason: 'an operator takes exactly two operands',
        );
      },
    );

    test('WONEPRPD135-9: the constructors build the variants', () {
      expect(namespace.invoke('number', [7]), const FormulaNumber(7));
      expect(namespace.invoke('text', ['x']), const FormulaText('x'));
      expect(namespace.invoke('boolean', [false]), FormulaBoolean.no);
      expect(namespace.invoke('blank', const []), FormulaBlank.instance);
      expect(namespace.invoke('error', ['#REF!']), FormulaError.ref);
      expect(namespace.invoke('error', ['cycle']), FormulaError.cycle);
      expect(namespace.invoke('error', ['nonsense']), FormulaError.value);
      expect(
        namespace.invoke('number', ['7']),
        FormulaError.value,
        reason: 'a constructor does not coerce',
      );
    });

    test('WONEPRPD135-10: sheet(ref) reads another section by 0-based index, '
        'and an unresolvable one is #REF! throughout', () {
      final d = doc();
      final withDoc = WebworkFormulaNamespace(document: d);
      final sheet = withDoc.sheet('#$idSheet');
      expect(sheet.cell(0, 0), const FormulaNumber(2));
      expect(
        sheet.range(0, 0, 2, 0),
        const FormulaRange([
          FormulaNumber(2),
          FormulaText('two'),
          FormulaBoolean(true),
        ]),
      );
      expect(
        withDoc.invoke('rangeCount', [sheet.range(0, 0, 2, 0)]),
        const FormulaNumber(1),
      );
      expect(
        withDoc.sheet('#$idOther').cell(0, 0),
        FormulaError.ref,
        reason: 'the target is not a spreadsheet',
      );
      expect(withDoc.sheet('not a ref').cell(0, 0), FormulaError.ref);
      expect(
        namespace.sheet('#$idSheet').cell(0, 0),
        FormulaError.ref,
        reason: 'with no document there is nothing to resolve against',
      );
    });
  });
}
