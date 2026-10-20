/// wonecodeprpd15 — the snapshot cache says when it evicts, and says louder
/// when it thrashes.
///
/// `maxCachedTreeEntries` was chosen by argument: its floor is what eviction
/// costs and its ceiling is memory, and neither was measured because the
/// deciding quantity is how big the user's repositories are. A budget that is
/// too small does not fail — it re-reads, tick after tick, and nothing said
/// so. These tests pin what is now reported, so whoever next touches the
/// budget has a log to read rather than the same reasoning again.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_github_api/testing.dart';

void main() {
  group('wonecodeprpd15 snapshot-cache diagnostics', () {
    late FakeGitHubServer server;
    late TomInMemoryDiagnostics log;
    late TomGitHubStorage storage;
    late DateTime now;

    void repoOf(String slug, int files) {
      server.repo(slug);
      server.commitFiles(slug, {
        for (var i = 0; i < files; i++) 'f$i.txt': 'x',
      });
    }

    List<TomDiagnosticEvent> named(String operation) =>
        log.events.where((e) => e.operation == operation).toList();

    setUp(() {
      server = FakeGitHubServer();
      log = TomInMemoryDiagnostics();
      now = DateTime.utc(2026, 9, 29, 12);
      storage = TomGitHubStorage.withClient(
        GitHubApiClient(
          token: 'test-token',
          httpClient: server.client,
          baseUrl: FakeGitHubServer.baseUrl,
          minMutativeInterval: Duration.zero,
        ),
        clock: () => now,
        diagnostics: log,
      )..maxCachedTreeEntries = 25;
      for (final slug in ['o/a', 'o/b', 'o/c']) {
        repoOf(slug, 10);
      }
    });

    tearDown(() => storage.close());

    test('WONECODEPRPD15-1: an eviction is logged at debug, with the branch, '
        'its size, what is held and the budget', () async {
      await storage.headOf('github:o/a/f0.txt');
      await storage.headOf('github:o/b/f0.txt');
      expect(log.events, isEmpty, reason: 'nothing evicted yet');

      await storage.headOf('github:o/c/f0.txt');

      final evicted = named('github.snapshot.evicted').single;
      expect(evicted.level, TomDiagnosticLevel.debug);
      expect(evicted.fields, {
        'branch': 'o/a@main',
        'entries': 10,
        'heldEntries': 20,
        'heldSnapshots': 2,
        'budget': 25,
      });
      expect(named('github.snapshot.thrash'), isEmpty);
    });

    test('WONECODEPRPD15-2: a branch evicted and read again inside the '
        'thrash window is a warning, and says how long it was gone', () async {
      await storage.headOf('github:o/a/f0.txt');
      await storage.headOf('github:o/b/f0.txt');
      await storage.headOf('github:o/c/f0.txt'); // evicts a

      now = now.add(const Duration(seconds: 40));
      await storage.headOf('github:o/a/f0.txt'); // wanted again; evicts b

      final thrash = named('github.snapshot.thrash').single;
      expect(thrash.level, TomDiagnosticLevel.warn);
      expect(thrash.fields, {
        'branch': 'o/a@main',
        'entries': 10,
        'goneForMs': 40000,
        'heldEntries': 20,
        'heldSnapshots': 2,
        'budget': 25,
      });
      expect(named('github.snapshot.evicted').map((e) => e.fields['branch']),
          ['o/a@main', 'o/b@main']);
    });

    test('WONECODEPRPD15-3: read again after the window, it is housekeeping '
        'and not thrash', () async {
      await storage.headOf('github:o/a/f0.txt');
      await storage.headOf('github:o/b/f0.txt');
      await storage.headOf('github:o/c/f0.txt');

      now = now.add(storage.thrashWindow);
      await storage.headOf('github:o/a/f0.txt');

      expect(named('github.snapshot.thrash'), isEmpty);
      expect(named('github.snapshot.evicted'), hasLength(2));
    });

    test('WONECODEPRPD15-4: the window defaults to the default poll interval, '
        'since thrash is a branch the next tick pays for', () {
      expect(storage.thrashWindow, TomSyncEngine.defaultPollInterval);
    });

    test('WONECODEPRPD15-5: a save dropping and replacing its own snapshot is '
        'not an eviction', () async {
      storage.maxCachedTreeEntries = 100000;
      final store = WebworkDocumentStore(
        backends: [storage],
        codecs: const [WebworkBundleDocumentCodec()],
      );
      final doc = WebworkDocument(rootId: 'd15c0de0-0000-4a5b-8c6d-000000000001')
        ..createSection(
          id: 'd15c0de0-0000-4a5b-8c6d-000000000001',
          headline: 'Handbook',
          type: WebworkSectionType.container,
        );
      await store.create('github:o/a/one.webwork', doc, now: now);
      await storage.headOf('github:o/a/one.webwork');

      expect(log.events, isEmpty);
    });

    test('WONECODEPRPD15-6: a tree larger than the whole budget is kept and '
        'reports nothing, because nothing was dropped', () async {
      storage.maxCachedTreeEntries = 5;
      repoOf('o/monorepo', 40);

      await storage.headOf('github:o/monorepo/f0.txt');

      expect(log.events, isEmpty);
    });

    test('WONECODEPRPD15-7: what the cache remembers about evictions is '
        'bounded by the window', () async {
      await storage.headOf('github:o/a/f0.txt');
      await storage.headOf('github:o/b/f0.txt');
      await storage.headOf('github:o/c/f0.txt'); // evicts a
      expect(storage.cacheSizes.evictionsRemembered, 1);

      now = now.add(storage.thrashWindow);
      await storage.headOf('github:o/b/f0.txt'); // renews b
      repoOf('o/d', 10);
      await storage.headOf('github:o/d/f0.txt'); // evicts c, sweeps a

      expect(storage.cacheSizes.evictionsRemembered, 1,
          reason: 'a was evicted a whole window ago and nobody came back for '
              'it, so it is forgotten rather than kept for the session');
    });

    test('WONECODEPRPD15-8: with no sink bound, eviction behaves exactly as '
        'it did', () async {
      final silent = TomGitHubStorage.withClient(GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        minMutativeInterval: Duration.zero,
      ))
        ..maxCachedTreeEntries = 25;
      addTearDown(silent.close);

      for (final slug in ['o/a', 'o/b', 'o/c']) {
        await silent.headOf('github:$slug/f0.txt');
      }
      expect(silent.cacheSizes.snapshots, 2);
      expect(silent.cacheSizes.treeEntries, 20);
    });
  });
}
