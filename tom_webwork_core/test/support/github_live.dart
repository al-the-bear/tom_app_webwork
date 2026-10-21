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

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';

import 'package:tom_test_support/github_live.dart';

export 'package:tom_test_support/github_live.dart';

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
  String tokenVar = tomGitHubTokenVar,
}) {
  test(
    '$id: skipped — '
    '${tomLiveSkipTitle(what, extraVars: extraVars, tokenVar: tokenVar)} [0728]',
    () {},
    skip: tomLiveSkipReason(
        extraVars: extraVars, because: because, tokenVar: tokenVar),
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

  /// The request as it left the client — the full URL, every header, and the
  /// body bytes — kept so a suite can assert what a request did **not** carry.
  ///
  /// The counting fields above answer "how much did this cost"; these answer
  /// "what did this say", which is the question D28 §9's "keys never leave the
  /// device" turns into once it is asked of a wire rather than of a design.
  final Uri url;
  final Map<String, String> headers;
  final Uint8List body;

  const GitHubRequestRecord({
    required this.method,
    required this.shape,
    required this.status,
    required this.elapsed,
    required this.url,
    required this.headers,
    required this.body,
  });

  /// Whether [needle] appears anywhere in this request — the URL, a header
  /// value, the body, **or the decoded form of any base64 `content` field the
  /// body carries**.
  ///
  /// The last clause is what makes the check honest for a storage client: a
  /// blob is uploaded as `{"content": "<base64>", "encoding": "base64"}`, so a
  /// secret that had been written into a container would sit in the body
  /// base64-encoded at an alignment a plain substring search would miss two
  /// times in three. Decoding the field and searching the bytes is the only
  /// search that could actually find it.
  bool mentions(String needle) {
    if (url.toString().contains(needle)) return true;
    if (headers.values.any((v) => v.contains(needle))) return true;
    final text = latin1.decode(body);
    if (text.contains(needle)) return true;
    for (final decoded in _base64Contents(text)) {
      if (latin1.decode(decoded).contains(needle)) return true;
    }
    return false;
  }

  /// Every base64-encoded `content` value in a JSON body, decoded.
  ///
  /// Tolerant on purpose: a body that is not JSON, or JSON whose `content` is
  /// not base64, contributes nothing rather than failing the search — the
  /// method is a search, and a search that throws on the requests it cannot
  /// read would report absence for exactly the ones it did not look at.
  static Iterable<Uint8List> _base64Contents(String text) sync* {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return;
    }
    final queue = <Object?>[json];
    while (queue.isNotEmpty) {
      final node = queue.removeLast();
      if (node is Map) {
        final content = node['content'];
        if (content is String && node['encoding'] == 'base64') {
          try {
            yield base64.decode(content.replaceAll('\n', ''));
          } on FormatException {
            // Not base64 after all; nothing to search.
          }
        }
        queue.addAll(node.values);
      } else if (node is List) {
        queue.addAll(node);
      }
    }
  }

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

  /// The records that mention [needle] anywhere — see
  /// [GitHubRequestRecord.mentions]. Empty is the assertion a secret-handling
  /// suite wants; non-empty names the offending requests rather than a count.
  List<GitHubRequestRecord> mentioning(String needle) =>
      requests.where((r) => r.mentions(needle)).toList();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    // The body has to be read to be recorded, and reading a `BaseRequest`'s
    // stream spends it — so the request that goes on the wire is a rebuilt
    // one carrying the same bytes. The common case never pays for that: the
    // API client only ever issues `http.Request`, whose bytes are readable
    // without consuming anything.
    final Uint8List body;
    final http.BaseRequest forwarded;
    if (request is http.Request) {
      body = request.bodyBytes;
      forwarded = request;
    } else {
      body = await request.finalize().toBytes();
      forwarded = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = body
        ..followRedirects = request.followRedirects
        ..maxRedirects = request.maxRedirects
        ..persistentConnection = request.persistentConnection;
    }
    final started = DateTime.now();
    final response = await _inner.send(forwarded);
    requests.add(GitHubRequestRecord(
      method: request.method,
      shape: _shapeOf(request.url.path),
      status: response.statusCode,
      elapsed: DateTime.now().difference(started),
      url: request.url,
      headers: Map.unmodifiable(request.headers),
      body: body,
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

/// Classifies [token] from the headers of one authenticated request, or null
/// when the probe itself failed.
///
/// `GET /user` costs the core budget and returns the login; the headers are
/// the point, and the client reads them (`GitHubApiClient.credential`), so
/// no suite holds an `http.Client` of its own for one header any more. A probe that FAILS is not a refusal — a network blip, or an
/// endpoint that stops echoing the header, must not stop a live run that would
/// otherwise work. A contract is enforced on what was learned, never on the
/// absence of learning. Shared by every credential preflight so there is one
/// probe, not one per gate.
Future<TomGitHubCredentialClass?> probeGitHubCredential(String token) async {
  final client = GitHubApiClient(token: token);
  try {
    return TomGitHubCredentialClass(await client.credential());
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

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

  /// Probes the credential once per process and refuses a token wider than the
  /// live contract.
  ///
  /// Here rather than in each suite's `setUpAll` because this is the one call
  /// **every** writing live suite makes first — a check each suite has to
  /// remember is a check the tenth suite will not have.
  ///
  /// One extra request per process, to `GET /` (the API root), which is the
  /// cheapest authenticated endpoint there is: it is not rate-limited against
  /// the core budget and returns no repository data. The headers are the point,
  /// not the body.
  ///
  /// A probe that FAILS is not a refusal — a network blip, or an endpoint that
  /// stops echoing the header, must not stop a live run that would otherwise
  /// work. The contract is enforced on what was learned, never on the absence
  /// of learning.
  static Future<void> _assertCredentialScope() async {
    if (_credentialChecked) return;
    _credentialChecked = true;
    // The environment's token rather than the client's: `GitHubApiClient` does
    // not expose the credential it holds, and the contract this enforces is
    // about `GITHUB_TEST_TOKEN` specifically — it is the variable a developer
    // sets, and the one the refusal tells them how to replace.
    final token = TomGitHubLiveConfig.fromEnvironment()?.token;
    if (token == null) return;
    final credential = await probeGitHubCredential(token);
    if (credential == null) return;
    // ignore: avoid_print
    print('live credential: ${credential.describe()}');
    final refusal = tomGitHubCredentialRefusal(
      credential,
      wideAllowed: tomWideTokenAllowed,
    );
    if (refusal != null) fail(refusal);
    if (credential.reachesEveryRepository) {
      // ignore: avoid_print
      print('live credential: WIDE, accepted because $tomWideTokenVar is '
          'set — every repository this account can reach is writable by these '
          'suites.');
    }
  }

  static bool _credentialChecked = false;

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
    await _assertCredentialScope();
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

// ── Settling a read after a write ────────────────────────────────────────────

/// How long a live suite waits for GitHub to serve back something it just
/// wrote, before declaring that the remote has not converged.
///
/// **One constant for every settle**, because "settled" is a property of the
/// remote, not of the caller: two suites disagreeing about how long GitHub is
/// allowed to take would mean one of them is measuring the other's patience.
/// Thirty seconds is far beyond anything observed (a replica normally catches
/// up inside two), so exceeding it is a finding rather than a slow day.
const liveSettleTimeout = Duration(seconds: 30);

/// Above this, a settle that **succeeded** says what it cost.
///
/// The settles are silent on success, so a run in which every one needed
/// twelve seconds and a run in which every one returned on the first read look
/// identical — and a read-your-writes window that is widening shows up first as
/// a [liveSettleTimeout] failure, with no earlier signal that it had been
/// creeping toward it. Two seconds is above the ordinary case (a replica
/// normally catches up inside two) and far below the deadline. The line is an
/// observation, not a warning: colouring a slow settle as a fault teaches
/// people to filter it.
const liveSettleSlowAfter = Duration(seconds: 2);

/// The shared poll cadence behind every settle helper.
///
/// Backoff rather than a fixed interval so the common case — visible on the
/// first or second look — costs almost nothing, while a genuinely lagging
/// replica is not hammered for thirty seconds.
class _Settle {
  static const _first = Duration(milliseconds: 200);
  static const _cap = Duration(seconds: 2);

  final DateTime _deadline;
  final DateTime _started = DateTime.now();
  Duration _delay = _first;
  int attempts = 0;

  _Settle(Duration timeout) : _deadline = DateTime.now().add(timeout);

  /// Says what a successful settle cost, once, when it took longer than
  /// [slowAfter]; silent otherwise. [what] names what was waited for.
  void reportIfSlow(String what, Duration slowAfter) {
    if (elapsed <= slowAfter) return;
    // ignore: avoid_print — the observation is the point of this line.
    print('live settle: $what became visible after $spent');
  }

  Duration get elapsed => DateTime.now().difference(_started);

  bool get expired => !DateTime.now().isBefore(_deadline);

  Future<void> wait() async {
    attempts++;
    await Future<void>.delayed(_delay);
    final next = _delay * 1.5;
    _delay = next > _cap ? _cap : next;
  }

  String get spent => '${attempts + 1} reads over '
      '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

/// The one poll loop behind every settle helper.
///
/// Reads with [read] until [done] accepts the value, backing off between
/// looks; fails with [describeFailure]'s message at [timeout], and on success
/// reports the cost when it exceeded [slowAfter]. One loop, so the three
/// helpers cannot disagree about how a settle ends — the failure message and
/// the success report are both said here, from the same numbers.
Future<T> _settleUntil<T>({
  required String what,
  required Future<T> Function() read,
  required bool Function(T value) done,
  required String Function(T last, String spent) describeFailure,
  required Duration timeout,
  required Duration slowAfter,
}) async {
  final settle = _Settle(timeout);
  while (true) {
    final value = await read();
    if (done(value)) {
      settle.reportIfSlow(what, slowAfter);
      return value;
    }
    if (settle.expired) fail(describeFailure(value, settle.spent));
    await settle.wait();
  }
}

/// Waits until [reader] itself can see [expected] as the head of [locator].
///
/// **This is the seam helper**: it goes *between* a write and the read that
/// depends on it, never inside an assertion. GitHub's ref reads are served from
/// replicas and carry no read-after-write promise — not even for the client that
/// made the write, and least of all for a second one — so a device opening a
/// document another has just saved can legitimately not see it yet. That window
/// is not what the live suites measure; what happens after it is.
///
/// It polls through the **reader's own backend** rather than through an observer
/// client, because "the object is visible" is not a fact about the repository,
/// it is a fact about the client that is about to look: each backend keeps its
/// own ETag cache and tree snapshot, and confirming visibility on one client
/// establishes nothing about another. Polling here also leaves that client's
/// snapshot warm with the very tree the following read needs, so the settle and
/// the read cannot disagree.
///
/// Two observations are told apart because they are different claims:
///
/// * **null** — no object at that path yet. The branch or the commit has not
///   reached this client's replica; nothing contradicts [expected].
/// * **a different sha** — an object *is* there and it is not the one written.
///   Usually the previous revision on a lagging replica, but it can also be a
///   third party's commit, so the failure names it.
///
/// Both keep polling, and both fail loudly at [timeout] with the two shas named.
/// Nothing here retries an assertion: a settle that times out is a failure, and
/// a suite that fails after the head is confirmed has found a real bug.
Future<void> settleObject(
  TomStorage reader,
  String locator, {
  required String expected,
  Duration timeout = liveSettleTimeout,
  Duration slowAfter = liveSettleSlowAfter,
}) =>
    _settleUntil<String?>(
      what: locator,
      read: () => reader.headOf(locator),
      done: (observed) => observed == expected,
      describeFailure: (observed, spent) =>
          'GitHub never served the object this client is about to read.\n'
          '  locator:  $locator\n'
          '  expected: $expected\n'
          '  observed: ${observed == null ? '<nothing at that path yet — the '
              'commit has not reached this client>' : '$observed <a different '
              'object is there>'}\n'
          '  after:    $spent',
      timeout: timeout,
      slowAfter: slowAfter,
    );

/// Waits until [branch] reports a head other than [previous], and returns it.
///
/// The branch-level companion to [settleObject], for the claims a live suite
/// makes about the *history* rather than about a document: "one save is one
/// commit" is counted by walking the chain, and a chain read that still answers
/// with the pre-push sha reads as "the save produced no commit at all".
///
/// Deliberately not a general retry — the caller names the sha it expects to
/// have been superseded, so a commit that genuinely never landed still fails
/// rather than being waited out.
Future<String> settleBranchPast(
  GitHubApiClient client, {
  required String owner,
  required String repo,
  required String branch,
  required String previous,
  Duration timeout = liveSettleTimeout,
  Duration slowAfter = liveSettleSlowAfter,
}) async =>
    (await _settleUntil<String?>(
      what: 'branch $owner/$repo@$branch',
      read: () =>
          gitHubHeadOrNull(client, owner: owner, repo: repo, branch: branch),
      done: (head) => head != null && head != previous,
      describeFailure: (head, spent) =>
          'GitHub never moved the branch past the commit that was superseded.\n'
          '  branch:     $owner/$repo@$branch\n'
          '  superseded: $previous\n'
          '  observed:   ${head == null ? '<no such branch yet>' : '$head <still '
              'the superseded commit>'}\n'
          '  after:      $spent',
      timeout: timeout,
      slowAfter: slowAfter,
    ))!;

/// Waits until [branch]'s first-parent chain is at least [expected] long, and
/// returns it.
///
/// The shape the bootstrap suite needs, where the claim is about how many
/// commits a history has rather than about which document moved. Same deadline
/// and same cadence as the other two, so there is one answer to "how long is
/// GitHub allowed to take".
Future<List<GitHubGitCommit>> settleCommitCount(
  GitHubApiClient client, {
  required String owner,
  required String repo,
  required String branch,
  required int expected,
  Duration timeout = liveSettleTimeout,
  Duration slowAfter = liveSettleSlowAfter,
}) =>
    _settleUntil<List<GitHubGitCommit>>(
      what: 'history of $owner/$repo@$branch',
      read: () => gitHubCommitChain(
        client,
        owner: owner,
        repo: repo,
        branch: branch,
      ),
      done: (chain) => chain.length >= expected,
      describeFailure: (chain, spent) =>
          'GitHub never grew the history to the commits that were written.\n'
          '  branch:   $owner/$repo@$branch\n'
          '  expected: $expected commits\n'
          '  observed: ${chain.length} — '
          '${chain.map((c) => c.message).toList()}\n'
          '  after:    $spent',
      timeout: timeout,
      slowAfter: slowAfter,
    );

// ── Serialising the live suites ──────────────────────────────────────────────

/// The one lock every live GitHub suite holds while it runs — **on the remote**,
/// so it serialises suites across machines, not only within one.
///
/// The live suites isolate their *branches*, which removes the write race. What
/// they cannot isolate is what made them intermittent: two clients loading one
/// repository at once **widen its read-after-write window**, so each makes the
/// other's just-written objects take longer to become visible — measured at
/// HEAD, the suites pass alone and fail together in a subset that moves between
/// runs. That is a property of the *repository*, and some contention is wider
/// still: a secondary rate limit and the 30-a-minute search budget are
/// **account**-wide, so a suite that earns a limit refuses every other client
/// of the token. A lock scoped to one machine addresses only the case that was
/// first reproduced; two hosts — or a developer and a nightly job — sharing a
/// token would collide with the lock held on both sides and nothing looking
/// wrong.
///
/// So the lock is a ref, [ref], in the shared scratch repository, and the
/// arbitration is GitHub's own compare-and-swap. Taking a free lock is
/// `POST /git/refs` (refused with 422 if the ref exists). Every heartbeat is a
/// new commit whose parent is the holder's previous one, pushed **non-forced**:
/// GitHub accepts it only as a fast-forward, so a holder whose lock was taken
/// over learns so on its next beat. Breaking a lock that has stopped beating
/// is the same move from the other side — a commit on top of the stale head,
/// pushed non-forced — so of two waiters breaking at once exactly one succeeds.
/// Deleting a ref has no such guard, which is why nothing but the holder's own
/// release ever deletes it.
///
/// **Staleness is judged by the waiter's clock alone**: a lock is stale when
/// its head has not moved for [staleAfter] of the *waiter's* own observation.
/// No timestamp written on one host is compared with a clock on another.
///
/// The remote side costs little: the holder writes two git-data objects per
/// heartbeat, which are not content creation, and a waiter polls with
/// conditional reads, which are answered `304` and cost no primary quota.
class LiveGitHubLock {
  /// The ref every live suite contends for, in the scratch repository.
  static const ref = 'webwork-live/lock';

  /// How long a waiter must see the lock's head unchanged before breaking it.
  /// Several heartbeats, so a slow network or a busy machine does not lose it.
  static const staleAfter = Duration(minutes: 3);

  /// How often the holder moves the ref.
  static const heartbeat = Duration(seconds: 30);

  /// How often a waiter looks.
  static const poll = Duration(seconds: 5);

  /// How long a waiter waits before giving up.
  ///
  /// Under `package:test`'s own fixed bound (woneprpd98): `(setUpAll)` is
  /// killed at twelve minutes whatever is configured, and this was thirty —
  /// a wait the harness never let a waiter reach, so a queued suite died as
  /// `Test timed out after 12 minutes` with no word of whose run it had been
  /// waiting for. At eleven the lock gives up first, with its own sentence.
  /// Longer than the longest single live suite (measured under woneprpc80),
  /// because the whole point is to queue behind one.
  static const maxWait = Duration(minutes: 11);

  final GitHubApiClient _client;
  final bool _ownsClient;
  final String _owner;
  final String _repo;
  final String _treeSha;
  final String _label;
  String _head;
  bool _lost = false;
  bool _released = false;
  Timer? _pulse;

  LiveGitHubLock._(
    this._client,
    this._ownsClient,
    this._owner,
    this._repo,
    this._treeSha,
    this._label,
    this._head,
  );

  /// Whether a heartbeat found the lock taken over. A holder cannot abort its
  /// own suite from a timer, so this is reported rather than thrown.
  bool get lost => _lost;

  /// Takes the lock, waiting for whoever holds it.
  ///
  /// **This is the guard, not the schedule.** The sanctioned way to run the
  /// live suites is `tool/run_live_tests.dart`, which passes `--concurrency=1`
  /// and therefore never contends here *within one machine*. What this defends
  /// is every other path: a plain `dart test` with `TOM_LIVE` set by hand
  /// beside the credential (woneprpd97 — without it the suites skip and never
  /// reach this), and any second machine using the same token.
  ///
  /// Waiting here is correct and can be slow, and the slowness cannot be
  /// engineered away from inside a suite. **`setUpAll` is bounded by twelve
  /// minutes, fixed** (woneprpd98): `package:test_api`'s `Declarer` builds
  /// the `(setUpAll)` synthetic test with `_metadata.change(timeout: const
  /// Timeout(Duration(minutes: 12)))` — a *replacement*, so the library
  /// `@Timeout`, a `Timeout.factor`, the `--timeout` flag and a per-test
  /// `timeout:` are all overridden rather than ignored (which is why a
  /// 45-second `setUpAll` survives a 20-second library timeout, and why two
  /// suites died at exactly 12:00). Only `--ignore-timeouts` lifts it, and
  /// that lifts every timeout in the run. So a queueing suite cannot buy
  /// itself room, and the runner's `--concurrency=1` is the only schedule. A
  /// loud timeout on an unsanctioned path is the acceptable failure; two
  /// suites on one repository is not.
  ///
  /// [client] and [repoSlug] default to the live credential and scratch
  /// repository. The timings are parameters **only** so the lock can be tested
  /// against the fake server without real minutes passing; every live suite
  /// calls this with the defaults.
  static Future<LiveGitHubLock> acquire(
    String suite, {
    GitHubApiClient? client,
    String? repoSlug,
    Duration staleAfter = staleAfter,
    Duration heartbeat = heartbeat,
    Duration poll = poll,
    Duration maxWait = maxWait,
  }) async {
    final owns = client == null;
    final api = client ?? GitHubApiClient(token: _liveToken());
    final slug = repoSlug ?? _liveRepo();
    final owner = slug.split('/').first;
    final repo = slug.split('/').last;
    final label = '$suite host=${Platform.localHostname} pid=$pid';

    final blob = await api.git.createBlob(
      owner: owner,
      repo: repo,
      bytes: Uint8List.fromList(
          utf8.encode('Held by a Webwork live test run. Safe to delete only '
              'when no live test is running.\n')),
    );
    final tree = await api.git.createTree(
      owner: owner,
      repo: repo,
      entries: [GitHubTreeEntry(path: 'LOCK', sha: blob)],
    );
    Future<String> commitOn(List<String> parents) async => (await api.git
            .createCommit(
          owner: owner,
          repo: repo,
          message: '$label at=${DateTime.now().toUtc().toIso8601String()}',
          treeSha: tree.sha,
          parentShas: parents,
        ))
        .sha;

    final jitter = Random();
    final deadline = DateTime.now().add(maxWait);
    String? seen;
    var seenSince = DateTime.now();
    String? etag;
    while (true) {
      // A free lock: create the ref. 422 means somebody holds it.
      try {
        final first = await commitOn(const []);
        await api.git
            .createRef(owner: owner, repo: repo, ref: ref, sha: first);
        return LiveGitHubLock._(api, owns, owner, repo, tree.sha, label, first)
          .._start(heartbeat);
      } on GitHubValidationException {
        // Held. Fall through to watch it.
      }

      final read = await api.git.getRefConditional(
        owner: owner,
        repo: repo,
        ref: ref,
        ifNoneMatch: etag,
      ).then<GitHubConditional<GitHubGitRef>?>((r) => r,
          onError: (Object e) => e is GitHubNotFoundException ? null : throw e);
      if (read != null) {
        etag = read.etag ?? etag;
        final head = read.notModified ? seen : read.value!.sha;
        if (head != seen) {
          seen = head;
          seenSince = DateTime.now();
        } else if (head != null &&
            DateTime.now().difference(seenSince) >= staleAfter) {
          // Take it over by fast-forward from the stale head: of two breakers,
          // only the first to push succeeds.
          final mine = await commitOn([head]);
          try {
            await api.git.updateRef(
                owner: owner, repo: repo, ref: ref, sha: mine);
            final holder = await _holderOf(api, owner, repo, head);
            // ignore: avoid_print — a broken lock is a thing a run must be
            // able to explain afterwards.
            print('LiveGitHubLock: took over a lock that had not moved for '
                '${staleAfter.inSeconds} s (last held by: $holder)');
            return LiveGitHubLock._(
                api, owns, owner, repo, tree.sha, label, mine)
              .._start(heartbeat);
          } on GitHubValidationException {
            // Another waiter broke it first; watch the new holder.
            seen = null;
          }
        }
      }

      if (DateTime.now().isAfter(deadline)) {
        final holder = seen == null
            ? '<unknown>'
            : await _holderOf(api, owner, repo, seen);
        if (owns) api.close();
        fail(
          'Waited ${maxWait.inSeconds} s for the live-GitHub lock '
          '($slug refs/$ref) and never got it. It is held by: $holder.',
        );
      }
      await Future<void>.delayed(
        poll + Duration(milliseconds: jitter.nextInt(1 + poll.inMilliseconds ~/ 4)),
      );
    }
  }

  /// Releases the lock. Safe to call twice.
  Future<void> release() async {
    if (_released) return;
    _pulse?.cancel();
    _pulse = null;
    try {
      // Only our own: a lock taken over belongs to whoever took it, and
      // deleting it would hand the repository to a third party. Ownership is
      // proved by a *write*, not a read: a ref read can be served by a lagging
      // replica, while a fast-forward the primary accepts means the ref was
      // ours at that instant — and a takeover needs [staleAfter] of stillness,
      // which a ref just moved cannot have.
      await _beat();
      if (!_lost) {
        await _client.git.deleteRef(owner: _owner, repo: _repo, ref: ref);
      }
    } on GitHubException {
      // Already gone, or unreachable: a lock nobody moves goes stale and is
      // broken by the next waiter, which is exactly the crashed-run path.
    } finally {
      _released = true;
      if (_ownsClient) _client.close();
    }
  }

  /// Stops this holder heartbeating without releasing — what a killed or
  /// suspended run looks like from the remote. Test-only.
  void detachForTest() {
    _pulse?.cancel();
    _pulse = null;
    _released = true;
    if (_ownsClient) _client.close();
  }

  /// Runs one heartbeat now. Test-only.
  Future<void> beatForTest() => _beat();

  void _start(Duration heartbeat) {
    _pulse = Timer.periodic(heartbeat, (_) => unawaited(_beat()));
  }

  Future<void> _beat() async {
    if (_lost || _released) return;
    try {
      final next = (await _client.git.createCommit(
        owner: _owner,
        repo: _repo,
        message: '$_label at=${DateTime.now().toUtc().toIso8601String()}',
        treeSha: _treeSha,
        parentShas: [_head],
      ))
          .sha;
      await _client.git
          .updateRef(owner: _owner, repo: _repo, ref: ref, sha: next);
      _head = next;
    } on GitHubValidationException {
      // Not a fast-forward from our own last beat: somebody took the lock over.
      _lost = true;
      _pulse?.cancel();
      // ignore: avoid_print — the run must be able to say why it overlapped.
      print('LiveGitHubLock: lost the lock ($_label) — another run took it '
          'over after it stopped moving');
    } on GitHubException {
      // A transient failure: the next beat tries again, well inside staleAfter.
    }
  }

  static Future<String> _holderOf(
      GitHubApiClient api, String owner, String repo, String sha) async {
    try {
      final commit = await api.git.getCommit(owner: owner, repo: repo, sha: sha);
      return commit.message.trim();
    } on GitHubException {
      return '<unreadable>';
    }
  }

  static String _liveToken() {
    final token = TomGitHubLiveConfig.fromEnvironment()?.token ?? tomGitHubRepoAdminToken;
    if (token == null) {
      fail('LiveGitHubLock needs a credential: set $tomGitHubTokenVar or '
          '$tomGitHubRepoAdminTokenVar.');
    }
    return token;
  }

  /// The scratch repository — read from the environment directly, because
  /// the suite with its own credential has no [TomGitHubLiveConfig] and still
  /// contends for the same lock.
  static String _liveRepo() {
    final repo = Platform.environment[tomGitHubRepoVar];
    return (repo == null || repo.isEmpty) ? tomDefaultGitHubTestRepo : repo;
  }
}

/// A repository this run **created**, and will delete again.
///
/// [GitHubLiveBranch] isolates a run inside a repository that already exists;
/// this is for the one thing that cannot be tested inside such a repository at
/// all — the state of having *no commits*. A branch cannot be emptied back into
/// it, so the fixture has to be a whole repository.
///
/// Needs its own credential, [tomGitHubRepoAdminTokenVar]: see there for why the ordinary live-suite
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
