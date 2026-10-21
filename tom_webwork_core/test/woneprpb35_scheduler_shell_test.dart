/// woneprpb35 — the scheduler as the thing that owns the workspace's clock,
/// and the two defects that only appear once it does.
///
/// `woneprp11_sync_scheduler_test.dart` proves the batched tick. This file
/// proves what the batching *costs* if nothing else changes, and that it no
/// longer costs it:
///
/// 1. **The timer follows membership.** A workspace with no open documents must
///    not hold a timer, and the first open must arm one. Expressed as a
///    property of the scheduler rather than as a pair of calls the shell has to
///    remember, so a caller cannot get it wrong.
/// 2. **A refused batched head read reaches the engines.** Batching is what
///    makes the loop affordable, and it is also what takes the refusal out of
///    each engine's own reach — on a per-document timer each one would have met
///    it directly. Without the report, every document on a throttled backend
///    says `Synced` while nothing syncs.
/// 3. **The transport verdict is total.** `offline`, `rateLimitedUntil` and
///    `keyRequired` are three answers to one question, and at most one is true
///    at a time. Assigned individually, a stale one outlives a fresh one — and
///    the D28 §8 indicator tests `offline` first, so an outage that ended
///    minutes ago wins the status line from a remote that has just answered.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_core_storage/testing.dart';
import 'support/section_fixtures.dart';

const idRoot = '5b71d004-0000-4a5b-8c6d-000000000001';
const idIntro = '5b71d004-0000-4a5b-8c6d-000000000002';

final t0 = DateTime.utc(2026, 9, 5, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

String memLocator(int n) => 'mem:/library/doc$n.webwork';
String altLocator(int n) => 'alt:/library/alt$n.webwork';

WebworkDocument seedDoc() {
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
    content: {'text': 'original'},
  ));
  return doc;
}

/// A backend that remembers which locators each batched read asked about.
///
/// The count alone cannot show that a closed document stopped costing
/// requests: one batch of four and one batch of three are both "one request".
class RecordingStorage extends TomMemoryStorage {
  final List<List<String>> batches = [];

  RecordingStorage(super.remote);

  @override
  Future<Map<String, String?>> headsOf(Iterable<String> locators) {
    final all = locators.toList();
    batches.add(all);
    return super.headsOf(all);
  }
}

/// A second backend, so "one request per backend" can be told apart from "one
/// request per workspace".
class AltStorage extends RecordingStorage {
  AltStorage(super.remote);

  @override
  bool handles(String locator) => locator.startsWith('alt:');
}

/// A workspace with one scheduler and (optionally) two backends.
class Shell {
  final RecordingStorage mem;
  final AltStorage alt;
  final TomMemoryRemote memRemote;
  final TomMemoryRemote altRemote;
  final WebworkDocumentStore store;
  final TomSyncScheduler scheduler;
  final Map<String, TomSyncEngine> engines = {};
  final Map<String, WebworkOpenDocument> opens = {};

  static DateTime now = t0;

  Shell._(
    this.mem,
    this.alt,
    this.memRemote,
    this.altRemote,
    this.store,
    this.scheduler,
  );

  static Future<Shell> of({int documents = 0, int altDocuments = 0}) async {
    now = t0;
    final memRemote = TomMemoryRemote();
    final altRemote = TomMemoryRemote();
    final mem = RecordingStorage(memRemote);
    final alt = AltStorage(altRemote);
    final store = WebworkDocumentStore(backends: [mem, alt]);
    final scheduler = TomSyncScheduler(clock: () => now);
    final shell =
        Shell._(mem, alt, memRemote, altRemote, store, scheduler);
    for (var n = 1; n <= documents; n++) {
      await shell.openDocument(memLocator(n));
    }
    for (var n = 1; n <= altDocuments; n++) {
      await shell.openDocument(altLocator(n));
    }
    shell.resetCounts();
    return shell;
  }

  /// What the D4 shell does on open: create the unit's engine and hand it to
  /// the scheduler.
  Future<TomSyncEngine> openDocument(String locator) async {
    final open = WebworkOpenDocument(locator: locator, document: seedDoc());
    await store.save(open, now: t0);
    final engine = TomSyncEngine(
      unit: WebworkDocumentSyncUnit(store: store, open: open),
      journal: TomMemoryCommitJournal(),
    );
    opens[locator] = open;
    engines[locator] = engine;
    scheduler.add(engine);
    return engine;
  }

  /// What the D4 shell does on close.
  Future<void> closeDocument(String locator) async {
    await scheduler.remove(locator);
    await engines.remove(locator)?.dispose();
    opens.remove(locator);
  }

  TomSyncEngine engine(String locator) => engines[locator]!;

  void edit(String locator, String body, {required DateTime when}) {
    final doc = opens[locator]!.document;
    doc.updateContent(
        idIntro, {...doc.sections[idIntro]!.content, 'text': body});
    restateSection(doc, idIntro, modified: when);
  }

  void resetCounts() {
    mem.headOfCalls = 0;
    mem.headsOfCalls = 0;
    mem.batches.clear();
    alt.headOfCalls = 0;
    alt.headsOfCalls = 0;
    alt.batches.clear();
  }

  Future<void> dispose() async {
    await scheduler.dispose();
    for (final engine in engines.values) {
      await engine.dispose();
    }
    store.close();
  }
}

/// Edits a container behind the shell's back — a second device saving.
Future<void> otherDeviceEdits(
  TomMemoryRemote remote,
  String locator,
  String body, {
  required DateTime when,
}) async {
  final storage = _viewOf(remote, locator);
  final store = WebworkDocumentStore(backends: [storage]);
  final open = await store.open(locator);
  final doc = open.document;
  doc.updateContent(idIntro, {...doc.sections[idIntro]!.content, 'text': body});
  restateSection(doc, idIntro, modified: when);
  await store.save(open, now: when);
  store.close();
}

TomMemoryStorage _viewOf(TomMemoryRemote remote, String locator) =>
    locator.startsWith('alt:') ? AltStorage(remote) : TomMemoryStorage(remote);

void main() {
  group('A: the timer follows membership', () {
    test(
        'B35-1: a started scheduler with no open documents arms no timer '
        '[0905]', () async {
      final shell = await Shell.of();
      addTearDown(shell.dispose);

      shell.scheduler.start();

      expect(shell.scheduler.isRunning, isTrue,
          reason: 'the shell has asked for the loop');
      expect(shell.scheduler.isPolling, isFalse,
          reason: 'an empty workspace would wake up only to find nothing');
    });

    test('B35-2: the first open arms the timer and the last close disarms it '
        '[0905]', () async {
      final shell = await Shell.of();
      addTearDown(shell.dispose);
      shell.scheduler.start();

      await shell.openDocument(memLocator(1));
      expect(shell.scheduler.isPolling, isTrue);

      await shell.openDocument(memLocator(2));
      expect(shell.scheduler.isPolling, isTrue);

      await shell.closeDocument(memLocator(1));
      expect(shell.scheduler.isPolling, isTrue,
          reason: 'one document is still open');

      await shell.closeDocument(memLocator(2));
      expect(shell.scheduler.isPolling, isFalse,
          reason: 'nothing left to drive');
      expect(shell.scheduler.isRunning, isTrue,
          reason: 'the shell never withdrew its request for the loop — '
              'reopening a document must arm the timer again');
    });

    test(
        'B35-3: twelve open documents are one timer and one request per tick, '
        'and no engine keeps a clock of its own [0905]', () async {
      final shell = await Shell.of(documents: 12);
      addTearDown(shell.dispose);
      shell.scheduler.start();

      await shell.scheduler.tick();

      expect(shell.mem.headsOfCalls, 1);
      expect(shell.mem.headOfCalls, 0,
          reason: 'no engine may fall back to its own head read');
      expect(shell.mem.batches.single, hasLength(12),
          reason: 'the one request answers for every open document');
      for (final engine in shell.engines.values) {
        expect(engine.isRunning, isFalse);
      }
    });

    test(
        'B35-4: a closed document stops costing requests — the batch shrinks '
        '[0905]', () async {
      final shell = await Shell.of(documents: 4);
      addTearDown(shell.dispose);

      await shell.closeDocument(memLocator(2));
      await shell.scheduler.tick();

      expect(shell.mem.batches.single, hasLength(3));
      expect(shell.mem.batches.single, isNot(contains(memLocator(2))));
    });

    test('B35-5: two backends cost one request each, not one between them '
        '[0905]', () async {
      final shell = await Shell.of(documents: 3, altDocuments: 2);
      addTearDown(shell.dispose);

      await shell.scheduler.tick();

      expect(shell.mem.batches.single, hasLength(3));
      expect(shell.alt.batches.single, hasLength(2));
    });
  });

  group('B: a refused batch reaches the engines it refused', () {
    test(
        'B35-6: every document on a throttled backend reports the wait, and '
        'none reports an outage [0905]', () async {
      final shell = await Shell.of(documents: 3);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);

      await shell.scheduler.tick();

      for (final engine in shell.engines.values) {
        final status = engine.status;
        expect(status.isRateLimited, isTrue,
            reason: 'without this it would read "Synced" while nothing syncs');
        expect(status.rateLimitedUntil, at(30));
        expect(status.offline, isFalse,
            reason: 'the remote answered — in words, with a time');
        expect(status.pendingCount, 0,
            reason: 'nothing was built, so nothing is journaled');
      }
    });

    test(
        'B35-7: a quiet document that never cycles still has its wait retired '
        'when the quota returns [0905]', () async {
      final shell = await Shell.of(documents: 2);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);
      await shell.scheduler.tick();
      expect(shell.engine(memLocator(1)).status.isRateLimited, isTrue);

      shell.mem.rateLimitedUntil = null;
      Shell.now = at(31);
      await shell.scheduler.tick();

      final status = shell.engine(memLocator(1)).status;
      expect(status.isRateLimited, isFalse,
          reason: 'a clean, unmoved document is never cycled, so the tick is '
              'the only thing that can retire its wait');
      expect(status.lastError, isNull);
      expect(status.state, TomSyncState.clean);
    });

    test(
        'B35-8: a throttled backend does not touch the engines of a healthy '
        'one [0905]', () async {
      final shell = await Shell.of(documents: 2, altDocuments: 2);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);

      await shell.scheduler.tick();

      expect(shell.engine(memLocator(1)).status.isRateLimited, isTrue);
      expect(shell.engine(altLocator(1)).status.isRateLimited, isFalse);
      expect(shell.engine(altLocator(1)).status.offline, isFalse);
    });

    test(
        'B35-9: a document already offline is no longer offline once the batch '
        'is refused for quota [0905]', () async {
      final shell = await Shell.of(documents: 1);
      addTearDown(shell.dispose);
      final locator = memLocator(1);
      shell.edit(locator, 'work at risk', when: at(1));
      shell.mem.goOffline();
      await shell.engine(locator).syncNow();
      expect(shell.engine(locator).status.offline, isTrue);

      // The transport comes back and immediately refuses us for quota.
      shell.mem.writesFail = false;
      shell.mem.rateLimitedUntil = at(30);
      await shell.scheduler.tick();

      final status = shell.engine(locator).status;
      expect(status.offline, isFalse,
          reason: 'the D28 §8 indicator tests offline first — a stale outage '
              'would hide a remote that has just answered');
      expect(status.rateLimitedUntil, at(30));
      expect(status.pendingCount, 1,
          reason: 'the journaled commit is still owed');
    });
  });

  group('B\': an unreachable batch reaches the engines it could not ask', () {
    // The mirror of group B for the outage branch. The asymmetry that makes it
    // more than a copy: a quota refusal carries its own retraction instant, an
    // outage carries none — so the only thing that can clear it for a quiet
    // document is the next batch that succeeds.

    test(
        'B35-14: every document on an unreachable backend reports the outage, '
        'and none reports a wait [0928]', () async {
      final shell = await Shell.of(documents: 3);
      addTearDown(shell.dispose);
      shell.mem.readsFail = true;

      await shell.scheduler.tick();

      for (final engine in shell.engines.values) {
        final status = engine.status;
        expect(status.offline, isTrue,
            reason: 'a quiet document never cycles, so the batch is the only '
                'place this outage is ever met — without this it reads '
                '"Synced" against a remote nobody has reached');
        expect(status.isRateLimited, isFalse,
            reason: 'nothing answered, so there is no instant to wait for');
        expect(status.lastError, isA<TomStorageException>(),
            reason: 'the verdict travels with its evidence');
        expect(status.state, TomSyncState.clean,
            reason: 'unreachable is a transport verdict, not local work');
        expect(status.pendingCount, 0,
            reason: 'nothing was built, so nothing is journaled');
      }
    });

    test(
        'B35-15: a quiet document that never cycles has its outage retired by '
        'the next batch that succeeds [0928]', () async {
      final shell = await Shell.of(documents: 2);
      addTearDown(shell.dispose);
      shell.mem.readsFail = true;
      await shell.scheduler.tick();
      expect(shell.engine(memLocator(1)).status.offline, isTrue);

      shell.mem.readsFail = false;
      Shell.now = at(5);
      shell.resetCounts();
      await shell.scheduler.tick();

      final status = shell.engine(memLocator(1)).status;
      expect(status.offline, isFalse,
          reason: 'an outage has no reset instant; the remote answering the '
              'next batch is the only retraction a quiet document will ever '
              'receive');
      expect(status.lastError, isNull);
      expect(status.state, TomSyncState.clean);
      expect(shell.mem.headOfCalls, 0,
          reason: 'retired without the document cycling — a cycle is the '
              'request the batching exists not to spend');
    });

    test(
        'B35-16: an unreachable backend does not touch the engines of a '
        'healthy one [0928]', () async {
      final shell = await Shell.of(documents: 2, altDocuments: 2);
      addTearDown(shell.dispose);
      shell.mem.readsFail = true;

      await shell.scheduler.tick();

      expect(shell.engine(memLocator(1)).status.offline, isTrue);
      expect(shell.engine(altLocator(1)).status.offline, isFalse);
      expect(shell.engine(altLocator(1)).status.lastError, isNull);
    });

    test(
        'B35-17: a document waiting out a quota is offline, not waiting, once '
        'the batch cannot reach the remote at all [0928]', () async {
      final shell = await Shell.of(documents: 1);
      addTearDown(shell.dispose);
      final locator = memLocator(1);
      shell.mem.rateLimitedUntil = at(30);
      await shell.scheduler.tick();
      expect(shell.engine(locator).status.isRateLimited, isTrue);

      // The quota lapses and the backend goes dark.
      shell.mem.rateLimitedUntil = null;
      shell.mem.readsFail = true;
      Shell.now = at(31);
      await shell.scheduler.tick();

      final status = shell.engine(locator).status;
      expect(status.offline, isTrue);
      expect(status.isRateLimited, isFalse,
          reason: 'at most one transport verdict at a time — a stale wait '
              'beside a fresh outage is the class of bug the total verdict '
              'removed');
      expect(status.rateLimitKind, isNull);
    });

    test(
        'B35-19: a refusal that states no instant still reads as a wait, '
        'until the next poll [0928]', () async {
      // `resetAt` is nullable on the exception. Before, the scheduler passed
      // it straight through, and a null reset was byte-for-byte the call that
      // *clears* a wait — so a backend that refused without a time made its
      // documents read `Synced`.
      final shell = await Shell.of(documents: 1);
      addTearDown(shell.dispose);
      final refusing = _RefusingWithoutInstant(shell.memRemote);
      final engine = TomSyncEngine(
        unit: WebworkDocumentSyncUnit(
          store: WebworkDocumentStore(backends: [refusing]),
          open: shell.opens[memLocator(1)]!,
        ),
        journal: TomMemoryCommitJournal(),
        clock: () => Shell.now,
      );
      addTearDown(engine.dispose);
      final scheduler = TomSyncScheduler(clock: () => Shell.now)
        ..add(engine);
      addTearDown(scheduler.dispose);

      await scheduler.tick();

      final status = engine.status;
      expect(status.isRateLimited, isTrue,
          reason: 'refused is refused, whether or not a time was stated');
      expect(status.rateLimitedUntil, t0.add(engine.pollInterval),
          reason: 'the loop re-polls at its own interval when no wait is '
              'stated, so that is the instant to show');
      expect(status.offline, isFalse);
    });

    test(
        'B35-18: a document blocked on its key is not re-labelled offline by '
        'an unreachable batch [0928]', () async {
      final shell = await Shell.of(documents: 1);
      addTearDown(shell.dispose);
      final locator = memLocator(1);
      await otherDeviceEdits(shell.memRemote, locator, 'from elsewhere',
          when: at(5));
      shell.mem.keyRequiredReason = 'no key configured for this file';
      await shell.engine(locator).syncNow();
      expect(shell.engine(locator).status.needsKey, isTrue);

      shell.mem.readsFail = true;
      await shell.scheduler.tick();

      final status = shell.engine(locator).status;
      expect(status.needsKey, isTrue,
          reason: 'the key prompt is the one state a user can act on, and '
              'the outage does not make the wrong key right');
      expect(status.offline, isFalse);
    });
  });

  group('D: a wait belongs to the backend that asked for it', () {
    // The scheduler already groups by backend for the request; the wait it
    // produced was a single field, so one backend's quota stalled every other
    // backend's documents — including a local folder, which cannot rate-limit
    // anything.

    test(
        'C122-1: one backend refusing does not stop the next tick reaching '
        'the other [0928]', () async {
      final shell = await Shell.of(documents: 2, altDocuments: 2);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);
      await shell.scheduler.tick();
      shell.resetCounts();

      Shell.now = at(1);
      await otherDeviceEdits(shell.altRemote, altLocator(1), 'moved elsewhere',
          when: at(1));
      await shell.scheduler.tick();

      expect(shell.alt.headsOfCalls, 1,
          reason: 'the healthy backend is asked on every tick, as it would be '
              'with no throttled neighbour at all');
      expect(shell.mem.headsOfCalls, 0,
          reason: 'the throttled one is not asked before its reset');
      expect(
        shell.engine(altLocator(1)).status.lastSyncedAt,
        isNotNull,
        reason: "the healthy backend's moved document was actually pulled",
      );
    });

    test(
        'C122-2: `deferredUntil` reports the latest wait, so "paused until" '
        'never promises a recovery that has not happened [0928]', () async {
      final shell = await Shell.of(documents: 1, altDocuments: 1);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);
      shell.alt.rateLimitedUntil = at(10);

      await shell.scheduler.tick();

      expect(shell.scheduler.deferredUntil, at(30));
    });

    test(
        'C122-3: the timer re-arms on the earliest wait, and on the poll '
        'interval while any backend is healthy [0928]', () async {
      final shell = await Shell.of(documents: 1, altDocuments: 1);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);
      shell.alt.rateLimitedUntil = at(60);
      await shell.scheduler.tick();

      expect(shell.scheduler.nextDelay, const Duration(minutes: 30),
          reason: 'wake when the first backend is due, not the last');

      final healthy = await Shell.of(documents: 1, altDocuments: 1);
      addTearDown(healthy.dispose);
      healthy.mem.rateLimitedUntil = at(30);
      await healthy.scheduler.tick();

      expect(healthy.scheduler.nextDelay, healthy.scheduler.pollInterval,
          reason: 'a backend that is answering is due every interval');
    });

    test(
        'C122-4: an expired wait is dropped, and the aggregate falls to the '
        'next one still standing [0928]', () async {
      final shell = await Shell.of(documents: 1, altDocuments: 1);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);
      shell.alt.rateLimitedUntil = at(60);
      await shell.scheduler.tick();

      shell.mem.rateLimitedUntil = null;
      Shell.now = at(31);
      shell.resetCounts();
      await shell.scheduler.tick();

      expect(shell.mem.headsOfCalls, 1, reason: 'its reset has passed');
      expect(shell.alt.headsOfCalls, 0, reason: 'its reset has not');
      expect(shell.scheduler.deferredUntil, at(60));
    });

    test(
        'C122-6: a document with local work on a waiting backend is not '
        'cycled before the reset, while its healthy neighbour is [0928]',
        () async {
      final shell = await Shell.of(documents: 1, altDocuments: 1);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);
      await shell.scheduler.tick();

      shell.edit(memLocator(1), 'waiting', when: at(1));
      shell.edit(altLocator(1), 'going', when: at(1));
      Shell.now = at(2);
      shell.resetCounts();
      await shell.scheduler.tick();

      expect(shell.mem.headOfCalls, 0,
          reason: 'every request before the reset is one more refusal');
      expect(shell.engine(memLocator(1)).state, TomSyncState.dirty);
      expect(shell.engine(altLocator(1)).state, TomSyncState.clean,
          reason: 'the healthy backend pushed its edit on the same tick');
    });

    test(
        'C122-5: closing the last document on a throttled backend retires '
        'that backend\'s wait [0928]', () async {
      final shell = await Shell.of(documents: 1, altDocuments: 1);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);
      await shell.scheduler.tick();
      expect(shell.scheduler.deferredUntil, at(30));

      await shell.closeDocument(memLocator(1));

      expect(shell.scheduler.deferredUntil, isNull,
          reason: 'no open document is waiting on it, so the status line '
              'must not keep saying "paused"');
      expect(shell.scheduler.nextDelay, shell.scheduler.pollInterval);
    });
  });

  group('E: "Sync now" is batched like the timer', () {
    // The manual path used to call `syncNow()` on every engine, each reading
    // its own head: the per-document request budget the batch exists to
    // remove, on the one path a user can repeat on demand.

    test(
        'C123-1: Sync now over N documents on one backend is one head read and '
        'N cycles [0928]', () async {
      final shell = await Shell.of(documents: 4);
      addTearDown(shell.dispose);

      await shell.scheduler.syncAll();

      expect(shell.mem.headsOfCalls, 1);
      expect(shell.mem.headOfCalls, 0,
          reason: 'each cycle is handed the head the batch already read');
      for (final engine in shell.engines.values) {
        expect(engine.status.lastSyncedAt, isNotNull,
            reason: 'a manual sync cycles every document, including a clean '
                'one — it is how a user asks to be told the truth about a '
                'document they suspect is stale');
      }
    });

    test('C123-2: two backends are one head read each [0928]', () async {
      final shell = await Shell.of(documents: 2, altDocuments: 3);
      addTearDown(shell.dispose);

      await shell.scheduler.syncAll();

      expect(shell.mem.headsOfCalls, 1);
      expect(shell.alt.headsOfCalls, 1);
      expect(shell.mem.headOfCalls + shell.alt.headOfCalls, 0);
    });

    test(
        'C123-3: a document outside the enabled targets, with sync disabled, '
        'is still synced [0928]', () async {
      final shell = await Shell.of(documents: 1, altDocuments: 1);
      addTearDown(shell.dispose);
      shell.scheduler.applyPolicy(
          WebworkSyncSettings(enabled: false, targets: {'alt:'}));

      await shell.scheduler.tick();
      expect(shell.mem.headsOfCalls + shell.alt.headsOfCalls, 0,
          reason: 'the background loop honours the policy');

      await shell.scheduler.syncAll();

      expect(shell.engine(memLocator(1)).status.lastSyncedAt, isNotNull,
          reason: "a user's explicit request outranks a background policy");
      expect(shell.mem.headsOfCalls, 1);
    });

    test(
        'C123-4: a refusal met during the manual read defers exactly as on '
        'the timer path, and cycles nothing on that backend [0928]', () async {
      final shell = await Shell.of(documents: 3, altDocuments: 1);
      addTearDown(shell.dispose);
      shell.mem.rateLimitedUntil = at(30);

      await shell.scheduler.syncAll();

      expect(shell.scheduler.deferredUntil, at(30));
      expect(shell.mem.headsOfCalls, 1);
      expect(shell.mem.headOfCalls, 0,
          reason: 'every cycle would spend a request to be refused the same '
              'way — one refusal, not four');
      for (var n = 1; n <= 3; n++) {
        expect(shell.engine(memLocator(n)).status.rateLimitedUntil, at(30));
      }
      expect(shell.engine(altLocator(1)).status.lastSyncedAt, isNotNull,
          reason: 'the other backend is synced regardless');
    });

    test(
        'C123-5: pressing Sync now during a standing throttle asks once, and '
        'an answer retires the wait and syncs [0928]', () async {
      // A throttle, since woneprpd86: the one kind a manual pass asks
      // through. A quota's instant is the remote's own and a block's is
      // renewed by asking, so neither is asked (D86-01, D86-03).
      final shell = await Shell.of(documents: 2);
      addTearDown(shell.dispose);
      shell.mem.rateLimitKind = TomRateLimitKind.throttle;
      shell.mem.rateLimitedUntil = at(30);
      await shell.scheduler.tick();
      shell.mem.rateLimitedUntil = null;
      shell.resetCounts();

      await shell.scheduler.syncAll();

      expect(shell.mem.headsOfCalls, 1,
          reason: 'the button asks through a throttle — the user asked');
      expect(shell.scheduler.deferredUntil, isNull,
          reason: 'the remote answered, so the wait is over');
      expect(shell.engine(memLocator(1)).status.isRateLimited, isFalse);
      expect(shell.engine(memLocator(1)).status.lastSyncedAt, isNotNull);
    });

    test(
        'C123-6: on an unreachable backend a document with local work still '
        'tries; a clean one spends nothing [0928]',
        () async {
      final shell = await Shell.of(documents: 2);
      addTearDown(shell.dispose);
      shell.edit(memLocator(1), 'queue me', when: at(1));
      shell.mem.readsFail = true;
      shell.mem.writesFail = true;

      await shell.scheduler.syncAll();

      expect(shell.mem.headsOfCalls, 1);
      expect(shell.mem.headOfCalls, 1,
          reason: "exactly the dirty document's own attempt — the clean one "
              'was told by the batch and has nothing to deliver');
      expect(shell.engine(memLocator(1)).status.offline, isTrue);
      expect(shell.engine(memLocator(1)).state, TomSyncState.dirty,
          reason: 'the edit is still owed; nothing was built, so nothing is '
              'journaled until a read succeeds (C123-7)');
      expect(shell.engine(memLocator(2)).status.offline, isTrue);
    });

    test(
        'C123-7: when reads work and writes do not, Sync now journals the '
        'edit [0928]', () async {
      final shell = await Shell.of(documents: 2);
      addTearDown(shell.dispose);
      shell.edit(memLocator(1), 'queue me', when: at(1));
      shell.mem.goOffline();

      await shell.scheduler.syncAll();

      expect(shell.mem.headsOfCalls, 1);
      expect(shell.engine(memLocator(1)).status.pendingCount, 1,
          reason: 'D3 §4 — the offline edit is journaled, which is what a '
              'user pressing Sync now on a flaky connection most needs');
    });
  });

  group('C: the transport verdict is total', () {
    test(
        'B35-10: an outage followed by a quota refusal leaves exactly one '
        'verdict standing [0905]', () async {
      final shell = await Shell.of(documents: 1);
      addTearDown(shell.dispose);
      final locator = memLocator(1);
      shell.edit(locator, 'local edit', when: at(1));
      shell.mem.readsFail = true;
      await shell.engine(locator).syncNow();
      expect(shell.engine(locator).status.offline, isTrue);

      shell.mem.readsFail = false;
      shell.mem.rateLimitedUntil = at(30);
      await shell.engine(locator).syncNow();

      final status = shell.engine(locator).status;
      expect(status.offline, isFalse);
      expect(status.rateLimitedUntil, at(30));
      expect(status.needsKey, isFalse);
    });

    test(
        'B35-11: a quota refusal followed by a clean cycle clears both the '
        'wait and its evidence [0905]', () async {
      final shell = await Shell.of(documents: 1);
      addTearDown(shell.dispose);
      final locator = memLocator(1);
      shell.edit(locator, 'held back', when: at(1));
      shell.mem.rateLimitedUntil = at(30);
      await shell.engine(locator).syncNow();
      expect(shell.engine(locator).status.isRateLimited, isTrue);

      shell.mem.rateLimitedUntil = null;
      await shell.engine(locator).syncNow();

      final status = shell.engine(locator).status;
      expect(status.isRateLimited, isFalse);
      expect(status.offline, isFalse);
      expect(status.lastError, isNull,
          reason: 'evidence that outlives its verdict is worse than none');
      expect(status.state, TomSyncState.clean);
    });

    test(
        'B35-12: a journaled outage followed by a locked container reports the '
        'key, not the outage [0905]', () async {
      final shell = await Shell.of(documents: 1);
      addTearDown(shell.dispose);
      final locator = memLocator(1);
      shell.edit(locator, 'local edit', when: at(1));
      shell.mem.goOffline();
      await shell.engine(locator).syncNow();
      expect(shell.engine(locator).status.offline, isTrue);
      expect(shell.engine(locator).status.pendingCount, 1);

      // The transport is back, the remote has moved, and now the container
      // will not open.
      shell.mem.writesFail = false;
      await otherDeviceEdits(shell.memRemote, locator, 'from elsewhere',
          when: at(5));
      shell.mem.keyRequiredReason = 'no key configured for this file';
      await shell.engine(locator).syncNow();

      final status = shell.engine(locator).status;
      expect(status.needsKey, isTrue);
      expect(status.offline, isFalse,
          reason: 'the bytes arrived perfectly — telling the user to check '
              'their network would send them after the wrong problem');
      expect(status.isRateLimited, isFalse);
      expect(status.pendingCount, 1,
          reason: 'D3 §4 — the queued commit outlives the key prompt');
    });

    test(
        'B35-13: supplying the key clears the block and the cycle settles '
        '[0905]', () async {
      final shell = await Shell.of(documents: 1);
      addTearDown(shell.dispose);
      final locator = memLocator(1);
      await otherDeviceEdits(shell.memRemote, locator, 'from elsewhere',
          when: at(5));
      shell.mem.keyRequiredReason = 'no key configured for this file';
      await shell.engine(locator).syncNow();
      expect(shell.engine(locator).status.needsKey, isTrue);

      shell.mem.keyRequiredReason = null;
      await shell.engine(locator).keySupplied();

      final status = shell.engine(locator).status;
      expect(status.needsKey, isFalse);
      expect(status.offline, isFalse);
      expect(status.lastError, isNull);
      expect(shell.opens[locator]!.document.sections[idIntro]!.content['text'],
          'from elsewhere');
    });
  });
}

/// A backend whose batched head read is refused with no stated reset — the
/// shape `TomRateLimitException.resetAt` permits and the GitHub tier
/// happens never to produce.
class _RefusingWithoutInstant extends TomMemoryStorage {
  _RefusingWithoutInstant(super.remote);

  @override
  Future<Map<String, String?>> headsOf(Iterable<String> locators) async =>
      throw TomRateLimitException(
        locators.first,
        kind: TomRateLimitKind.throttle,
      );
}
