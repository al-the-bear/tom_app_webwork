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
void registerLiveSkip(String id, String what) {
  test(
    '$id: skipped — set $githubTokenVar to run $what [0728]',
    () {},
    skip: 'set $githubTokenVar (and optionally $githubRepoVar, '
        'default $defaultGitHubTestRepo) to enable',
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

    var sha = await _headOf(client, owner, repo, base);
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
      sha = await _headOf(client, owner, repo, base);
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

  static Future<String?> _headOf(
    GitHubApiClient client,
    String owner,
    String repo,
    String branch,
  ) async {
    try {
      final ref =
          await client.git.getRef(owner: owner, repo: repo, ref: 'heads/$branch');
      return ref.sha;
    } on GitHubNotFoundException {
      return null;
    } on GitHubException catch (error) {
      // 409 "Git Repository is empty." — no commits, hence no refs.
      if (error.statusCode == 409) return null;
      rethrow;
    }
  }
}
