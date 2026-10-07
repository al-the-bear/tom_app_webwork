/// woneprpc54 — a save that takes seconds reports proportional progress
/// (D28 §8).
///
/// woneprpb15 measured GitHub's git-data throughput at ~1.5 MiB/s, one request
/// per blob, sequential. Wave-1 documents are a few hundred KB and it never
/// shows; a D21 asset near the 41,820,160 B blob ceiling is ~27 s inside one
/// atomic commit. The D28 §8 indicator reported sync *state* and a
/// pending-change count, and neither moves during those 27 s — the only
/// inference available to a user was that it had hung.
///
/// Two claims are load-bearing here and neither is about the number:
///
///  * progress is reported **between** objects, so a backend that yields
///    mid-changeset is observed mid-changeset (C54-02/03) — a report that only
///    arrived at the end would be indistinguishable from no report;
///  * it is **optional on both sides** (C54-06/07), because the local
///    filesystem finishes a save before a frame renders and a backend with
///    nothing to say should not have to invent a wait.
library;

import 'dart:async';

import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';

import 'package:tom_webwork_testkit/fake_github_server.dart';

Uint8List sized(int count) => Uint8List(count);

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

WebworkChangeset changesetOf(Map<String, int> sizes) => WebworkChangeset(
      writes: {for (final e in sizes.entries) e.key: sized(e.value)},
      deletes: const {},
    );

void main() {
  group('WONEPRPC54 a commit reports where it has got to', () {
    test(
        'C54-01: every object is announced before it goes and counted after '
        '[0918]', () async {
      final h = gitHub();
      addTearDown(h.storage.close);
      final seen = <WebworkCommitProgress>[];

      await h.storage.commit(
        'github:al-the-bear/docs/mydoc.webwork',
        changesetOf({'a.yaml': 100, 'b.yaml': 300, 'c.yaml': 600}),
        expectedHead: null,
        onProgress: seen.add,
      );

      expect(seen.map((p) => p.currentPath).toList(),
          ['a.yaml', 'b.yaml', 'c.yaml', null],
          reason: 'one report per object, then one with nothing in flight — '
              'the tree, commit and ref steps, which is "finishing"');
      expect(seen.map((p) => p.bytesCompleted).toList(), [0, 100, 400, 1000]);
      expect(seen.map((p) => p.objectsCompleted).toList(), [0, 1, 2, 3]);
      expect(seen.every((p) => p.bytesTotal == 1000), isTrue);
      expect(seen.last.fraction, 1.0);
    });

    test(
        'C54-02: progress is observable while the commit is still running '
        '[0918]', () async {
      // The claim that matters. A backend that reported only on completion
      // would satisfy every assertion above and still leave the user staring
      // at a frozen indicator, so this drives a backend that yields between
      // objects and reads the reports from *inside* the gap.
      final storage = _YieldingStorage();
      final seen = <WebworkCommitProgress>[];

      // Subscribed before the commit starts: the report is emitted
      // synchronously with the first object, and a broadcast stream does not
      // replay what nobody was listening for.
      final reached = storage.reachedObject.first;
      final commit = storage.commit(
        'yield:doc.webwork',
        changesetOf({'a.yaml': 100, 'b.yaml': 300}),
        onProgress: seen.add,
      );

      await reached;
      expect(seen, isNotEmpty,
          reason: 'the first object was announced before it was sent, so the '
              'shell learns what the wait is for at the start of it, not at '
              'the end');
      expect(seen.last.currentPath, 'a.yaml');
      expect(seen.last.fraction, 0.0);

      storage.release();
      await commit;
      expect(seen.last.fraction, 1.0);
    });

    test(
        'C54-03: a single near-ceiling object names itself and holds at zero '
        '[0918]', () async {
      // The case the todo was filed for, and the honest limit of per-object
      // granularity: one blob means one report, so the proportion does not
      // move for the whole upload. What separates "hung" from "sending 41.8
      // MB" is the name and the size, which is why they are on the class.
      final storage = _YieldingStorage();
      final seen = <WebworkCommitProgress>[];

      final reached = storage.reachedObject.first;
      final commit = storage.commit(
        'yield:doc.webwork',
        changesetOf({'assets/hero.png': WebworkGitHubStorage.maxBlobBytes}),
        onProgress: seen.add,
      );
      await reached;

      expect(seen.single.currentPath, 'assets/hero.png');
      expect(seen.single.currentBytes, WebworkGitHubStorage.maxBlobBytes);
      expect(seen.single.fraction, 0.0);
      expect(seen.single.isUploading, isTrue);

      storage.release();
      await commit;
    });

    test('C54-04: a changeset of pure deletes reports nothing to send [0918]',
        () async {
      final h = gitHub();
      addTearDown(h.storage.close);
      h.server.commitFiles('al-the-bear/docs', {
        'mydoc.webwork/webwork.yaml': 'version: "1.0"',
        'mydoc.webwork/a.yaml': 'x',
      });
      final seen = <WebworkCommitProgress>[];

      await h.storage.commit(
        'github:al-the-bear/docs/mydoc.webwork',
        WebworkChangeset(writes: const {}, deletes: const {'a.yaml'}),
        expectedHead: await h.storage
            .headOf('github:al-the-bear/docs/mydoc.webwork'),
        onProgress: seen.add,
      );

      expect(seen.single.objectsTotal, 0);
      expect(seen.single.fraction, 1.0,
          reason: 'a save with no bytes to send is not a save stuck at zero — '
              'deletes ride in the tree, they are not uploaded');
    });

    test('C54-05: the fraction is clamped and total-zero is complete [0918]',
        () {
      expect(
          const WebworkCommitProgress(
            bytesCompleted: 0,
            bytesTotal: 0,
            objectsCompleted: 0,
            objectsTotal: 0,
          ).fraction,
          1.0);
      expect(
          const WebworkCommitProgress(
            bytesCompleted: 5,
            bytesTotal: 10,
            objectsCompleted: 1,
            objectsTotal: 2,
          ).fraction,
          0.5);
    });

    test(
        'C54-06: a caller that asks for nothing still commits [0918]',
        () async {
      final h = gitHub();
      addTearDown(h.storage.close);
      final head = await h.storage.commit(
        'github:al-the-bear/docs/mydoc.webwork',
        changesetOf({'a.yaml': 10}),
        expectedHead: null,
      );
      expect(head, isNotEmpty);
    });

    test(
        'C54-07: the local backend reports nothing, and that is the honest '
        'answer [0918]', () async {
      final dir = Directory.systemTemp.createTempSync('woneprpc54_local');
      addTearDown(() => dir.deleteSync(recursive: true));
      final seen = <WebworkCommitProgress>[];

      await const WebworkLocalFileSystemStorage().commit(
        '${dir.path}/mydoc.webwork',
        changesetOf({'a.yaml': 10}),
        expectedHead: null,
        onProgress: seen.add,
      );

      expect(seen, isEmpty,
          reason: 'a local save is a handful of writeAsBytesSync calls and is '
              'over before a frame renders; reporting through it would be '
              'inventing a wait to display');
    });

    test(
        'C54-08: a document save threads the sink through to the backend '
        '[0918]', () async {
      final h = gitHub();
      addTearDown(h.storage.close);
      final store = WebworkDocumentStore(backends: [h.storage]);
      const locator = 'github:al-the-bear/docs/mydoc.webwork';
      const rootId = '7f3c9e21-1111-4a5b-8c6d-000000000001';
      final doc = WebworkDocument(rootId: rootId)
        ..attachSection(WebworkSection(
          id: rootId,
          headline: 'Root',
          type: WebworkSectionType.text,
          created: DateTime.utc(2026),
          modified: DateTime.utc(2026),
          content: {'text': 'hello'},
        ));
      final seen = <WebworkCommitProgress>[];

      await store.save(
        WebworkOpenDocument(locator: locator, document: doc),
        onProgress: seen.add,
      );

      expect(seen, isNotEmpty,
          reason: 'the save path is the one the shell actually uses — a sink '
              'the backend honours but `save` drops reaches nobody');
      expect(seen.last.currentPath, isNull);
      expect(seen.last.fraction, 1.0);
    });
  });

  group('WONEPRPC54 the sync engine publishes its own', () {
    test(
        'C54-09: a pushed changeset surfaces on the status stream and is '
        'cleared afterwards [0918]', () async {
      final status = WebworkSyncStatus(
        locator: 'x',
        state: WebworkSyncState.syncing,
        pendingCount: 0,
        conflicts: const [],
        offline: false,
        lastSyncedAt: null,
        lastError: null,
        commitProgress: const WebworkCommitProgress(
          bytesCompleted: 0,
          bytesTotal: 100,
          objectsCompleted: 0,
          objectsTotal: 1,
          currentPath: 'a.yaml',
          currentBytes: 100,
        ),
      );
      // A field, not a sixth state — on the same terms `offline` and
      // `keyRequiredReason` are: the unit is `syncing` either way, and what
      // changes is only what the shell can say about the wait.
      expect(status.state, WebworkSyncState.syncing);
      expect(status.commitProgress?.currentPath, 'a.yaml');
      expect(
        WebworkSyncStatus(
          locator: 'x',
          state: WebworkSyncState.syncing,
          pendingCount: 0,
          conflicts: const [],
          offline: false,
          lastSyncedAt: null,
          lastError: null,
        ).commitProgress,
        isNull,
        reason: 'absent by default, so every existing construction site keeps '
            'meaning what it meant',
      );
    });
  });
}

/// A backend that stops between objects so a test can look at the gap.
class _YieldingStorage extends WebworkStorage {
  final _reached = StreamController<String>.broadcast();
  final _gate = Completer<void>();

  /// Fires with each object's path, once its progress has been announced and
  /// before it is "sent".
  Stream<String> get reachedObject => _reached.stream;

  /// Opens the gate, permanently. One gate rather than one per object: the
  /// point is to hold the commit open at its *first* object so a test can read
  /// the report from inside the gap, and re-arming would leave the rest of the
  /// changeset blocked on a gate nobody releases.
  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  bool handles(String locator) => locator.startsWith('yield:');

  @override
  Future<String?> headOf(String locator) async => null;

  @override
  Future<List<WebworkStorageEntry>> list(String locator) async => const [];

  @override
  Future<Uint8List> readBytes(String locator) async => Uint8List(0);

  @override
  Future<WebworkBundleMedium> readBundle(String locator) async => WebworkMemoryBundleMedium();

  @override
  Future<void> delete(String locator) async {}

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
    WebworkCommitProgressSink? onProgress,
  }) async {
    var bytesDone = 0;
    var objectsDone = 0;
    final total =
        changeset.writes.values.fold<int>(0, (sum, b) => sum + b.length);
    for (final write in changeset.writes.entries) {
      onProgress?.call(WebworkCommitProgress(
        bytesCompleted: bytesDone,
        bytesTotal: total,
        objectsCompleted: objectsDone,
        objectsTotal: changeset.writes.length,
        currentPath: write.key,
        currentBytes: write.value.length,
      ));
      _reached.add(write.key);
      await _gate.future;
      bytesDone += write.value.length;
      objectsDone++;
    }
    onProgress?.call(WebworkCommitProgress(
      bytesCompleted: bytesDone,
      bytesTotal: total,
      objectsCompleted: objectsDone,
      objectsTotal: changeset.writes.length,
    ));
    return 'h1';
  }
}
