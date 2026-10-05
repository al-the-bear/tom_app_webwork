/// woneprpc21 — the D25 dataset's D5 §7 projection, and the two registries it
/// was a hole in.
///
/// The entry it replaces was a placeholder that returned `const []`. That is
/// the one shape where §7's totality assertion passes and the behaviour is
/// still wrong: a registered projection emitting nothing produces exactly the
/// silent outcome totality exists to prevent.
///
/// The line this file draws is **stored vs computed**, which is D25 §3.1's own,
/// not "wave 1 vs wave 2". A body carrying `records` holds its whole table in
/// the section and needs no index to print. A §2.3 section-backed one does not,
/// and neither do `formula`/`rollup` columns — so those are *reported*, never
/// rendered as blanks, because a blank is a claim.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'd5000000-0000-4a5b-8c6d-000000000001';
const idDataset = 'd5000000-0000-4a5b-8c6d-000000000002';
const idScript = 'd5000000-0000-4a5b-8c6d-000000000003';

const codec = WebworkDatasetCodec();
const plain = WebworkPlainTextEmitter();

WebworkSection dataset(Map<String, Object?> content, {String headline = 'Clients'}) =>
    WebworkSection(
      id: idDataset,
      headline: headline,
      type: WebworkSectionType.dataset,
      content: content,
    );

WebworkDocument documentWith(List<WebworkSection> sections) {
  final document = WebworkDocument(rootId: sections.first.id);
  for (final section in sections) {
    document.attachSection(section);
  }
  return document;
}

/// The rows of a lightweight dataset: two records, two stored properties.
const rowBody = <String, Object?>{
  'schema': [
    {'name': 'name', 'type': 'text'},
    {'name': 'tier', 'type': 'select', 'options': ['gold', 'silver']},
  ],
  'records': [
    {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme', 'tier': 'gold'},
    {'id': '00000000-0000-4000-8000-0000000000e2', 'name': 'Globex', 'tier': 'silver'},
  ],
};

/// Runs the real §7 walk and returns (lines, warnings) — the two things a §8
/// flow actually consumes.
({List<String> lines, List<String> warnings}) serialize(WebworkSection section) {
  final stream =
      WebworkSerializeVisitor().serialize(documentWith([section]), section.id);
  return (lines: plain.emit(stream.blocks), warnings: stream.warnings);
}

void main() {
  group('a stored dataset renders as its table', () {
    test('WONEPRPC21-1: schema names the columns, records fill the rows [0918]',
        () {
      final result = serialize(dataset(rowBody));
      expect(result.lines, [
        '# Clients',
        '| name | tier |',
        // The Markdown separator the plain emitter writes for a header row —
        // a dataset's first row *is* a header, unlike a sheet's, whose row 1 is
        // data like any other.
        '| --- | --- |',
        '| Acme | gold |',
        '| Globex | silver |',
      ]);
      expect(result.warnings, isEmpty);
    });

    test('WONEPRPC21-2: the record id is identity, not a column [0918]', () {
      final result = serialize(dataset(rowBody));
      // A section's UUID is not printed either; a record's is the same fact.
      expect(result.lines.join('\n'), isNot(contains('00000000-0000-4000-8000-0000000000e1')));
      expect(result.lines.join('\n'), isNot(contains('| id |')));
    });

    test(
        'WONEPRPC21-3: list values join — multiSelect and relation alike, refs '
        'verbatim [0918]', () {
      final result = serialize(dataset(const {
        'schema': [
          {'name': 'tags', 'type': 'multiSelect'},
          {'name': 'invoices', 'type': 'relation'},
        ],
        'records': [
          {
            'id': '00000000-0000-4000-8000-0000000000e1',
            'tags': ['a', 'b'],
            'invoices': ['#aaa', '#bbb'],
          },
        ],
      }));
      // A relation's refs are shown as written for the reason the sheet
      // projection shows a section cell's ref as written: resolving one is a
      // traversal, and a projection does not traverse.
      expect(result.lines.last, '| a, b | #aaa, #bbb |');
    });

    test(
        'WONEPRPC21-4: a record key the schema does not name becomes a '
        'trailing column, sorted by code point [0918]', () {
      final result = serialize(dataset(const {
        'schema': [
          {'name': 'name', 'type': 'text'},
        ],
        'records': [
          {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme', 'zeta': 'z', 'alpha': 'a'},
        ],
      }));
      // D1 §3.4's own rule for an open key set. A key a reader must preserve
      // but a print drops is a key nobody can see.
      expect(result.lines[1], '| name | alpha | zeta |');
      expect(result.lines[3], '| Acme | a | z |');
    });

    test(
        'WONEPRPC21-5: a dataset with no records prints its header and nothing '
        'else [0918]', () {
      final result = serialize(dataset(const {
        'schema': [
          {'name': 'name', 'type': 'text'},
        ],
      }));
      // Honest: the columns exist and there are no rows. Distinct from the
      // section-backed case below, where rows exist and cannot be computed.
      expect(result.lines, ['# Clients', '| name |', '| --- |']);
      expect(result.warnings, isEmpty);
    });

    test('WONEPRPC21-6: the HTML flavor is the same table [0918]', () {
      final stream = WebworkSerializeVisitor()
          .serialize(documentWith([dataset(rowBody)]), idDataset);
      final html = const WebworkHtmlEmitter().emit(stream.blocks);
      expect(html, contains('<thead><tr><th>name</th><th>tier</th></tr>'));
      expect(html, contains('<td>Acme</td>'));
    });
  });

  group('what cannot be computed is reported, never blanked', () {
    test(
        'WONEPRPC21-7: computed columns are left out and named in a warning '
        '[0918]', () {
      final result = serialize(dataset(const {
        'schema': [
          {'name': 'name', 'type': 'text'},
          {'name': 'total', 'type': 'rollup', 'via': 'invoices'},
          {'name': 'vip', 'type': 'formula', 'expr': 'total > 1000'},
        ],
        'records': [
          {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme'},
        ],
      }));

      // Omitted rather than shown empty: a declared column with blank cells
      // reads as "no values", which is false. An absent column leaves a table
      // that is internally consistent and a warning that says what is missing.
      expect(result.lines[1], '| name |');
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single, contains('total, vip'));
      expect(result.warnings.single, contains('Clients'));
    });

    test(
        'WONEPRPC21-8: a section-backed dataset is a marker, not an empty '
        'table [0918]', () {
      final result = serialize(dataset(const {
        'source': {
          'match': {
            'type': ['todo'],
          },
        },
        'schema': [
          {'name': 'headline', 'type': 'text'},
        ],
      }));

      // An empty table would assert "no rows" about a dataset that has them.
      expect(result.lines, ['# Clients', '[dataset rows are computed and were not rendered]']);
      expect(result.warnings.single, contains('§2.3'));
    });

    test('WONEPRPC21-9: a body with no schema is reported, not rendered [0918]',
        () {
      final result = serialize(dataset(const {'records': []}));
      expect(result.lines, ['# Clients', '[dataset could not be read]']);
      expect(result.warnings.single, contains('schema'));
      // Lenient, like the D1 canonicalizer: a build that refused to *read* a
      // malformed dataset would refuse to print the document holding it.
      expect(
        WebworkDataset.fromContent(const {'schema': 'not a list'}).wellFormed,
        isFalse,
      );
    });

    test(
        'WONEPRPC21-10: an unknown property type is treated as stored and '
        'rendered [0918]', () {
      final result = serialize(dataset(const {
        'schema': [
          {'name': 'mood', 'type': 'emoji-scale'},
        ],
        'records': [
          {'id': '00000000-0000-4000-8000-0000000000e1', 'mood': 'cheerful'},
        ],
      }));
      // The record carries a value; rendering a value we were given is never
      // the wrong answer, and the alternative is dropping data a later build
      // understands.
      expect(result.lines.last, '| cheerful |');
      expect(result.warnings, isEmpty);
    });
  });

  group('the projection warn sink', () {
    test(
        'WONEPRPC21-11: a projection\'s warning lands on the same stream the '
        'visitor\'s own exclusions do [0918]', () {
      // One list for a §8 flow to surface, which is the whole point of routing
      // it here rather than inventing a second channel.
      final document = documentWith([
        WebworkSection(
          id: idRoot,
          headline: 'Root',
          type: WebworkSectionType.container,
          children: const [WebworkChild(ref: WebworkRef(sectionId: idDataset))],
        ),
        dataset(const {
          'schema': [
            {'name': 'vip', 'type': 'formula', 'expr': '1'},
          ],
          'records': [],
        }),
      ]);
      final stream = WebworkSerializeVisitor().serialize(document, idRoot);
      expect(stream.warnings, hasLength(1));
      expect(stream.warnings.single, contains('vip'));
    });

    test('WONEPRPC21-12: the default sink is a no-op, not a null check [0918]',
        () {
      // A context built without a sink must behave exactly like one built with
      // a discarding sink — the `WebworkNullDiagnostics` rule, one layer over.
      final context = WebworkProjectionContext(
        section: dataset(const {'records': []}),
        document: documentWith([dataset(const {'records': []})]),
      );
      expect(() => context.warn('anything'), returnsNormally);
      expect(codec.projectBody(context), hasLength(1));
    });
  });

  group('both total registries cover every type', () {
    test(
        'WONEPRPC21-13: the §5.2 search extractors are total over '
        'WebworkSectionType [0918]', () {
      // The same assertion woneprpb7 makes of the §7 table, and it was the
      // missing one: D2 §5.2's table predates D25 and D33, so `dataset` and
      // `script` were absent and indexed as the empty string — which is
      // indistinguishable from a body with no text.
      expect(
        webworkDefaultSectionTextExtractors().keys.toSet(),
        WebworkSectionType.values.toSet(),
      );
    });

    test('WONEPRPC21-14: a dataset\'s columns and cells are searchable [0918]',
        () {
      final text = webworkSectionPlainText(dataset(rowBody));
      for (final term in ['name', 'tier', 'Acme', 'silver']) {
        expect(text, contains(term));
      }
      // Identity is not text: a UUID in the index is noise a user never
      // searches for and a false hit when they search for something else.
      expect(text, isNot(contains('00000000-0000-4000-8000-0000000000e1')));
    });

    test(
        'WONEPRPC21-15: a section-backed dataset contributes no search text '
        '[0918]', () {
      // Its rows live in the sections it selects, which the index already
      // reaches on their own account; indexing them here would return the same
      // text twice under two section ids.
      final text = webworkSectionPlainText(dataset(const {
        'source': {'match': {}},
        'schema': [
          {'name': 'headline', 'type': 'text'},
        ],
      }));
      expect(text, isEmpty);
    });

    test(
        'WONEPRPC21-17: a record is quotable by id, in column order [0918]',
        () {
      // D2 §4.1 anchoring. A record's id is minted in the one UUID space (D25
      // §2.2), so a D11 annotation points at `#<section>!<record>` exactly as
      // it points at a checklist row — and without this a dataset row would be
      // the one list entry in the product that cannot be quoted in a comment.
      expect(
        webworkSectionPlainText(dataset(rowBody), blockId: '00000000-0000-4000-8000-0000000000e2'),
        'Globex silver',
      );
      // An unresolvable anchor yields nothing rather than the whole body, the
      // rule the other types already follow: quoting a table the user never
      // selected is worse than quoting nothing.
      expect(webworkSectionPlainText(dataset(rowBody), blockId: 'gone'),
          isEmpty);
    });

    test('WONEPRPC21-16: a script\'s source is searchable [0918]', () {
      final text = webworkSectionPlainText(WebworkSection(
        id: idScript,
        headline: 'Build',
        type: WebworkSectionType.script,
        content: const {
          'language': 'dart',
          'source': 'void main() { formula.rangeSum(); }',
        },
      ));
      // No secrecy argument as there is for a password: the source is shown in
      // its own editor, and a user hunting for `rangeSum` is hunting for a
      // string in a document.
      expect(text, contains('formula.rangeSum'));
    });
  });
}
