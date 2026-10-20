/// WONEPRPD51 — a read answered by a lagging replica says so.
///
/// `WebworkGitHubStorage` decides on nearly every read whether to believe the
/// ref or to out-rank it with its own landed write. The decision used to be
/// silent in both directions, so a document read back stale could not be told
/// from a peer having reverted it. These cases pin the two events, their
/// fields, and the reads that must produce neither.
library;

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_github_api/testing.dart';
import 'woneprp5_github_storage_test.dart' as p5;

const one = 'github:al-the-bear/docs/first.webwork';
const two = 'github:al-the-bear/docs/second.webwork';
const branch = 'al-the-bear/docs@main';
const branchRef = 'heads/main';
final t0 = DateTime.utc(2026, 9, 29, 9);

const refused = 'github.ref.behind-refused';
const believed = 'github.ref.behind-believed';

typedef Rig = ({
  FakeGitHubServer server,
  WebworkGitHubStorage storage,
  WebworkDocumentStore store,
  TomInMemoryDiagnostics log,
});

Rig harness(DateTime Function() clock, {bool bind = true}) {
  final server = FakeGitHubServer();
  server.repo('al-the-bear/docs');
  final log = TomInMemoryDiagnostics();
  final api = GitHubApiClient(
    token: 't',
    httpClient: server.client,
    baseUrl: FakeGitHubServer.baseUrl,
    minMutativeInterval: Duration.zero,
  );
  final storage = bind
      ? WebworkGitHubStorage.withClient(api, clock: clock, diagnostics: log)
      : WebworkGitHubStorage.withClient(api, clock: clock);
  addTearDown(storage.close);
  final store = WebworkDocumentStore(
    backends: [storage],
    codecs: const [WebworkBundleDocumentCodec()],
  );
  return (server: server, storage: storage, store: store, log: log);
}

void replicaServes(FakeGitHubServer server, String? sha, {int reads = 1}) {
  final repo = server.repo('al-the-bear/docs');
  repo.supersededRefs[branchRef] = sha;
  repo.staleRefBudget[branchRef] = reads;
}

String headOf(FakeGitHubServer server) =>
    server.repo('al-the-bear/docs').refs[branchRef]!;

List<TomDiagnosticEvent> named(Rig h, String operation) =>
    h.log.events.where((e) => e.operation == operation).toList();

void main() {
  test(
      'WONEPRPD51-1: a quiet read says nothing — no write, no lag, neither '
      'event [0929]', () async {
    var now = t0;
    final h = harness(() => now);
    await h.store.create(one, p5.sampleDoc(), now: t0);
    await h.store.create(two, p5.sampleDoc(), now: t0);

    // Inside the window, with the replica level.
    await h.storage.headsOf([one, two]);
    // Past the window, still level.
    now = now.add(h.storage.refReplicaWindow);
    final heads = await h.storage.headsOf([one, two]);

    expect(heads.values, everyElement(isNotNull));
    expect(named(h, refused), isEmpty);
    expect(named(h, believed), isEmpty,
        reason: 'the answer named the head this client wrote; nothing was '
            'behind');
  });

  test(
      'WONEPRPD51-2: inside the window a refused answer is reported at info, '
      'with the commits and the age and nothing else [0929]', () async {
    var now = t0;
    final h = harness(() => now);
    await h.store.create(one, p5.sampleDoc(), now: t0);
    final c1 = headOf(h.server);
    await h.store.create(two, p5.sampleDoc(), now: t0);
    final c2 = headOf(h.server);

    now = now.add(const Duration(seconds: 3));
    replicaServes(h.server, c1);
    final heads = await h.storage.headsOf([one, two]);

    expect(heads.values, everyElement(isNotNull));
    final event = named(h, refused).single;
    expect(event.level, TomDiagnosticLevel.info,
        reason: 'the guard working is not a fault');
    expect(event.fields, {
      'branch': branch,
      'ref': c1,
      'head': c2,
      'ageMs': 3000,
      'windowMs': h.storage.refReplicaWindow.inMilliseconds,
    });
    expect(named(h, believed), isEmpty);
  });

  test(
      'WONEPRPD51-3: a burst deeper than the window is reported at warn — the '
      'answer is believed, and it says which commit it was behind [0929]',
      () async {
    var now = t0;
    final h = harness(() => now);
    await h.store.create(one, p5.sampleDoc(), now: t0);
    final c1 = headOf(h.server);
    await h.store.create(two, p5.sampleDoc(), now: t0);
    final c2 = headOf(h.server);

    now = now.add(h.storage.refReplicaWindow);
    replicaServes(h.server, c1);
    final heads = await h.storage.headsOf([one, two]);

    expect(heads[two], isNull,
        reason: 'past the window the replica is believed (WONEPRPC134-3)');
    final event = named(h, believed).single;
    expect(event.level, TomDiagnosticLevel.warn);
    expect(event.fields, {
      'branch': branch,
      'ref': c1,
      'head': c2,
      'ageMs': h.storage.refReplicaWindow.inMilliseconds,
      'windowMs': h.storage.refReplicaWindow.inMilliseconds,
    });
    expect(named(h, refused), isEmpty);
  });

  test(
      'WONEPRPD51-4: one write, one report — the next read of the same stale '
      'answer is silent [0929]', () async {
    var now = t0;
    final h = harness(() => now);
    await h.store.create(one, p5.sampleDoc(), now: t0);
    final c1 = headOf(h.server);
    await h.store.create(two, p5.sampleDoc(), now: t0);

    now = now.add(h.storage.refReplicaWindow);
    replicaServes(h.server, c1, reads: 2);
    await h.storage.headsOf([one, two]);
    await h.storage.headsOf([one, two]);

    expect(named(h, believed), hasLength(1));
    expect(h.storage.cacheSizes.authorities, 0);
  });

  test(
      'WONEPRPD51-5: a branch that did not exist is reported as absent, not as '
      'a null [0929]', () async {
    var now = t0;
    final h = harness(() => now);
    await h.store.create(one, p5.sampleDoc(), now: t0);

    now = now.add(h.storage.refReplicaWindow);
    replicaServes(h.server, null);
    await h.storage.headsOf([one]);

    expect(named(h, believed).single.fields['ref'], 'absent');
  });

  test(
      'WONEPRPD51-6: after the watch has passed the record is gone and a stale '
      'answer is believed without a report [0929]', () async {
    var now = t0;
    final h = harness(() => now);
    await h.store.create(one, p5.sampleDoc(), now: t0);
    final c1 = headOf(h.server);
    await h.store.create(two, p5.sampleDoc(), now: t0);

    now = now.add(h.storage.refReplicaWindow + h.storage.refLagWatch);
    // Any write sweeps; this one is to another repository.
    h.server.repo('al-the-bear/other');
    await h.store.create(
        'github:al-the-bear/other/x.webwork', p5.sampleDoc(),
        now: t0);
    expect(h.storage.cacheSizes.authorities, 1,
        reason: 'the watched record went when the live one arrived');

    replicaServes(h.server, c1);
    await h.storage.headsOf([one, two]);
    expect(named(h, believed), isEmpty);
  });

  test(
      'WONEPRPD51-7: a write made past the window starts a new chain — the '
      'branch as it was before the earlier write is not refused [0929]',
      () async {
    var now = t0;
    final h = harness(() => now);
    await h.store.create(one, p5.sampleDoc(), now: t0);
    final c1 = headOf(h.server);

    // Past the window, inside the watch: a second write from our own head.
    // The save reads the ref before it writes, and that read retires the
    // watched record, so the new record begins with this write alone.
    now = now.add(h.storage.refReplicaWindow);
    await h.store.create(two, p5.sampleDoc(), now: t0);
    final c2 = headOf(h.server);

    // A replica on the branch as it was before the FIRST write: "no branch".
    // The first write is past its window, so that answer is not refused.
    replicaServes(h.server, null);
    final heads = await h.storage.headsOf([one, two]);

    expect(heads.values, everyElement(isNull));
    expect(named(h, refused), isEmpty);
    expect(c1, isNot(c2));
  });

  test(
      'WONEPRPD51-8: a storage given no sink decides exactly as one that was '
      '[0929]', () async {
    Future<List<Map<String, String?>>> run({required bool bind}) async {
      var now = t0;
      final h = harness(() => now, bind: bind);
      await h.store.create(one, p5.sampleDoc(), now: t0);
      final c1 = headOf(h.server);
      await h.store.create(two, p5.sampleDoc(), now: t0);

      replicaServes(h.server, c1);
      final inside = await h.storage.headsOf([one, two]);
      now = now.add(h.storage.refReplicaWindow);
      replicaServes(h.server, c1);
      final past = await h.storage.headsOf([one, two]);
      if (!bind) expect(h.log.events, isEmpty);
      String? shape(String? head) => head == null ? null : 'present';
      return [
        inside.map((k, v) => MapEntry(k, shape(v))),
        past.map((k, v) => MapEntry(k, shape(v))),
      ];
    }

    expect(await run(bind: false), await run(bind: true));
  });
}
