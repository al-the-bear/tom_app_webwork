/// woneqr24 (item 2) — a relative locator resolves from the document that
/// holds it.
///
/// D1 §4.1 records a cross-document reference relative to the holding
/// document (`../handbook.webwork#<uuid>`), but the resolver port used to be a
/// map consulted with the locator *as written*. A shell keys its open documents
/// by the absolute locator each was opened under, so a relative reference
/// resolved to nothing anywhere — in the frame, the TOC, print, the AI context,
/// the script splice and the formula engine.
///
/// Each test opens the same three documents under **two different working
/// locations** and asks for the same reference in both: it must reach the copy
/// beside *that* holder. Two decoys sit in every resolver to catch the two ways
/// of getting it wrong — the locator taken literally (`../handbook.webwork` as
/// a key), and a nested reference joined to the *root* document's folder
/// instead of the folder of the document that holds it.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idMain = 'a2400000-0000-4000-8000-000000000001';
const idChapter = 'a2400000-0000-4000-8000-000000000002';
const idSheet = 'a2400000-0000-4000-8000-000000000003';
const idScript = 'a2400000-0000-4000-8000-000000000004';
const idHbRoot = 'a2400000-0000-4000-8000-000000000011';
const idHb = 'a2400000-0000-4000-8000-000000000012';
const idHbInner = 'a2400000-0000-4000-8000-000000000013';
const idHbSheet = 'a2400000-0000-4000-8000-000000000014';
const idHbScript = 'a2400000-0000-4000-8000-000000000015';
const idApp = 'a2400000-0000-4000-8000-000000000021';
const idAppSheet = 'a2400000-0000-4000-8000-000000000022';
const idAppScript = 'a2400000-0000-4000-8000-000000000023';

/// As main writes it: the handbook one folder up.
const handbookRef = '../handbook.webwork';

/// As the handbook writes it: the appendix in a folder beside it.
const appendixRef = 'appendix/app.webwork';

WebworkSection text(String id, String headline, String body,
        {List<WebworkChild>? children}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      children: children,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': body},
              ],
            },
          },
        ],
      },
    );

WebworkSection sheet(String id, Map<String, Object?> a1) => WebworkSection(
      id: id,
      headline: 'Sheet $id',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'},
        ],
        'cells': {'A1': a1},
      },
    );

WebworkSection script(String id, String source) => WebworkSection(
      id: id,
      headline: 'Script $id',
      type: WebworkSectionType.script,
      content: {'source': source},
    );

WebworkChild embed(String? locator, String id) => WebworkChild(
      ref: WebworkRef(documentLocator: locator, sectionId: id),
      embedded: true,
    );

/// `<root>/docs/main.webwork`: a chapter embedding the handbook part, a sheet
/// reading the handbook's sheet, a script splicing the handbook's script — and
/// an orphan section with the handbook part's *inner* id, which a nested
/// `#<uuid>` resolved from the wrong document would land on.
WebworkDocument mainDocument() {
  final d = WebworkDocument(rootId: idMain);
  d
    ..attachSection(WebworkSection(
      id: idMain,
      headline: 'Main',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idChapter)),
        WebworkChild(ref: WebworkRef(sectionId: idSheet)),
        WebworkChild(ref: WebworkRef(sectionId: idScript)),
      ],
    ))
    ..attachSection(text(idChapter, 'Chapter', 'main body',
        children: [embed(handbookRef, idHb)]))
    ..attachSection(sheet(idSheet, {'formula': "='$handbookRef#$idHbSheet'!A1+1"}))
    ..attachSection(script(idScript,
        "print('main');\n// webwork:embed $handbookRef#$idHbScript"))
    ..attachSection(text(idHbInner, 'Decoy', 'WRONG: main holds no inner part'));
  return d;
}

/// `<root>/handbook.webwork`, tagged with its [place] so a test can tell the
/// copies apart.
WebworkDocument handbook(String place) {
  final d = WebworkDocument(rootId: idHbRoot);
  d
    ..attachSection(WebworkSection(
      id: idHbRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idHb)),
        WebworkChild(ref: WebworkRef(sectionId: idHbSheet)),
        WebworkChild(ref: WebworkRef(sectionId: idHbScript)),
      ],
    ))
    ..attachSection(text(idHb, 'Handbook part', 'handbook body $place',
        children: [embed(appendixRef, idApp), embed(null, idHbInner)]))
    ..attachSection(text(idHbInner, 'Inner part', 'inner body $place'))
    ..attachSection(
        sheet(idHbSheet, {'formula': "='$appendixRef#$idAppSheet'!A1*10"}))
    ..attachSection(script(idHbScript,
        "print('handbook $place');\n// webwork:embed $appendixRef#$idAppScript"));
  return d;
}

/// `<root>/appendix/app.webwork`.
WebworkDocument appendix(String place, int value) {
  final d = WebworkDocument(rootId: idApp);
  d
    ..attachSection(text(idApp, 'Appendix', 'appendix body $place'))
    ..attachSection(sheet(idAppSheet, {'value': value}))
    ..attachSection(script(idAppScript, "print('appendix $place');"));
  return d;
}

/// One working location: the three documents opened under [root], plus the
/// two decoys.
class Location {
  final String root;
  final String place;
  final int value;
  final WebworkDocument main = mainDocument();
  late final WebworkDocument handbookDoc = handbook(place);
  late final WebworkDocument appendixDoc = appendix(place, value);
  late final Map<String, WebworkDocument> open = {
    '$root/docs/main.webwork': main,
    '$root/handbook.webwork': handbookDoc,
    '$root/appendix/app.webwork': appendixDoc,
    // The locator taken as written.
    handbookRef: handbook('WRONG-literal'),
    // The nested locator joined to main's folder rather than the handbook's.
    '$root/docs/appendix/app.webwork': appendix('WRONG-base', 99),
  };

  Location(this.root, this.place, this.value);

  WebworkDocumentResolver get resolver => WebworkOpenDocuments(open);
}

final locations = [
  Location('/a/x', 'at-a', 2),
  Location('/b/y', 'at-b', 3),
];

String printed(Location at) {
  final stream = WebworkSerializeVisitor().serialize(at.main, idChapter,
      resolver: at.resolver);
  return const WebworkPlainTextEmitter().emit(stream.blocks).join('\n');
}

void main() {
  group('WONEQR24-L — a relative locator resolves from its holder', () {
    test(
        'WONEQR24-L1: resolveRef joins the locator to the holding document\'s '
        'own [1002]', () {
      for (final at in locations) {
        final ref = WebworkRef.parse('$handbookRef#$idHb');
        expect(at.main.resolveRef(ref, resolver: at.resolver),
            same(at.handbookDoc.sections[idHb]),
            reason: 'from ${at.root}/docs/main.webwork');
        // The handbook's own relative reference, from the handbook.
        expect(
            at.handbookDoc.resolveRef(WebworkRef.parse('$appendixRef#$idApp'),
                resolver: at.resolver),
            same(at.appendixDoc.sections[idApp]),
            reason: 'from ${at.root}/handbook.webwork');
      }
    });

    test(
        'WONEQR24-L2: the base follows the walk across documents in '
        'print/serialize [1002]', () {
      for (final at in locations) {
        final out = printed(at);
        expect(out, contains('main body'));
        expect(out, contains('handbook body ${at.place}'));
        // A nested relative reference, relative to the handbook's folder.
        expect(out, contains('appendix body ${at.place}'));
        // A nested bare `#<uuid>`, resolved inside the handbook.
        expect(out, contains('inner body ${at.place}'));
        expect(out, isNot(contains('WRONG')));
        expect(out, isNot(contains('unresolved')));
        expect(out, isNot(contains('unopened')));
      }
    });

    test(
        'WONEQR24-L3: an unloaded document is reported by the locator the '
        'resolver keys it under [1002]', () {
      final mainOnly = WebworkSerializeVisitor().serialize(
        locations.first.main,
        idChapter,
        resolver: WebworkOpenDocuments(
            {'/a/x/docs/main.webwork': locations.first.main}),
      );
      expect(mainOnly.unloadedDocuments, {'/a/x/handbook.webwork'});

      final noAppendix = WebworkSerializeVisitor().serialize(
        locations.first.main,
        idChapter,
        resolver: WebworkOpenDocuments({
          '/a/x/docs/main.webwork': locations.first.main,
          '/a/x/handbook.webwork': locations.first.handbookDoc,
        }),
      );
      // Joined to the handbook's folder, which holds the reference — not to
      // main's, where the walk started.
      expect(noAppendix.unloadedDocuments, {'/a/x/appendix/app.webwork'});
    });

    test('WONEQR24-L4: the TOC crosses with the right base [1002]', () {
      for (final at in locations) {
        final toc = const WebworkTocVisitor()
            .headlines(at.main, resolver: at.resolver);
        final headlines = [for (final e in toc) e.headline];
        expect(headlines,
            containsAll(['Handbook part', 'Appendix', 'Inner part']));
        expect(toc.where((e) => e.unresolved), isEmpty);
        expect(headlines, isNot(contains('Decoy')));
      }
    });

    test('WONEQR24-L5: the AI context follows the same references [1002]',
        () {
      for (final at in locations) {
        final context = const WebworkAiContextAssembler()
            .assemble(at.main, idChapter, resolver: at.resolver);
        expect(context.text, contains('handbook body ${at.place}'));
        expect(context.text, contains('appendix body ${at.place}'));
        expect(context.text, isNot(contains('WRONG')));
      }
    });

    test('WONEQR24-L6: the script splice resolves each marker from its own '
        'document [1002]', () {
      for (final at in locations) {
        final spliced = webworkSpliceScript(at.main.sections[idScript]!,
            resolver: at.resolver);
        expect(spliced.source, contains("print('handbook ${at.place}');"));
        expect(spliced.source, contains("print('appendix ${at.place}');"));
        expect(spliced.source, isNot(contains('WRONG')));
      }
    });

    test(
        'WONEQR24-L7: a cross-document sheet reads its own references from '
        'its own document [1002]', () {
      for (final at in locations) {
        final engine = webworkSheetEngine(at.main.sections[idSheet]!,
            resolver: at.resolver);
        // appendix A1 × 10 + 1, through the handbook's own relative reference.
        expect(engine.valueOf(CellAddress.parse('A1')),
            isA<FormulaNumber>().having((n) => n.value, 'value', at.value * 10 + 1));
      }
    });

    test(
        'WONEQR24-L8: a holder the resolver cannot place reads its locator as '
        'written [1002]', () {
      final stranger = mainDocument();
      expect(
          stranger.resolveRef(WebworkRef.parse('$handbookRef#$idHb'),
                  resolver: locations.first.resolver)!
              .content
              .toString(),
          contains('WRONG-literal'));
    });
  });
}
