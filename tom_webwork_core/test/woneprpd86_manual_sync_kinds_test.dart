/// woneprpd86 — "Sync now" during each kind of rate limit, from the fake.
///
/// Decision (b): a manual pass asks a waiting backend only through a
/// **throttle** — a wait this side chose, short, and one an answer retires.
/// Through a **quota** the instant is the backend's own, so asking before it
/// spends a request to be told what the line already says; through a
/// **block** asking is what renews the block. The timer asks through no wait
/// at all (B36-10). The per-document button runs through the same pass, so
/// it cannot be the one path that asks a blocked backend for its head.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_testkit/tom_webwork_testkit.dart';
import 'package:tom_github_api/tom_github_api.dart';

const idRoot = 'd8600000-0000-4000-8000-000000000001';
const idIntro = 'd8600000-0000-4000-8000-000000000002';

final t0 = DateTime.utc(2026, 9, 30, 9);
DateTime now = t0;
DateTime clock() => now;

String locatorFor(int n) => 'github:al-the-bear/docs/doc$n.webwork';

WebworkDocument seedDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: const [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: const {'text': 'original'},
  ));
  return doc;
}

class Workspace {
  final FakeGitHubServer server;
  final WebworkGitHubStorage storage;
  final WebworkSyncScheduler scheduler;
  final List<WebworkSyncEngine> engines;

  Workspace._(this.server, this.storage, this.scheduler, this.engines);

  static Future<Workspace> of(int documents, {WebworkCommitJournal? journal}) async {
    final server = FakeGitHubServer();
    server.repo('al-the-bear/docs');
    final storage = WebworkGitHubStorage.withClient(
      GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy.none,
        minMutativeInterval: Duration.zero,
      ),
      clock: clock,
    )..jitterSource = () => 0;
    final store = WebworkDocumentStore(
      backends: [storage],
      codecs: const [WebworkBundleDocumentCodec()],
    );
    final scheduler = WebworkSyncScheduler(clock: clock);
    final engines = <WebworkSyncEngine>[];
    for (var n = 1; n <= documents; n++) {
      final open =
          WebworkOpenDocument(locator: locatorFor(n), document: seedDoc());
      await store.save(open, now: t0);
      final engine = WebworkSyncEngine(
        unit: WebworkDocumentSyncUnit(store: store, open: open),
        journal: (n == 1 ? journal : null) ?? WebworkMemoryCommitJournal(),
        clock: clock,
      );
      engines.add(engine);
      scheduler.add(engine);
    }
    server.requestLog.clear();
    return Workspace._(server, storage, scheduler, engines);
  }

  int get spent => server.requestLog.length;

  Future<void> dispose() async {
    await scheduler.dispose();
  }
}

/// Puts the workspace inside a wait of [kind] with one refused tick, and
/// returns the requests spent so far.
Future<int> waitOf(Workspace ws, WebworkRateLimitKind kind) async {
  ws.server.canned.add(switch (kind) {
    WebworkRateLimitKind.quota => rateLimited(now.add(const Duration(hours: 1))),
    WebworkRateLimitKind.throttle => secondaryRateLimited(),
    WebworkRateLimitKind.blocked => secondaryRateLimited(blocked: true),
  });
  await ws.scheduler.tick();
  expect(ws.scheduler.deferredUntil, isNotNull, reason: 'the premise');
  expect(ws.scheduler.deferralFor(locatorFor(1))!.kind, kind);
  return ws.spent;
}

void main() {
  setUp(() => now = t0);

  test('D86-01: through a quota, Sync now spends nothing and the wait stands '
      '[0930]', () async {
    final ws = await Workspace.of(2);
    addTearDown(ws.dispose);
    final spent = await waitOf(ws, WebworkRateLimitKind.quota);
    expect(ws.scheduler.manualSyncAsks(locatorFor(1)), isFalse);
    expect(ws.scheduler.manualSyncAsksAny, isFalse);

    // A refusal queued for the next request: still there afterwards means
    // no request was made (the fake serves a canned answer before logging).
    ws.server.canned.add(rateLimited(now.add(const Duration(hours: 1))));
    await ws.scheduler.syncAll();
    await ws.scheduler.syncOne(locatorFor(1));

    expect(ws.spent, spent, reason: 'the instant is the remote\'s own');
    expect(ws.server.canned, hasLength(1), reason: 'nothing asked');
    expect(ws.scheduler.deferredUntil, isNotNull);
  });

  test('D86-02: through a throttle, Sync now asks once, and an answer '
      'retires the wait [0930]', () async {
    final ws = await Workspace.of(2);
    addTearDown(ws.dispose);
    final spent = await waitOf(ws, WebworkRateLimitKind.throttle);
    expect(ws.scheduler.manualSyncAsks(locatorFor(1)), isTrue);

    await ws.scheduler.syncAll();

    expect(ws.spent, greaterThan(spent), reason: 'the user asked');
    expect(ws.scheduler.deferredUntil, isNull,
        reason: 'the remote answered, so the wait is over');
    expect(ws.engines.first.status.isRateLimited, isFalse);
  });

  test('D86-03: through a block, Sync now spends nothing — asking is what '
      'renews the block [0930]', () async {
    final ws = await Workspace.of(2);
    addTearDown(ws.dispose);
    final spent = await waitOf(ws, WebworkRateLimitKind.blocked);
    expect(ws.scheduler.manualSyncAsks(locatorFor(1)), isFalse);

    ws.server.canned.add(secondaryRateLimited(blocked: true));
    await ws.scheduler.syncAll();
    await ws.scheduler.syncOne(locatorFor(2));

    expect(ws.spent, spent);
    expect(ws.server.canned, hasLength(1), reason: 'nothing asked');
    expect(ws.scheduler.deferredUntil, isNotNull);
  });

  test('D86-04: the timer still asks through no wait, the throttle included '
      '[0930]', () async {
    final ws = await Workspace.of(1);
    addTearDown(ws.dispose);
    final spent = await waitOf(ws, WebworkRateLimitKind.throttle);
    await ws.scheduler.tick();
    expect(ws.spent, spent, reason: 'B36-10, unchanged');
  });

  test('D86-05: a refused throttle re-asks on the next press and costs one '
      'request [0930]', () async {
    final ws = await Workspace.of(2);
    addTearDown(ws.dispose);
    final spent = await waitOf(ws, WebworkRateLimitKind.throttle);
    ws.server.canned.add(secondaryRateLimited());

    await ws.scheduler.syncAll();

    expect(ws.server.canned, isEmpty, reason: 'one head read, refused');
    expect(ws.spent, spent, reason: 'no cycles followed the refusal');
    expect(ws.scheduler.deferredUntil, isNotNull);
  });

  test('D86-08: a commit journaled by an earlier process is delivered on '
      'the first tick, and costs a clean document no cycle otherwise [0930]',
      () async {
    // Found by W12-48b once the per-document button ran through the batched
    // pass: `needsCycle` counted journaled commits only after a cycle had
    // measured them, so a clean document whose only work was a commit
    // journaled by an earlier process never cycled on the timer, and the
    // commit was never delivered — the drop D3 §4 forbids. The scheduler now
    // primes the count from the local journal before asking.
    final journal = WebworkMemoryCommitJournal();
    final ws = await Workspace.of(1, journal: journal);
    addTearDown(ws.dispose);
    final open = ws.engines.first.unit as WebworkDocumentSyncUnit;
    await journal.append(
      locator: locatorFor(1),
      changeset: WebworkChangeset.singleFile(
        Uint8List.fromList('from an earlier session'.codeUnits),
      ),
      baseHead: open.head,
      version: 1,
    );
    expect(ws.engines.first.needsCycle(null), isFalse,
        reason: 'unread, the journal is not yet counted');

    await ws.scheduler.tick();

    expect(await journal.pending(), isEmpty, reason: 'delivered by the loop');
  });
}
