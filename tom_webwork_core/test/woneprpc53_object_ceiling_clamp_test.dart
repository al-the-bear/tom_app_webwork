/// woneprpc53 — the ingest clamp is wired to `maxObjectBytes` (D21 §3.4/§4.3).
///
/// `woneprpb15` landed `TomStorage.maxObjectBytes` and measured the number
/// behind it; D21 §3.4 states the rule — the effective per-asset ceiling is
/// `min(configured, backend)`, enforced **at ingest** rather than at save,
/// because a limit discovered at save time arrives after the paste was
/// accepted, the block inserted and the editing done.
///
/// The seam had no consumer. This suite is the consumer's contract, and it is
/// written so the four properties the todo names cannot be satisfied by a
/// constant:
///
///  1. the ceiling is asked of the **document's own** backend, resolved at
///     ingest time — C53-07/08;
///  2. a null backend answer means "no limit of its own", not
///     unlimited-and-therefore-skip — C53-03;
///  3. the refusal names **both** numbers when they differ, so a user who
///     raised the setting learns why it did not take effect — C53-05;
///  4. an asset already embedded when a document moves to a tighter backend is
///     not retro-refused — it opens, and it fails the *save* — C53-11/12.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_github_api/testing.dart';

/// A backend that declares a small ceiling, so "refused here, accepted there"
/// is a property of the backend rather than of a big fixture.
class _TightStorage extends TomStorage {
  @override
  final int? maxObjectBytes;

  _TightStorage(this.maxObjectBytes);

  @override
  bool handles(String locator) => locator.startsWith('tight:');

  @override
  Future<String?> headOf(String locator) async => null;

  @override
  Future<List<TomStorageEntry>> list(String locator) async => const [];

  @override
  Future<Uint8List> readBytes(String locator) async => Uint8List(0);

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      TomMemoryBundleMedium();

  @override
  Future<void> delete(String locator) async {}

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async {
    tomGuardChangeset(locator, changeset, this);
    return 'h1';
  }
}

Uint8List sized(int count) => Uint8List(count);

void main() {
  group('WONEPRPC53 the effective ceiling is min(configured, backend)', () {
    test('C53-01: the configured ceiling binds when it is the lower [0918]',
        () {
      const ceiling = TomObjectCeiling(
        configured: tomDefaultObjectCeilingBytes,
        backend: WebworkGitHubStorage.maxBlobBytes,
      );
      expect(ceiling.effective, tomDefaultObjectCeilingBytes);
      expect(ceiling.boundBy, TomCeilingBound.configured);
      expect(ceiling.configuredIsUnreachable, isFalse);
    });

    test('C53-02: the backend ceiling binds when it is the lower [0918]', () {
      const ceiling = TomObjectCeiling(configured: 50000000, backend: 1000);
      expect(ceiling.effective, 1000);
      expect(ceiling.boundBy, TomCeilingBound.backend);
      expect(ceiling.configuredIsUnreachable, isTrue,
          reason: 'raising the setting above what the backend takes is the '
              'case the clamp exists for');
    });

    test(
        'C53-03: a null backend means "no limit of its own", not '
        '"skip the check" [0918]', () {
      const ceiling = TomObjectCeiling(configured: 1000, backend: null);
      expect(ceiling.effective, 1000);
      expect(ceiling.boundBy, TomCeilingBound.configured);
      expect(ceiling.admits(1001), isFalse,
          reason: 'the local filesystem declares null, and it is exactly where '
              'a user is most likely to paste something enormous');
      expect(ceiling.admits(1000), isTrue, reason: 'the bound is inclusive');
    });

    test('C53-04: both absent admits anything [0918]', () {
      const ceiling = TomObjectCeiling();
      expect(ceiling.effective, isNull);
      expect(ceiling.boundBy, TomCeilingBound.none);
      expect(ceiling.admits(1 << 30), isTrue);
    });

    test(
        'C53-05: the refusal names both numbers when the backend clamps a '
        'larger configured ceiling [0918]', () {
      const ceiling = TomObjectCeiling(
        configured: 50000000,
        backend: WebworkGitHubStorage.maxBlobBytes,
      );
      final error = _refusal(
          () => ceiling.enforce(44000000, locator: 'x', what: 'This asset'));

      expect(error.message, contains('41820160 B'),
          reason: 'the number that actually bound');
      expect(error.message, contains('50000000 B'),
          reason: 'and the one the user set, or they never learn why raising '
              'the setting did nothing');
      expect(error.message, contains('cannot take effect'));
      expect(error.byteCount, 44000000);
      expect(error.ceiling.effective, WebworkGitHubStorage.maxBlobBytes);
    });

    test(
        'C53-06: when the configured ceiling binds, the message names it and '
        'invents no second number [0918]', () {
      const ceiling = TomObjectCeiling(
        configured: tomDefaultObjectCeilingBytes,
        backend: WebworkGitHubStorage.maxBlobBytes,
      );
      final error = _refusal(
          () => ceiling.enforce(30000000, locator: 'x', what: 'This asset'));

      expect(error.message, contains('configured ceiling'));
      expect(error.message, contains('25000000 B'));
      expect(error.message, isNot(contains('41820160')),
          reason: 'the backend limit did not decide, so naming it would be '
              'noise a reader has to rule out');
    });
  });

  group('WONEPRPC53 the ceiling is the document\'s own', () {
    test(
        'C53-07: the same bytes are refused for one locator and accepted for '
        'another, in one store [0918]', () {
      final store = WebworkDocumentStore(
        backends: [_TightStorage(1000), const TomLocalFileSystemStorage()],
      );

      expect(
        () => store
            .objectCeilingFor('tight:doc.webwork')
            .enforce(2000, locator: 'tight:doc.webwork', what: 'This asset'),
        throwsA(isA<TomObjectTooLargeException>()),
      );
      expect(
        () => store
            .objectCeilingFor('/var/data/doc.webwork')
            .enforce(2000, locator: '/var/data/doc.webwork', what: 'This asset'),
        returnsNormally,
        reason: 'the local backend declares no ceiling of its own, and 2000 is '
            'under the configured default',
      );
    });

    test(
        'C53-08: moving the document to a tighter backend tightens it [0918]',
        () {
      final store = WebworkDocumentStore(
        backends: [_TightStorage(1000), const TomLocalFileSystemStorage()],
      );

      expect(store.objectCeilingFor('/var/data/doc.webwork').effective,
          tomDefaultObjectCeilingBytes);
      expect(store.objectCeilingFor('tight:doc.webwork').effective, 1000,
          reason: 'resolved per locator, so two documents open side by side '
              'legitimately have different ceilings');
    });

    test(
        'C53-09: the GitHub backend publishes the measured ceiling, and the '
        '25 MB default sits below it [0918]', () async {
      final h = gitHub();
      addTearDown(h.storage.close);
      final store = WebworkDocumentStore(backends: [h.storage]);

      expect(store.objectCeilingFor('github:al-the-bear/docs/a.webwork')
          .effective, tomDefaultObjectCeilingBytes);
      expect(tomDefaultObjectCeilingBytes,
          lessThan(WebworkGitHubStorage.maxBlobBytes),
          reason: 'D21 §3.4.1 says the 25 MB default stands because it sits '
              'below the backend ceiling — a claim that would otherwise go '
              'stale silently if either number were edited');
    });
  });

  group('WONEPRPC53 a save enforces the backend ceiling', () {
    test(
        'C53-10: an oversized write is refused by name, before anything is '
        'uploaded [0918]', () async {
      final h = gitHub();
      addTearDown(h.storage.close);
      h.server.commitFiles('al-the-bear/docs', {'seed.txt': 'x'});
      final blobsBefore = h.server.blobs.length;

      await expectLater(
        h.storage.commit(
          'github:al-the-bear/docs/mydoc.webwork',
          TomChangeset(
            writes: {
              'webwork.yaml': Uint8List.fromList(utf8.encode('version: "1.0"')),
              'assets/huge.png':
                  sized(WebworkGitHubStorage.maxBlobBytes + 1),
            },
            deletes: const {},
          ),
          expectedHead: null,
        ),
        throwsA(isA<TomObjectTooLargeException>()
            .having((e) => e.what, 'what', 'assets/huge.png')),
      );

      expect(h.server.blobs.length, blobsBefore,
          reason: 'the guard runs before the upload loop — on GitHub the '
              'alternative is a 422 arriving after the blobs before it have '
              'already been paid for');
    });

    test(
        'C53-11: the same changeset commits against a backend with no ceiling '
        'of its own [0918]', () async {
      final dir = Directory.systemTemp.createTempSync('woneprpc53_local');
      addTearDown(() => dir.deleteSync(recursive: true));

      final head = await const TomLocalFileSystemStorage().commit(
        '${dir.path}/mydoc.webwork',
        TomChangeset(
          writes: {
            'assets/huge.png': sized(WebworkGitHubStorage.maxBlobBytes + 1),
          },
          deletes: const {},
        ),
        expectedHead: null,
      );

      expect(head, isNotEmpty);
      expect(
          File('${dir.path}/mydoc.webwork/assets/huge.png').lengthSync(),
          WebworkGitHubStorage.maxBlobBytes + 1,
          reason: 'not retro-refused and not truncated — the bytes are there');
    });

    test(
        'C53-12: a save enforces only the backend ceiling, never the '
        'configured one [0918]', () async {
      // A document that arrived with a large asset — from a merge, from
      // another device, from a looser setting — must still be saveable
      // wherever the backend can take it. A save is not authoring.
      final storage = _TightStorage(null);
      final head = await storage.commit(
        'tight:doc.webwork',
        TomChangeset(
          writes: {'assets/big.png': sized(tomDefaultObjectCeilingBytes + 1)},
          deletes: const {},
        ),
      );
      expect(head, 'h1');
    });

    test('C53-13: it is a TomStorageException [0918]', () {
      const ceiling = TomObjectCeiling(backend: 1);
      expect(_refusal(() => ceiling.enforce(2, locator: 'x', what: 'y')),
          isA<TomStorageException>());
    });

    test(
        'C53-14: every production backend guards its own commit [0918]', () {
      // The doc comment on `tomGuardChangeset` claims it is "called at the
      // top of every backend's `commit`", and with two backends that is true
      // by convention. This is the cheapest thing that makes it true by
      // check — a source walk rather than a tenth entry in the package-seam
      // tool, because the rule is confined to one package and that tool earns
      // its weight by every rule in it being a cross-package boundary.
      // `storage.dart` is the one exemption: it *declares* `commit` as the
      // abstract member every backend overrides, and a declaration has no
      // changeset to guard. Named by path rather than dodged by loosening the
      // match, so the exemption is visible.
      // The port and its read-only view live in tom_core_storage, beside the
      // local filesystem backend; the GitHub backend is still this package's.
      // So the walk covers both trees.
      final storageLib = p.join(
        findWebworkRepoRoot().parent.path,
        'tom_ai',
        'core',
        'tom_core_storage',
        'lib',
      );
      final declaration = p.join(storageLib, 'src', 'storage.dart');
      // The second exemption, also by path: the read-only view a D4 §4.4
      // conversion serializes over. Its `commit` refuses outright; the
      // conversion commits through the real backend, which guards.
      final readOnlyView = p.join(storageLib, 'src', 'seeded_storage.dart');
      final guarded = <String>[];
      final unguarded = <String>[];
      for (final file in [
        ...Directory('lib').listSync(recursive: true),
        ...Directory(storageLib).listSync(recursive: true),
      ].whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        if (p.equals(file.path, declaration)) continue;
        if (p.equals(file.path, readOnlyView)) continue;
        final source = file.readAsStringSync();
        if (!source.contains('extends TomStorage')) continue;
        if (!source.contains('Future<String> commit(')) continue;
        (source.contains('tomGuardChangeset(') ? guarded : unguarded)
            .add(file.path);
      }

      expect(unguarded, isEmpty,
          reason: 'a backend that skips the guard reports an oversized object '
              'as whatever its remote happens to say — on GitHub a 422 with an '
              'opaque body, arriving after the blobs ahead of it were paid for');
      expect(guarded.length, greaterThanOrEqualTo(2),
          reason: 'anti-vacuity: the local filesystem and GitHub backends both '
              'implement `commit`, so a walk that found fewer than two matched '
              'nothing and proved nothing');
    });
  });
}

({FakeGitHubServer server, WebworkGitHubStorage storage}) gitHub() {
  final server = FakeGitHubServer();
  server.repo('al-the-bear/docs');
  final storage = WebworkGitHubStorage.withClient(GitHubApiClient(
    token: 'test-token',
    httpClient: server.client,
    baseUrl: FakeGitHubServer.baseUrl,
    minMutativeInterval: Duration.zero,
  ));
  return (server: server, storage: storage);
}

TomObjectTooLargeException _refusal(void Function() action) {
  try {
    action();
  } on TomObjectTooLargeException catch (error) {
    return error;
  }
  fail('expected a TomObjectTooLargeException');
}
