/// swb1 — Validation experiment SP-FMT: dual serialization
/// (YAML bundle + KDBX container) over one `tom_webwork_core` model.
///
/// Covers the ten assertions of the SP-FMT validation experiment.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'support/section_fixtures.dart';

// Fixed UUIDs so filenames / entry UUIDs are deterministic.
const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';
const idLogin = '7f3c9e21-4444-4a5b-8c6d-000000000004';
const idExtA = 'a91e0000-1111-4a5b-8c6d-00000000000a';
const idExtB = 'a91e0000-2222-4a5b-8c6d-00000000000b';
const idExtC = 'a91e0000-3333-4a5b-8c6d-00000000000c';

final t0 = DateTime.utc(2026, 7, 20, 12, 0, 0);

WebworkDocument sampleDoc({bool withPassword = false}) {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    categories: ['project-alpha', 'documentation'],
    created: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idIntro)),
      WebworkChild(ref: WebworkRef(sectionId: idTasks)),
      if (withPassword) WebworkChild(ref: WebworkRef(sectionId: idLogin)),
      WebworkChild(
        ref: WebworkRef(
          documentLocator: '../library.webwork',
          sectionId: idExtA,
        ),
      ),
    ],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    content: {
      'text': 'Hello **world**!\nSecond line: with colons & "quotes".',
    },
  ));
  doc.attachSection(WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.todo,
    created: t0,
    content: {
      'items': [
        {'id': 't1', 'title': 'Write spec', 'status': 'completed'},
        {'id': 't2', 'title': 'Ship it', 'status': 'not-started'},
      ],
    },
  ));
  if (withPassword) {
    doc.attachSection(WebworkSection(
      id: idLogin,
      headline: 'GitHub Login',
      type: WebworkSectionType.password,
      created: t0,
      content: {
        'username': 'al-the-bear',
        'password': TomProtectedValue.of('s3cret!'),
        'url': 'https://github.com/login',
      },
    ));
  }
  return doc;
}

WebworkDocument externalLibraryDoc() {
  final doc = WebworkDocument(rootId: idExtA);
  doc.attachSection(WebworkSection(
    id: idExtA,
    headline: 'Shared Chapter',
    type: WebworkSectionType.container,
    created: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idExtB)),
      WebworkChild(
        ref: WebworkRef(documentLocator: 'other2.webwork', sectionId: idExtC),
      ),
    ],
  ));
  doc.attachSection(WebworkSection(
    id: idExtB,
    headline: 'Shared Detail',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'shared detail body'},
  ));
  // idExtC exists only in yet another document ('other2.webwork') — it is
  // referenced externally from idExtA and must never be pulled in by
  // integration against '../library.webwork'.
  return doc;
}

Map<String, Object?> canonical(WebworkDocument doc,
    {WebworkSectionCodec codec = const WebworkSectionCodec()}) {
  final ids = doc.sections.keys.toList()..sort();
  return {
    'root': doc.rootId,
    'sections': {for (final id in ids) id: codec.toMap(doc.sections[id]!)},
  };
}

void main() async {
  const store = WebworkBundleStore();

  group('swb1 assertion 1 - round-trip (a)<->(b)', () {
    test(
        'SWB1-01: bundle -> kdbx -> bundle round-trip keeps content, UUIDs '
        'and intra-document refs unchanged [0720]', () async {
      final original = sampleDoc();

      // (a) YAML bundle (ZIP flavour)
      final zip1 = await _zip(store, original.clone());
      final fromBundle = await store.load(TomMemoryBundleMedium.fromZip(zip1));
      expect(webworkDeepEquals(canonical(fromBundle), canonical(original)), isTrue);

      // (a) -> (b) KDBX
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('roundtrip-key'));
      final kdbxBytes = await kdbxStore
          .saveBytes(kdbxStore.create(fromBundle.clone(), creds));
      final fromKdbx =
          kdbxStore.read(await kdbxStore.load(kdbxBytes, creds));
      expect(webworkDeepEquals(canonical(fromKdbx), canonical(original)), isTrue);

      // (b) -> (a) bundle again
      final zip2 = await _zip(store, fromKdbx.clone());
      final backToBundle = await store.load(TomMemoryBundleMedium.fromZip(zip2));
      expect(webworkDeepEquals(canonical(backToBundle), canonical(original)), isTrue);

      // UUIDs and refs unchanged, byte-identical ref strings.
      expect(backToBundle.sections.keys.toSet(),
          original.sections.keys.toSet());
      expect(
        backToBundle.sections[idRoot]!.children
            .map((c) => c.ref.encode())
            .toList(),
        ['#$idIntro', '#$idTasks', '../library.webwork#$idExtA'],
      );
    });

    test(
        'SWB1-02: KDBX round-trip preserves password sections on native '
        'fields [0720]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('pw-key'));
      final bytes = await kdbxStore
          .saveBytes(kdbxStore.create(sampleDoc(withPassword: true), creds));
      final loaded = kdbxStore.read(await kdbxStore.load(bytes, creds));
      final login = loaded.sections[idLogin]!;
      expect(login.type, WebworkSectionType.password);
      expect(login.headline, 'GitHub Login');
      expect(login.content['username'], 'al-the-bear');
      expect(login.content['password'], TomProtectedValue.of('s3cret!'));
      expect(login.content['url'], 'https://github.com/login');
    });
  });

  group('swb1 assertion 2 - section<->part mapping', () {
    test(
        'SWB1-03: bundle files use <headline-slug>--<short-id> naming and '
        'the manifest indexes them by UUID [0720]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(sampleDoc(), medium);
      expect(await medium.exists('handbook--7f3c9e21.webwork.yaml'), isTrue);
      expect(await medium.exists('introduction--7f3c9e21.webwork.yaml'), isTrue);
      expect(await medium.exists('open-tasks--7f3c9e21.webwork.yaml'), isTrue);
      expect(await medium.exists(WebworkBundleStore.manifestFileName), isTrue);
      final manifest =
          await medium.readString(WebworkBundleStore.manifestFileName);
      expect(manifest, contains('root: $idRoot'));
      expect(manifest, contains('$idIntro: introduction--7f3c9e21.webwork.yaml'));
    });

    test(
        'SWB1-04: KDBX entry UUID is the section id and the Title is the '
        'headline [0720]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('map-key'));
      final file = kdbxStore.create(sampleDoc(), creds);
      final byId = {
        for (final e in file.body.rootGroup.entries)
          tomCanonicalFromKdbxUuid(e.uuid): e,
      };
      expect(byId.keys.toSet(), {idRoot, idIntro, idTasks});
      expect(byId[idIntro]!.label, 'Introduction');
      expect(byId[idRoot]!.tags.get(), 'project-alpha;documentation');
    });
  });

  group('swb1 assertion 3 - \$ref resolution', () {
    test('SWB1-05: same-document and cross-document refs resolve [0720]', () {
      final doc = sampleDoc();
      final external = externalLibraryDoc();
      final internalRef = WebworkRef.parse('#$idIntro');
      expect(doc.resolveRef(internalRef)!.headline, 'Introduction');
      final crossRef = WebworkRef.parse('../library.webwork#$idExtA');
      expect(crossRef.documentLocator, '../library.webwork');
      expect(
        doc
            .resolveRef(crossRef,
                resolver: WebworkOpenDocuments(
                    {'../library.webwork': external}))!
            .headline,
        'Shared Chapter',
      );
      expect(doc.resolveRef(crossRef), isNull);
    });
  });

  group('swb1 assertion 4 - extract to embedded section', () {
    test(
        'SWB1-06: extracted part gets a stable id, an embedded \$ref marker, '
        'and survives save/load [0720]', () async {
      const extractedId = '7f3c9e21-5555-4a5b-8c6d-000000000005';
      final doc = sampleDoc();
      webworkExtractToEmbedded(
        doc: doc,
        hostId: idIntro,
        extracted: WebworkSection(
          id: extractedId,
          headline: 'Extracted Todo',
          type: WebworkSectionType.todo,
          created: t0,
          content: {
            'items': [
              {'id': 'x1', 'title': 'From the text', 'status': 'not-started'},
            ],
          },
        ),
      );
      final reloaded = await store.load(TomMemoryBundleMedium.fromZip(await _zip(store, doc)));
      final host = reloaded.sections[idIntro]!;
      expect(host.children.single.ref.encode(), '#$extractedId');
      expect(host.children.single.embedded, isTrue);
      expect(reloaded.sections[extractedId]!.type, WebworkSectionType.todo);
      expect(reloaded.sections[extractedId]!.id, extractedId);
    });
  });

  group('swb1 assertion 5 - password strip on plaintext export (P7)', () {
    test(
        'SWB1-07: KDBX -> bundle export strips password sections with a '
        'listed warning [0720]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('strip-key'));
      final bytes = await kdbxStore
          .saveBytes(kdbxStore.create(sampleDoc(withPassword: true), creds));
      final fromKdbx = kdbxStore.read(await kdbxStore.load(bytes, creds));
      expect(fromKdbx.sections.containsKey(idLogin), isTrue);

      final medium = TomMemoryBundleMedium();
      final result = await store.save(fromKdbx, medium);
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single, contains(idLogin));
      expect(result.warnings.single, contains('KDBX-only'));
      expect((await store.load(medium)).storedWarnings, result.warnings);

      final reloaded = await store.load(medium);
      expect(reloaded.sections.containsKey(idLogin), isFalse);
      // The child ref to the stripped password section is gone too.
      expect(
        reloaded.sections[idRoot]!.children
            .where((c) => c.ref.sectionId == idLogin),
        isEmpty,
      );
    });
  });

  group('swb1 assertion 6 - per-section history + version bump', () {
    test(
        'SWB1-08: editing a section snapshots the old file to '
        '.history/<uuid>/<timestamp> and bumps the manifest version [0720]',
        () async {
      final medium = TomMemoryBundleMedium();
      final doc = sampleDoc();
      final first = await store.save(doc, medium,
          now: DateTime.utc(2026, 7, 20, 13, 0, 0));
      expect(first.version, 1);

      restateSection(doc, idIntro,
          content: {'text': 'Rewritten intro'},
          modified: DateTime.utc(2026, 7, 20, 13, 30));
      final second = await store.save(doc, medium,
          now: DateTime.utc(2026, 7, 20, 13, 30, 0));
      expect(second.version, 2);

      final history = await store.historyFiles(medium, idIntro);
      expect(history, hasLength(1));
      expect(history.single,
          startsWith('${WebworkBundleStore.historyDirName}/$idIntro/'));
      final old = ((await store.historyVersions(medium, idIntro))).single;
      expect(old.content['text'], startsWith('Hello **world**'));
      // Unchanged sections got no history snapshot.
      expect(await store.historyFiles(medium, idTasks), isEmpty);
    });

    test(
        'SWB1-09: KDBX edits produce KdbxEntry.history snapshots and bump '
        'webwork.version [0720]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('hist-key'));
      final doc = sampleDoc();
      final file = kdbxStore.create(doc, creds);
      final reopened =
          await kdbxStore.load(await kdbxStore.saveBytes(file), creds);

      final edited = kdbxStore.read(reopened);
      restateSection(edited, idIntro,
          content: {'text': 'Edited in kdbx'},
          modified: DateTime.utc(2026, 7, 20, 14, 0, 0));
      kdbxStore.writeInto(edited, reopened);

      final entry = reopened.body.rootGroup.entries.singleWhere(
          (KdbxEntry e) => tomCanonicalFromKdbxUuid(e.uuid) == idIntro);
      expect(entry.history, isNotEmpty);
      expect(
        reopened.body.meta.customData[WebworkKdbxStore.keyVersion],
        '2',
      );
    });
  });

  group('swb1 assertion 7 - per-UUID merge with conflict surfacing', () {
    test(
        'SWB1-10: divergent copies merge per section UUID; a same-section '
        'conflict is surfaced and both sides land in history [0720]', () async {
      final medium = TomMemoryBundleMedium();
      final base = sampleDoc();
      await store.save(base, medium, now: DateTime.utc(2026, 7, 20, 15, 0, 0));

      // Three copies of the same stored document: the two divergent sides and
      // the untouched ancestor the merge classifies their changes against.
      final ancestor = await store.load(medium);
      final ours = await store.load(medium);
      final theirs = await store.load(medium);

      // Ours: edit intro (older), add a new section.
      restateSection(ours, idIntro,
          content: {'text': 'our intro edit'},
          modified: DateTime.utc(2026, 7, 20, 15, 10, 0));
      const idNew = '7f3c9e21-6666-4a5b-8c6d-000000000006';
      ours.attachSection(WebworkSection(
        id: idNew,
        headline: 'Ours Only',
        type: WebworkSectionType.text,
        created: t0,
        content: {'text': 'added on our side'},
      ));
      // Theirs: edit intro differently (newer) and edit tasks (no conflict
      // on our side).
      restateSection(theirs, idIntro,
          content: {'text': 'their intro edit'},
          modified: DateTime.utc(2026, 7, 20, 15, 20, 0));

      final result = webworkMergeDocuments(ours, theirs, base: ancestor);
      expect(result.conflicts, hasLength(1));
      final conflict = result.conflicts.single;
      expect(conflict.key, idIntro);
      expect(conflict.chosen.content['text'], 'their intro edit');
      // Non-null because both sides edited: only a losing *deletion* has no
      // version to show.
      expect(conflict.loser!.content['text'], 'our intro edit');
      expect(result.merged.sections.containsKey(idNew), isTrue);

      // Save the merge: the losing side goes to history alongside the
      // pre-merge base version.
      await store.save(result.merged, medium,
          extraHistory: result.losersForHistory,
          now: DateTime.utc(2026, 7, 20, 15, 30, 0));
      final historyTexts = (await store.historyVersions(medium, idIntro))
          .map((s) => s.content['text'])
          .toSet();
      expect(historyTexts, containsAll({'our intro edit'}));
      final live = ((await store.load(medium))).sections[idIntro]!;
      expect(live.content['text'], 'their intro edit');
    });

    test(
        'SWB1-11: divergent kdbx copies reconcile through the one §8.3 '
        'contract, not through a container merge [0720]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('merge-key'));
      final baseDoc = sampleDoc();
      final baseBytes = await kdbxStore.saveBytes(kdbxStore.create(
        baseDoc,
        creds,
      ));

      final fileA = await kdbxStore.load(baseBytes, creds);
      final fileB = await kdbxStore.load(baseBytes, creds);

      final docA = kdbxStore.read(fileA);
      restateSection(docA, idIntro,
          content: {'text': 'A-side edit'},
          modified: DateTime.utc(2026, 7, 20, 16, 0, 0));
      kdbxStore.writeInto(docA, fileA);

      final docB = kdbxStore.read(fileB);
      restateSection(docB, idTasks,
          headline: 'Open Tasks (B)',
          modified: DateTime.utc(2026, 7, 20, 16, 5, 0));
      kdbxStore.writeInto(docB, fileB);

      // Mode b has no container-level merge to call. Two divergent copies
      // reconcile the way two divergent bundles do — read both, classify per
      // UUID against the common ancestor, write the result back — which is
      // what makes §8.3 one contract instead of a rule for mode a and a
      // library call for mode b. woneprpb17 measures why the kdbx-native
      // merge is not that contract.
      final result = webworkMergeDocuments(
        kdbxStore.read(fileA),
        kdbxStore.read(fileB),
        base: baseDoc,
      );
      expect(result.conflicts, isEmpty, reason: 'the two sides touched '
          'different sections — nothing for a human to settle');
      kdbxStore.writeInto(result.merged, fileA);

      final merged = kdbxStore.read(fileA);
      expect(merged.sections[idIntro]!.content['text'], 'A-side edit');
      expect(merged.sections[idTasks]!.headline, 'Open Tasks (B)');
    });
  });

  group('swb1 assertion 8 - deep vs shallow reference integration', () {
    // The host sits one folder below the library, so a reference the
    // library writes relative to itself is a different string from the host.
    const hostLocator = '/docs/handbook/handbook.webwork';
    const libraryLocator = '/docs/library.webwork';
    WebworkOpenDocuments documents(WebworkDocument host) =>
        WebworkOpenDocuments({
          hostLocator: host,
          libraryLocator: externalLibraryDoc(),
        });

    test('SWB1-12: deep integration copies the transitive tree, rewrites '
        'refs to internal and re-relativizes third-document refs against the '
        'saving document [0720]', () {
      final host = sampleDoc();
      final result = webworkIntegrateReferences(
        host: host,
        integrations: const [
          WebworkIntegration(
            sourceLocator: libraryLocator,
            mode: WebworkIntegrationMode.deep,
          ),
        ],
        resolver: documents(host),
        hostEncrypted: false,
      );
      expect(result.integratedIds, [idExtA, idExtB]);
      expect(host.sections.containsKey(idExtA), isTrue);
      expect(host.sections.containsKey(idExtB), isTrue);
      // idExtC is only reachable via an external ref -> not part of the tree.
      expect(host.sections.containsKey(idExtC), isFalse);
      // Host ref rewritten <doc>#<uuid> -> #<uuid>.
      expect(
        host.sections[idRoot]!.children.map((c) => c.ref.encode()),
        contains('#$idExtA'),
      );
      // Copied internal refs stay internal; the library's `other2.webwork`
      // is /docs/other2.webwork, which the host reaches as ../other2.webwork.
      expect(
        host.sections[idExtA]!.children.map((c) => c.ref.encode()).toList(),
        ['#$idExtB', '../other2.webwork#$idExtC'],
      );
    });

    test('SWB1-13: shallow integration copies only direct targets and '
        'rewrites onward refs to external [0720]', () {
      final host = sampleDoc();
      final result = webworkIntegrateReferences(
        host: host,
        integrations: const [
          WebworkIntegration(
            sourceLocator: libraryLocator,
            mode: WebworkIntegrationMode.shallow,
          ),
        ],
        resolver: documents(host),
        hostEncrypted: false,
      );
      expect(result.integratedIds, [idExtA]);
      expect(host.sections.containsKey(idExtB), isFalse);
      expect(
        host.sections[idRoot]!.children.map((c) => c.ref.encode()),
        contains('#$idExtA'),
      );
      // Onward internal refs of the copied section became external refs,
      // written relative to the host.
      expect(
        host.sections[idExtA]!.children.map((c) => c.ref.encode()).toList(),
        ['../library.webwork#$idExtB', '../other2.webwork#$idExtC'],
      );
    });
  });

  group('swb1 assertion 9 - kdbx seam', () {
    test('SWB1-14: the plaintext path (tom_webwork_core.dart + everything '
        'outside src/kdbx) never imports the KDBX layer [0720]', () {
      final libDir = Directory('lib');
      final offending = <String>[];
      for (final file in libDir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final normalized = file.path.replaceAll(r'\', '/');
        final isKdbxSide = normalized.contains('lib/src/kdbx/') ||
            normalized.endsWith('lib/tom_webwork_kdbx.dart');
        if (isKdbxSide) continue;
        if (file.readAsStringSync().contains('package:tom_kdbx_store/')) {
          offending.add(normalized);
        }
      }
      expect(offending, isEmpty,
          reason: 'plaintext-path files importing the KDBX layer: $offending');
    });
  });

  group('swb1 assertion 10 - TomKdbxKeyProvider (P8)', () {
    test('SWB1-15: default key opens matching files; a mismatching file '
        'demands and then honours a per-file override [0720]', () async {
      final kdbxStore = WebworkKdbxStore();
      final defaultKey = Credentials(ProtectedValue.fromString('default-key'));
      final specialKey = Credentials(ProtectedValue.fromString('special-key'));

      final bytesA =
          await kdbxStore.saveBytes(kdbxStore.create(sampleDoc(), defaultKey));
      final bytesB =
          await kdbxStore.saveBytes(kdbxStore.create(sampleDoc(), specialKey));

      final provider = TomKdbxKeyProvider(defaultKey: defaultKey);
      final format = kdbxStore.format;

      // Default key opens file A.
      final fileA = await provider.open(format, 'a.webwork.kdbx', bytesA);
      expect(kdbxStore.read(fileA).rootId, idRoot);

      // File B rejects the default key -> prompt-for-key exception.
      await expectLater(
        provider.open(format, 'b.webwork.kdbx', bytesB),
        throwsA(isA<TomKeyRequiredException>()),
      );

      // Per-file override opens file B.
      provider.setKeyFor('b.webwork.kdbx', specialKey);
      final fileB = await provider.open(format, 'b.webwork.kdbx', bytesB);
      expect(kdbxStore.read(fileB).rootId, idRoot);

      // No key at all -> exception.
      final emptyProvider = TomKdbxKeyProvider();
      await expectLater(
        emptyProvider.open(format, 'c.webwork.kdbx', bytesA),
        throwsA(isA<TomKeyRequiredException>()),
      );
    });
  });
}

/// [doc] saved as a `.webwork.zip` by [store] — the ZIP flavour of the bundle.
Future<Uint8List> _zip(
  WebworkBundleStore store,
  WebworkDocument doc, {
  DateTime? now,
}) async {
  final medium = TomMemoryBundleMedium();
  await store.save(doc, medium, now: now);
  return medium.toZip();
}
