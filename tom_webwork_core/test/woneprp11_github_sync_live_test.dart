/// woneprp11 — the D28 sync loop against a **real GitHub repository**.
///
/// `woneprp11_sync_scheduler_test.dart` proves the loop's decisions against an
/// in-memory remote: what counts as a wait, what counts as an outage, when a
/// cycle is worth spending a request on. This file proves the two claims a fake
/// cannot make, because they are claims about *git and GitHub*, not about our
/// code:
///
/// 1. **The compare-and-swap is real.** A save is one commit whose ref update is
///    non-forced, so GitHub itself refuses a lost race (D28 §9). The fake
///    enforces its own head guard, which only ever confirms what we wrote into
///    it.
/// 2. **Two independent clones converge.** Each device here has its **own**
///    `WebworkGitHubStorage`, so it has its own ETag cache and its own tree
///    snapshot — it learns about the other device the way a second machine
///    does, by asking the remote. A shared fake makes convergence trivially
///    true by construction.
///
/// The suite is skipped unless a token is configured, so an ordinary
/// `dart test` neither touches the network nor needs a credential:
///
/// ```bash
/// export GITHUB_TEST_TOKEN=github_pat_…        # fine-grained PAT, Contents: RW
/// export GITHUB_TEST_REPO=owner/repo           # optional; workspace default
/// dart test test/woneprp11_github_sync_live_test.dart
/// ```
///
/// **The token needs write access to that repository, and these tests commit to
/// it.** Point them at a throwaway repo. Every run gets its **own branch**
/// ([GitHubLiveBranch]) and drops it again at the end, so two runs — or this
/// suite and the other live suites `dart test` runs alongside it — never share
/// the ref their commits race on.
///
/// Branch isolation is not sufficient on its own, though, and this suite is the
/// one that showed why: two live suites loading the same repository at once
/// widen GitHub's read-your-writes window until a just-pushed commit is
/// routinely invisible to the client that is about to read it. So the live
/// suites also hold a [LiveGitHubLock] and run one at a time, and every write
/// is followed by an explicit [settleObject] / [settleBranchPast] at the seam
/// before the read that depends on it. Neither is a blanket wait: a settle
/// names the sha it is waiting for and fails loudly with both shas when the
/// remote genuinely does not converge.
///
/// The library timeout is what lets `setUpAll` queue for that lock — without it
/// the 30-second default would fail the suite while it was waiting its turn.
@Timeout(Duration(minutes: 30))
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'support/github_live.dart';
import 'support/section_fixtures.dart';

const idRoot = '4c1a8b30-1111-4a5b-8c6d-000000000001';
const idIntro = '4c1a8b30-2222-4a5b-8c6d-000000000002';
const idTasks = '4c1a8b30-3333-4a5b-8c6d-000000000003';

final t0 = DateTime.utc(2026, 7, 28, 9);

DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.adoptSection(
    WebworkSection(
      id: idRoot,
      headline: 'Sync Handbook',
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idIntro)),
        WebworkChild(ref: WebworkRef(sectionId: idTasks)),
      ],
    ),
  );
  doc.adoptSection(
    WebworkSection(
      id: idIntro,
      headline: 'Introduction',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'text': 'original intro'},
    ),
  );
  doc.adoptSection(
    WebworkSection(
      id: idTasks,
      headline: 'Open Tasks',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'text': 'original tasks'},
    ),
  );
  return doc;
}

/// Rewrites one section's text **in place**, keeping the same
/// [WebworkDocument] object.
///
/// In place rather than on a clone because the engine subscribes to the
/// document's change stream: swapping the object out from under it is a thing
/// only the merge is allowed to do, and doing it in a test would be testing a
/// state the loop never reaches.
///
/// The text goes through the D2 §2.3 mutation API, which is what dirties the
/// engine — over a live remote as over a memory one, there is no second route.
/// The `modified` stamp is then pinned through the load path, because §8.3
/// reconciles on it and these scenarios need a stated ordering rather than
/// whichever order two wall-clock reads happened to land in.
void editInPlace(
  WebworkDocument doc,
  String sectionId,
  String text, {
  required DateTime when,
}) {
  doc.updateContent(sectionId, {'text': text});
  restateSection(doc, sectionId, modified: when);
}

String textOf(WebworkDocument doc, String sectionId) =>
    doc.sections[sectionId]!.content['text'] as String;

/// A backend that forwards everything and can be told to misbehave.
///
/// One class rather than three because the three faults the live suite needs to
/// inject — "somebody commits in the instant before ours lands", "the transport
/// is down", "count what this tick actually spent" — are all the same shape: do
/// something around a delegated call. Splitting them would be three decorators
/// with one method each.
class ProxyStorage extends WebworkStorage {
  final WebworkStorage inner;

  /// Runs immediately before every delegated [commit]. The hook a test uses to
  /// land a competing commit *inside* our CAS window, which is the only way to
  /// make a real GitHub race deterministic.
  Future<void> Function()? beforeCommit;

  /// Fails every [commit] as an unreachable transport — not a CAS loss and not
  /// a quota refusal, so the engine journals it (D3 §4).
  bool commitsFail = false;

  int headOfCalls = 0;
  int headsOfCalls = 0;

  ProxyStorage(this.inner);

  @override
  bool handles(String locator) => inner.handles(locator);

  @override
  Future<List<WebworkStorageEntry>> list(String locator) => inner.list(locator);

  @override
  Future<Uint8List> readBytes(String locator) => inner.readBytes(locator);

  @override
  Future<BundleMedium> readBundle(String locator) => inner.readBundle(locator);

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
  }) async {
    if (commitsFail) {
      throw WebworkStorageException(locator, 'device is offline');
    }
    await beforeCommit?.call();
    return inner.commit(
      locator,
      changeset,
      expectedHead: expectedHead,
      message: message,
    );
  }

  @override
  Future<void> delete(String locator) => inner.delete(locator);

  @override
  Future<String?> headOf(String locator) {
    headOfCalls++;
    return inner.headOf(locator);
  }

  @override
  Future<Map<String, String?>> headsOf(Iterable<String> locators) {
    headsOfCalls++;
    return inner.headsOf(locators);
  }

  @override
  void close() => inner.close();
}

/// One machine's whole view of the repository.
///
/// The point of the class is the *separation*: a device owns its backend, so it
/// owns its ETag cache and its tree snapshot. Two devices sharing one backend
/// would converge because they were never apart.
class Device {
  final WebworkGitHubStorage github;
  final ProxyStorage storage;
  final WebworkDocumentStore store;

  Device._(this.github, this.storage, this.store);

  factory Device(String token) {
    final github = WebworkGitHubStorage(
      tokens: InMemoryTokenSource([
        WebworkToken(host: WebworkGitHubStorage.host, secret: token),
      ]),
    );
    final storage = ProxyStorage(github);
    return Device._(github, storage, WebworkDocumentStore(backends: [storage]));
  }

  /// An engine over a document that does not exist yet — the create path.
  WebworkSyncEngine engineForNew(String locator, WebworkDocument document) =>
      WebworkSyncEngine(
        journal: WebworkMemoryCommitJournal(),
        unit: WebworkDocumentSyncUnit(
          store: store,
          open: WebworkOpenDocument(locator: locator, document: document),
        ),
      );

  /// An engine over a document read fresh from the remote — the second-clone
  /// path.
  Future<WebworkSyncEngine> engineForExisting(String locator) async =>
      WebworkSyncEngine(
        journal: WebworkMemoryCommitJournal(),
        unit: WebworkDocumentSyncUnit(
          store: store,
          open: await store.open(locator),
        ),
      );

  void close() => store.close();
}

/// The open document behind a document-flavoured engine.
///
/// Test-local, and a cast on purpose. The engine drives a `WebworkSyncUnit`,
/// which under D28 §9 may equally be a collaboration sidecar with no open
/// document behind it — so this is a fact about *these* engines, asserted here,
/// rather than an accessor the engine could honestly offer.
extension on WebworkSyncEngine {
  WebworkOpenDocument get open => (unit as WebworkDocumentSyncUnit).open;
}

void main() {
  final config = GitHubLiveConfig.fromEnvironment();
  if (config == null) {
    registerLiveSkip('WONEPRP11-LIVE', 'the live GitHub sync loop');
    return;
  }
  final token = config.token;
  final owner = config.repo.split('/').first;
  final repoName = config.repo.split('/').last;

  final prefix = liveRunPrefix();
  var counter = 0;

  // A client of our own, used only to *observe* — the branch ref and its commit
  // chain. Reading the repository through the same backend under test would let
  // a bug in that backend hide itself.
  late GitHubApiClient observer;
  late GitHubLiveBranch scratchBranch;
  late LiveGitHubLock lock;

  final devices = <Device>[];

  Device device() {
    final made = Device(token);
    devices.add(made);
    return made;
  }

  /// A scratch locator on this run's own branch.
  ///
  /// Nothing registers it for deletion: the branch is dropped whole at the end
  /// of the run, so a per-document cleanup commit would only be one more write
  /// racing the writes under test.
  String scratch([String extension = '.webwork']) =>
      scratchBranch.locator('$prefix/sync${++counter}$extension');

  /// The scratch branch's current commit sha.
  Future<String> branchHead() async {
    final ref = await observer.git.getRef(
      owner: owner,
      repo: repoName,
      ref: 'heads/${scratchBranch.name}',
    );
    return ref.sha;
  }

  /// The branch head, once GitHub agrees it has moved past [previous].
  ///
  /// A thin binding of the shared [settleBranchPast] to this suite's observer
  /// and branch. It used to be a local poll; the shared one is the same idea
  /// with a loud, sha-naming failure instead of a silent give-up, which matters
  /// because giving up quietly turned a non-converging remote into whatever the
  /// following assertion happened to say.
  Future<String> branchHeadPast(String previous) => settleBranchPast(
        observer,
        owner: owner,
        repo: repoName,
        branch: scratchBranch.name,
        previous: previous,
      );

  /// How many commits [head] is ahead of [ancestor], walking first parents.
  ///
  /// There is no commit-listing endpoint on the git data API, and there does
  /// not need to be: "one save is one commit" is a statement about the parent
  /// chain, so the chain is what we walk. The bound is a guard against an
  /// unrelated history, not a tuning knob.
  Future<int> commitsBetween(String ancestor, String head) async {
    var sha = head;
    for (var steps = 0; steps < 20; steps++) {
      if (sha == ancestor) return steps;
      final commit = await observer.git.getCommit(
        owner: owner,
        repo: repoName,
        sha: sha,
      );
      if (commit.parentShas.isEmpty) {
        fail('walked back to the root commit without reaching $ancestor');
      }
      sha = commit.parentShas.first;
    }
    fail('$head is more than 20 commits ahead of $ancestor');
  }

  /// Every file of the bundle at [locator], as this device sees it.
  Future<Map<String, String>> bundleOf(Device device, String locator) async {
    final medium = await device.storage.readBundle(locator);
    return {
      for (final path in medium.listFiles()) path: medium.readString(path),
    };
  }

  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprp11-sync');
    observer = GitHubApiClient(token: token);
    // Its own branch, bootstrapping the repository if it has no commits yet:
    // an empty scratch repo is not a degenerate case to work around, it is the
    // state a user's own fresh document repository is in.
    scratchBranch = await GitHubLiveBranch.create(
      observer,
      repoSlug: config.repo,
      suite: 'sync',
    );
  });

  tearDownAll(() async {
    await scratchBranch.dispose();
    observer.close();
    await lock.release();
  });

  tearDown(() {
    for (final made in devices) {
      made.close();
    }
    devices.clear();
  });

  group('woneprp11 live GitHub sync loop', () {
    test('WONEPRP11-L1: a first cycle creates the document in exactly one '
        'commit [0728]', () async {
      final a = device();
      final locator = scratch();
      final before = await branchHead();

      final engine = a.engineForNew(locator, sampleDoc());
      final status = await engine.syncNow();

      // The error first: it is what explains every other field, so asserting
      // it last would report a symptom and hide the cause.
      expect(status.lastError, isNull);
      expect(status.state, WebworkSyncState.clean);
      expect(status.offline, isFalse);
      expect(status.isRateLimited, isFalse);
      expect(status.pendingCount, 0);
      expect(engine.open.head, isNotNull);

      // The whole save — every section file plus the manifest — is one commit
      // on the branch, which is what makes a half-written document
      // unobservable (D28 §9).
      expect(await commitsBetween(before, await branchHeadPast(before)), 1);

      // A *fresh* device has a cold ETag cache, so it learns about the commit
      // the way a second machine does — by asking a replica that may not have
      // it yet. The settle is that wait, made explicit and bounded.
      final reader = device();
      await settleObject(reader.storage, locator, expected: engine.open.head!);
      final reopened = await reader.store.open(locator);
      expect(reopened.document.sections.keys.toSet(), {
        idRoot,
        idIntro,
        idTasks,
      });
      await engine.dispose();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('WONEPRP11-L2: two independent clones with disjoint edits converge '
        'byte-identically [0728]', () async {
      final a = device();
      final locator = scratch();
      final seed = a.engineForNew(locator, sampleDoc());
      await seed.syncNow();
      final seedHead = seed.open.head!;
      await seed.dispose();

      // Both devices open before either saves — two editors that started from
      // the same revision. `a` wrote the seed and so already holds the tree it
      // wrote; `b` has to be told about it, and the assertion that the two
      // heads agree is only a claim about the *store* once b can see the seed.
      final engineA = await a.engineForExisting(locator);
      final b = device();
      await settleObject(b.storage, locator, expected: seedHead);
      final engineB = await b.engineForExisting(locator);
      expect(engineA.open.head, engineB.open.head);

      editInPlace(
        engineA.open.document,
        idIntro,
        'A wrote the intro',
        when: at(1),
      );
      editInPlace(
        engineB.open.document,
        idTasks,
        'B wrote the tasks',
        when: at(2),
      );

      await engineB.syncNow();
      // A's pull can only merge B in if A's client can see B's push. Without
      // this the cycle legitimately finds nothing to pull and the merge below
      // never happens — the exact shape this suite kept failing in.
      await settleObject(a.storage, locator, expected: engineB.open.head!);
      final statusA = await engineA.syncNow();

      // Disjoint sections are not a disagreement: the pull merges B in, the
      // push carries both, and nothing needs a human.
      expect(statusA.conflicts, isEmpty);
      expect(statusA.state, WebworkSyncState.clean);
      expect(textOf(engineA.open.document, idIntro), 'A wrote the intro');
      expect(textOf(engineA.open.document, idTasks), 'B wrote the tasks');

      // B catches up on its own next cycle — it had no local work left, so the
      // only reason to cycle is that the head moved. B has to be able to see
      // that it moved before "the head moved" is a fact about B.
      await settleObject(b.storage, locator, expected: engineA.open.head!);
      expect(engineB.needsCycle(await a.github.headOf(locator)), isTrue);
      final statusB = await engineB.syncNow();
      expect(statusB.state, WebworkSyncState.clean);
      expect(textOf(engineB.open.document, idIntro), 'A wrote the intro');
      expect(textOf(engineB.open.document, idTasks), 'B wrote the tasks');

      // Byte-identical, read through two separate ETag caches.
      expect(await bundleOf(a, locator), await bundleOf(b, locator));

      await engineA.dispose();
      await engineB.dispose();
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('WONEPRP11-L3: a same-section divergence auto-settles to the newer '
        'edit and keeps the loser in .history/ [0728]', () async {
      final a = device();
      final locator = scratch();
      final seed = a.engineForNew(locator, sampleDoc());
      await seed.syncNow();
      final seedHead = seed.open.head!;
      await seed.dispose();

      final engineA = await a.engineForExisting(locator);
      final b = device();
      await settleObject(b.storage, locator, expected: seedHead);
      final engineB = await b.engineForExisting(locator);

      // Both touch the same section; A's edit is the later one.
      editInPlace(
        engineA.open.document,
        idIntro,
        'A wins (later)',
        when: at(9),
      );
      editInPlace(
        engineB.open.document,
        idIntro,
        'B loses (earlier)',
        when: at(2),
      );

      await engineB.syncNow();
      // As in L2: no divergence to settle until A's client can see B's.
      await settleObject(a.storage, locator, expected: engineB.open.head!);
      final statusA = await engineA.syncNow();

      // The only merge class that surfaces (D28 §5): settled, but flagged.
      expect(statusA.conflicts.single.sectionId, idIntro);
      expect(statusA.state, WebworkSyncState.conflicted);
      expect(textOf(engineA.open.document, idIntro), 'A wins (later)');

      final parts = await a.github.list(locator);
      expect(
        parts.map((e) => e.path).where((p) => p.contains('.history/')),
        isNotEmpty,
        reason: 'the losing version stays recoverable in the repository',
      );

      // Reviewing the conflict returns the document to clean; the state is not
      // a dead end.
      engineA.clearConflicts();
      expect(engineA.state, WebworkSyncState.clean);

      await engineA.dispose();
      await engineB.dispose();
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('WONEPRP11-L4: a commit that loses the real branch CAS re-reads, '
        're-merges and lands on the second attempt [0728]', () async {
      final a = device();
      final locator = scratch();
      final seed = a.engineForNew(locator, sampleDoc());
      await seed.syncNow();
      final seedHead = seed.open.head!;
      await seed.dispose();

      final engineA = await a.engineForExisting(locator);

      // A third machine that commits in the instant between our head read and
      // our ref update. Without the hook the pull would have already converged
      // us and there would be no race left to lose — this is the only way to
      // make GitHub's own non-fast-forward refusal fire deterministically.
      final c = device();
      await settleObject(c.storage, locator, expected: seedHead);
      final openC = await c.store.open(locator);
      var interfered = false;
      a.storage.beforeCommit = () async {
        if (interfered) return;
        interfered = true;
        editInPlace(openC.document, idTasks, 'C slipped in first', when: at(5));
        await c.store.save(openC);
      };

      editInPlace(engineA.open.document, idIntro, 'A was writing', when: at(6));
      final before = await branchHead();
      final status = await engineA.syncNow();
      a.storage.beforeCommit = null;

      expect(interfered, isTrue, reason: 'the race actually happened');
      expect(status.state, WebworkSyncState.clean);
      expect(
        status.conflicts,
        isEmpty,
        reason: 'C touched a different section',
      );
      expect(textOf(engineA.open.document, idIntro), 'A was writing');
      expect(textOf(engineA.open.document, idTasks), 'C slipped in first');

      // Two commits: C's interference and A's retry. The *retry* is still one
      // commit — losing a race does not leave a partial write behind.
      expect(await commitsBetween(before, await branchHeadPast(before)), 2);

      final reader = device();
      await settleObject(reader.storage, locator, expected: engineA.open.head!);
      final reopened = await reader.store.open(locator);
      expect(textOf(reopened.document, idIntro), 'A was writing');
      expect(textOf(reopened.document, idTasks), 'C slipped in first');

      await engineA.dispose();
    }, timeout: const Timeout(Duration(minutes: 6)));

    test('WONEPRP11-L5: losing the race on all three attempts leaves the '
        'document dirty with nothing lost [0728]', () async {
      final a = device();
      final locator = scratch();
      final seed = a.engineForNew(locator, sampleDoc());
      await seed.syncNow();
      final seedHead = seed.open.head!;
      await seed.dispose();

      final engineA = await a.engineForExisting(locator);

      // Interferes on *every* attempt, so the container genuinely moves faster
      // than we can merge and re-commit.
      final c = device();
      await settleObject(c.storage, locator, expected: seedHead);
      final openC = await c.store.open(locator);
      var round = 0;
      a.storage.beforeCommit = () async {
        editInPlace(
          openC.document,
          idTasks,
          'C round ${++round}',
          when: at(10 + round),
        );
        await c.store.save(openC);
      };

      editInPlace(
        engineA.open.document,
        idIntro,
        'A kept typing',
        when: at(20),
      );
      final status = await engineA.syncNow();
      a.storage.beforeCommit = null;

      expect(
        round,
        WebworkDocumentStore.maxAttempts,
        reason: 'every one of the three attempts lost',
      );
      expect(status.lastError, isA<WebworkCasExhaustedException>());
      expect(
        status.offline,
        isFalse,
        reason: 'a busy container is not a lost connection',
      );
      expect(status.isRateLimited, isFalse);
      expect(
        status.pendingCount,
        0,
        reason: 'nothing was journaled — the changeset was rebuildable',
      );
      expect(
        status.state,
        WebworkSyncState.dirty,
        reason: 'the document still owes the remote a write',
      );

      // Convergence never depended on that cycle succeeding (D-D28-3): the
      // work is intact in memory and the next cycle carries it.
      expect(textOf(engineA.open.document, idIntro), 'A kept typing');
      final settled = await engineA.syncNow();
      expect(settled.state, WebworkSyncState.clean);

      final reader = device();
      await settleObject(reader.storage, locator, expected: engineA.open.head!);
      final reopened = await reader.store.open(locator);
      expect(textOf(reopened.document, idIntro), 'A kept typing');
      expect(textOf(reopened.document, idTasks), 'C round 3');

      await engineA.dispose();
    }, timeout: const Timeout(Duration(minutes: 8)));

    test('WONEPRP11-L6: an edit made while the transport is down is journaled '
        'and replayed into the real repository [0728]', () async {
      final a = device();
      final locator = scratch();
      final seed = a.engineForNew(locator, sampleDoc());
      await seed.syncNow();
      await seed.dispose();

      final engineA = await a.engineForExisting(locator);
      a.storage.commitsFail = true;

      editInPlace(
        engineA.open.document,
        idIntro,
        'written on a train',
        when: at(3),
      );
      final offline = await engineA.syncNow();

      expect(offline.offline, isTrue);
      expect(
        offline.isRateLimited,
        isFalse,
        reason: 'an unreachable transport is an outage, not a wait',
      );
      expect(offline.pendingCount, 1, reason: 'D3 §4: N pending changes');
      expect(offline.state, WebworkSyncState.dirty);

      a.storage.commitsFail = false;
      final online = await engineA.syncNow();

      expect(online.offline, isFalse);
      expect(online.pendingCount, 0);
      expect(online.state, WebworkSyncState.clean);

      final reader = device();
      await settleObject(reader.storage, locator, expected: engineA.open.head!);
      final reopened = await reader.store.open(locator);
      expect(textOf(reopened.document, idIntro), 'written on a train');

      await engineA.dispose();
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('WONEPRP11-L7: a workspace of real documents costs one head request '
        'per tick, and only the moved one cycles [0728]', () async {
      final a = device();
      final locators = [scratch(), scratch(), scratch()];
      final seedHeads = <String, String>{};
      for (final locator in locators) {
        final seed = a.engineForNew(locator, sampleDoc());
        await seed.syncNow();
        seedHeads[locator] = seed.open.head!;
        await seed.dispose();
      }

      final scheduler = WebworkSyncScheduler();
      final engines = <String, WebworkSyncEngine>{};
      for (final locator in locators) {
        final engine = await a.engineForExisting(locator);
        engines[locator] = engine;
        scheduler.add(engine);
      }

      // A second machine moves exactly one of the three.
      final b = device();
      await settleObject(b.storage, locators[1],
          expected: seedHeads[locators[1]]!);
      final openB = await b.store.open(locators[1]);
      editInPlace(
        openB.document,
        idIntro,
        'B moved the middle one',
        when: at(4),
      );
      final savedB = await b.store.save(openB);

      // The seam, and the reason this test used to be a coin flip. Asking A to
      // notice B's push the instant it returns is asking GitHub for
      // read-after-write consistency *across two clients*, which it does not
      // offer — so "A noticed nothing" was often the honest outcome of a
      // correct tick.
      //
      // The settle is on A's own backend rather than on the observer's client:
      // whether the commit is visible is a fact about the client that is about
      // to look, and A is that client. It also leaves A's snapshot holding the
      // very tree the tick then reads, so the settle and the tick cannot
      // disagree. Both `headOf` calls it spends happen *before* the counters
      // are zeroed, so they do not touch the assertions below.
      await settleObject(a.storage, locators[1], expected: savedB.head);

      final moved = engines[locators[1]]!;
      // Exactly one tick. The loop that used to be here made a null
      // `lastSyncedAt` mean "try again", which is precisely the assertion this
      // test exists to make — once the head is confirmed visible, a tick that
      // does not sync the moved document is a bug and must fail.
      a.storage.headOfCalls = 0;
      a.storage.headsOfCalls = 0;
      await scheduler.tick();

      expect(
        a.storage.headsOfCalls,
        1,
        reason: 'three documents, one batched head check',
      );
      expect(
        a.storage.headOfCalls,
        0,
        reason: 'no engine reads its own head once the tick handed one over',
      );
      expect(scheduler.deferredUntil, isNull);
      expect(scheduler.lastError, isNull);

      // An unmoved document with no local work has no reason to spend a cycle.
      expect(engines[locators[0]]!.status.lastSyncedAt, isNull);
      expect(engines[locators[2]]!.status.lastSyncedAt, isNull);
      expect(moved.status.lastSyncedAt, isNotNull);
      expect(moved.status.state, WebworkSyncState.clean);
      expect(textOf(moved.open.document, idIntro), 'B moved the middle one');

      await scheduler.dispose();
      for (final engine in engines.values) {
        await engine.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 8)));
  });
}
