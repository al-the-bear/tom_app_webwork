/// woneqr36 item 4 — D3 §6 "Forget this repo/location".
///
/// Forgetting a storage location removes its `locations` entry and scrubs
/// every trace this device holds for it: its per-file key overrides (persisted
/// and session-only), the cache blobs reachable only from it, its `meta/`, and
/// its journal entries. Unpushed entries are reported by `survey` before
/// anything is removed.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_testkit/fake_github_server.dart';

const docsLocation = 'github:al-the-bear/docs@main/notes';
const docA = 'github:al-the-bear/docs@main/notes/a.webwork';
const docB = 'github:al-the-bear/docs@main/notes/b.webwork';
const teammates = 'github:al-the-bear/docs@main/notes-archive/c.webwork';
const otherDoc = 'github:al-the-bear/other@main/d.webwork';

Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

const key = WebworkKeyMaterial(passphrase: 'secret');

WebworkChangeset change(String text) =>
    WebworkChangeset(writes: {'webwork.yaml': bytes(text)});

/// The `meta/` and `blobs/` files a medium holds, `index.json` aside.
Future<List<String>> cacheFiles(WebworkBundleMedium medium) async => [
      for (final path in await medium.listFiles())
        if (path != WebworkStorageCache.indexPath) path,
    ];

void main() {
  group('WONEQR36 cache scrub', () {
    test(
        'WONEQR36-B6: scrubLocation removes the blobs only the location '
        'reaches, keeps a blob another location shares, and removes its '
        'meta/ scope only [1002]', () async {
      final medium = WebworkMemoryBundleMedium();
      final cache = WebworkStorageCache(medium: medium);
      await cache.writeBlob('only-a', bytes('a'), owner: docA);
      await cache.writeBlob('only-b', bytes('b'), owner: docB);
      await cache.writeBlob('shared', bytes('s'), owner: docA);
      // A hit for a second container records it as a second owner.
      expect(await cache.readBlob('shared', owner: otherDoc), bytes('s'));
      await cache.writeBlob('other', bytes('o'), owner: otherDoc);
      await cache.writeBlob('beside', bytes('t'), owner: teammates);
      await cache.writeMeta(['github', 'al-the-bear', 'docs', 'branches',
          'main'], {'commit': 'x'});
      await cache.writeMeta(['github', 'al-the-bear', 'other', 'branches',
          'main'], {'commit': 'y'});

      final scrub = await cache.scrubLocation(
        docsLocation,
        metaScope: ['github', 'al-the-bear', 'docs'],
      );
      expect(scrub.blobsRemoved, 2);
      expect(scrub.metaRemoved, 1);

      expect(await cache.readBlob('only-a'), isNull);
      expect(await cache.readBlob('only-b'), isNull);
      expect(await cache.readBlob('shared'), bytes('s'));
      expect(await cache.readBlob('other'), bytes('o'));
      expect(await cache.readBlob('beside'), bytes('t'),
          reason: 'notes-archive is not inside notes — a path boundary');
      expect(
          await cache.readMeta(['github', 'al-the-bear', 'docs', 'branches',
              'main']),
          isNull);
      expect(
          await cache.readMeta(['github', 'al-the-bear', 'other', 'branches',
              'main']),
          {'commit': 'y'});

      // The owners survive a restart: a fresh cache over the same medium
      // still knows `shared` is reached from elsewhere.
      final reopened = WebworkStorageCache(medium: medium);
      await reopened.scrubLocation('github:al-the-bear/other@main');
      expect(await reopened.readBlob('shared'), isNull);
      expect(await reopened.readBlob('beside'), bytes('t'));
    });

    test(
        'WONEQR36-B7: a blob with no recorded owner is scrubbed — provenance '
        'unknown is not provenance elsewhere [1002]', () async {
      final medium = WebworkMemoryBundleMedium();
      final cache = WebworkStorageCache(medium: medium);
      await cache.writeBlob('anonymous', bytes('?'));
      await cache.writeBlob('kept', bytes('k'), owner: otherDoc);
      final scrub = await cache.scrubLocation(docsLocation);
      expect(scrub.blobsRemoved, 1);
      expect(await cache.readBlob('anonymous'), isNull);
      expect(await cache.readBlob('kept'), bytes('k'));
    });
  });

  group('WONEQR36 journal scrub', () {
    for (final kind in ['memory', 'medium']) {
      test(
          'WONEQR36-B8 ($kind): scrubLocation drops the entries inside the '
          'location, returns them, and keeps the rest in order [1002]',
          () async {
        final journal = kind == 'memory'
            ? WebworkMemoryCommitJournal()
            : WebworkMediumCommitJournal(medium: WebworkMemoryBundleMedium());
        for (final locator in [docA, otherDoc, docB, teammates]) {
          await journal.append(
            locator: locator,
            changeset: change(locator),
            baseHead: 'h',
            version: 1,
          );
        }
        final dropped = await journal.scrubLocation(docsLocation);
        expect(dropped.map((e) => e.locator), [docA, docB]);
        expect(
          (await journal.pending()).map((e) => e.locator),
          [otherDoc, teammates],
        );
        expect(await journal.scrubLocation(docsLocation), isEmpty);
      });
    }
  });

  group('WONEQR36 forget', () {
    late WebworkInMemoryLocationRegistry locations;
    late WebworkInMemoryKeyStore keyStore;
    late WebworkMemoryKeyRegistry documents;
    late WebworkMemoryKeyRegistry collaboration;
    late WebworkMemoryCommitJournal journal;
    late WebworkMemoryBundleMedium medium;
    late WebworkStorageCache cache;

    WebworkLocationForgetting forgetting({List<WebworkStorage>? backends}) =>
        WebworkLocationForgetting(
          locations: locations,
          keyStore: keyStore,
          keyRegistries: [documents, collaboration],
          cache: cache,
          journal: journal,
          backends: backends ??
              [WebworkGitHubStorage(tokens: WebworkInMemoryTokenSource())],
        );

    setUp(() async {
      locations = WebworkInMemoryLocationRegistry();
      await locations.register(const WebworkStorageLocation(
          displayName: 'notes', locator: docsLocation));
      await locations.register(const WebworkStorageLocation(
          displayName: 'other', locator: 'github:al-the-bear/other@main'));
      keyStore = WebworkInMemoryKeyStore();
      documents = WebworkMemoryKeyRegistry();
      collaboration = WebworkMemoryKeyRegistry();
      // Persisted and registered.
      await keyStore.saveOverride(docA, key);
      documents.registerKeyFor(docA, key);
      collaboration.registerKeyFor(docA, key);
      // Session-only: in a registry, in no store.
      documents.registerKeyFor(docB, key);
      // Outside the location.
      await keyStore.saveOverride(otherDoc, key);
      documents.registerKeyFor(otherDoc, key);
      journal = WebworkMemoryCommitJournal();
      await journal.append(
          locator: docA, changeset: change('a'), baseHead: 'h', version: 2);
      await journal.append(
          locator: otherDoc, changeset: change('o'), baseHead: 'h', version: 3);
      medium = WebworkMemoryBundleMedium();
      cache = WebworkStorageCache(medium: medium);
      await cache.writeBlob('a', bytes('a'), owner: docA);
      await cache.writeBlob('o', bytes('o'), owner: otherDoc);
      await cache.writeMeta(
          ['github', 'al-the-bear', 'docs', 'default-branch'], {'b': 'main'});
    });

    test(
        'WONEQR36-B9: survey reports the unpushed entries and the key '
        'overrides inside the location, and changes nothing [1002]', () async {
      final traces = await forgetting().survey(docsLocation);
      expect(traces.hasUnpushed, isTrue);
      expect(traces.unpushedLocators, [docA]);
      expect(traces.keyOverrides, [docA, docB]);

      expect(locations.locations, hasLength(2));
      expect(await journal.pending(), hasLength(2));
      expect(documents.hasOverrideFor(docB), isTrue);
      expect(await cache.readBlob('a'), isNotNull);
    });

    test(
        'WONEQR36-B10: forget removes the locations entry, every key '
        'override inside it, its journal entries, its blobs and its meta/ — '
        'and nothing outside it [1002]', () async {
      final result = await forgetting().forget(docsLocation);
      expect(result.journalEntriesRemoved, 1);
      expect(result.keyOverridesRemoved, 2);
      expect(result.cache.blobsRemoved, 1);
      expect(result.cache.metaRemoved, 1);

      expect(locations.locations.map((l) => l.locator),
          ['github:al-the-bear/other@main']);
      expect((await keyStore.loadOverrides()).keys, [otherDoc]);
      for (final registry in [documents, collaboration]) {
        expect(registry.hasOverrideFor(docA), isFalse);
        expect(registry.hasOverrideFor(docB), isFalse);
      }
      expect(documents.hasOverrideFor(otherDoc), isTrue);
      expect((await journal.pending()).map((e) => e.locator), [otherDoc]);
      expect(await cacheFiles(medium), [
        for (final path in await cacheFiles(medium))
          if (path.startsWith('blobs/')) path,
      ]);
      expect(await cache.readBlob('o'), bytes('o'));

      final again = await forgetting().survey(docsLocation);
      expect(again.hasUnpushed, isFalse);
      expect(again.keyOverrides, isEmpty);
    });

    test(
        'WONEQR36-B11: a meta/ scope another registered location shares is '
        'kept — GitHub keeps one listing per repository [1002]', () async {
      await locations.register(const WebworkStorageLocation(
          displayName: 'drafts',
          locator: 'github:al-the-bear/docs@main/drafts'));
      final result = await forgetting().forget(docsLocation);
      expect(result.cache.metaRemoved, 0);
      expect(
        await cache.readMeta(
            ['github', 'al-the-bear', 'docs', 'default-branch']),
        {'b': 'main'},
      );
      expect(result.cache.blobsRemoved, 1,
          reason: 'blobs are owned per document, so these still go');
    });

    test(
        'WONEQR36-B12: the GitHub backend answers its repository as the '
        'meta/ scope, a local backend none, and a Windows path continues a '
        'location at a backslash [1002]', () {
      final github = WebworkGitHubStorage(tokens: WebworkInMemoryTokenSource());
      expect(github.cacheMetaScope('github:o/r'), ['github', 'o', 'r']);
      expect(github.cacheMetaScope('github:o/r@dev/a/b'), ['github', 'o', 'r']);
      expect(github.cacheMetaScope('/Users/me/docs'), isNull);
      expect(webworkLocationCovers(r'C:\Docs', r'C:\Docs\a.webwork'), isTrue);
      expect(webworkLocationCovers(r'C:\Docs', r'C:\Docsx\a.webwork'), isFalse);
    });
  });

  test(
      'WONEQR36-B13: end to end over a GitHub server — what a backend cached '
      'while reading two repositories, forgetting one leaves the other\'s '
      'cache whole [1002]', () async {
    final server = FakeGitHubServer();
    server.repo('al-the-bear/docs').defaultBranch = 'main';
    server.repo('al-the-bear/other').defaultBranch = 'main';
    final medium = WebworkMemoryBundleMedium();
    final cache = WebworkStorageCache(medium: medium);
    final storage = WebworkGitHubStorage.withClient(
      GitHubApiClient(
        token: 'test-token',
        httpClient: _Passthrough(server.client),
        baseUrl: FakeGitHubServer.baseUrl,
        minMutativeInterval: Duration.zero,
      ),
      cache: cache,
    );
    const docsFile = '$docsLocation/a.webwork.yaml';
    const otherFile = 'github:al-the-bear/other@main/b.webwork.yaml';
    await storage.commit(docsFile, WebworkChangeset.singleFile(bytes('A')));
    await storage.commit(otherFile, WebworkChangeset.singleFile(bytes('B')));
    expect(await storage.readBytes(docsFile), bytes('A'));
    expect(await storage.readBytes(otherFile), bytes('B'));
    final before = await cacheFiles(medium);
    expect(before.where((p) => p.startsWith('meta/github/al-the-bear/docs')),
        isNotEmpty);

    final locations = WebworkInMemoryLocationRegistry();
    await locations.register(const WebworkStorageLocation(
        displayName: 'notes', locator: docsLocation));
    await locations.register(const WebworkStorageLocation(
        displayName: 'other', locator: 'github:al-the-bear/other@main'));
    final result = await WebworkLocationForgetting(
      locations: locations,
      cache: cache,
      backends: [storage],
    ).forget(docsLocation);
    expect(result.cache.blobsRemoved, greaterThan(0));

    final after = await cacheFiles(medium);
    expect(after.where((p) => p.startsWith('meta/github/al-the-bear/docs')),
        isEmpty);
    expect(after.where((p) => p.startsWith('meta/github/al-the-bear/other')),
        isNotEmpty);
    // The other repository's content is still served from the cache.
    final served = WebworkStorageCache(medium: medium);
    final blobs = after.where((p) => p.startsWith('blobs/')).toList();
    expect(blobs, isNotEmpty);
    var held = 0;
    for (final path in blobs) {
      final address = Uri.decodeComponent(path.split('/').last);
      if (await served.readBlob(address) != null) held++;
    }
    expect(held, blobs.length);
  });
}

class _Passthrough extends http.BaseClient {
  final http.Client _inner;
  _Passthrough(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);
}
