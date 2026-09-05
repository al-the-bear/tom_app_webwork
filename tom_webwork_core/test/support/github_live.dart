/// The one place the live-GitHub suites resolve their credentials.
///
/// The workspace already has a convention for this — `tom_github_api`'s own
/// live tests read `GITHUB_TEST_TOKEN` and `GITHUB_TEST_REPO`, defaulting the
/// repository to a shared scratch repo — and there is no reason for Webwork to
/// invent a second pair of names. A developer who has configured one live
/// suite has configured them all; before this, a fully credentialed machine
/// still skipped every Webwork live test, which is the failure mode where a
/// suite is "green" because it never ran.
// intentionally-not-discovered: a helper the live-GitHub suites import; it
// declares the shared credential-guard test rather than a suite of its own.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';

/// Fine-grained PAT. Needs Contents: read & write, and — for the annotation
/// suite — Issues: read & write.
const githubTokenVar = 'GITHUB_TEST_TOKEN';

/// `owner/repo` of a scratch repository the token can write to.
const githubRepoVar = 'GITHUB_TEST_REPO';

/// Optional second repository, same owner, for the issue-transfer test.
const githubRepo2Var = 'GITHUB_TEST_REPO_2';

/// The workspace's shared scratch repository.
const defaultGitHubTestRepo = 'al-the-bear/tom_github_api_test';

/// The opt-in for suites that **create and delete whole repositories**.
///
/// A second gate rather than a wider default, because this is the one thing in
/// the live suite that needs a permission the rest does not: a fine-grained PAT
/// needs Administration: write, and a classic PAT needs `delete_repo` on top of
/// `repo` (which does not imply it — see [GitHubApiClient.deleteRepository]).
/// A developer who configured [githubTokenVar] for the ordinary round-trip
/// suites has *not* thereby agreed to let a test create repositories in their
/// account, so the agreement is asked for separately.
const githubRepoAdminVar = 'WEBWORK_REPO_ADMIN_TEST';

/// Whether [githubRepoAdminVar] says yes. `0` is a no, so the variable can be
/// left set-but-off in a shell profile.
bool get githubRepoAdminEnabled {
  final value = Platform.environment[githubRepoAdminVar];
  return value != null && value.isNotEmpty && value != '0';
}

/// Credentials for a live GitHub suite, or null when none are configured.
class GitHubLiveConfig {
  final String repo;
  final String token;
  final String? repo2;

  const GitHubLiveConfig({
    required this.repo,
    required this.token,
    this.repo2,
  });

  /// Reads the environment, or returns null when [githubTokenVar] is unset.
  ///
  /// Only the token gates the suite: the repository has a workspace default,
  /// and a token is the thing that cannot have one.
  static GitHubLiveConfig? fromEnvironment() {
    final token = Platform.environment[githubTokenVar];
    if (token == null || token.isEmpty) return null;
    final repo = Platform.environment[githubRepoVar];
    final repo2 = Platform.environment[githubRepo2Var];
    return GitHubLiveConfig(
      repo: (repo == null || repo.isEmpty) ? defaultGitHubTestRepo : repo,
      token: token,
      repo2: (repo2 == null || repo2.isEmpty) ? null : repo2,
    );
  }
}

/// Registers the single placeholder test that explains why a live suite did
/// not run, so an unconfigured machine reports "skipped", not "passed".
///
/// [extraVars] names any gate beyond the token, and [because] says what the
/// extra gate is protecting against. Both appear in the skip reason: a suite
/// that is silently off is indistinguishable from one that passed, and a suite
/// whose second gate is unexplained gets switched on by whoever reads the name
/// and guesses.
void registerLiveSkip(
  String id,
  String what, {
  List<String> extraVars = const [],
  String? because,
}) {
  final gates = [githubTokenVar, ...extraVars].join(' and ');
  test(
    '$id: skipped — set $gates to run $what [0728]',
    () {},
    skip: 'set $gates (and optionally $githubRepoVar, '
        'default $defaultGitHubTestRepo) to enable'
        '${because == null ? '' : '. $because'}',
  );
}

/// One request as the counting client saw it.
class GitHubRequestRecord {
  final String method;

  /// The path with the numeric segments folded to `#`, so
  /// `/repos/o/r/issues/412` and `/repos/o/r/issues/9` are one bucket. Counting
  /// *shapes* is the point: "how many issue reads did that flush cost" is the
  /// question, not which issues they were.
  final String shape;

  final int status;
  final Duration elapsed;

  const GitHubRequestRecord({
    required this.method,
    required this.shape,
    required this.status,
    required this.elapsed,
  });

  @override
  String toString() => '$method $shape → $status (${elapsed.inMilliseconds} ms)';
}

/// An [http.Client] that records every request the API client makes.
///
/// A store's request cost is not readable from its source: one `listAllIssues`
/// is one request or four depending on how many issues the repository holds,
/// and a retry is invisible above the HTTP layer entirely. Both are exactly
/// what a quota measurement is about, so the count has to be taken here — below
/// the pagination loop and below the retry policy — rather than by counting API
/// calls in the store.
class CountingHttpClient extends http.BaseClient {
  final http.Client _inner;
  final List<GitHubRequestRecord> requests = [];

  CountingHttpClient([http.Client? inner]) : _inner = inner ?? http.Client();

  /// Requests recorded since the last [reset].
  int get count => requests.length;

  /// How many requests answered `403`/`429` — the rate-limit pushback the
  /// retry policy then waited out. A non-zero count with a passing test *is*
  /// the proof that backoff works; zero means the exercise never provoked one.
  int get throttled =>
      requests.where((r) => r.status == 403 || r.status == 429).length;

  /// Requests grouped by `METHOD shape`, highest count first.
  Map<String, int> get byShape {
    final counts = <String, int>{};
    for (final r in requests) {
      counts['${r.method} ${r.shape}'] = (counts['${r.method} ${r.shape}'] ?? 0) + 1;
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {for (final e in sorted) e.key: e.value};
  }

  void reset() => requests.clear();

  /// A view of this client whose `close()` does nothing.
  ///
  /// The instrument is owned by the suite, but a `GitHubApiClient` closes the
  /// HTTP client it was handed — and `WebworkGitHubIssueAnnotationStore.dispose`
  /// closes its API client in turn. So a suite that measures several stores
  /// must lend the counter rather than give it away: without this, disposing
  /// the first store under test tears the instrument out from under every
  /// measurement after it, and the failure surfaces as a `Client is already
  /// closed` several tests downstream from its cause.
  http.Client get shared => _NonClosingClient(this);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final started = DateTime.now();
    final response = await _inner.send(request);
    requests.add(GitHubRequestRecord(
      method: request.method,
      shape: _shapeOf(request.url.path),
      status: response.statusCode,
      elapsed: DateTime.now().difference(started),
    ));
    return response;
  }

  @override
  void close() => _inner.close();

  static String _shapeOf(String path) => path
      .split('/')
      .map((s) => int.tryParse(s) == null ? s : '#')
      .join('/');
}

/// Delegates everything but ownership. See [CountingHttpClient.shared].
class _NonClosingClient extends http.BaseClient {
  final http.Client _inner;

  _NonClosingClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    // Deliberately nothing: the borrower does not own the instrument.
  }
}

/// A prefix unique to this run, so two developers — or a developer and CI —
/// can point at the same scratch repository without racing each other.
String liveRunPrefix() =>
    'webwork-test/${DateTime.now().toUtc().millisecondsSinceEpoch}';

/// A throwaway branch that one live suite owns for the length of its run.
///
/// The live suites already address distinct *paths*, but a path is not the
/// unit a write races on: every commit rewrites the branch ref, so suites
/// sharing a branch have every commit of each racing every commit of the
/// others. `dart test` runs test files concurrently, so that is the default
/// arrangement, and it is not a property any of these suites is trying to
/// measure — it just spends their compare-and-swap retry budget on each other
/// and makes their cleanup commits fail. Isolating the *ref* removes the
/// shared write unit, which makes the suites correct by construction rather
/// than correct-if-scheduled-right; the per-run prefix inside the branch still
/// keeps two machines apart.
///
/// Disposing drops the whole branch, so a suite needs no per-document cleanup:
/// the commits it made become unreachable in one request instead of one
/// deletion commit per document.
class GitHubLiveBranch {
  final GitHubApiClient client;
  final String owner;
  final String repo;

  /// The branch name. No `/` in it — a `github:` locator carries the branch on
  /// its `owner/repo@branch` segment, so a slash would be read as a path.
  final String name;

  const GitHubLiveBranch({
    required this.client,
    required this.owner,
    required this.repo,
    required this.name,
  });

  /// Branches the repository's default branch, creating the repository's very
  /// first commit if it has none.
  ///
  /// A repository with zero commits has no refs at all and refuses **every**
  /// git-data write with a 409 — you cannot create so much as a blob in it.
  /// That is a GitHub rule, not a Webwork one, so the bootstrap goes through
  /// the contents API, which is the one endpoint that can make an initial
  /// commit.
  static Future<GitHubLiveBranch> create(
    GitHubApiClient client, {
    required String repoSlug,
    required String suite,
  }) async {
    final slash = repoSlug.indexOf('/');
    final owner = repoSlug.substring(0, slash);
    final repo = repoSlug.substring(slash + 1);
    final base = await client.getDefaultBranch(owner: owner, repo: repo);

    var sha = await gitHubHeadOrNull(client, owner: owner, repo: repo, branch: base);
    if (sha == null) {
      await client.contents.writeFile(
        owner: owner,
        repo: repo,
        path: 'README.md',
        message: 'webwork live tests: initial commit',
        bytes: Uint8List.fromList(
          'Scratch repository for Webwork live tests.\n'.codeUnits,
        ),
        branch: base,
      );
      sha = await gitHubHeadOrNull(
        client,
        owner: owner,
        repo: repo,
        branch: base,
      );
    }

    final name = 'webwork-live-$suite-'
        '${DateTime.now().toUtc().millisecondsSinceEpoch}';
    await client.git.createRef(
      owner: owner,
      repo: repo,
      ref: 'heads/$name',
      sha: sha!,
    );
    return GitHubLiveBranch(
      client: client,
      owner: owner,
      repo: repo,
      name: name,
    );
  }

  /// `github:<owner>/<repo>@<branch>/<path>` for a document on this branch.
  String locator(String path) => 'github:$owner/$repo@$name/$path';

  /// Drops the branch. Best effort — an abandoned branch on a scratch
  /// repository is untidy, not harmful, and a failure here must not mask the
  /// test failure that caused it.
  Future<void> dispose() async {
    try {
      await client.git
          .deleteRef(owner: owner, repo: repo, ref: 'heads/$name');
    } on GitHubException {
      // Ignored, deliberately: see above.
    }
  }
}

/// The commit a branch points at, or null when it has none.
///
/// "None" arrives in two shapes and both mean the same thing to a reader: a 404
/// for a branch that does not exist, and a **409** for a repository that has no
/// commits at all and therefore no refs to look the branch up among. Telling
/// them apart is a *writer's* problem (an empty repository refuses every
/// git-data write, not just the ref update), which is why the storage backend
/// keeps the distinction and this helper does not.
Future<String?> gitHubHeadOrNull(
  GitHubApiClient client, {
  required String owner,
  required String repo,
  required String branch,
}) async {
  try {
    final ref =
        await client.git.getRef(owner: owner, repo: repo, ref: 'heads/$branch');
    return ref.sha;
  } on GitHubNotFoundException {
    return null;
  } on GitHubException catch (error) {
    if (error.statusCode == 409) return null;
    rethrow;
  }
}

/// Every commit reachable from [branch] along **first parents**, newest first.
///
/// This is how a live test counts commits without a `listCommits` endpoint —
/// and counting them is not decoration: "a save is one commit" is the claim the
/// whole backend rests on, and the bootstrap path is the one place a second
/// commit legitimately appears. A chain rather than a count so a caller can
/// also say *which* commit is which; [limit] is a runaway guard, and exceeding
/// it is a bug in the caller's expectation, not a longer history.
Future<List<GitHubGitCommit>> gitHubCommitChain(
  GitHubApiClient client, {
  required String owner,
  required String repo,
  required String branch,
  int limit = 20,
}) async {
  var sha =
      await gitHubHeadOrNull(client, owner: owner, repo: repo, branch: branch);
  final chain = <GitHubGitCommit>[];
  while (sha != null && chain.length < limit) {
    final commit = await client.git.getCommit(owner: owner, repo: repo, sha: sha);
    chain.add(commit);
    sha = commit.parentShas.isEmpty ? null : commit.parentShas.first;
  }
  return chain;
}

/// A repository this run **created**, and will delete again.
///
/// [GitHubLiveBranch] isolates a run inside a repository that already exists;
/// this is for the one thing that cannot be tested inside such a repository at
/// all — the state of having *no commits*. A branch cannot be emptied back into
/// it, so the fixture has to be a whole repository.
///
/// Gated on [githubRepoAdminVar]: see there for why the ordinary live-suite
/// credential is not enough.
class GitHubScratchRepository {
  final GitHubApiClient client;
  final String owner;
  final String repo;

  /// The default branch GitHub **declared** for this repository while it still
  /// had no commits — the account's new-repository default, whatever it is.
  ///
  /// Recorded at creation because it is the thing a bootstrap assertion has to
  /// compare against, and it can only be read before the bootstrap: afterwards
  /// the branch exists, and "the branch that exists" would be established by
  /// the write rather than by the declaration.
  final String declaredDefaultBranch;

  const GitHubScratchRepository({
    required this.client,
    required this.owner,
    required this.repo,
    required this.declaredDefaultBranch,
  });

  String get slug => '$owner/$repo';

  /// Creates a **private, uninitialized** repository owned by the token's own
  /// account, and waits until GitHub answers for it.
  ///
  /// `autoInit: false` is the entire point: it leaves the repository with no
  /// commits and hence no refs, which is the state a first-run bootstrap has to
  /// survive. The readiness poll is not a workaround for a flaky assertion — it
  /// is part of "create a repository", because `POST /user/repos` returns
  /// before every replica can answer `GET /repos/{owner}/{repo}`, and the first
  /// thing the storage backend does is read the default branch.
  static Future<GitHubScratchRepository> create(
    GitHubApiClient client, {
    required String purpose,
  }) async {
    final name = 'webwork-live-$purpose-'
        '${DateTime.now().toUtc().millisecondsSinceEpoch}';
    final created = await client.createUserRepository(
      name: name,
      description: 'Throwaway repository for a Webwork live test. '
          'Safe to delete.',
      private: true,
      autoInit: false,
    );
    final scratch = GitHubScratchRepository(
      client: client,
      owner: created.owner,
      repo: created.name,
      declaredDefaultBranch: created.defaultBranch,
    );
    await scratch._awaitVisible();
    return scratch;
  }

  /// `github:<owner>/<repo>[@<branch>]/<path>` for a document in here.
  String locator(String path, {String? branch}) =>
      'github:$owner/$repo${branch == null ? '' : '@$branch'}/$path';

  /// Deletes the repository. **Not** best effort.
  ///
  /// Unlike [GitHubLiveBranch.dispose], a failure here is raised: an abandoned
  /// branch on a scratch repository is untidy, but an abandoned *repository* is
  /// permanent clutter in a real account, and a token that can create them and
  /// not remove them is a misconfiguration the suite must report rather than
  /// accumulate. Registered through `addTearDown`, so a raised failure is
  /// reported alongside the test's own rather than in place of it.
  Future<void> dispose() =>
      client.deleteRepository(owner: owner, repo: repo);

  Future<void> _awaitVisible() async {
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    Object? last;
    while (DateTime.now().isBefore(deadline)) {
      try {
        await client.getRepository(owner: owner, repo: repo);
        return;
      } on GitHubNotFoundException catch (error) {
        last = error;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    throw StateError(
      'GitHub never answered for the repository it said it created ($slug) '
      'within 30 s; last answer: $last',
    );
  }
}
