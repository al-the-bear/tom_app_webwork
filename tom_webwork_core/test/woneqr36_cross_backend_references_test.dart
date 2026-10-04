/// woneqr36 item 1 — D3 §2.2: a reference stays within one storage backend.
///
/// Three claims. A locator's backend is its scheme, read without a registry.
/// A reference that crosses is refused at every authoring path — the D5
/// insert-reference operation and a script's DOM insert here, the section
/// picker in the ui suite — with a typed reason. And one met on load never
/// resolves: it renders as an unresolved reference that names the crossing,
/// and is not reported as a document to load, because loading cannot help.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idHost = '11111111-1111-4111-8111-111111111111';
const idTarget = '22222222-2222-4222-8222-222222222222';

const local = '/work/docs/plan.webwork';
const remote = 'github:acme/handbook/docs/guide.webwork';

WebworkDocument holder({List<WebworkChild> children = const []}) {
  final d = WebworkDocument(rootId: idRoot);
  d
    ..attachSection(WebworkSection(
      id: idRoot,
      headline: 'Plan',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idHost))],
    ))
    ..attachSection(WebworkSection(
      id: idHost,
      headline: 'Host',
      type: WebworkSectionType.text,
      content: const {'text': 'host'},
      children: children,
    ));
  return d;
}

WebworkDocument target() => WebworkDocument(rootId: idTarget)
  ..attachSection(WebworkSection(
    id: idTarget,
    headline: 'Guide',
    type: WebworkSectionType.text,
    content: const {'text': 'guide'},
  ));

var _n = 0;
String newId() => 'n${_n++}';

void main() {
  group('WONEQR36-A — a locator names its backend', () {
    test('WONEQR36-A1: the backend is the scheme; no scheme is local', () {
      expect(webworkLocatorBackend(remote), 'github');
      expect(webworkLocatorBackend('GitHub:acme/r/x.webwork'), 'github');
      expect(webworkLocatorBackend('mem:/library/a.webwork'), 'mem');
      expect(webworkLocatorBackend(local), webworkLocalBackend);
      expect(webworkLocatorBackend('../handbook.webwork'), webworkLocalBackend);
      // A drive letter is a path, as the local backend's own `handles` says.
      expect(webworkLocatorBackend(r'C:\docs\a.webwork'), webworkLocalBackend);
    });

    test('WONEQR36-A2: only an absolute locator on another backend crosses',
        () {
      // Relative: resolves inside the holder's backend by construction.
      expect(
          webworkCrossBackendReference(
              holder: remote, written: '../other.webwork'),
          isNull);
      // Another repository is the same backend.
      expect(
          webworkCrossBackendReference(
              holder: remote, written: 'github:other/repo/x.webwork'),
          isNull);
      final toRemote =
          webworkCrossBackendReference(holder: local, written: remote)!;
      expect(toRemote.holderBackend, webworkLocalBackend);
      expect(toRemote.targetBackend, 'github');
      expect(toRemote.message, contains('storage backend'));
      // An absolute path inside a remote document names the local disk.
      expect(
          webworkCrossBackendReference(
                  holder: remote, written: '/etc/notes.webwork')
              ?.targetBackend,
          webworkLocalBackend);
    });
  });

  group('WONEQR36-A — refused at authoring', () {
    test(
        'WONEQR36-A3: insert-reference refuses a crossing with a typed '
        'reason, though the target is open', () {
      final document = holder();
      final resolver =
          WebworkOpenDocuments({local: document, remote: target()});
      expect(
        () => webworkInsertReference(
          host: document.sections[idHost]!,
          ref: const WebworkRef(documentLocator: remote, sectionId: idTarget),
          newId: newId,
          resolver: resolver,
        ),
        throwsA(isA<WebworkReferenceRefused>()
            .having((e) => e.kind, 'kind', WebworkReferenceRefusal.crossBackend)
            .having((e) => e.crossBackend?.targetBackend, 'target', 'github')),
      );
      expect(document.sections[idHost]!.children, isEmpty);
      expect(document.sections[idHost]!.content, const {'text': 'host'});
    });

    test(
        'WONEQR36-A4: a holder placed by an explicit locator is checked; one '
        'nothing places is not', () {
      final document = holder();
      expect(
        () => webworkInsertReference(
          host: document.sections[idHost]!,
          ref: const WebworkRef(documentLocator: remote, sectionId: idTarget),
          newId: newId,
          holderLocator: local,
          resolver: WebworkOpenDocuments({remote: target()}),
        ),
        throwsA(isA<WebworkReferenceRefused>().having(
            (e) => e.kind, 'kind', WebworkReferenceRefusal.crossBackend)),
      );
      // Unplaced: no backend to compare, so the reference is taken as
      // written and inserted.
      webworkInsertReference(
        host: document.sections[idHost]!,
        ref: const WebworkRef(documentLocator: remote, sectionId: idTarget),
        newId: newId,
        resolver: WebworkOpenDocuments({remote: target()}),
      );
      expect(document.sections[idHost]!.children.single.ref.documentLocator,
          remote);
    });

    test(
        'WONEQR36-A5: the other refusals carry their own kinds', () {
      final document = holder();
      expect(
        () => webworkInsertReference(
          host: document.sections[idHost]!,
          ref: const WebworkRef(
              documentLocator: '../absent.webwork', sectionId: idTarget),
          newId: newId,
        ),
        throwsA(isA<WebworkReferenceRefused>()
            .having((e) => e.kind, 'kind', WebworkReferenceRefusal.unresolved)),
      );
      expect(
        () => webworkInsertReference(
          host: document.sections[idHost]!,
          ref: const WebworkRef.section(idHost),
          newId: newId,
        ),
        throwsA(isA<WebworkReferenceRefused>()
            .having((e) => e.kind, 'kind', WebworkReferenceRefusal.cycle)),
      );
    });

    test(
        'WONEQR36-A6: a script DOM insert into another backend is refused '
        'before it writes', () {
      final document = holder();
      final dom = WebworkDom(
        document,
        WebworkLocalDomSink(document, documentLocator: local),
      );
      final children = dom.currentDocument.require(idHost).children;
      expect(
        () => children.insert(idTarget, documentLocator: remote),
        throwsA(isA<WebworkReferenceRefused>().having(
            (e) => e.kind, 'kind', WebworkReferenceRefusal.crossBackend)),
      );
      expect(document.sections[idHost]!.children, isEmpty);
      // The same backend is written as ever.
      children.insert(idTarget, documentLocator: 'guide.webwork');
      expect(document.sections[idHost]!.children.single.ref.documentLocator,
          'guide.webwork');
    });

    test('WONEQR36-A7: the worker replica refuses it at the script call', () {
      final replica = holder();
      final sent = <WebworkDomCommand>[];
      final sink = WebworkReplicaDomSink(replica, sent.add,
          documentLocator: local);
      expect(
        () => WebworkDom(replica, sink)
            .currentDocument
            .require(idHost)
            .children
            .insert(idTarget, documentLocator: remote),
        throwsA(isA<WebworkReferenceRefused>()),
      );
      expect(sent, isEmpty, reason: 'a refused write never reaches the owner');
    });
  });

  group('WONEQR36-A — met on load', () {
    test(
        'WONEQR36-A8: a crossing never resolves, and says why, whatever is '
        'open', () {
      const ref = WebworkRef(documentLocator: remote, sectionId: idTarget);
      final document = holder(children: const [WebworkChild(ref: ref)]);
      final resolver =
          WebworkOpenDocuments({local: document, remote: target()});
      expect(document.resolveRef(ref, resolver: resolver), isNull);
      final miss = resolver.unresolvedFrom(document, ref)!;
      expect(miss.reason, WebworkUnresolvedReason.crossBackend);
      expect(miss.label, startsWith('reference to another storage backend'));
      expect(miss.message, contains('github'));

      // The other two reasons, for contrast.
      final notLoaded = WebworkOpenDocuments({local: document})
          .unresolvedFrom(document, const WebworkRef(
              documentLocator: 'guide.webwork', sectionId: idTarget))!;
      expect(notLoaded.reason, WebworkUnresolvedReason.notLoaded);
      expect(notLoaded.locator, '/work/docs/guide.webwork');
      expect(
          resolver
              .unresolvedFrom(document, const WebworkRef.section('gone'))!
              .reason,
          WebworkUnresolvedReason.missingSection);
      expect(resolver.unresolvedFrom(document, const WebworkRef.section(idHost)),
          isNull);
    });

    test(
        'WONEQR36-A9: a print renders it as an unresolved reference with the '
        'reason, and asks for nothing to be loaded', () {
      const ref = WebworkRef(documentLocator: remote, sectionId: idTarget);
      final document = holder(children: const [WebworkChild(ref: ref)]);
      final stream = WebworkSerializeVisitor().serialize(
        document,
        document.rootId,
        resolver: WebworkOpenDocuments({local: document}),
      );
      final markers = stream.blocks.whereType<WebworkMarkerBlock>().toList();
      expect(markers.single.kind, WebworkMarkerKind.unresolvedReference);
      expect(markers.single.text,
          '[reference to another storage backend: ${ref.encode()}]');
      expect(stream.unloadedDocuments, isEmpty);
      expect(stream.warnings.single, contains('storage backend'));
    });
  });
}
