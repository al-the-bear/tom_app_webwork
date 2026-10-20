/// D3 §3: the on-disk cache — `blobs/` and `meta/` over a `WebworkBundleMedium`, and
/// the GitHub backend using them as a floor under what it remembers in memory.
///
/// A "process" here is a backend, a cache object and an HTTP client built
/// afresh over the **same medium**: everything a launch loses is lost, and the
/// medium is the only thing carried across. Requests are counted twice over —
/// by the client (`requestCounts`) and by the fake server's own log — so "no
/// backend read" is a statement about what was sent, not about what returned.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_cipher.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'package:tom_github_api/testing.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';

const bundle = 'github:al-the-bear/docs@main/notes/handbook.webwork';
const bundleOnDefault = 'github:al-the-bear/docs/notes/handbook.webwork';
const container = 'github:al-the-bear/docs@main/notes/handbook.webwork.kdbx';

final t0 = DateTime.utc(2026, 9, 29, 12);

Uint8List bytesOf(String text) => Uint8List.fromList(utf8.encode(text));

Uint8List filled(int length, int value) =>
    Uint8List(length)..fillRange(0, length, value);

WebworkDocument sampleDoc({String text = 'Hello world.'}) {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': text},
  ));
  return doc;
}

/// A network that can be unplugged: no response at all, which is what a
/// transport failure is — as distinct from a server that answers with an
/// error.
class Network extends http.BaseClient {
  final http.Client _inner;
  bool offline = false;

  Network(FakeGitHubServer server) : _inner = server.client;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (offline) {
      throw http.ClientException('Connection refused', request.url);
    }
    return _inner.send(request);
  }
}

/// One launch: a backend, its cache object and its client, all new.
class Process {
  final Network network;
  final WebworkGitHubStorage storage;
  final WebworkDocumentStore store;
  final WebworkStorageCache? cache;

  Process._(this.network, this.storage, this.store, this.cache);

  factory Process(
    FakeGitHubServer server, {
    WebworkBundleMedium? medium,
    WebworkCachePolicy policy = const WebworkCachePolicy(),
    bool offline = false,
  }) {
    final network = Network(server)..offline = offline;
    final cache = medium == null
        ? null
        : WebworkStorageCache(medium: medium, policy: () async => policy);
    final storage = WebworkGitHubStorage.withClient(
      GitHubApiClient(
        token: 'test-token',
        httpClient: network,
        baseUrl: FakeGitHubServer.baseUrl,
        minMutativeInterval: Duration.zero,
      ),
      cache: cache,
    );
    final store = WebworkDocumentStore(
      backends: [storage],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(
          keys: WebworkKeyProvider(
            defaultKey: Credentials(ProtectedValue.fromString('test-key')),
          ),
        ),
      ],
    );
    return Process._(network, storage, store, cache);
  }
}

FakeGitHubServer newServer() {
  final server = FakeGitHubServer();
  server.repo('al-the-bear/docs').defaultBranch = 'main';
  return server;
}

/// That [process] asked and was told nothing had changed — every request it
/// issued was answered `304`, which GitHub does not charge for — and that
/// what it asked was only ever where the branch is.
///
/// An open asks that more than once (the listing and the head are separate
/// reads), so the count is not the claim; that none of them fetched anything
/// is.
void expectOnlyFreeQuestions(Process process, FakeGitHubServer server) {
  final counts = process.storage.requestCounts;
  expect(counts.requests, greaterThan(0));
  expect(counts.notModified, counts.requests,
      reason: 'requests == notModified');
  expect(server.requestLog, everyElement(contains('/git/ref/')));
}

/// Every file the medium holds under [area].
Future<Map<String, Uint8List>> filesUnder(
  WebworkBundleMedium medium,
  String area,
) async =>
    {
      for (final path in await medium.listFiles())
        if (path.startsWith('$area/')) path: await medium.readBytes(path),
    };

/// A medium whose writes fail — a full disk, a revoked permission.
class RefusingMedium extends WebworkMemoryBundleMedium {
  @override
  Future<void> writeBytes(String path, Uint8List bytes) async =>
      throw const FileSystemException('No space left on device');
}

/// One file, in memory, with a head that moves when it is written.
class _MemoryFileStorage extends WebworkStorage {
  Uint8List? _bytes;
  int _revision = 0;

  @override
  bool handles(String locator) => true;

  @override
  Future<Uint8List> readBytes(String locator) async =>
      _bytes ?? (throw WebworkContainerNotFoundException(locator));

  @override
  Future<String?> headOf(String locator) async =>
      _bytes == null ? null : 'r$_revision';

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
    WebworkCommitProgressSink? onProgress,
  }) async {
    _bytes = changeset.writes[WebworkChangeset.containerPath];
    return 'r${++_revision}';
  }

  @override
  Future<List<WebworkStorageEntry>> list(String locator) async => const [];

  @override
  Future<WebworkBundleMedium> readBundle(String locator) async =>
      throw UnsupportedError('a single file');

  @override
  Future<void> delete(String locator) async => _bytes = null;
}

/// [open] holding [document] instead — the same revision and ancestor, with
/// a different working copy. A handle's document is final (D2 §7: a merge
/// edits it in place), so a test that stands in for another device's edit
/// builds the handle that device would hold.
WebworkOpenDocument handleWith(
  WebworkOpenDocument open,
  WebworkDocument document,
) =>
    WebworkOpenDocument(
      locator: open.locator,
      document: document,
      head: open.head,
      base: open.base,
    );

void main() {
  group('woneprpd26 the cache itself (D3 §3.1)', () {
    test(
        'WONEPRPD26-01: a blob is read back by its address, and an address '
        'nobody stored is a miss [0929]', () async {
      final cache = WebworkStorageCache(medium: WebworkMemoryBundleMedium());
      await cache.writeBlob('aa11', bytesOf('section body'));

      expect(await cache.readBlob('aa11'), bytesOf('section body'));
      expect(await cache.readBlob('bb22'), isNull);
    });

    test(
        'WONEPRPD26-02: what one cache object stored, another over the same '
        'medium reads [0929]', () async {
      final medium = WebworkMemoryBundleMedium();
      await WebworkStorageCache(medium: medium)
          .writeBlob('aa11', bytesOf('section body'));
      await WebworkStorageCache(medium: medium)
          .writeMeta(['github', 'o', 'r', 'branches', 'main'], {'commit': 'c'});

      final next = WebworkStorageCache(medium: medium);
      expect(await next.readBlob('aa11'), bytesOf('section body'));
      expect(
        await next.readMeta(['github', 'o', 'r', 'branches', 'main']),
        {'commit': 'c'},
      );
    });

    test(
        'WONEPRPD26-03: eviction keeps blobs/ inside the quota, takes the '
        'least recently used first, and never touches meta/ or the journal '
        '[0929]', () async {
      final medium = WebworkMemoryBundleMedium();
      // The journal shares the medium here on purpose: it is the strongest
      // form of the claim. A root gives the cache a medium of its own.
      final journal = WebworkMediumCommitJournal(medium: medium);
      await journal.append(
        locator: bundle,
        changeset: WebworkChangeset(writes: {'webwork.yaml': bytesOf('m')}),
        baseHead: 'h0',
        version: 1,
      );
      var now = t0;
      final cache = WebworkStorageCache(
        medium: medium,
        policy: () async => const WebworkCachePolicy(quotaBytes: 3000),
        clock: () => now,
      );
      await cache.writeMeta(['github', 'o', 'r', 'branches', 'main'], {
        'commit': 'c',
        'padding': 'x' * 5000, // larger than the whole quota
      });

      for (final (index, address) in ['a', 'b', 'c'].indexed) {
        now = t0.add(Duration(minutes: 10 * index));
        await cache.writeBlob(address, filled(1000, index));
      }
      // `a` is the oldest by write; reading it makes `b` the oldest by use.
      now = t0.add(const Duration(minutes: 40));
      expect(await cache.readBlob('a'), isNotNull);
      now = t0.add(const Duration(minutes: 50));
      await cache.writeBlob('d', filled(1000, 9));

      expect(await cache.heldBytes, lessThanOrEqualTo(3000));
      expect(await cache.readBlob('b'), isNull, reason: 'least recently used');
      expect(await cache.readBlob('a'), isNotNull);
      expect(await cache.readBlob('c'), isNotNull);
      expect(await cache.readBlob('d'), isNotNull);

      expect(
        await cache.readMeta(['github', 'o', 'r', 'branches', 'main']),
        isNotNull,
        reason: 'meta/ is outside the quota and outside eviction',
      );
      expect(await journal.pending(), hasLength(1));
      final blobFiles = (await filesUnder(medium, 'blobs'))
          .keys
          .where((path) => path != WebworkStorageCache.indexPath);
      expect(blobFiles, hasLength(3), reason: 'the evicted file is gone');
    });

    test(
        'WONEPRPD26-04: a blob larger than the whole quota is not stored, and '
        'evicts nothing on its way to not being stored [0929]', () async {
      final cache = WebworkStorageCache(
        medium: WebworkMemoryBundleMedium(),
        policy: () async => const WebworkCachePolicy(quotaBytes: 1500),
      );
      await cache.writeBlob('small', filled(1000, 1));
      await cache.writeBlob('huge', filled(2000, 2));

      expect(await cache.readBlob('huge'), isNull);
      expect(await cache.readBlob('small'), isNotNull);
    });

    test(
        'WONEPRPD26-05: the order is rebuilt from a listing when the index is '
        'lost — the blobs are not [0929]', () async {
      final medium = WebworkMemoryBundleMedium();
      final first = WebworkStorageCache(medium: medium);
      await first.writeBlob('aa11', filled(400, 1));
      await first.writeBlob('bb22', filled(600, 2));
      await medium.delete(WebworkStorageCache.indexPath);

      final next = WebworkStorageCache(medium: medium);
      expect(await next.heldBytes, 1000);
      expect(await next.readBlob('aa11'), filled(400, 1));
    });

    test(
        'WONEPRPD26-06: a file deleted underneath the cache is a miss, not a '
        'failure [0929]', () async {
      final medium = WebworkMemoryBundleMedium();
      final cache = WebworkStorageCache(medium: medium);
      await cache.writeBlob('aa11', bytesOf('body'));
      // The object is kept: its index still names the file.
      for (final path in (await filesUnder(medium, 'blobs')).keys) {
        await medium.delete(path);
      }

      expect(await cache.readBlob('aa11'), isNull);
      expect(await cache.heldBytes, 0);
    });

    test(
        'WONEPRPD26-07: a medium that refuses writes costs the cache, never '
        'the caller — and it is logged without the path [0929]', () async {
      final log = TomInMemoryDiagnostics();
      final cache =
          WebworkStorageCache(medium: RefusingMedium(), diagnostics: log);

      await cache.writeBlob('aa11', bytesOf('body'));
      await cache.writeMeta(['github', 'secret-project'], {'commit': 'c'});

      expect(await cache.readBlob('aa11'), isNull);
      final events = log.events.map((e) => e.operation).toList();
      expect(events, contains('cache.blob.write-failed'));
      expect(events, contains('cache.meta.write-failed'));
      expect(
        jsonEncode([for (final e in log.events) e.toMap()]),
        isNot(contains('secret-project')),
      );
    });

    test('WONEPRPD26-08: clear() empties both areas [0929]', () async {
      final medium = WebworkMemoryBundleMedium();
      final cache = WebworkStorageCache(medium: medium);
      await cache.writeBlob('aa11', bytesOf('body'));
      await cache.writeMeta(['github', 'o'], {'commit': 'c'});

      await cache.clear();

      expect(await medium.listFiles(), isEmpty);
      expect(await cache.readBlob('aa11'), isNull);
      expect(await cache.readMeta(['github', 'o']), isNull);
    });

    test(
        'WONEPRPD26-09: a key segment is one path segment, so a branch named '
        'with a slash is not a directory [0929]', () async {
      final cache = WebworkStorageCache(medium: WebworkMemoryBundleMedium());
      await cache.writeMeta(['github', 'o', 'r', 'branches', 'a/b'], {'n': 1});
      await cache.writeMeta(['github', 'o', 'r', 'branches', 'a'], {'n': 2});

      expect(
        await cache.readMeta(['github', 'o', 'r', 'branches', 'a/b']),
        {'n': 1},
      );
      expect(
        await cache.readMeta(['github', 'o', 'r', 'branches', 'a']),
        {'n': 2},
      );
    });
  });

  group('woneprpd26 encryption posture (D3 §3.2)', () {
    WebworkAesGcmCacheCipher cipherOf(int seed) => WebworkAesGcmCacheCipher(
          filled(32, seed),
          random: Random(seed),
        );

    test(
        'WONEPRPD26-10: what is sealed opens to what it was, and neither a '
        'changed byte nor another key opens it [0929]', () async {
      final cipher = cipherOf(1);
      final sealed = await cipher.seal(bytesOf('Hello world.'));

      expect(await cipher.open(sealed), bytesOf('Hello world.'));
      expect(latin1.decode(sealed), isNot(contains('Hello world.')));

      final altered = Uint8List.fromList(sealed)..[sealed.length - 1] ^= 1;
      await expectLater(cipher.open(altered), throwsFormatException);
      await expectLater(cipherOf(2).open(sealed), throwsFormatException);
      await expectLater(cipher.open(filled(8, 0)), throwsFormatException);
    });

    test(
        'WONEPRPD26-11: two seals of the same bytes differ, so equal files '
        'are not recognisable as equal [0929]', () async {
      final cipher = cipherOf(1);
      expect(
        await cipher.seal(bytesOf('same')),
        isNot(await cipher.seal(bytesOf('same'))),
      );
    });

    test(
        'WONEPRPD26-12: the device key is minted once into the secret store '
        'and found there afterwards — never in the cache [0929]', () async {
      final secrets = WebworkInMemorySecretStore();
      final medium = WebworkMemoryBundleMedium();
      final first = await WebworkAesGcmCacheCipher.forDevice(secrets);
      final key = await secrets.read(WebworkAesGcmCacheCipher.keyHandle);
      expect(base64.decode(key!), hasLength(32));

      final cache = WebworkStorageCache(
        medium: medium,
        policy: () async => WebworkCachePolicy(cipher: first),
      );
      await cache.writeBlob('aa11', bytesOf('Hello world.'));

      final second = await WebworkAesGcmCacheCipher.forDevice(secrets);
      expect(await secrets.read(WebworkAesGcmCacheCipher.keyHandle), key);
      final next = WebworkStorageCache(
        medium: medium,
        policy: () async => WebworkCachePolicy(cipher: second),
      );
      expect(await next.readBlob('aa11'), bytesOf('Hello world.'));

      for (final file in (await medium.listFiles())) {
        final text = latin1.decode(await medium.readBytes(file));
        expect(text, isNot(contains(key)), reason: file);
      }
    });

    test(
        'WONEPRPD26-13: with a cipher, no plaintext reaches the medium — in '
        'blobs/ or in meta/ [0929]', () async {
      final medium = WebworkMemoryBundleMedium();
      final cache = WebworkStorageCache(
        medium: medium,
        policy: () async => WebworkCachePolicy(cipher: cipherOf(1)),
      );
      await cache.writeBlob('aa11', bytesOf('Hello world.'));
      await cache.writeMeta(['github', 'o'], {'path': 'quarterly-losses.yaml'});

      expect(await cache.readBlob('aa11'), bytesOf('Hello world.'));
      expect(
        await cache.readMeta(['github', 'o']),
        {'path': 'quarterly-losses.yaml'},
      );
      for (final entry in medium.files.entries) {
        if (entry.key == WebworkStorageCache.indexPath) continue;
        final text = latin1.decode(entry.value);
        expect(text, isNot(contains('Hello world.')), reason: entry.key);
        expect(text, isNot(contains('quarterly-losses')), reason: entry.key);
      }
    });

    test(
        'WONEPRPD26-14: a cache sealed under a key the device no longer has '
        'is a cache of misses [0929]', () async {
      final medium = WebworkMemoryBundleMedium();
      await WebworkStorageCache(
        medium: medium,
        policy: () async => WebworkCachePolicy(cipher: cipherOf(1)),
      ).writeBlob('aa11', bytesOf('Hello world.'));

      final rekeyed = WebworkStorageCache(
        medium: medium,
        policy: () async => WebworkCachePolicy(cipher: cipherOf(2)),
      );
      expect(await rekeyed.readBlob('aa11'), isNull);
      // And it is replaced rather than left in the way.
      await rekeyed.writeBlob('aa11', bytesOf('Hello world.'));
      expect(await rekeyed.readBlob('aa11'), bytesOf('Hello world.'));

      final unsealed = WebworkStorageCache(medium: medium);
      expect(await unsealed.readBlob('aa11'), isNull);
    });

    test(
        'WONEPRPD26-15: a KDBX container is cached as the encrypted bytes it '
        'is, identical to the remote and holding no section text — with a '
        'cipher configured or without [0929]', () async {
      for (final cipher in [null, cipherOf(1)]) {
        final server = newServer();
        await Process(server).store.create(container, sampleDoc(), now: t0);
        final remote =
            server.bytesAt('al-the-bear/docs', 'notes/handbook.webwork.kdbx')!;

        final medium = WebworkMemoryBundleMedium();
        final process = Process(
          server,
          medium: medium,
          policy: WebworkCachePolicy(cipher: cipher),
        );
        final opened = await process.store.open(container);
        expect(opened.document.sections[idIntro]!.content['text'],
            'Hello world.');

        final blobs = (await filesUnder(medium, 'blobs'))
          ..remove(WebworkStorageCache.indexPath);
        expect(blobs, hasLength(1));
        expect(blobs.values.single, remote, reason: 'byte-identical');
        final text = latin1.decode(blobs.values.single);
        expect(text, isNot(contains('Hello world.')));
        expect(text, isNot(contains('Introduction')));
      }
    });
  });

  group('woneprpd26 a setting changed while running (D3 §3.1, §3.2)', () {
    WebworkAesGcmCacheCipher cipherOf(int seed) => WebworkAesGcmCacheCipher(
          filled(32, seed),
          random: Random(seed),
        );

    test(
        'WONEPRPD26-27: turning sealing on empties the cache, so no plaintext '
        'file outlives the setting that allowed it [0929]', () async {
      final medium = WebworkMemoryBundleMedium();
      final cache = WebworkStorageCache(medium: medium);
      await cache.writeBlob('aa11', bytesOf('Hello world.'));
      await cache.writeMeta(['github', 'o'], {'path': 'quarterly-losses'});

      await cache.adopt(WebworkCachePolicy(cipher: cipherOf(1)));

      expect(await medium.listFiles(), isEmpty);
      await cache.writeBlob('aa11', bytesOf('Hello world.'));
      expect(await cache.readBlob('aa11'), bytesOf('Hello world.'));
      for (final entry in medium.files.entries) {
        expect(latin1.decode(entry.value), isNot(contains('Hello world.')),
            reason: entry.key);
      }

      // And off again: what was sealed is not left behind unreadable.
      await cache.adopt(const WebworkCachePolicy());
      expect(await medium.listFiles(), isEmpty);
    });

    test(
        'WONEPRPD26-28: a smaller quota evicts down to itself, and a change '
        'of quota alone keeps what fits [0929]', () async {
      var now = t0;
      final cache = WebworkStorageCache(
        medium: WebworkMemoryBundleMedium(),
        clock: () => now,
      );
      for (final (index, address) in ['a', 'b', 'c'].indexed) {
        now = t0.add(Duration(minutes: index));
        await cache.writeBlob(address, filled(1000, index));
      }

      await cache.adopt(const WebworkCachePolicy(quotaBytes: 2500));

      expect(await cache.heldBytes, 2000);
      expect(await cache.readBlob('a'), isNull);
      expect(await cache.readBlob('b'), isNotNull);
      expect(await cache.readBlob('c'), isNotNull);
    });

    test(
        'WONEPRPD26-29: device settings state the two choices, and state '
        'nothing when they hold something else [0929]', () async {
      final storage = _MemoryFileStorage();
      final device = WebworkDeviceSettings(
        locator: 'device.webwork.yaml',
        storage: storage,
      );
      await device.load();
      expect(device.cacheQuotaBytes, isNull);
      expect(device.cacheEncryption, isNull);

      device
        ..cacheQuotaBytes = 512 << 20
        ..cacheEncryption = true;
      await device.save();

      final reread = WebworkDeviceSettings(
        locator: 'device.webwork.yaml',
        storage: storage,
      );
      await reread.load();
      expect(reread.cacheQuotaBytes, 512 << 20);
      expect(reread.cacheEncryption, isTrue);

      reread[WebworkDeviceSettings.cacheQuotaBytesKey] = -5;
      reread[WebworkDeviceSettings.cacheEncryptionKey] = 'yes';
      expect(reread.cacheQuotaBytes, isNull);
      expect(reread.cacheEncryption, isNull);
    });
  });

  group('woneprpd26 the GitHub backend over the cache (D3 §3.1, §4)', () {
    test(
        'WONEPRPD26-16: a document opened in one process opens in the next '
        'from the cache — one conditional question, answered 304, and no '
        'read [0929]', () async {
      final server = newServer();
      await Process(server).store.create(bundle, sampleDoc(), now: t0);
      final medium = WebworkMemoryBundleMedium();

      final first = Process(server, medium: medium);
      final opened = await first.store.open(bundle);
      expect(
        server.requestLog.where((r) => r.contains('/git/blobs/')),
        isNotEmpty,
        reason: 'the first process had to fetch what it read',
      );

      server.requestLog.clear();
      final second = Process(server, medium: medium);
      final again = await second.store.open(bundle);

      expect(again.head, opened.head);
      expect(again.document.sections[idIntro]!.content['text'], 'Hello world.');
      expectOnlyFreeQuestions(second, server);
    });

    test(
        'WONEPRPD26-17: write-through — what a save wrote, the next process '
        'reads without fetching a blob, a tree or a commit [0929]', () async {
      final server = newServer();
      final medium = WebworkMemoryBundleMedium();
      final writer = Process(server, medium: medium);
      final saved = await writer.store.create(bundle, sampleDoc(), now: t0);

      server.requestLog.clear();
      final reader = Process(server, medium: medium);
      final opened = await reader.store.open(bundle);

      expect(opened.head, saved.head);
      expect(opened.document.sections[idIntro]!.content['text'],
          'Hello world.');
      // The ref is asked, and answered in full once: a save never read the
      // ref, so it left no ETag to ask with. Nothing else is fetched.
      expect(server.requestLog, everyElement(contains('/git/ref/')));
      expect(
        reader.storage.requestCounts.requests -
            reader.storage.requestCounts.notModified,
        1,
      );

      // And that question left the ETag behind, so the third launch is free.
      server.requestLog.clear();
      final third = Process(server, medium: medium);
      await third.store.open(bundle);
      expectOnlyFreeQuestions(third, server);
    });

    test(
        'WONEPRPD26-18: a previously read document opens with no network at '
        'all [0929]', () async {
      final server = newServer();
      await Process(server).store.create(bundle, sampleDoc(), now: t0);
      final medium = WebworkMemoryBundleMedium();
      final online = await Process(server, medium: medium).store.open(bundle);

      server.requestLog.clear();
      final offline = Process(server, medium: medium, offline: true);
      final opened = await offline.store.open(bundle);

      expect(opened.head, online.head);
      expect(opened.document.sections[idIntro]!.content['text'],
          'Hello world.');
      expect(server.requestLog, isEmpty);
    });

    test(
        'WONEPRPD26-19: …including through a locator that names no branch '
        '[0929]', () async {
      final server = newServer();
      await Process(server).store.create(bundle, sampleDoc(), now: t0);
      final medium = WebworkMemoryBundleMedium();
      await Process(server, medium: medium).store.open(bundleOnDefault);

      final offline = Process(server, medium: medium, offline: true);
      final opened = await offline.store.open(bundleOnDefault);
      expect(opened.document.sections[idIntro]!.content['text'],
          'Hello world.');
    });

    test(
        'WONEPRPD26-20: offline with nothing cached is a typed "unreachable", '
        'not a raw socket error [0929]', () async {
      final server = newServer();
      await Process(server).store.create(bundle, sampleDoc(), now: t0);

      for (final medium in [null, WebworkMemoryBundleMedium()]) {
        final offline = Process(server, medium: medium, offline: true);
        await expectLater(
          offline.storage.headOf(bundle),
          throwsA(isA<WebworkUnreachableException>()),
        );
        await expectLater(
          offline.storage.headOf(bundleOnDefault),
          throwsA(isA<WebworkUnreachableException>()),
        );
      }
    });

    test(
        'WONEPRPD26-21: a save made offline over a cached document fails as a '
        'commit that can be journaled, and writes nothing [0929]', () async {
      final server = newServer();
      await Process(server).store.create(bundle, sampleDoc(), now: t0);
      final medium = WebworkMemoryBundleMedium();
      await Process(server, medium: medium).store.open(bundle);
      final commits = server.commits.length;

      final offline = Process(server, medium: medium, offline: true);
      final opened = await offline.store.open(bundle);
      opened.document.sections[idIntro]!.document
          ?.updateContent(idIntro, {'text': 'Edited on a train.'});

      await expectLater(
        offline.store.save(opened, now: t0.add(const Duration(hours: 1))),
        throwsA(isA<WebworkCommitFailedException>()),
      );
      expect(server.commits.length, commits);
    });

    test(
        'WONEPRPD26-22: a branch that moved is read, not served — the cache '
        'supplies the question and never the answer [0929]', () async {
      final server = newServer();
      final author = Process(server);
      var open = WebworkOpenDocument(locator: bundle, document: sampleDoc());
      await author.store.save(open, now: t0);
      final medium = WebworkMemoryBundleMedium();
      final before = await Process(server, medium: medium).store.open(bundle);

      open = handleWith(open, sampleDoc(text: 'Revised elsewhere.'));
      await author.store.save(open, now: t0.add(const Duration(minutes: 5)));

      server.requestLog.clear();
      final next = Process(server, medium: medium);
      final opened = await next.store.open(bundle);
      expect(opened.head, isNot(before.head));
      expect(opened.document.sections[idIntro]!.content['text'],
          'Revised elsewhere.');
      expect(server.requestLog, contains(contains('/git/trees/')));

      // And the newer listing replaced the older one on disk.
      final offline = Process(server, medium: medium, offline: true);
      expect((await offline.store.open(bundle)).head, opened.head);
    });

    test(
        'WONEPRPD26-23: a deleted document is not served from disk afterwards '
        '[0929]', () async {
      final server = newServer();
      final medium = WebworkMemoryBundleMedium();
      final process = Process(server, medium: medium);
      await process.store.create(bundle, sampleDoc(), now: t0);
      await process.storage.delete(bundle);

      final offline = Process(server, medium: medium, offline: true);
      await expectLater(
        offline.storage.headOf(bundle),
        throwsA(isA<WebworkUnreachableException>()),
      );
    });

    test(
        'WONEPRPD26-24: an LFS pointer is refused and is not cached, so the '
        'refusal is not a one-time event [0929]', () async {
      final server = newServer();
      server.commitFiles('al-the-bear/docs', {
        'notes/big.webwork/webwork.yaml': 'version https://git-lfs.github.com/'
            'spec/v1\noid sha256:${'a' * 64}\nsize 12345\n',
      });
      const locator = 'github:al-the-bear/docs@main/notes/big.webwork';
      final medium = WebworkMemoryBundleMedium();

      for (var launch = 0; launch < 2; launch++) {
        final process = Process(server, medium: medium);
        final bundle = await process.storage.readBundle(locator);
        await expectLater(
          bundle.readBytes('webwork.yaml'),
          throwsA(isA<WebworkLfsObjectException>()),
        );
      }
      final blobs = (await filesUnder(medium, 'blobs'))
        ..remove(WebworkStorageCache.indexPath);
      expect(blobs, isEmpty);
    });
  });

  group('woneprpd26 disposable (D3 §3.1)', () {
    late Directory data;

    setUp(() => data = Directory.systemTemp.createTempSync('woneprpd26'));
    tearDown(() => data.deleteSync(recursive: true));

    test(
        'WONEPRPD26-25: deleting the cache directory loses nothing — the '
        'document still opens and the journal still holds its commit [0929]',
        () async {
      final server = newServer();
      await Process(server).store.create(bundle, sampleDoc(), now: t0);

      // The layout a desktop root builds: the journal in the data directory,
      // the cache in a directory of its own beneath it.
      final journal = WebworkMediumCommitJournal(
        medium: WebworkDirectoryBundleMedium(data),
      );
      await journal.append(
        locator: bundle,
        changeset: WebworkChangeset(writes: {'webwork.yaml': bytesOf('m')}),
        baseHead: 'h0',
        version: 2,
      );
      final cacheDirectory = Directory('${data.path}/cache');
      WebworkBundleMedium cacheMedium() => WebworkDirectoryBundleMedium(cacheDirectory);

      final first = await Process(server, medium: cacheMedium())
          .store
          .open(bundle);
      expect(cacheDirectory.existsSync(), isTrue);
      expect(Directory('${cacheDirectory.path}/blobs').existsSync(), isTrue);
      expect(Directory('${cacheDirectory.path}/meta').existsSync(), isTrue);

      cacheDirectory.deleteSync(recursive: true);

      final reopened =
          await Process(server, medium: cacheMedium()).store.open(bundle);
      expect(reopened.head, first.head);
      expect(reopened.document.sections[idIntro]!.content['text'],
          'Hello world.');
      expect(await journal.pending(), hasLength(1));
      // And it fills again, so the next launch is back to one free question.
      server.requestLog.clear();
      final third = Process(server, medium: cacheMedium());
      await third.store.open(bundle);
      expectOnlyFreeQuestions(third, server);
    });

    test(
        'WONEPRPD26-26: a record this build cannot read is a record that is '
        'not there [0929]', () async {
      final server = newServer();
      await Process(server).store.create(bundle, sampleDoc(), now: t0);
      final medium = WebworkMemoryBundleMedium();
      await Process(server, medium: medium).store.open(bundle);
      for (final path in (await filesUnder(medium, 'meta')).keys) {
        await medium.writeString(path, '{"commit": 7, "entries": "none"}');
      }

      final opened = await Process(server, medium: medium).store.open(bundle);
      expect(opened.document.sections[idIntro]!.content['text'],
          'Hello world.');
    });
  });
}
