/// woneprpc72 — what an issue's `updated_at` does and does not witness.
///
/// The cheapest way to drop an edit-flush from 4 requests to 3 would be for
/// `_reconcile` to skip its comment-thread read when it can prove the thread
/// unchanged. It already holds a candidate proof: the issue's `updated_at`,
/// from the request immediately before, costing nothing extra.
///
/// **The proof does not hold, and this suite is why.** Measured against real
/// GitHub: creating a comment bumps the issue's `updated_at`, deleting one
/// bumps it, and **editing one does not**. A store trusting the stamp would
/// therefore never see a corrected comment — and for the Issues backend
/// `_reconcile`'s read is the only refresh there is, so "never" is literal.
///
/// It is a live suite rather than a note because it is a claim about a service
/// this repository does not control. GitHub may change it; if it ever does,
/// this is the thing that notices, and the saving becomes available.
///
/// The granularity matters too and is asserted: `updated_at` is stated to the
/// **second**, so the edits here are separated by three of them. Without that
/// gap the first run of this measurement was ambiguous — a create and an edit
/// inside one second are indistinguishable from an edit that does nothing.
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…              # Issues: read & write
/// dart test test/woneprpc72_updated_at_live_test.dart
/// ```
///
/// **Which credential.** The requirement is **Issues: read & write** on that one repository —
/// a permission set, not a kind of token. Exercised under the fleet's
/// **classic** PAT (`ghp_` carrying `repo`, measured by `woneprpb22`); this
/// suite creates no branch, so `GitHubLiveBranch`'s scope refusal does not
/// reach it. A fine-grained PAT with the same permission should also work and
/// has **not** been tried — this fleet has never held one. See
/// `package:tom_test_support/github_live.dart` for the whole contract.
///
/// **Serialised against every other live suite** (woneprpc80). They share one
/// repository, one hourly quota and one 30/minute search budget, so they may
/// not run together.
///
/// The serialisation is the **runner's**: `tool/run_live_tests.dart` passes
/// `--concurrency=1`. It has to be, because a suite that queues inside its own
/// `setUpAll` is charged for the wait against a budget it does not control —
/// measured, a library `@Timeout` does not bound `setUpAll` at all, so the
/// annotation below buys this suite nothing to queue in. It is here for this
/// suite's own long tests and for nothing else.
///
/// [LiveGitHubLock] is still taken, as the guard for every path that is not the
/// runner: a plain `dart test` over the package starts the live suites together
/// whenever a credential is in the environment, and a second machine using the
/// same token starts its own. The lock is a ref in the scratch repository, taken
/// and heartbeated by fast-forward pushes, so it serialises suites **across
/// hosts**, not only within one. Queueing there is correct but can outlast a
/// `setUpAll`; a loud timeout is the acceptable failure, two suites on one
/// repository is not.
@Timeout(Duration(minutes: 30))
library;

import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';

import 'support/github_live.dart';

/// Long enough that two writes cannot share a `updated_at` second.
const _gap = Duration(seconds: 3);

void main() {
  final config = TomGitHubLiveConfig.fromEnvironment();
  if (config == null) {
    registerLiveSkip(
      'WONEPRPC72-LIVE',
      'the issue `updated_at` witness measurement',
    );
    return;
  }

  final owner = config.repo.split('/')[0];
  final name = config.repo.split('/')[1];

  // Serialised against every other live suite (woneprpc80): they share one
  // repository, one hourly quota and one 30/minute search budget.
  late LiveGitHubLock lock;
  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprpc72-updated-at');
  });
  tearDownAll(() => lock.release());

  test('WONEPRPC72-L1: a comment edit leaves the issue stamp untouched, so it '
      'cannot witness the thread [0921]', () async {
    final api = GitHubApiClient(token: config.token);
    addTearDown(api.close);

    final issue = await api.createIssue(
      owner: owner,
      repo: name,
      title: 'woneprpc72 updated_at witness',
      body: 'Opened by the woneprpc72 live suite; closed on the way out.',
    );
    addTearDown(
      () => api.updateIssue(
        owner: owner,
        repo: name,
        number: issue.number,
        state: 'closed',
      ),
    );

    Future<DateTime> stamp() async => ((await api.getIssue(
      owner: owner,
      repo: name,
      number: issue.number,
    ))).updatedAt;

    final beforeCreate = await stamp();
    final comment = await api.addComment(
      owner: owner,
      repo: name,
      issueNumber: issue.number,
      body: 'one',
    );
    final afterCreate = await stamp();
    expect(
      afterCreate.isAfter(beforeCreate),
      isTrue,
      reason: 'creating a comment bumps the issue',
    );

    await Future<void>.delayed(_gap);
    await api.updateComment(
      owner: owner,
      repo: name,
      commentId: comment.id,
      body: 'one, revised',
    );
    final afterEdit = await stamp();
    expect(
      afterEdit,
      afterCreate,
      reason:
          'THE FINDING: editing a comment does not bump the issue, and '
          'the three-second gap rules out second-granularity masking it — '
          'so `updated_at` cannot prove a thread unchanged, and '
          '`_reconcile` keeps its read',
    );

    await Future<void>.delayed(_gap);
    await api.deleteComment(owner: owner, repo: name, commentId: comment.id);
    final afterDelete = await stamp();
    expect(
      afterDelete.isAfter(afterEdit),
      isTrue,
      reason:
          'deleting one does bump it — which is what makes the edit '
          'case a gap in the witness rather than the stamp being inert',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
