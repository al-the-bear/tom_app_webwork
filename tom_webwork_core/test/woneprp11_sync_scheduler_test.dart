/// woneprp11 — the parts of the loop that only appear once there is **more
/// than one document** and the remote is allowed to say no.
///
/// `woneprp11_github_sync_live_test.dart` proves the loop against a real
/// repository. This file proves the two behaviours that a live test cannot
/// show without deliberately exhausting a quota: that a tick costs **one**
/// request rather than one per document, and that a throttled remote produces
/// a *wait*, not a reported outage.
///
/// The distinction the whole file turns on: **offline and rate-limited are not
/// the same failure.** An offline document has unreachable storage and work
/// that must be journaled. A rate-limited document has perfectly reachable
/// storage that is refusing us until a stated time — nothing is at risk, and
/// polling harder is what keeps it refusing.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_core_storage/testing.dart';
import 'support/section_fixtures.dart';

const idRoot = '9c2e5a10-0000-4a5b-8c6d-000000000001';
const idIntro = '9c2e5a10-0000-4a5b-8c6d-000000000002';

final t0 = DateTime.utc(2026, 7, 28, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

String locatorFor(int n) => 'mem:/library/doc$n.webwork';

WebworkDocument seedDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
    ),
  );
  doc.attachSection(
    WebworkSection(
      id: idIntro,
      headline: 'Introduction',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'text': 'original'},
    ),
  );
  return doc;
}

/// A workspace: one remote, one backend, N documents, one scheduler.
///
/// [now] is the scheduler's clock and the test advances it by hand, because
/// the behaviour under test *is* "wait until a stated time" — a real clock
/// would make that either a sleep or an untested branch.
class Workspace {
  final TomMemoryRemote remote;
  final TomMemoryStorage storage;
  final WebworkDocumentStore store;
  final TomSyncScheduler scheduler;
  final List<TomSyncEngine> engines;

  /// The open handles, held here because the engine no longer exposes one: a
  /// D28 §9 unit is a document *or* a collaboration sidecar, and only the
  /// document flavour has an open document behind it.
  final List<WebworkOpenDocument> opens;

  static DateTime now = t0;

  Workspace._(
    this.remote,
    this.storage,
    this.store,
    this.scheduler,
    this.engines,
    this.opens,
  );

  static Future<Workspace> of(int documents) async {
    now = t0;
    final remote = TomMemoryRemote();
    final storage = TomMemoryStorage(remote);
    final store = WebworkDocumentStore(backends: [storage]);
    final scheduler = TomSyncScheduler(clock: () => now);
    final engines = <TomSyncEngine>[];
    final opens = <WebworkOpenDocument>[];
    for (var n = 1; n <= documents; n++) {
      final open = WebworkOpenDocument(
        locator: locatorFor(n),
        document: seedDoc(),
      );
      await store.save(open, now: t0);
      final engine = TomSyncEngine(
        unit: WebworkDocumentSyncUnit(store: store, open: open),
        journal: TomMemoryCommitJournal(),
      );
      opens.add(open);
      engines.add(engine);
      scheduler.add(engine);
    }
    // Only the ticks under test should count.
    storage.headOfCalls = 0;
    storage.headsOfCalls = 0;
    return Workspace._(remote, storage, store, scheduler, engines, opens);
  }

  TomSyncEngine engine(int n) => engines[n - 1];

  WebworkOpenDocument open(int n) => opens[n - 1];

  void edit(int n, String body, {required DateTime when}) {
    final doc = open(n).document;
    doc.updateContent(idIntro, {
      ...doc.sections[idIntro]!.content,
      'text': body,
    });
    restateSection(doc, idIntro, modified: when);
  }

  Future<void> dispose() async {
    await scheduler.dispose();
    for (final engine in engines) {
      await engine.dispose();
    }
    store.close();
  }
}

/// Edits a document behind the scheduler's back — a second device saving.
Future<void> otherDeviceEdits(
  TomMemoryRemote remote,
  String locator,
  String body, {
  required DateTime when,
}) async {
  final storage = TomMemoryStorage(remote);
  final store = WebworkDocumentStore(backends: [storage]);
  final open = await store.open(locator);
  final doc = open.document;
  doc.updateContent(idIntro, {...doc.sections[idIntro]!.content, 'text': body});
  restateSection(doc, idIntro, modified: when);
  await store.save(open, now: when);
  store.close();
}

void main() {
  group('A: batched head checks', () {
    test('WONEPRP11-1: an idle workspace of five documents costs one request '
        'per tick, not five [0728]', () async {
      final ws = await Workspace.of(5);
      addTearDown(ws.dispose);

      await ws.scheduler.tick();

      expect(
        ws.storage.headsOfCalls,
        1,
        reason: 'one batched read answers the whole workspace',
      );
      expect(
        ws.storage.headOfCalls,
        0,
        reason: 'no engine may fall back to its own head read',
      );
    });

    test('WONEPRP11-2: an unchanged document is not cycled at all — nothing to '
        'pull, nothing to push [0728]', () async {
      final ws = await Workspace.of(3);
      addTearDown(ws.dispose);
      final commitsBefore = ws.remote.commits.length;

      await ws.scheduler.tick();

      expect(
        ws.remote.commits.length,
        commitsBefore,
        reason: 'a clean, unmoved document writes nothing',
      );
      for (final engine in ws.engines) {
        expect(engine.state, TomSyncState.clean);
      }
    });

    test('WONEPRP11-3: only the document that actually moved is cycled, and it '
        'reuses the batched head [0728]', () async {
      final ws = await Workspace.of(3);
      addTearDown(ws.dispose);
      await otherDeviceEdits(
        ws.remote,
        locatorFor(2),
        'from elsewhere',
        when: at(5),
      );

      await ws.scheduler.tick();

      expect(ws.storage.headsOfCalls, 1);
      expect(
        ws.storage.headOfCalls,
        0,
        reason: 'the cycle used the head the scheduler handed it',
      );
      expect(
        ws.open(2).document.sections[idIntro]!.content['text'],
        'from elsewhere',
      );
      expect(
        ws.open(1).document.sections[idIntro]!.content['text'],
        'original',
      );
    });

    test('WONEPRP11-4: a locally edited document is cycled even though its '
        'remote head has not moved [0728]', () async {
      final ws = await Workspace.of(2);
      addTearDown(ws.dispose);
      ws.edit(1, 'local edit', when: at(2));

      await ws.scheduler.tick();

      expect(ws.engine(1).state, TomSyncState.clean);
      expect(ws.engine(1).status.pendingCount, 0);
      final reopened = await ws.store.open(locatorFor(1));
      expect(
        reopened.document.sections[idIntro]!.content['text'],
        'local edit',
      );
    });

    test('WONEPRP11-5: needsCycle answers exactly the three reasons a cycle '
        'exists [0728]', () async {
      final ws = await Workspace.of(1);
      addTearDown(ws.dispose);
      final engine = ws.engine(1);

      expect(
        engine.needsCycle(engine.unit.head),
        isFalse,
        reason: 'agreed heads, no local work',
      );
      expect(
        engine.needsCycle('h-somewhere-else'),
        isTrue,
        reason: 'the remote moved',
      );
      expect(
        engine.needsCycle(null),
        isFalse,
        reason: 'an unknown head is not by itself a reason to write',
      );

      ws.edit(1, 'local', when: at(1));
      expect(
        engine.needsCycle(engine.unit.head),
        isTrue,
        reason: 'local work must be pushed regardless of the head',
      );
    });
  });

  group('B: rate limiting is a wait, not an outage', () {
    test('WONEPRP11-6: a throttled remote leaves the document not-offline and '
        'reports when the quota returns [0728]', () async {
      final ws = await Workspace.of(1);
      addTearDown(ws.dispose);
      ws.edit(1, 'local edit', when: at(2));
      ws.storage.rateLimitedUntil = at(30);

      await ws.engine(1).syncNow();

      final status = ws.engine(1).status;
      expect(
        status.offline,
        isFalse,
        reason: 'the remote is reachable — it is refusing, not absent',
      );
      expect(status.isRateLimited, isTrue);
      expect(status.rateLimitedUntil, at(30));
      expect(
        status.state,
        TomSyncState.dirty,
        reason: 'the edit is still owed to the remote',
      );
    });

    test('WONEPRP11-7: a quota refusal on the push is not journaled — the '
        'working copy already holds it [0728]', () async {
      final ws = await Workspace.of(1);
      addTearDown(ws.dispose);
      ws.edit(1, 'local edit', when: at(2));
      ws.storage.rateLimitedUntil = at(30);

      await ws.engine(1).syncNow();

      expect(
        ws.engine(1).status.pendingCount,
        0,
        reason: 'journaling would queue a duplicate of the next push',
      );
    });

    test('WONEPRP11-8: the same failure with an unreachable transport IS '
        'offline and IS journaled [0728]', () async {
      final ws = await Workspace.of(1);
      addTearDown(ws.dispose);
      ws.edit(1, 'local edit', when: at(2));
      ws.storage.goOffline();

      await ws.engine(1).syncNow();

      final status = ws.engine(1).status;
      expect(status.offline, isTrue);
      expect(status.isRateLimited, isFalse);
      expect(
        status.pendingCount,
        1,
        reason: 'D3 §4 — the work must survive a restart',
      );
    });

    test('WONEPRP11-9: the scheduler skips a throttled backend entirely rather '
        'than spending a request per document [0728]', () async {
      final ws = await Workspace.of(4);
      addTearDown(ws.dispose);
      for (var n = 1; n <= 4; n++) {
        ws.edit(n, 'local $n', when: at(2));
      }
      ws.storage.rateLimitedUntil = at(30);

      await ws.scheduler.tick();

      expect(
        ws.storage.headsOfCalls,
        1,
        reason: 'one refused request tells us about every document',
      );
      expect(ws.scheduler.deferredUntil, at(30));
      for (final engine in ws.engines) {
        expect(
          engine.status.pendingCount,
          0,
          reason: 'no document was cycled, so none was journaled',
        );
      }
    });

    test('WONEPRP11-10: a tick inside the deferral window does nothing at all '
        '[0728]', () async {
      final ws = await Workspace.of(2);
      addTearDown(ws.dispose);
      ws.storage.rateLimitedUntil = at(30);
      await ws.scheduler.tick();
      expect(ws.scheduler.deferredUntil, at(30));

      // The clock is pinned at t0, so we are still inside the window.
      await ws.scheduler.tick();

      expect(
        ws.storage.headsOfCalls,
        1,
        reason:
            'the second tick must not spend a request to be refused '
            'again',
      );
    });

    test('WONEPRP11-11: once the quota returns the deferral clears and the '
        'edits go up [0728]', () async {
      final ws = await Workspace.of(2);
      addTearDown(ws.dispose);
      ws.edit(1, 'held back', when: at(2));
      ws.storage.rateLimitedUntil = at(30);
      await ws.scheduler.tick();
      expect(ws.engine(1).state, TomSyncState.dirty);

      // The quota resets and the clock moves past it.
      ws.storage.rateLimitedUntil = null;
      Workspace.now = at(31);
      await ws.scheduler.tick();

      expect(ws.scheduler.deferredUntil, isNull);
      expect(ws.engine(1).state, TomSyncState.clean);
      expect(ws.engine(1).status.isRateLimited, isFalse);
      final reopened = await ws.store.open(locatorFor(1));
      expect(reopened.document.sections[idIntro]!.content['text'], 'held back');
    });

    test('WONEPRP11-12: retryAfter never asks the caller to wait a negative '
        'time [0728]', () {
      final past = TomRateLimitException(
        'mem:/x',
        kind: TomRateLimitKind.quota,
        resetAt: DateTime.utc(2026, 1, 1),
      );
      final future = TomRateLimitException(
        'mem:/x',
        kind: TomRateLimitKind.quota,
        resetAt: DateTime.utc(2026, 1, 1, 0, 5),
      );

      expect(
        past.retryAfter(now: DateTime.utc(2026, 1, 1, 0, 1)),
        Duration.zero,
      );
      expect(
        future.retryAfter(now: DateTime.utc(2026, 1, 1)),
        const Duration(minutes: 5),
      );
      expect(
        TomRateLimitException(
          'mem:/x',
          kind: TomRateLimitKind.quota,
        ).retryAfter(),
        isNull,
        reason: 'a backend that did not say must not be guessed for',
      );
    });
  });

  group('C: scheduler ownership', () {
    test('WONEPRP11-13: adding an engine stops its own timer — one clock per '
        'document [0728]', () async {
      final ws = await Workspace.of(1);
      addTearDown(ws.dispose);
      final engine = ws.engine(1);
      engine.start();
      expect(engine.isRunning, isTrue);

      ws.scheduler.add(engine);

      expect(
        engine.isRunning,
        isFalse,
        reason: 'two clocks would each read the head the other just read',
      );
    });

    test('WONEPRP11-14: every engine transition reaches the scheduler stream '
        '[0728]', () async {
      final ws = await Workspace.of(2);
      addTearDown(ws.dispose);
      final seen = <String>[];
      final subscription = ws.scheduler.statuses.listen(
        (status) => seen.add(status.locator),
      );
      addTearDown(subscription.cancel);

      ws.edit(1, 'a', when: at(1));
      ws.edit(2, 'b', when: at(1));
      await Future<void>.delayed(Duration.zero);

      expect(seen, containsAll([locatorFor(1), locatorFor(2)]));
    });

    test('WONEPRP11-15: a removed document is no longer driven or reported '
        '[0728]', () async {
      final ws = await Workspace.of(2);
      addTearDown(ws.dispose);
      await ws.scheduler.remove(locatorFor(1));
      ws.edit(1, 'left behind', when: at(1));

      await ws.scheduler.tick();

      expect(
        ws.engine(1).state,
        TomSyncState.dirty,
        reason: 'nothing drives it any more',
      );
      final reopened = await ws.store.open(locatorFor(1));
      expect(reopened.document.sections[idIntro]!.content['text'], 'original');
    });

    test('WONEPRP11-16: an unreachable backend tells an idle document without '
        'spending its request, and lets a busy one find out itself [0928]',
        () async {
      final ws = await Workspace.of(2);
      addTearDown(ws.dispose);
      ws.edit(1, 'work at risk', when: at(1));
      ws.storage.readsFail = true;
      ws.storage.writesFail = true;
      ws.storage.headOfCalls = 0;

      await ws.scheduler.tick();

      expect(ws.scheduler.lastError, isA<TomStorageException>());
      expect(
        ws.engine(1).status.offline,
        isTrue,
        reason: 'it had work, so it tried and found out',
      );
      expect(
        ws.engine(2).status.offline,
        isTrue,
        reason: 'the batch met the outage on its behalf — an idle document '
            'never cycles, so without being told it would read "Synced" '
            'against a remote nobody has reached',
      );
      expect(
        ws.engine(2).state,
        TomSyncState.clean,
        reason: 'being told cost it nothing: no cycle, so no local work',
      );
      expect(ws.storage.headOfCalls, 1,
          reason: 'one request beyond the shared batch, and it is the busy '
              "document's own — the idle one was told, not cycled");
    });
  });
}
