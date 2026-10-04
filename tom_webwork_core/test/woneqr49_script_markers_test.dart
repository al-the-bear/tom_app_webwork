/// woneqr49 item 4 — D33 §6.3 in the model: where a script's markers and its
/// child slots disagree, and the depth-8 splice limit.
///
/// The `children` entry is authoritative for resolution and the marker for
/// position. A marker that names no child slot and an embedded slot that no
/// marker names are each found, so the body can draw the D5 §3.3 placeholder
/// for them; neither is removed. Splicing shares rendering's limit of 8: the
/// eighth nested script is spliced, the ninth refuses the run.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'a4940000-0000-4000-8000-000000000001';
const idHost = 'a4940000-0000-4000-8000-000000000002';
const idPlaced = 'a4940000-0000-4000-8000-000000000003';
const idSlotOnly = 'a4940000-0000-4000-8000-000000000004';
const idMarkerOnly = 'a4940000-0000-4000-8000-000000000005';

String chainId(int i) =>
    'a4950000-0000-4000-8000-${i.toString().padLeft(12, '0')}';

WebworkSection script(String id, String source,
        {List<WebworkChild> children = const [], String headline = ''}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.script,
      content: {'language': 'dart', 'source': source},
      children: children,
    );

WebworkDocument mismatched() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: const [WebworkChild(ref: WebworkRef.section(idHost))],
  ));
  doc.attachSection(script(
    idHost,
    'void main() {\n'
    '  // webwork:embed #$idPlaced\n'
    '  // webwork:embed #$idMarkerOnly\n'
    '  // webwork:embed not-a-reference\n'
    '}\n',
    headline: 'Host',
    children: const [
      WebworkChild(ref: WebworkRef.section(idPlaced), embedded: true),
      WebworkChild(ref: WebworkRef.section(idSlotOnly), embedded: true),
    ],
  ));
  for (final id in [idPlaced, idSlotOnly, idMarkerOnly]) {
    doc.attachSection(script(id, 'var x = 1;'));
  }
  return doc;
}

/// A root script and [nested] scripts below it, each embedding the next by a
/// marker and a slot; the deepest declares `deepest`.
WebworkDocument chain(int nested) {
  final doc = WebworkDocument(rootId: chainId(0));
  for (var i = 0; i <= nested; i++) {
    final last = i == nested;
    doc.attachSection(script(
      chainId(i),
      last ? 'var deepest = $i;' : '// webwork:embed #${chainId(i + 1)}',
      headline: 'S$i',
      children: [
        if (!last)
          WebworkChild(ref: WebworkRef.section(chainId(i + 1)), embedded: true),
      ],
    ));
  }
  return doc;
}

void main() {
  group('WONEQR49-4 — D33 §6.3 markers and slots', () {
    test(
        'WONEQR49-4a: a marker with no child slot and a slot with no marker '
        'are each found, and nothing is removed', () {
      final doc = mismatched();
      final host = doc.sections[idHost]!;
      final source = host.content['source'];
      final mismatch = webworkScriptEmbedMismatches(host);

      expect(mismatch.isEmpty, isFalse);
      expect(
        [for (final m in mismatch.unmatchedMarkers) (m.line, m.ref)],
        [(3, '#$idMarkerOnly'), (4, 'not-a-reference')],
        reason: 'the placed marker matches its slot; a malformed reference '
            'matches none',
      );
      expect(mismatch.unmatchedMarkers.first.indent, '  ');
      expect([for (final c in mismatch.unmarkedSlots) c.ref.sectionId],
          [idSlotOnly]);

      // Finding them changes nothing.
      expect(host.content['source'], source);
      expect(host.children, hasLength(2));
    });

    test(
        'WONEQR49-4b: a script whose markers and slots agree has no mismatch, '
        'and another type has none to report', () {
      final doc = chain(2);
      expect(webworkScriptEmbedMismatches(doc.sections[chainId(0)]!).isEmpty,
          isTrue);
      final container = mismatched().sections[idRoot]!;
      expect(webworkScriptEmbedMismatches(container).isEmpty, isTrue);
      expect(webworkScriptMarkers('a\n  // webwork:embed #x\n').single.line, 2);
    });
  });

  group('WONEQR49-4 — the depth-8 splice limit', () {
    test(
        'WONEQR49-4c: eight nested scripts splice, as eight nested embeds '
        'render', () {
      expect(webworkSpliceDepthLimit, 8);
      final doc = chain(8);
      final spliced = webworkSpliceScript(doc.sections[chainId(0)]!);
      expect(spliced.source, 'var deepest = 8;');
      expect(spliced.origin(1), WebworkSplicedLine(chainId(8), 1));
    });

    test(
        'WONEQR49-4d: a ninth nested script refuses the run and names where '
        'the limit was reached', () {
      final doc = chain(9);
      expect(
        () => webworkSpliceScript(doc.sections[chainId(0)]!),
        throwsA(isA<WebworkScriptSpliceRefused>()
            .having((e) => e.reason, 'reason', contains('S9'))
            .having((e) => e.reason, 'reason', contains('more than 8'))
            .having((e) => e.cycle, 'cycle', isEmpty)),
      );
      // Run from one level down, the same chain is eight deep and splices.
      expect(webworkSpliceScript(doc.sections[chainId(1)]!).source,
          'var deepest = 9;');
    });
  });
}
