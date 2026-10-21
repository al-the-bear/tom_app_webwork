/// woneprp5 — the GitHub storage backend against a **real repository**.
///
/// `woneprp5_github_storage_test.dart` proves the mechanics against a
/// content-addressed fake. This proves the *assumptions*: that GitHub's git
/// data API really does move a subtree sha only when the subtree moves, really
/// does refuse a non-fast-forward ref update, and really does answer a
/// conditional ref read with a 304. A fake cannot establish any of that — it
/// can only encode what we believe.
///
/// The whole file is skipped unless a token is configured, so a normal
/// `dart test` run neither touches the network nor needs a credential:
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…                   # Contents: read & write
/// export GITHUB_TEST_REPO=owner/repo           # optional; workspace default
/// dart test test/woneprp5_github_storage_live_test.dart
/// ```
///
/// **Which credential.** The requirement is **Contents: read & write** on that one repository —
/// a permission set, not a kind of token. This suite creates a branch per run,
/// so `GitHubLiveBranch` **refuses a classic PAT carrying `repo`**: that scope
/// reaches every repository the account can reach, and the scratch-repo
/// convention is a convention rather than a boundary. The fleet's token *is*
/// such a PAT (`ghp_`, measured by `woneprpb22`), so running this suite on it
/// needs `TOM_ALLOW_WIDE_TOKEN=1`. A fine-grained PAT scoped to the
/// scratch repository is the intended credential and has **never been held by
/// this fleet** — nothing here reports that it works. See
/// `package:tom_test_support/github_live.dart` for the whole contract.
///
/// **The token needs write access to that repository, and the tests commit to
/// it.** Point them at a throwaway repo. Every run gets its **own branch**
/// ([GitHubLiveBranch]) and drops it again at the end. The branch, not the path
/// prefix, is what keeps runs apart: a path is not the unit a write races on —
/// every commit rewrites the ref — so two suites sharing a branch spend each
/// other's compare-and-swap retry budget.
///
/// The suites are also **serialised against one another** ([LiveGitHubLock]):
/// `dart test` runs them concurrently by default, and two suites loading one
/// repository at once widen its read-after-write window, which is a different
/// problem from the write race the branch already solves. The lock is a ref in
/// the scratch repository, so it holds across machines as well as within one. Every read that
/// depends on a write this suite just made is preceded by a [settleObject] at
/// the seam.
///
/// The library timeout is what lets `setUpAll` queue for the lock: it would
/// otherwise run under the 30-second default and be killed while waiting.
///
/// **`WONEPRP5-L4` has failed once and has not been reproduced.** It was red
/// in one run and its assertion message was lost with that run's output. On
/// 2026-09-29 it was run **20 times** through `tool/run_live_tests.dart
/// --repeat`, which keeps every run's full output, and was green 20 times —
/// after 11 consecutive green runs when it was first met. That is a bound of
/// under 1 in 20 and not an absence.
///
/// Four mechanisms are ruled out, so do not start from them: drift in the
/// attempt count (stable at 2 across stale-read depths 0 to 3, in both states
/// of the replica window); contention on the ref between suites (the branch
/// is per run); [settleObject] giving up quietly (it fails with the locator,
/// both shas and the time spent); and the write authority expiring while
/// [settleObject] polls (the fake gives `attempts: 2` in every combination).
///
/// If it is red again: run it through the harness, which prints the failing
/// block last, and read the `storage decided:` lines this suite prints after
/// a test — the storage reports every ref answer it refused or believed
/// although it was behind its own write. Do not widen the `attempts`
/// assertion. The count is the claim: A must lose the race and converge.
@Timeout(Duration(minutes: 30))
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'support/github_live.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000001';
const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';

final t0 = DateTime.utc(2026, 7, 20, 12);

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Live Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idIntro)),
      WebworkChild(ref: WebworkRef(sectionId: idTasks)),
    ],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'Hello from the live test.'},
  ));
  doc.attachSection(WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'original tasks'},
  ));
  return doc;
}

WebworkDocument withEdit(
  WebworkDocument doc,
  String sectionId,
  String text, {
  required DateTime at,
}) {
  final section = doc.sections[sectionId]!;
  return WebworkDocument.of(
    rootId: doc.rootId,
    preferences: doc.preferences.clone(),
    sections: [
      for (final other in doc.sections.values)
        if (other.id == sectionId)
          WebworkSection(
            id: section.id,
            headline: section.headline,
            type: section.type,
            categories: section.categories,
            created: section.created,
            modified: at,
            children: section.children,
            content: {'text': text},
          )
        else
          other.clone(),
    ],
  );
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
  final config = TomGitHubLiveConfig.fromEnvironment();
  if (config == null) {
    // A skip rather than a failure: the suite is opt-in, and a developer
    // without a credential must still get a green `dart test`.
    registerLiveSkip('WONEPRP5-LIVE', 'the live GitHub round-trip');
    return;
  }
  final token = config.token;

  // One prefix per run *inside* one branch per run: the prefix keeps the
  // listings readable, the branch keeps the writes from racing.
  final prefix = liveRunPrefix();
  var counter = 0;

  late GitHubApiClient owner;
  late GitHubLiveBranch scratchBranch;
  // False until `setUpAll` has made the branch. A run the credential
  // preflight refuses never does, and `tearDownAll` runs all the same: it
  // must still reach the lock's release, or the next suite waits for the
  // lock to go stale.
  var scratchBranchMade = false;
  late LiveGitHubLock lock;
  late TomGitHubStorage storage;
  late WebworkDocumentStore store;
  late TomInMemoryDiagnostics decided;

  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprp5-storage');
    owner = GitHubApiClient(token: token);
    scratchBranch = await GitHubLiveBranch.create(
      owner,
      repoSlug: config.repo,
      suite: 'storage',
    );
    scratchBranchMade = true;
  });

  tearDownAll(() async {
    if (scratchBranchMade) await scratchBranch.dispose();
    owner.close();
    await lock.release();
  });

  setUp(() {
    decided = TomInMemoryDiagnostics();
    storage = TomGitHubStorage(
      tokens: TomInMemoryTokenSource([
        TomToken(host: TomGitHubStorage.host, secret: token),
      ]),
      diagnostics: decided,
    );
    store = WebworkDocumentStore(
      backends: [storage],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(
          keys: TomKdbxKeyProvider(
            defaultKey: Credentials(ProtectedValue.fromString('live-test-key')),
          ),
        ),
      ],
    );
  });

  tearDown(() {
    // What the storage decided about a ref answer that was behind its own
    // write. Printed for every test, green or red: a red one is explained by
    // it, and a green one that printed any is a replica seen lagging.
    for (final event in decided.events) {
      if (event.operation.startsWith('github.ref.')) {
        print('storage decided: ${event.operation} ${event.fields}');
      }
    }
    return store.close();
  });

  /// A locator on this run's own branch.
  ///
  /// Nothing is registered for deletion: the branch goes away whole in
  /// [tearDownAll], so a per-document cleanup commit would only be one more
  /// write racing the ones under test.
  String scratch(String extension) =>
      scratchBranch.locator('$prefix/doc${++counter}$extension');

  group('woneprp5 live GitHub round-trip', () {
    test(
        'WONEPRP5-L1: a YAML bundle round-trips through a real repository, '
        'one commit per save [0727]', () async {
      final locator = scratch('.webwork');
      final result = await store.create(locator, sampleDoc(), now: t0);
      expect(result.head, isNotNull);
      expect(result.attempts, 1);

      // The seam: the commit has landed, but the replica this backend will read
      // through has not necessarily caught up with it yet.
      await settleObject(storage, locator, expected: result.head);

      final reopened = await store.open(locator);
      expect(reopened.document.sections.keys.toSet(),
          {idRoot, idIntro, idTasks});
      expect(reopened.document.sections[idIntro]!.content['text'],
          'Hello from the live test.');
      expect(reopened.head, result.head);

      // Every part is a separate file under the bundle directory (D1 §5).
      final parts = await storage.list(locator);
      expect(parts.map((e) => e.name), contains('webwork.yaml'));
      expect(parts.length, greaterThanOrEqualTo(4));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
        'WONEPRP5-L2: an encrypted KDBX container round-trips through the '
        'same backend [0727]', () async {
      final locator = scratch('.webwork.kdbx');
      final created = await store.create(locator, sampleDoc(), now: t0);
      await settleObject(storage, locator, expected: created.head);

      final reopened = await store.open(locator);
      expect(reopened.document.sections[idIntro]!.content['text'],
          'Hello from the live test.');

      // The committed blob really is ciphertext.
      final bytes = await storage.readBytes(locator);
      expect(latin1.decode(bytes),
          isNot(contains('Hello from the live test.')));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
        'WONEPRP5-L3: GitHub really does move the container subtree sha only '
        'when the container changes [0727]', () async {
      final locator = scratch('.webwork');
      final first = await store.create(locator, sampleDoc(), now: t0);

      // A commit elsewhere in the repository advances the branch but must not
      // advance *this* document's head — that separation is the whole basis
      // of the per-document CAS, and it is an assumption about GitHub, not
      // about our code.
      final neighbour = scratch('.webwork');
      final neighbourResult = await store.create(neighbour, sampleDoc(), now: t0);
      // Settling on the *neighbour* is what makes the assertion below a claim
      // about subtree shas rather than about replica lag: once the tree that
      // contains the neighbour is visible, whatever it says about our own
      // document is the current answer and not a stale one.
      await settleObject(storage, neighbour, expected: neighbourResult.head);
      expect(await storage.headOf(locator), first.head,
          reason: 'a neighbouring document must not move our head');

      var open = await store.open(locator);
      open = handleWith(open, withEdit(open.document, idIntro, 'edited live',
          at: t0.add(const Duration(minutes: 1))));
      final second =
          await store.save(open, now: t0.add(const Duration(minutes: 1)));
      expect(second.head, isNot(first.head),
          reason: 'editing a part must move the subtree sha');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
        'WONEPRP5-L4: a deliberately raced save is caught by CAS and '
        'converges through the per-UUID merge [0727]', () async {
      final locator = scratch('.webwork');
      final created = await store.create(locator, sampleDoc(), now: t0);
      await settleObject(storage, locator, expected: created.head);

      // Two independent handles on the same document, both pinned to the same
      // head — exactly two editors that opened before either saved.
      var a = await store.open(locator);
      var b = await store.open(locator);
      expect(a.head, b.head);

      a = handleWith(a, withEdit(a.document, idIntro, 'A was here',
          at: t0.add(const Duration(minutes: 1))));
      b = handleWith(b, withEdit(b.document, idTasks, 'B was here',
          at: t0.add(const Duration(minutes: 2))));

      final savedB = await store.save(b, now: t0.add(const Duration(minutes: 2)));
      // A must *lose* the race, which it can only do against a head it can see:
      // a stale read would let its save land on the first attempt and turn the
      // count below into a coin flip.
      await settleObject(storage, locator, expected: savedB.head);
      final result =
          await store.save(a, now: t0.add(const Duration(minutes: 3)));

      expect(result.attempts, 2, reason: 'A lost the race, then converged');
      expect(result.conflicts, isEmpty,
          reason: 'disjoint sections are not a disagreement');

      await settleObject(storage, locator, expected: result.head);
      final converged = await store.open(locator);
      expect(converged.document.sections[idIntro]!.content['text'],
          'A was here');
      expect(converged.document.sections[idTasks]!.content['text'],
          'B was here');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
        'WONEPRP5-L5: a same-section race is settled and the loser is kept in '
        '.history/ [0727]', () async {
      final locator = scratch('.webwork');
      final created = await store.create(locator, sampleDoc(), now: t0);
      await settleObject(storage, locator, expected: created.head);

      var a = await store.open(locator);
      var b = await store.open(locator);

      a = handleWith(a, withEdit(a.document, idIntro, 'A wins (later)',
          at: t0.add(const Duration(minutes: 9))));
      b = handleWith(b, withEdit(b.document, idIntro, 'B loses (earlier)',
          at: t0.add(const Duration(minutes: 2))));

      final savedB =
          await store.save(b, now: t0.add(const Duration(minutes: 2)));
      // As in L4: A can only lose a race it can see. Against a stale head its
      // save would land first time, and both the attempt count and the
      // conflict below would become a coin flip.
      await settleObject(storage, locator, expected: savedB.head);
      final result =
          await store.save(a, now: t0.add(const Duration(minutes: 9)));

      expect(result.attempts, 2);
      expect(result.conflicts.single.key, idIntro);

      await settleObject(storage, locator, expected: result.head);
      final converged = await store.open(locator);
      expect(converged.document.sections[idIntro]!.content['text'],
          'A wins (later)');

      final parts = await storage.list(locator);
      expect(parts.map((e) => e.path).where((p) => p.contains('.history/')),
          isNotEmpty, reason: 'the losing version is recoverable');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
        'WONEPRP5-L6: heads for several documents on one branch are answered '
        'together, and an unchanged branch costs no quota [0727]', () async {
      final one = scratch('.webwork');
      final two = scratch('.webwork.kdbx');
      final createdOne = await store.create(one, sampleDoc(), now: t0);
      final createdTwo = await store.create(two, sampleDoc(), now: t0);

      // No settle here, deliberately: this read is the client's guarantee
      // under test, not a seam to wait out. Right after its own writes, a
      // client must not report a document it just created as missing, however
      // far behind the replica that answers is — within `refReplicaWindow` the
      // write authority refuses every commit this client wrote past (the
      // shape `[<sha>, null]` was once observed here; woneprpc134 reproduces
      // the mechanisms). A settle would make that guarantee unobservable.
      final heads = await storage.headsOf([one, two]);
      expect(heads.keys.toSet(), {one, two},
          reason: "keyed by the caller's own locator strings");
      expect(heads[one], createdOne.head,
          reason: 'the first create, answered right after the second');
      expect(heads[two], createdTwo.head,
          reason: 'the document just written must be reported, not retracted '
              'by a replica that has not seen it');

      // THE QUOTA CLAIM, asserted rather than measured out of band.
      //
      // It used to stop at "the answer is stable", because the only number a
      // live run could read was the per-TOKEN rate limit — and the live suites
      // share a token while `dart test` runs their files concurrently, so an
      // assertion against it reads every other suite's traffic. That is the
      // cross-suite entanglement the per-run scratch branch was introduced to
      // remove, so the claim was measured by hand during woneprpb13 (ten idle
      // polls, zero rate-limit consumed) and left unpinned. An out-of-band
      // measurement is not a regression guard, and the conditional-request
      // path can rot silently.
      //
      // `requestCounts` is per backend INSTANCE, which is the scope the
      // question actually has (woneprpc45). `requests == notModified` says the
      // whole thing in terms this run can observe: GitHub does not charge a
      // conditional request it answers 304, so a stretch of polling that is
      // all 304s cost nothing — without reading a quota counter at all.
      //
      // Baselined AFTER a read, not after the writes above: a commit caches
      // the tree it just built rather than re-reading the ref for it, so the
      // first poll after a write has no ETag to poll against and is
      // legitimately a full read. The claim is about the polls after that.
      const polls = 4;
      storage.resetRequestCounts();
      for (var i = 0; i < polls; i++) {
        expect(await storage.headsOf([one, two]), heads,
            reason: 'an unchanged branch answers the same heads every time');
      }
      final counts = storage.requestCounts;
      expect(counts.requests, polls,
          reason: 'one conditional ref read per poll, and one for BOTH '
              'documents — they share a branch, which is the batching half of '
              "this test's name");
      expect(counts.notModified, polls,
          reason: 'every poll was answered 304, which GitHub does not charge — '
              'this is the "costs no quota" claim, now asserted');
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
