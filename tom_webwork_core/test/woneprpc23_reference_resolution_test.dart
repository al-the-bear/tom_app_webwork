/// woneprpc23 — a cross-document reference resolves without the caller having
/// guessed the closure first.
///
/// The visitor used to take `Map<String, WebworkDocument> externalDocs`, which
/// asks the caller for the transitive closure of the ref graph *before* the
/// walk that computes it. A caller who guessed wrong did not get an error; it
/// got a rendered document that looked finished with a marker where the content
/// should have been.
///
/// The port replaces the map with a question — "is this loaded?" — and the walk
/// answers the other half by **reporting what it reached for**. That is what
/// makes the loop in `tom_webwork_ui` converge without a second walk: render,
/// load what it asked for, render again.
///
/// The distinction this file exists to pin is the one an empty map could not
/// express: **not loaded** is fixable by loading something, **not there** is a
/// broken reference that stays broken however often it is retried.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRootA = 'c2300000-0000-4000-8000-00000000000a';
const idHostA = 'c2300000-0000-4000-8000-00000000001a';
const idRootB = 'c2300000-0000-4000-8000-00000000000b';
const idRootC = 'c2300000-0000-4000-8000-00000000000c';
const idGone = 'c2300000-0000-4000-8000-0000000000ff';

const locatorB = '../library.webwork';
const locatorC = '../appendix.webwork';

/// C as **B** writes it. A reference is relative to the document holding it
/// (format spec §4.1): B sits at [locatorB], so its sibling C is
/// `appendix.webwork` from B — the same file A would call [locatorC].
const locatorCFromB = 'appendix.webwork';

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

WebworkChild embed(String locator, String id) => WebworkChild(
      ref: WebworkRef(documentLocator: locator, sectionId: id),
      embedded: true,
    );

/// A: root → a section that embeds B's root.
WebworkDocument documentA({List<WebworkChild>? hostChildren}) {
  final d = WebworkDocument(rootId: idRootA);
  d
    ..attachSection(WebworkSection(
      id: idRootA,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idHostA))],
    ))
    ..attachSection(text(idHostA, 'Chapter', 'chapter body',
        children: hostChildren ?? [embed(locatorB, idRootB)]));
  return d;
}

/// B: one section that itself embeds C — the transitive hop nobody can know
/// about without walking A.
WebworkDocument documentB() {
  final d = WebworkDocument(rootId: idRootB);
  d.attachSection(text(idRootB, 'Shared chapter', 'shared body',
      children: [embed(locatorCFromB, idRootC)]));
  return d;
}

WebworkDocument documentC() {
  final d = WebworkDocument(rootId: idRootC);
  d.attachSection(text(idRootC, 'Appendix', 'appendix body'));
  return d;
}

({List<String> lines, List<String> warnings, Set<String> unloaded}) render(
  WebworkDocument document, {
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  String? rootId,
}) {
  final stream = WebworkSerializeVisitor()
      .serialize(document, rootId ?? document.rootId, resolver: resolver);
  return (
    lines: const WebworkPlainTextEmitter().emit(stream.blocks),
    warnings: stream.warnings,
    unloaded: stream.unloadedDocuments,
  );
}

void main() {
  group('the walk reports what it reached for', () {
    test(
        'WONEPRPC23-1: a reference into an unloaded document is named, not '
        'merely marked [0918]', () {
      final result = render(documentA());

      // The machine-readable half — the caller's cue to load something.
      expect(result.unloaded, {locatorB});
      // The human halves, in the output and in the report.
      expect(result.lines.join('\n'),
          contains('[reference to an unopened document: $locatorB#$idRootB]'));
      expect(result.warnings.single, contains('is not loaded'));
      expect(result.warnings.single, contains(locatorB));
    });

    test(
        'WONEPRPC23-2: a reference into a loaded document that has no such '
        'section stays a broken reference [0918]', () {
      final document = documentA(hostChildren: [embed(locatorB, idGone)]);
      final result = render(
        document,
        resolver: WebworkOpenDocuments({locatorB: documentB()}),
      );

      // Not in `unloaded`: loading is not the fix, and a caller that retried
      // would loop forever on a reference no load can repair.
      expect(result.unloaded, isEmpty);
      expect(result.lines.join('\n'),
          contains('[unresolved reference: $locatorB#$idGone]'));
      expect(result.warnings.single, 'Unresolved reference $locatorB#$idGone');
    });

    test('WONEPRPC23-3: an internal broken ref is unchanged [0918]', () {
      final document = documentA(hostChildren: [
        const WebworkChild(ref: WebworkRef(sectionId: idGone), embedded: true),
      ]);
      final result = render(document);

      expect(result.unloaded, isEmpty);
      expect(result.lines.join('\n'),
          contains('[unresolved reference: #$idGone]'));
      expect(result.warnings.single, 'Unresolved reference #$idGone');
    });
  });

  group('the closure converges one hop at a time', () {
    test(
        'WONEPRPC23-4: the transitive hop only becomes visible once the first '
        'document is loaded [0918]', () {
      // This is the whole argument against the caller-supplied map: A names B,
      // and only B names C. Nothing outside the walk could have known to load
      // C — which is why the walk reports and the caller re-runs.
      final first = render(documentA());
      expect(first.unloaded, {locatorB});

      final second = render(
        documentA(),
        resolver: WebworkOpenDocuments({locatorB: documentB()}),
      );
      expect(second.unloaded, {locatorC},
          reason: 'B resolved, and B is the only thing that mentions C');

      final third = render(
        documentA(),
        resolver: WebworkOpenDocuments({
          locatorB: documentB(),
          locatorC: documentC(),
        }),
      );
      expect(third.unloaded, isEmpty);
      expect(third.warnings, isEmpty);
      final text = third.lines.join('\n');
      expect(text, contains('shared body'));
      expect(text, contains('appendix body'));
    });

    test(
        'WONEPRPC23-5: a layered resolver prefers the open document over the '
        'loaded copy [0918]', () {
      // The shape the pre-load uses: what the user has open carries unsaved
      // edits, so a copy loaded only to satisfy a render must never shadow it.
      final edited = documentB();
      edited.updateContent(idRootB, {
        'format': webworkDocFormat,
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'edited body'},
              ],
            },
          },
        ],
      });

      final result = render(
        documentA(),
        resolver: WebworkLayeredDocuments(
          WebworkOpenDocuments({locatorB: edited}),
          WebworkOpenDocuments({locatorB: documentB(), locatorC: documentC()}),
        ),
      );
      final text = result.lines.join('\n');
      expect(text, contains('edited body'));
      expect(text, isNot(contains('shared body')));
      // And the fallback still supplies what the primary does not have.
      expect(text, contains('appendix body'));
    });
  });

  group('the visitor is still pure and synchronous', () {
    test(
        'WONEPRPC23-6: the same input renders identically, and the resolver is '
        'never asked to load [0918]', () {
      final first = _CountingResolver({locatorB: documentB()});
      final a = render(documentA(), resolver: first);
      final second = _CountingResolver({locatorB: documentB()});
      final b = render(documentA(), resolver: second);

      expect(a.lines, b.lines);
      expect(a.unloaded, b.unloaded);
      // Two runs of the same input ask the same questions in the same order —
      // which is what "pure" means for a walk that consults something.
      expect(first.queries, second.queries);
      // And the questions are the two locators the tree actually mentions: B
      // because A embeds it, C because B does and B resolved.
      expect(first.queries.toSet(), {locatorB, locatorC});
      // That the port cannot *fetch* is not asserted here because it is not
      // assertable: `documentAt` returns a `WebworkDocument?` synchronously, so
      // a resolver that wanted to do I/O has nowhere to await. That type is the
      // constraint that put loading outside the walk.
    });
  });

  group('the §8 entry points carry it through', () {
    test(
        'WONEPRPC23-7: a print rendering reports its unloaded documents [0918]',
        () {
      final partial = webworkRenderPrint(
        document: documentA(),
        rootId: idRootA,
        request: const WebworkPrintRequest(),
      );
      expect(partial.unloadedDocuments, {locatorB});
      // The artifact is produced and *looks* complete — which is exactly why
      // the set has to travel with it.
      expect(partial.html, contains('<!DOCTYPE html>'));

      final whole = webworkRenderPrint(
        document: documentA(),
        rootId: idRootA,
        request: const WebworkPrintRequest(),
        resolver: WebworkOpenDocuments({
          locatorB: documentB(),
          locatorC: documentC(),
        }),
      );
      expect(whole.unloadedDocuments, isEmpty);
      expect(whole.html, contains('appendix body'));
    });

    test('WONEPRPC23-8: so does a clipboard rendering [0918]', () {
      final partial = webworkRenderClipboard(
        document: documentA(),
        rootId: idRootA,
      );
      expect(partial.unloadedDocuments, {locatorB});

      final whole = webworkRenderClipboard(
        document: documentA(),
        rootId: idRootA,
        resolver: WebworkOpenDocuments({
          locatorB: documentB(),
          locatorC: documentC(),
        }),
      );
      expect(whole.unloadedDocuments, isEmpty);
      expect(whole.text, contains('appendix body'));
      expect(whole.html, contains('appendix body'));
    });
  });
}

/// Records what a run asked about, so "the walk consults the port" is a fact
/// rather than an inference from the output.
class _CountingResolver implements WebworkDocumentResolver {
  final Map<String, WebworkDocument> documents;
  final List<String> queries = [];

  _CountingResolver(this.documents);

  @override
  WebworkDocument? documentAt(String locator) {
    queries.add(locator);
    return documents[locator];
  }
  @override
  String? locatorOf(WebworkDocument document) =>
      WebworkOpenDocuments(documents).locatorOf(document);
}
