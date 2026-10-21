/// woneprpb37 — the fresh-repository bootstrap against a **real, empty**
/// repository.
///
/// `woneprp5_github_storage_test.dart` covers the empty-repository path offline
/// (WONEPRP11-01..03) against `FakeGitHubServer`, and the 409 the path is built
/// on was observed on a real repository. Neither establishes the bootstrap
/// itself: every other live suite points at a scratch repository that already
/// has commits, and a branch cannot be emptied back into the state that matters
/// — a repository with **no refs at all**. So the fixture here is a whole
/// repository, created and deleted per test.
///
/// It matters because it is the first thing a new user does: point Webwork at a
/// repository they just made and press save.
///
/// ## These tests have never executed
///
/// **WONEPRPB37-L1, L2 and L3 have not run once, anywhere.** Nothing below is a
/// finding; each is a question the suite is written to answer and has not yet
/// answered. The reason is a credential, not a defect: creating and deleting
/// repositories needs a token that no fleet machine holds. Measured
/// 2026-09-28, `GITHUB_TEST_ADMIN_TOKEN` is set on none of mbp, bomber,
/// bigbeast or legiondary01, and the shared fleet token (classic, `repo` without
/// `delete_repo`) is refused by the preflight before anything is created — so
/// the suite reports **skipped**, naming the variable, and the bootstrap path is
/// verified offline only (WONEPRP11-01..03 against `FakeGitHubServer`). Minting
/// the token is a human act on the account's settings page; until it is done,
/// read every test title below as the *expected* answer, not an observed one.
///
/// The one fact here that *was* observed on the real service is the precondition
/// the whole path rests on: a repository with no commits refuses every git-data
/// write with `409`, so the contents API has to author the first commit.
///
/// The three open questions:
///
/// 1. Does the contents API create the repository's **declared** default
///    branch, or `main` regardless? [WONEPRPB37-L1] compares the branch that
///    appears against the `default_branch` GitHub declared while the repository
///    still had none.
///
///    **Even once it runs, that comparison discriminates only on an account
///    whose new-repository default is not `main`, and a test cannot arrange
///    one.** GitHub refuses to change `default_branch` on a repository with no
///    commits — `422`, "Cannot update default branch for an empty repository.
///    Please init the repository and push first." (probed 2026-09-28) — so a
///    fresh repository always declares the *account's* default, and the only
///    way to make L1 distinguish the two answers is the account setting
///    (Settings → Repositories → Repository default branch). That setting is not
///    readable through the API, and a non-empty repository's declared branch is
///    no evidence of it — forks inherit their upstream's, and a first push can
///    set another. The direct evidence is the account's two *empty*
///    repositories, which no push has touched: one created 2020-05 declares
///    `master`, one created 2020-12 declares `main`. So this account's default
///    is most likely `main`, and on it L1 would show that the save lands on the
///    declared branch while saying nothing about whether `main` is assumed. Set
///    the account default to something distinctive, such as `trunk`, before a
///    run to get that answer.
/// 2. What happens when the locator names a branch that is **not** the default?
///    [WONEPRPB37-L2] expects the repository to end with two unrelated
///    histories — the initializing commit on the default branch, and a separate
///    root commit on the named one. That is what the offline fake encodes; the
///    real service has not been asked.
/// 3. Does a second device, saving into the repository the first one just
///    initialized, see the commit and **not** bootstrap again? [WONEPRPB37-L3]
///    counts initializing commits to find out. The risk it is written against is
///    replica lag: a second device whose read misses the first commit would
///    take the empty-repository path a second time.
///
/// ## Running it
///
/// It reads **its own** credential, not the round-trip suites' token, because
/// creating and deleting repositories is a wider permission than any other live
/// suite needs — a fine-grained PAT needs **Administration: write** on top of
/// Contents, and a classic PAT needs `delete_repo`, which `repo` does not imply.
///
/// ```bash
/// export GITHUB_TEST_ADMIN_TOKEN=…        # repo + delete_repo, or fine-grained
/// dart test test/woneprpb37_fresh_repository_live_test.dart
/// ```
///
/// **Which credential.** This is the one suite whose requirement is
/// **account**-level rather than repository-level: it creates and deletes
/// whole repositories, so a fine-grained PAT needs Administration: write on
/// the *account* and a classic PAT needs `delete_repo` **on top of** `repo`
/// (which does not imply it). That permission sits on a token exactly one
/// suite reads, `GITHUB_TEST_ADMIN_TOKEN`: on the shared token every
/// credentialed machine could delete repositories, and configuring the shared
/// token is not agreeing to have a test create repositories in the account —
/// configuring this one is. A classic token lacking `delete_repo` is refused
/// **before anything is created**, since it would make a repository it cannot
/// then remove. See `package:tom_test_support/github_live.dart`.
///
/// Every repository is private, named `webwork-live-bootstrap-<epoch-ms>`, and
/// deleted in `tearDown`. A deletion failure is **raised**, not swallowed: an
/// abandoned repository is permanent clutter in a real account.
///
/// `GITHUB_TEST_REPO` is deliberately unused — the repositories are made here.
///
/// It still takes the [LiveGitHubLock] the other live suites hold — a ref in
/// the scratch repository, so it serialises across machines. Its own
/// repositories cannot be raced by anyone, but the *token* is shared, and two
/// live suites hammering one token is what widens GitHub's read-your-writes
/// window into the intermittent failures woneprpb38 removed. The library
/// timeout is what lets `setUpAll` queue for the lock rather than failing on
/// the 30-second default while it waits its turn.
@Timeout(Duration(minutes: 30))
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/github_live.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-0000000000b1';
const idIntro = '7f3c9e21-2222-4a5b-8c6d-0000000000b2';

final t0 = DateTime.utc(2026, 7, 28, 9);

/// The message a Webwork device's [TomGitHubStorage] gives the initializing
/// commit.
///
/// Pinned as a literal because it is what tells a bootstrap commit from a save
/// commit in a history that has both, and counting bootstraps is the whole of
/// [WONEPRPB37-L3]'s question.
const bootstrapMessage = 'webwork: initialize repository';

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Fresh Handbook',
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
    content: {'text': 'The very first save.'},
  ));
  return doc;
}

WebworkDocument withIntro(WebworkDocument doc, String text, {required DateTime at}) {
  final section = doc.sections[idIntro]!;
  return WebworkDocument.of(
    rootId: doc.rootId,
    preferences: doc.preferences.clone(),
    sections: [
      for (final other in doc.sections.values)
        if (other.id == idIntro)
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
  final adminToken = tomGitHubRepoAdminToken;
  if (adminToken == null) {
    registerLiveSkip(
      'WONEPRPB37-BOOTSTRAP',
      'the fresh-repository bootstrap',
      tokenVar: tomGitHubRepoAdminTokenVar,
      because: 'This suite creates and deletes whole repositories in the '
          "token's own account, which needs Administration: write on a "
          'fine-grained PAT (or repo + delete_repo on a classic one), on a '
          'token of its own',
    );
    return;
  }
  final token = adminToken;

  late GitHubApiClient admin;
  late LiveGitHubLock lock;
  // Set only once the lock and client exist: a refused credential fails in
  // `setUpAll` before either is made, and the teardown must not then turn one
  // clear failure into two by touching an uninitialised `late`.
  var acquired = false;

  setUpAll(() async {
    // Before anything is created: a classic token without `delete_repo` would
    // make a repository here and then be unable to remove it.
    final credential = await probeGitHubCredential(token);
    if (credential != null) {
      // ignore: avoid_print
      print('repo-admin credential: ${credential.describe()}');
      final refusal = tomGitHubRepoAdminRefusal(credential);
      if (refusal != null) fail(refusal);
    }
    lock = await LiveGitHubLock.acquire('woneprpb37-bootstrap');
    admin = GitHubApiClient(token: token);
    acquired = true;
  });
  tearDownAll(() async {
    if (!acquired) return;
    admin.close();
    await lock.release();
  });

  /// A brand-new empty repository, removed again when the test ends.
  Future<GitHubScratchRepository> freshRepository() async {
    final scratch =
        await GitHubScratchRepository.create(admin, purpose: 'bootstrap');
    addTearDown(scratch.dispose);
    return scratch;
  }

  /// A backend and a store over their own client, closed with the test.
  ({TomGitHubStorage storage, WebworkDocumentStore store}) device() {
    final storage = TomGitHubStorage(
      tokens: TomInMemoryTokenSource([
        TomToken(host: TomGitHubStorage.host, secret: token),
      ]),
      commitMessagePrefix: webworkCommitMessagePrefix,
    );
    final store = WebworkDocumentStore(
      backends: [storage],
      codecs: const [WebworkBundleDocumentCodec()],
    );
    addTearDown(store.close);
    return (storage: storage, store: store);
  }

  /// Waits until [branch] reports [expected] commits, then returns the chain.
  ///
  /// A thin binding of the shared [settleCommitCount] to this suite's admin
  /// client and per-test repository — a settle at the seam between a write and
  /// the read that depends on it, never inside an assertion.
  Future<List<GitHubGitCommit>> settleAt(
    GitHubScratchRepository scratch,
    String branch,
    int expected,
  ) =>
      settleCommitCount(
        admin,
        owner: scratch.owner,
        repo: scratch.repo,
        branch: branch,
        expected: expected,
      );

  group('woneprpb37 first save into a repository that has never been committed to', () {
    test(
        'WONEPRPB37-L1: a repository with no commits reads as empty, then one '
        'save initializes it and lands the document [0905]', () async {
      final scratch = await freshRepository();
      final locator = scratch.locator('handbook.webwork');
      final d = device();

      // The read a user's first "open workspace" makes. A repository with no
      // refs answers the ref read with a 409, not a 404, and anything other
      // than "nothing there" makes pointing Webwork at a fresh repo fail before
      // the user has done anything at all.
      expect(await d.storage.headOf(locator), isNull);

      final result = await d.store.create(locator, sampleDoc(), now: t0);
      expect(result.head, isNotNull);
      expect(result.attempts, 1,
          reason: 'the bootstrap is not a lost race — no retry is spent on it');

      // Two commits, in this order: the document save on top of the
      // initializing commit. The document is deliberately *not* smuggled into
      // the initializing commit, so "a save is one commit" survives the one
      // state in which the backend legitimately makes a second.
      final chain = await settleAt(scratch, scratch.declaredDefaultBranch, 2);
      expect(chain, hasLength(2));
      expect(chain.last.message, bootstrapMessage);
      expect(chain.first.message, isNot(bootstrapMessage));
      expect(chain.last.parentShas, isEmpty,
          reason: 'the initializing commit is the root of the history');

      // The question the fake could only encode: the branch that appears is the
      // one GitHub *declared*, not `main` by assumption. Whether this can tell
      // the two apart depends on the account's default branch setting, which a
      // test cannot change — see question 1 in the library doc.
      expect(
        await gitHubHeadOrNull(
          admin,
          owner: scratch.owner,
          repo: scratch.repo,
          branch: scratch.declaredDefaultBranch,
        ),
        chain.first.sha,
      );

      await settleObject(d.storage, locator, expected: result.head);
      final reopened = await d.store.open(locator);
      expect(reopened.document.sections[idIntro]!.content['text'],
          'The very first save.');
      expect(reopened.head, result.head);
    }, timeout: const Timeout(Duration(minutes: 4)));

    test(
        'WONEPRPB37-L2: a locator naming a non-default branch gets its own root '
        'commit, and the default branch keeps only the initializing one [0905]',
        () async {
      final scratch = await freshRepository();
      const branch = 'documents';
      final locator = scratch.locator('handbook.webwork', branch: branch);
      final d = device();

      final result = await d.store.create(locator, sampleDoc(), now: t0);
      expect(result.attempts, 1);

      // The bootstrap can only land on the default branch — an empty
      // repository's HEAD names a branch that does not exist yet, and that is
      // the only branch the contents API will create. So the named branch is
      // made afterwards by the ordinary create path, off no parent at all.
      final named = await settleAt(scratch, branch, 1);
      expect(named, hasLength(1));
      expect(named.single.message, isNot(bootstrapMessage));
      expect(named.single.parentShas, isEmpty,
          reason: 'the document branch is a second, unrelated history');

      final base = await gitHubCommitChain(
        admin,
        owner: scratch.owner,
        repo: scratch.repo,
        branch: scratch.declaredDefaultBranch,
      );
      expect(base, hasLength(1));
      expect(base.single.message, bootstrapMessage);

      // The consequence a user would notice: the document is on the branch they
      // named and on no other.
      expect(await d.storage.headOf(scratch.locator('handbook.webwork')), isNull,
          reason: 'the default branch holds the README and nothing else');

      await settleObject(d.storage, locator, expected: result.head);
      final reopened = await d.store.open(locator);
      expect(reopened.document.sections[idIntro]!.content['text'],
          'The very first save.');
    }, timeout: const Timeout(Duration(minutes: 4)));

    test(
        'WONEPRPB37-L3: a second device saving into the now-initialized '
        'repository does not bootstrap again [0905]', () async {
      final scratch = await freshRepository();
      final locator = scratch.locator('handbook.webwork');
      final first = device();
      final created = await first.store.create(locator, sampleDoc(), now: t0);
      await settleAt(scratch, scratch.declaredDefaultBranch, 2);

      // A *separate* backend instance, which is what makes this a live claim
      // rather than a repeat of WONEPRP11-03: the "this repository was empty"
      // fact is per-instance, so the second device re-probes and must find a
      // real ref where the first found a 409. Being separate is also why it
      // needs its own settle: a cold client learns about the commit from a
      // replica, and the chain depth the admin client just observed says
      // nothing about what this one can see.
      final second = device();
      await settleObject(second.storage, locator, expected: created.head);
      var open = await second.store.open(locator);
      final at = t0.add(const Duration(minutes: 1));
      open = handleWith(open, withIntro(open.document, 'Edited by the second device',
          at: at));
      final saved = await second.store.save(open, now: at);
      expect(saved.attempts, 1);

      final chain = await settleAt(scratch, scratch.declaredDefaultBranch, 3);
      expect(chain, hasLength(3));
      expect(
        chain.where((c) => c.message == bootstrapMessage),
        hasLength(1),
        reason: 'a repository is initialized once, by whoever found it empty',
      );

      await settleObject(first.storage, locator, expected: saved.head);
      final reopened = await first.store.open(locator);
      expect(reopened.document.sections[idIntro]!.content['text'],
          'Edited by the second device');
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
