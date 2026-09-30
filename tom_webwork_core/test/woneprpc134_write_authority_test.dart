/// WONEPRPC134 — what the write authority actually guarantees.
///
/// WONEPRP5-L6 was once observed failing as `[<sha>, null]`: `headsOf`,
/// immediately after two creates on one branch, answered with the tree as it
/// was after the FIRST create. The guard was documented as refusing that exact
/// answer. These cases reproduce every mechanism by which a lagging replica
/// could still produce it, deterministically, against the fake's replica
/// model and the backend's injected clock.
library;

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_webwork_testkit/fake_github_server.dart';
import 'woneprp5_github_storage_test.dart' as p5;

const one = 'github:al-the-bear/docs/first.webwork';
const two = 'github:al-the-bear/docs/second.webwork';

/// Written first, so the branch has a commit (C0) before `one` and `two` —
/// the state of the per-run scratch branch WONEPRP5-L6 writes onto.
const zero = 'github:al-the-bear/docs/zero.webwork';
const branchRef = 'heads/main';
final t0 = DateTime.utc(2026, 9, 28, 9);

/// Serves the ref read [reads] times from [sha], as a replica that has not
/// caught up — any commit, not only the one the latest write replaced.
void replicaServes(FakeGitHubServer server, String? sha, {int reads = 1}) {
  final repo = server.repo('al-the-bear/docs');
  repo.supersededRefs[branchRef] = sha;
  repo.staleRefBudget[branchRef] = reads;
}

String headOf(FakeGitHubServer server) =>
    server.repo('al-the-bear/docs').refs[branchRef]!;

void main() {
  test(
      'WONEPRPC134-1: after two quick writes, a replica TWO commits behind is '
      'refused like one a single commit behind [0928]', () async {
    final h = p5.harness();
    await h.store.create(zero, p5.sampleDoc(), now: t0);
    final c0 = headOf(h.server);
    await h.store.create(one, p5.sampleDoc(), now: t0);
    await h.store.create(two, p5.sampleDoc(), now: t0);

    replicaServes(h.server, c0);
    final heads = await h.storage.headsOf([one, two]);

    expect(heads.values, everyElement(isNotNull),
        reason: 'C0 is history this client wrote past — twice. A guard that '
            'remembers only the last superseded commit believes it, and '
            'reports both documents missing');
  });

  test(
      'WONEPRPC134-2: inside the window, the exact observed shape cannot occur '
      '— a replica serving the first write\'s commit is refused [0928]',
      () async {
    final h = p5.harness();
    await h.store.create(one, p5.sampleDoc(), now: t0);
    final c1 = headOf(h.server);
    await h.store.create(two, p5.sampleDoc(), now: t0);

    replicaServes(h.server, c1);
    final heads = await h.storage.headsOf([one, two]);

    expect(heads.values, everyElement(isNotNull));
  });

  test(
      'WONEPRPC134-3: past the window the shape IS reproduced — the observed '
      'failure is a replica lagging longer than refReplicaWindow [0928]',
      () async {
    var now = t0;
    final h = p5.harness(clock: () => now);
    await h.store.create(one, p5.sampleDoc(), now: t0);
    final c1 = headOf(h.server);
    await h.store.create(two, p5.sampleDoc(), now: t0);

    now = now.add(h.storage.refReplicaWindow);
    replicaServes(h.server, c1);
    final heads = await h.storage.headsOf([one, two]);

    expect(heads[one], isNotNull);
    expect(heads[two], isNull,
        reason: 'this pins the documented trade-off, not a defect: the window '
            'is what lets a genuine force-push rewind be believed, so a '
            'replica still behind after it is believed too. This is the only '
            'path by which `[<sha>, null]` is reachable once the guard '
            'refuses every commit this client wrote past');
  });

  test(
      'WONEPRPC134-4: a read that finishes after a commit cannot put its older '
      'snapshot back in front of the write [0928]', () async {
    // The interleaving on ONE backend: a read of the branch starts while it is
    // at C1, a commit lands C2 and installs the tree it wrote, and only then
    // does the read finish — installing C1, with C1's ETag, over C2. A replica
    // still on C1 then answers the next conditional read 304, and a 304 used
    // to return the cache before the write authority was consulted at all.
    final server = FakeGitHubServer();
    server.repo('al-the-bear/docs');
    var holdNextTreeRead = false;
    final readAtGate = Completer<void>();
    late final _HookClient client;
    client = _HookClient(server.client, (request) async {
      if (holdNextTreeRead &&
          request.method == 'GET' &&
          request.url.path.contains('/git/trees/')) {
        holdNextTreeRead = false;
        readAtGate.complete();
        await client.hold();
      }
    });
    final storage = WebworkGitHubStorage.withClient(GitHubApiClient(
      token: 't',
      httpClient: client,
      baseUrl: FakeGitHubServer.baseUrl,
      retryPolicy: GitHubRetryPolicy.none,
      minMutativeInterval: Duration.zero,
    ));
    addTearDown(storage.close);
    final store = WebworkDocumentStore(
      backends: [storage],
      codecs: const [WebworkBundleDocumentCodec()],
    );
    await store.create(one, p5.sampleDoc(), now: t0);
    // Somebody else commits, so the branch is at a commit this backend has no
    // listing for. Without it the read below would find the ref naming the
    // commit its own save landed and reuse that listing, fetching no tree —
    // and the tree fetch is where this test holds the read.
    server.commitFiles('al-the-bear/docs', {'README.md': 'elsewhere'});
    final c1 = headOf(server);

    // A full read of the branch (the ref and then the tree), held at its tree
    // fetch while at C1.
    holdNextTreeRead = true;
    final slowRead = storage.headsOf([one]);
    await readAtGate.future;
    // The commit runs to completion while the read is held.
    final created = await store.create(two, p5.sampleDoc(), now: t0);
    // Release the read: it installs the C1 snapshot it had begun.
    client.releaseAll();
    await slowRead;

    replicaServes(server, c1);
    final heads = await storage.headsOf([one, two]);
    expect(heads[two], created.head,
        reason: 'a 304 says the replica has not moved — not that the branch '
            'has not; this client wrote C2 and must not serve C1');
  });
}

/// Runs [before] ahead of every request, then delegates; [releaseAll] frees
/// anything [before] is holding.
class _HookClient extends http.BaseClient {
  final http.Client inner;
  final Future<void> Function(http.BaseRequest request) before;
  final List<Completer<void>> _held = [];
  _HookClient(this.inner, this.before);

  /// Holds the calling request until [releaseAll].
  Future<void> hold() {
    final c = Completer<void>();
    _held.add(c);
    return c.future;
  }

  void releaseAll() {
    for (final c in _held) {
      if (!c.isCompleted) c.complete();
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await before(request);
    return inner.send(request);
  }
}
