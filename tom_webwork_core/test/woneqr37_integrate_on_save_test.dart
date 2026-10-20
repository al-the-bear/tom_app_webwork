/// woneqr37 — D5 §4 integrate-on-save, the core algorithm.
///
/// The save flow hands the algorithm a list of integrations (source, selected
/// sections, deep or shallow). What these pin: references are collected from
/// slots AND bodies, a section the host holds is never overwritten, a body
/// reference is rewritten with its slot, third-document locators are
/// re-relativized against the saving document, a password never lands in a
/// plaintext host (D10 §3.4), and the whole set is one undo step that a
/// failure rolls back whole.
library;

import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const hostLoc = '/w/notes/host.webwork';
const libLoc = '/w/lib/library.webwork';
const thirdLoc = '/w/lib/third.webwork';
const vaultLoc = '/w/vault.webwork.kdbx';

const idRoot = '37000000-0000-4000-8000-000000000001';
const idText = '37000000-0000-4000-8000-000000000002';
const idSheet = '37000000-0000-4000-8000-000000000003';
const idScript = '37000000-0000-4000-8000-000000000004';
const idOwn = '37000000-0000-4000-8000-000000000005';

const idLibRoot = '37000000-0000-4000-8000-0000000000a0';
const idA = '37000000-0000-4000-8000-0000000000a1';
const idB = '37000000-0000-4000-8000-0000000000a2';
const idC = '37000000-0000-4000-8000-0000000000a3';
const idD = '37000000-0000-4000-8000-0000000000a4';
const idPw = '37000000-0000-4000-8000-0000000000a5';
const idT = '37000000-0000-4000-8000-0000000000b1';
const idV = '37000000-0000-4000-8000-0000000000c1';

final t0 = DateTime.utc(2026, 10, 3, 9);

WebworkSection container(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: children,
    );

WebworkSection textWithEmbed(String id, String headline, String ref,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          {
            'id': 'p-$id',
            'type': 'paragraph',
            'data': {'delta': [{'insert': headline}]},
          },
          {
            'id': 'e-$id',
            'type': webworkEmbedBlockType,
            'data': {webworkEmbedRefKey: ref},
          },
        ],
      },
      children: children,
    );

WebworkChild slot(String ref, {bool embedded = false}) =>
    WebworkChild(ref: WebworkRef.parse(ref), embedded: embedded);

/// The library: A → B by slot; A's body embeds C (no slot); B → the third
/// document; C → a password section; D is never referenced from the host.
WebworkDocument library() => WebworkDocument.of(rootId: idLibRoot, sections: [
      container(idLibRoot, 'Library', children: [
        slot('#$idA'),
        slot('#$idD'),
      ]),
      textWithEmbed(idA, 'Chapter A', '#$idC', children: [slot('#$idB')]),
      container(idB, 'Detail B', children: [
        // Written relative to the library: /w/lib/third.webwork.
        slot('third.webwork#$idT'),
        // A reference back into the host, as the library writes it.
        slot('../notes/host.webwork#$idOwn'),
      ]),
      container(idC, 'Embedded C', children: [slot('#$idPw')]),
      container(idD, 'Unreferenced D'),
      WebworkSection(
        id: idPw,
        headline: 'Library login',
        type: WebworkSectionType.password,
        created: t0,
        modified: t0,
        content: {'username': 'me', 'password': TomProtectedValue.of('hunter2')},
      ),
    ]);

WebworkDocument third() => WebworkDocument.of(rootId: idT, sections: [
      container(idT, 'Third'),
    ]);

/// The host refers into the library from a slot, a text embed block, a sheet
/// section cell and a script marker — the four places D5 §4.2 has to follow.
WebworkDocument hostDoc() => WebworkDocument.of(rootId: idRoot, sections: [
      container(idRoot, 'Notes', children: [
        slot('../lib/library.webwork#$idA'),
        slot('#$idText'),
        slot('#$idSheet'),
        slot('#$idScript'),
        slot('#$idOwn'),
      ]),
      textWithEmbed(idText, 'Text', '../lib/library.webwork#$idB',
          children: [slot('../lib/library.webwork#$idB', embedded: true)]),
      WebworkSection(
        id: idSheet,
        headline: 'Sheet',
        type: WebworkSectionType.spreadsheet,
        created: t0,
        modified: t0,
        content: {
          'cells': {
            'A1': {r'$ref': '../lib/library.webwork#$idC'},
          },
        },
        children: [slot('../lib/library.webwork#$idC', embedded: true)],
      ),
      WebworkSection(
        id: idScript,
        headline: 'Script',
        type: WebworkSectionType.script,
        created: t0,
        modified: t0,
        content: {
          'language': 'dart',
          'source': "print('x');\n"
              '${webworkScriptEmbedMarkerLine(WebworkRef.parse('../lib/library.webwork#$idA'))}\n',
        },
        children: [slot('../lib/library.webwork#$idA', embedded: true)],
      ),
      container(idOwn, 'Own'),
    ]);

const sectionCodec = WebworkSectionCodec();

Map<String, Object?> snapshot(WebworkDocument doc) => {
      for (final s in doc.sections.values) s.id: sectionCodec.toMap(s),
    };

class Fixture {
  final WebworkDocument host;
  final WebworkDocument lib;
  final WebworkOpenDocuments resolver;
  final Map<String, WebworkDocument> documents;

  Fixture._(this.host, this.lib, this.documents)
      : resolver = WebworkOpenDocuments(documents);

  factory Fixture({bool withThird = true}) {
    final host = hostDoc();
    final lib = library();
    return Fixture._(host, lib, {
      hostLoc: host,
      libLoc: lib,
      if (withThird) thirdLoc: third(),
    });
  }

  WebworkIntegrationResult integrate(
    List<WebworkIntegration> integrations, {
    bool hostEncrypted = false,
  }) =>
      webworkIntegrateReferences(
        host: host,
        integrations: integrations,
        resolver: resolver,
        hostEncrypted: hostEncrypted,
      );
}

List<String> refs(WebworkSection s) =>
    [for (final r in webworkOutgoingRefs(s)) r.encode()];

void main() {
  group('woneqr37 one act', () {
    test('WONEQR37-1: an integration is one undo step, '
        'and undoing it restores the document [1003]', () async {
      final f = Fixture();
      final stack = WebworkUndoStack(f.host);
      final before = snapshot(f.host);
      f.integrate(const [
        WebworkIntegration(
            sourceLocator: libLoc, mode: WebworkIntegrationMode.deep),
      ]);
      expect(stack.undoCount, 1);
      expect(f.host.sections, contains(idA));
      await stack.undo();
      expect(snapshot(f.host), before);
      expect(stack.undoCount, 0);
      expect(stack.redoCount, 1);
    });

    test('WONEQR37-2: a source that cannot be read rolls the whole set back '
        '— the earlier integration included [1003]', () {
      final f = Fixture();
      final stack = WebworkUndoStack(f.host);
      final before = snapshot(f.host);
      expect(
        () => f.integrate(const [
          WebworkIntegration(
              sourceLocator: libLoc, mode: WebworkIntegrationMode.deep),
          WebworkIntegration(
              sourceLocator: '/w/gone.webwork',
              mode: WebworkIntegrationMode.shallow),
        ]),
        throwsA(isA<WebworkIntegrationRefused>()
            .having((e) => e.sourceLocator, 'source', '/w/gone.webwork')),
      );
      expect(snapshot(f.host), before);
      expect(f.host.dirty, isFalse);
      expect(stack.undoCount, 0);
    });

    test('WONEQR37-3: a selected section the source does not hold is refused '
        'before anything is written [1003]', () {
      final f = Fixture();
      f.host.setChildren(idRoot, [
        ...f.host.sections[idRoot]!.children,
        slot('../lib/library.webwork#37000000-0000-4000-8000-0000000000ff'),
      ]);
      f.host.markClean();
      final before = snapshot(f.host);
      expect(
        () => f.integrate(const [
          WebworkIntegration(
            sourceLocator: libLoc,
            mode: WebworkIntegrationMode.shallow,
            sectionIds: {idA, '37000000-0000-4000-8000-0000000000ff'},
          ),
        ]),
        throwsA(isA<WebworkIntegrationRefused>()),
      );
      expect(snapshot(f.host), before);
      expect(f.host.dirty, isFalse);
    });

    test('WONEQR37-4: a selected section the host does not reference is '
        'refused [1003]', () {
      final f = Fixture();
      expect(
        () => f.integrate(const [
          WebworkIntegration(
            sourceLocator: libLoc,
            mode: WebworkIntegrationMode.shallow,
            sectionIds: {idD},
          ),
        ]),
        throwsA(isA<WebworkIntegrationRefused>()
            .having((e) => e.reason, 'reason', contains('not referenced'))),
      );
      expect(f.host.dirty, isFalse);
    });

    test('WONEQR37-5: a source on another storage backend is refused '
        '[1003]', () {
      final f = Fixture();
      expect(
        () => f.integrate(const [
          WebworkIntegration(
            sourceLocator: 'github:me/lib/library.webwork',
            mode: WebworkIntegrationMode.shallow,
          ),
        ]),
        throwsA(isA<WebworkReferenceRefused>().having(
            (e) => e.kind, 'kind', WebworkReferenceRefusal.crossBackend)),
      );
    });
  });

  group('woneqr37 collect and rewrite', () {
    test('WONEQR37-6: shallow copies exactly the selected sections; every '
        'body reference is rewritten with its slot [1003]', () {
      final f = Fixture();
      final result = f.integrate(const [
        WebworkIntegration(
          sourceLocator: libLoc,
          mode: WebworkIntegrationMode.shallow,
          sectionIds: {idB, idC},
        ),
      ]);
      expect(result.integratedIds, [idB, idC]);
      expect(f.host.sections.containsKey(idA), isFalse);
      // Text: the embed block and its slot agree.
      final text = f.host.sections[idText]!;
      expect(webworkBodyRefs(text), [WebworkRef.section(idB)]);
      expect(text.children.single.ref, WebworkRef.section(idB));
      expect(webworkUnplacedEmbeds(text), isEmpty);
      // Sheet: the section cell and its slot agree.
      final sheet = f.host.sections[idSheet]!;
      expect(webworkBodyRefs(sheet), [WebworkRef.section(idC)]);
      expect(sheet.children.single.ref, WebworkRef.section(idC));
      expect(webworkUnplacedEmbeds(sheet), isEmpty);
      // The script marks A, which was not selected: marker and slot stay
      // external, together.
      final script = f.host.sections[idScript]!;
      expect(refs(script), [
        '../lib/library.webwork#$idA',
        '../lib/library.webwork#$idA',
      ]);
      expect(webworkUnplacedEmbeds(script), isEmpty);
    });

    test('WONEQR37-7: in every host section, body references and slots agree '
        'after a whole-document deep integration [1003]', () {
      final f = Fixture();
      f.integrate(const [
        WebworkIntegration(
            sourceLocator: libLoc, mode: WebworkIntegrationMode.deep),
      ]);
      for (final id in [idRoot, idText, idSheet, idScript, idOwn]) {
        final section = f.host.sections[id]!;
        expect(webworkUnplacedEmbeds(section), isEmpty, reason: section.id);
        final body = webworkBodyRefs(section).toSet();
        final embedded = {
          for (final c in section.children)
            if (c.embedded) c.ref,
        };
        expect(body, embedded, reason: section.headline);
      }
      expect(f.host.sections[idScript]!.content['source'],
          contains('// webwork:embed #$idA'));
    });

    test('WONEQR37-8: deep collect follows body references, not only slots '
        '[1003]', () {
      // A reaches C only through its text body's embed block.
      final f = Fixture();
      final result = f.integrate(const [
        WebworkIntegration(
          sourceLocator: libLoc,
          mode: WebworkIntegrationMode.deep,
          sectionIds: {idA},
        ),
      ]);
      expect(result.integratedIds, [idA, idB, idC]);
      expect(webworkBodyRefs(f.host.sections[idA]!),
          [WebworkRef.section(idC)]);
      // D was never reachable from A.
      expect(f.host.sections.containsKey(idD), isFalse);
    });

    test('WONEQR37-9: deep mode re-relativizes third-document references '
        'against the saving document, and a reference back into the host '
        'becomes internal [1003]', () {
      final f = Fixture();
      f.integrate(const [
        WebworkIntegration(
          sourceLocator: libLoc,
          mode: WebworkIntegrationMode.deep,
          sectionIds: {idB},
        ),
      ]);
      // The library wrote `third.webwork` (beside itself); the host is in
      // /w/notes and reaches it as ../lib/third.webwork.
      expect(refs(f.host.sections[idB]!), [
        '../lib/third.webwork#$idT',
        '#$idOwn',
      ]);
      expect(
        f.host.resolveRef(f.host.sections[idB]!.children.first.ref,
                resolver: f.resolver)
            ?.headline,
        'Third',
      );
    });

    test('WONEQR37-10: shallow onward references point back into the source, '
        'written relative to the saving document [1003]', () {
      final f = Fixture();
      f.integrate(const [
        WebworkIntegration(
          sourceLocator: libLoc,
          mode: WebworkIntegrationMode.shallow,
          sectionIds: {idA},
        ),
      ]);
      expect(refs(f.host.sections[idA]!), [
        '../lib/library.webwork#$idB',
        '../lib/library.webwork#$idC',
      ]);
      for (final ref in webworkOutgoingRefs(f.host.sections[idA]!)) {
        expect(f.host.resolveRef(ref, resolver: f.resolver), isNotNull,
            reason: ref.encode());
      }
    });

    test('WONEQR37-11: a copy keeps its UUID, dates and content; the host '
        'section it would collide with is kept, never overwritten [1003]', () {
      final f = Fixture();
      // The host already holds a section with B's UUID.
      final ours = container(idB, 'Our B');
      f.host.attachSection(ours);
      final result = f.integrate(const [
        WebworkIntegration(
          sourceLocator: libLoc,
          mode: WebworkIntegrationMode.deep,
          sectionIds: {idA},
        ),
      ]);
      expect(result.dedupedIds, [idB]);
      expect(result.integratedIds, [idA, idC]);
      expect(identical(f.host.sections[idB], ours), isTrue);
      expect(f.host.sections[idB]!.headline, 'Our B');
      final a = f.host.sections[idA]!;
      expect(a.created, t0);
      expect(a.modified, t0);
      expect(a.headline, 'Chapter A');
      // The host's own references to B resolve to the kept copy.
      expect(f.host.sections[idText]!.children.single.ref,
          WebworkRef.section(idB));
    });

    test('WONEQR37-12: two integrations supplying one UUID copy it once; the '
        'second keeps the first one\'s copy [1003]', () {
      final f = Fixture();
      // A second source holding a section with C's UUID.
      const otherLoc = '/w/other.webwork';
      final other = WebworkDocument.of(rootId: idV, sections: [
        container(idV, 'Other', children: [slot('#$idC')]),
        container(idC, 'Their C'),
      ]);
      f.documents[otherLoc] = other;
      f.host.setChildren(idRoot, [
        ...f.host.sections[idRoot]!.children,
        slot('../other.webwork#$idC'),
      ]);
      final result = f.integrate(const [
        WebworkIntegration(
          sourceLocator: libLoc,
          mode: WebworkIntegrationMode.shallow,
          sectionIds: {idC},
        ),
        WebworkIntegration(
            sourceLocator: otherLoc, mode: WebworkIntegrationMode.shallow),
      ]);
      expect(result.integratedIds, [idC]);
      expect(result.dedupedIds, [idC]);
      expect(f.host.sections[idC]!.headline, 'Embedded C');
      expect(f.host.sections[idRoot]!.children.last.ref,
          WebworkRef.section(idC));
    });
  });

  group('woneqr37 passwords (D10 §3.4)', () {
    test('WONEQR37-13: a password section is kept external in a plaintext '
        'host, and reported with the D10 reason [1003]', () {
      final f = Fixture();
      f.host.setChildren(idRoot, [
        ...f.host.sections[idRoot]!.children,
        slot('../lib/library.webwork#$idPw'),
      ]);
      final result = f.integrate(const [
        WebworkIntegration(
            sourceLocator: libLoc, mode: WebworkIntegrationMode.deep),
      ]);
      expect(f.host.sections.containsKey(idPw), isFalse);
      expect(result.keptExternal.map((k) => k.sectionId), [idPw]);
      expect(result.keptExternal.single.message,
          'kept external: passwords cannot be integrated into a plaintext '
          'document');
      // The host's own slot and C's onward slot both stay external, and
      // resolve.
      expect(f.host.sections[idRoot]!.children.last.ref.encode(),
          '../lib/library.webwork#$idPw');
      expect(refs(f.host.sections[idC]!), ['../lib/library.webwork#$idPw']);
      expect(
        f.host.resolveRef(f.host.sections[idC]!.children.single.ref,
                resolver: f.resolver)
            ?.type,
        WebworkSectionType.password,
      );
    });

    test('WONEQR37-14: an encrypted host takes the password section [1003]',
        () {
      final f = Fixture();
      final kdbxHost = hostDoc();
      final documents = {
        vaultLoc: kdbxHost,
        '/w/lib/library.webwork': f.lib,
        thirdLoc: third(),
      };
      // Seen from /w/, the library is lib/library.webwork.
      kdbxHost.setChildren(idRoot, [
        slot('lib/library.webwork#$idC'),
      ]);
      final result = webworkIntegrateReferences(
        host: kdbxHost,
        integrations: const [
          WebworkIntegration(
              sourceLocator: libLoc, mode: WebworkIntegrationMode.deep),
        ],
        resolver: WebworkOpenDocuments(documents),
        hostEncrypted: true,
      );
      expect(result.keptExternal, isEmpty);
      expect(kdbxHost.sections[idPw]!.type, WebworkSectionType.password);
      expect(refs(kdbxHost.sections[idC]!), ['#$idPw']);
    });

    test('WONEQR37-15: the preview says what stays external and writes '
        'nothing [1003]', () {
      final f = Fixture();
      f.host.setChildren(idRoot, [
        ...f.host.sections[idRoot]!.children,
        slot('../lib/library.webwork#$idPw'),
      ]);
      f.host.markClean();
      final before = snapshot(f.host);
      final preview = webworkPreviewIntegration(
        host: f.host,
        integrations: const [
          WebworkIntegration(
              sourceLocator: libLoc, mode: WebworkIntegrationMode.deep),
        ],
        resolver: f.resolver,
        hostEncrypted: false,
      );
      expect(preview.keptExternal.single.sectionId, idPw);
      expect(preview.integratedIds, [idA, idB, idC]);
      expect(snapshot(f.host), before);
      expect(f.host.dirty, isFalse);
    });
  });

  group('woneqr37 sources', () {
    test('WONEQR37-16: the sources are the external documents the host '
        'references, resolved from the host, with the sections it references '
        'there; another backend and the host itself are left out [1003]', () {
      final f = Fixture();
      f.host.setChildren(idOwn, [
        slot('github:me/lib/x.webwork#$idV'),
        slot('host.webwork#$idText'),
        slot('./../lib/library.webwork#$idD'),
      ]);
      final sources = webworkIntegrationSources(f.host, resolver: f.resolver);
      expect(sources, hasLength(1));
      final lib = sources.single;
      expect(lib.locator, libLoc);
      expect(lib.written,
          ['../lib/library.webwork', './../lib/library.webwork']);
      expect(lib.sectionIds, [idA, idB, idC, idD]);
      expect(identical(lib.document, f.lib), isTrue);
    });

    test('WONEQR37-17: a document with no external references has no sources '
        '[1003]', () {
      final doc = WebworkDocument.of(rootId: idRoot, sections: [
        container(idRoot, 'Root', children: [slot('#$idOwn')]),
        container(idOwn, 'Own'),
      ]);
      expect(
        webworkIntegrationSources(doc,
            resolver: WebworkOpenDocuments({hostLoc: doc})),
        isEmpty,
      );
    });

    test('WONEQR37-18: an empty integration list writes nothing [1003]', () {
      final f = Fixture();
      final stack = WebworkUndoStack(f.host);
      final result = f.integrate(const []);
      expect(result.isEmpty, isTrue);
      expect(stack.undoCount, 0);
      expect(f.host.dirty, isFalse);
    });
  });
}
