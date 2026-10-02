/// wonecodeprpc13 — measuring the ref-replica lag `refReplicaWindow` exists to
/// cover, instead of arguing about it.
///
/// `WebworkGitHubStorage.refReplicaWindow` is how long a landed write out-ranks
/// a ref read that contradicts it. The number was reasoned to: "ten seconds is
/// generously past the lag observed against a real repository". The only
/// measured datum anywhere near it was the fake server's `indexLag` note —
/// roughly five seconds for *issue* indexing, a different endpoint with a
/// different mechanism. Both directions of error cost something: too short and
/// `wonecodeprpb5`'s defect returns intermittently under load; too long and a
/// force-push rewind stays invisible for that long.
///
/// **What is measured.** The quantity the window actually protects: after our
/// own ref write is accepted by the primary, how long can a subsequent
/// `GET /git/ref/heads/<branch>` still answer with the commit we replaced? So
/// each sample is one full write cycle — blob, tree, commit, `updateRef` — with
/// the clock started the instant `updateRef` returns, then a tight poll of the
/// raw ref endpoint until it names the commit we just landed.
///
/// **Faithfulness, deliberately, in three places.** The reader is the *same*
/// client as the writer, because the authority `refReplicaWindow` guards is
/// per-storage-instance and it is that instance's own read-back that can be
/// contradicted. The poll uses `getRef` and not `getRefConditional`, because an
/// ETag answer would measure the cache rather than the replica. And the writes
/// go to a scratch branch of their own, because a shared branch would put other
/// suites' commits inside the interval being timed.
///
/// **This file is a measurement *and* a guard.** It prints the distribution, so
/// the number in `github_storage.dart` has a provenance a reader can check; and
/// it asserts that the slowest sample stayed inside the configured window, so
/// the constant is re-validated by every live run rather than trusted forever.
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…   # Contents: read & write
/// dart test test/wonecodeprpc13_replica_lag_live_test.dart
/// WEBWORK_LAG_SAMPLES=85 WEBWORK_LAG_LOAD=2 \
///     dart test test/wonecodeprpc13_replica_lag_live_test.dart   # under load
/// ```
///
/// **The loaded arm** (wonecodeprpd14). A quiet branch in a quiet repository
/// is the wrong condition to take the floor from: the defect the window exists
/// for was met while several suites were committing into one repository at
/// once. `WEBWORK_LAG_LOAD=n` starts `n` further writers, each a client of its
/// own landing ordinary commits on a scratch branch of its own, for as long as
/// the measurement runs. The timed branch is still written only by the timed
/// client, so what changes is what the *repository* is doing and nothing else.
///
/// The load is other writers and deliberately not a faster reader. Hammering
/// the ref endpoint earns a secondary rate limit, and the samples would then
/// time the backoff. Each writer paces itself at [_loadInterval] per mutation,
/// which is derived from the writer count so the run stays under GitHub's
/// per-minute points budget, and every writer stops for good at the first refusal — a run that
/// met one says so in its report instead of continuing to push.
///
/// The live suites cannot supply this load themselves any more: they are
/// serialised by [LiveGitHubLock], so "run them all at once" now means "run
/// them in a queue".
///
/// **Which credential** (woneprpc77). The requirement is **Contents: read &
/// write** on the scratch repository — a permission set, not a kind of token.
/// This suite creates a branch per run, so `GitHubLiveBranch` **refuses a
/// classic PAT carrying `repo`**: that scope reaches every repository the
/// account can reach, and the scratch-repo convention is a convention rather
/// than a boundary. The fleet's token *is* such a PAT (`ghp_`, measured by
/// `woneprpb22`), so running this suite on it needs
/// `WEBWORK_ALLOW_WIDE_TOKEN=1` — which is why the window's last measurement
/// is dated rather than continuous. A fine-grained PAT scoped to the scratch
/// repository is the intended credential and has **never been held by this
/// fleet**. See `support/github_live_config.dart` for the whole contract.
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

import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'support/github_live.dart';

/// How many write/read cycles to time. Enough to see a tail without spending
/// an afternoon: the client leaves a second between mutations and a cycle is
/// four of them, so each sample costs upwards of four seconds.
int get _samples =>
    int.tryParse(Platform.environment['WEBWORK_LAG_SAMPLES'] ?? '') ?? 25;

/// How many concurrent writers load the repository while the lag is timed.
int get _loadWriters =>
    int.tryParse(Platform.environment['WEBWORK_LAG_LOAD'] ?? '') ?? 0;

/// The gap a load writer leaves between two mutations.
///
/// Set from the budget rather than chosen. A mutation costs five points
/// against 900 a minute and the timed client spends about 300 of them, so the
/// writers share 450 between them and the reads have the rest: two writers
/// pace at two seconds, four at three.
Duration get _loadInterval {
  final writers = _loadWriters < 1 ? 1 : _loadWriters;
  final seconds = (writers * 5 * 60 / 450).ceil();
  return Duration(seconds: seconds < 2 ? 2 : seconds);
}

/// One load writer: a client and a branch of its own, committing until told to
/// stop.
class _LoadWriter {
  final GitHubApiClient client;
  final GitHubLiveBranch branch;
  int landed = 0;

  /// Why it stopped early, or null when it ran until asked to stop.
  String? refusal;

  bool _stop = false;
  Future<void>? _running;

  _LoadWriter(this.client, this.branch);

  void start(int index) => _running = _run(index);

  Future<void> _run(int index) async {
    try {
      while (!_stop) {
        final before = await client.git.getRef(
          owner: branch.owner,
          repo: branch.repo,
          ref: 'heads/${branch.name}',
        );
        final blob = await client.git.createBlob(
          owner: branch.owner,
          repo: branch.repo,
          bytes: Uint8List.fromList('load $index/${landed + 1}\n'.codeUnits),
        );
        final tree = await client.git.createTree(
          owner: branch.owner,
          repo: branch.repo,
          entries: [GitHubTreeEntry(path: 'load/$index.txt', sha: blob)],
          baseTreeSha: before.sha,
        );
        final commit = await client.git.createCommit(
          owner: branch.owner,
          repo: branch.repo,
          message: 'wonecodeprpd14: load $index/${landed + 1}',
          treeSha: tree.sha,
          parentShas: [before.sha],
        );
        await client.git.updateRef(
          owner: branch.owner,
          repo: branch.repo,
          ref: 'heads/${branch.name}',
          sha: commit.sha,
        );
        landed++;
      }
    } on GitHubException catch (error) {
      // Any refusal ends this writer. A writer that retried would be the
      // burst this arm is built not to be.
      refusal = '${error.runtimeType} (${error.statusCode})';
    }
  }

  Future<void> stop() async {
    if (_stop) return;
    _stop = true;
    await _running;
    await branch.dispose();
    client.close();
  }
}

/// The poll cadence, which is also the measurement's resolution.
///
/// Fine where the answer is expected to be and coarse afterwards: a lag of a
/// few hundred milliseconds is worth resolving precisely, and one of eight
/// seconds is not — while polling the whole window at 50 ms would be a burst
/// GitHub's secondary limits exist to punish.
const _fineStep = Duration(milliseconds: 50);
const _fineFor = Duration(seconds: 2);
const _coarseStep = Duration(milliseconds: 250);

/// Give up on a sample after this long and report it as the tail it is.
const _ceiling = Duration(seconds: 30);

/// What one reader saw during one timed cycle.
class _Seen {
  /// When the read that came back truthful was *issued*. The lag is at most
  /// this, and is zero when the first read was already truthful.
  final Duration upperBound;

  /// Whether any read came back stale — the difference between "the lag is
  /// under our resolution" and "we never saw lag at all".
  final bool sawStale;

  const _Seen({required this.upperBound, required this.sawStale});
}

/// A distribution, printed rather than only asserted: the point of the
/// exercise is that the next person reads numbers instead of an argument.
String _report(String what, List<Duration> samples, int sawStale, int lost) {
  final sorted = [...samples]..sort();
  Duration at(double q) =>
      sorted[((sorted.length - 1) * q).round().clamp(0, sorted.length - 1)];
  return '  $what over ${sorted.length}: '
      'min ${sorted.first.inMilliseconds}ms, '
      'p50 ${at(0.50).inMilliseconds}ms, '
      'p90 ${at(0.90).inMilliseconds}ms, '
      'p99 ${at(0.99).inMilliseconds}ms, '
      'max ${sorted.last.inMilliseconds}ms; '
      'stale at all $sawStale; never caught up $lost';
}

void main() {
  final config = GitHubLiveConfig.fromEnvironment();
  if (config == null) {
    registerLiveSkip('WONECODEPRPC13-L1', 'the ref-replica lag measurement');
    return;
  }

  group('wonecodeprpc13 live ref-replica lag', () {
    late GitHubApiClient client;
    late GitHubApiClient observer;
    late GitHubLiveBranch branch;
    // False until `setUpAll` has made the branch. A run the credential
    // preflight refuses never does, and `tearDownAll` runs all the same: it
    // must still reach the lock's release, or the next suite waits for the
    // lock to go stale.
    var branchMade = false;

    final load = <_LoadWriter>[];

    late LiveGitHubLock lock;
    setUpAll(() async {
      lock = await LiveGitHubLock.acquire('wonecodeprpc13-replica-lag');
      client = GitHubApiClient(token: config.token);
      // A second client, and therefore a second connection. The two arms
      // measure different things and only one of them is what
      // `refReplicaWindow` covers: the window guards *our own* read-back, so
      // the writer's arm sets it. The observer's arm is the quantity D28 §4
      // relies on instead — another device cannot be given an authority, so it
      // waits for the poll loop — and it is here because without it a small
      // number in the writer's arm cannot be told from a service that is
      // simply fast today.
      observer = GitHubApiClient(token: config.token);
      branch = await GitHubLiveBranch.create(
        client,
        repoSlug: config.repo,
        suite: 'lag',
      );
      branchMade = true;
      for (var i = 1; i <= _loadWriters; i++) {
        final writer = GitHubApiClient(
          token: config.token,
          minMutativeInterval: _loadInterval,
        );
        load.add(_LoadWriter(
          writer,
          await GitHubLiveBranch.create(
            writer,
            repoSlug: config.repo,
            suite: 'lagload$i',
          ),
        ));
      }
    });

    tearDownAll(() async {
      // Idempotent: the test stops them itself so the report can say what
      // they did, and this covers a test that threw before it got there.
      for (final writer in load) {
        await writer.stop();
      }
      if (branchMade) await branch.dispose();
      client.close();
      await lock.release();
      observer.close();
    });

    /// Polls [reader] until it names [target], timing each read at the moment
    /// it is *issued*.
    ///
    /// Issue time, not arrival time. The difference is the whole measurement: a
    /// round trip to api.github.com is a few hundred milliseconds, so stopping
    /// the clock on arrival would report that latency as replica lag and
    /// inflate every sample by it — including the samples where the very first
    /// read was already truthful and the lag was zero.
    Future<_Seen?> poll(
      GitHubApiClient reader,
      DateTime landed,
      String target,
    ) async {
      var sawStale = false;
      while (true) {
        final issuedAt = DateTime.now().difference(landed);
        final read = await reader.git.getRef(
          owner: branch.owner,
          repo: branch.repo,
          ref: 'heads/${branch.name}',
        );
        if (read.sha == target) {
          return _Seen(upperBound: issuedAt, sawStale: sawStale);
        }
        sawStale = true;
        if (issuedAt >= _ceiling) return null;
        await Future<void>.delayed(
          issuedAt < _fineFor ? _fineStep : _coarseStep,
        );
      }
    }

    /// One cycle: move the branch, then time how long the ref takes to say so.
    ///
    /// Returns null when the ref never caught up inside [_ceiling], which is a
    /// datum rather than a failure — it is exactly the tail this exists to find.
    Future<({_Seen? own, _Seen? other})> sample(int n) async {
      final before = await client.git.getRef(
        owner: branch.owner,
        repo: branch.repo,
        ref: 'heads/${branch.name}',
      );
      final blob = await client.git.createBlob(
        owner: branch.owner,
        repo: branch.repo,
        bytes: Uint8List.fromList('sample $n\n'.codeUnits),
      );
      final tree = await client.git.createTree(
        owner: branch.owner,
        repo: branch.repo,
        entries: [GitHubTreeEntry(path: 'lag/$n.txt', sha: blob)],
        baseTreeSha: before.sha,
      );
      final commit = await client.git.createCommit(
        owner: branch.owner,
        repo: branch.repo,
        message: 'wonecodeprpc13: sample $n',
        treeSha: tree.sha,
        parentShas: [before.sha],
      );

      // The clock starts the moment the primary accepted the ref move — the
      // same instant `_recordAuthority` is called in production.
      await client.git.updateRef(
        owner: branch.owner,
        repo: branch.repo,
        ref: 'heads/${branch.name}',
        sha: commit.sha,
      );
      final landed = DateTime.now();

      // Both readers polled concurrently, so the two arms are timed against
      // the same instant and the same write rather than against two writes
      // that happened to land at different moments.
      final seen = await Future.wait([
        poll(client, landed, commit.sha),
        poll(observer, landed, commit.sha),
      ]);
      return (own: seen[0], other: seen[1]);
    }

    test('WONECODEPRPC13-L1: how long a landed ref write takes to read back '
        '[0802]', () async {
      final own = <Duration>[], other = <Duration>[];
      var ownStale = 0, otherStale = 0, ownLost = 0, otherLost = 0;

      for (var i = 0; i < load.length; i++) {
        load[i].start(i + 1);
      }

      for (var n = 1; n <= _samples; n++) {
        final result = await sample(n);
        final a = result.own;
        if (a == null) {
          ownLost++;
        } else {
          own.add(a.upperBound);
          if (a.sawStale) ownStale++;
        }
        final b = result.other;
        if (b == null) {
          otherLost++;
        } else {
          other.add(b.upperBound);
          if (b.sawStale) otherStale++;
        }
      }

      for (final writer in load) {
        await writer.stop();
      }
      final loadReport = load.isEmpty
          ? 'Load: none — the repository was otherwise quiet.'
          : 'Load: ${load.length} concurrent writer(s) on branches of their '
              'own, ${load.map((w) => w.landed).join(" + ")} commits landed '
              'during the measurement'
              '${load.any((w) => w.refusal != null) ? "; STOPPED EARLY: "
                  "${load.map((w) => w.refusal ?? "ran to the end").join(", ")}" : ""}.';

      expect(own, isNotEmpty,
          reason: 'every sample timed out, which is a finding about the '
              'account or the network rather than about replica lag');

      final window = WebworkGitHubStorage(tokens: WebworkInMemoryTokenSource())
          .refReplicaWindow;
      // ignore: avoid_print
      print('WONECODEPRPC13 ref-replica lag, ${_fineStep.inMilliseconds}ms '
          'resolution, configured window ${window.inSeconds}s.\n'
          'Every figure is an UPPER BOUND: the elapsed time at which a read '
          'was issued that came back truthful.\n'
          '$loadReport\n'
          '${_report("writer reads back  ", own, ownStale, ownLost)}\n'
          '${_report("second client reads", other, otherStale, otherLost)}');

      // A loaded run that lost its load measured a quiet repository for part
      // of the time, and must not be read as the loaded distribution.
      expect(load.where((w) => w.refusal != null), isEmpty,
          reason: 'a load writer was refused and stopped, so the samples '
              'after that point were taken without the load this run was '
              'asked for');

      expect(ownLost, 0,
          reason: 'a ref that never caught up inside ${_ceiling.inSeconds}s is '
              'past any window a correctness argument could justify — the '
              'backend would be relying on the next poll, not on the '
              'authority');

      // The arm that sets the constant. The window exists to cover the
      // writer's own read-back, so it is the writer's tail that has to fit
      // inside it — re-measured on every live run, so the number cannot
      // quietly stop matching the service it was measured against.
      final worst = ([...own]..sort()).last;
      expect(worst, lessThan(window),
          reason: 'the slowest read-back sat outside the window the backend is '
              'configured with, so the window is no longer covering the lag it '
              'exists for');

      // And the headroom is stated rather than left to be recomputed. A window
      // that had shrunk to the same order as the measurement would be one bad
      // afternoon from reintroducing the defect it was written for.
      expect(worst * 4, lessThan(window),
          reason: 'the window should be comfortably past the measured tail, '
              'not level with it: the tail is what is being covered, and a '
              'measured tail is a sample rather than a bound');
    }, timeout: const Timeout(Duration(minutes: 30)));
  });
}
