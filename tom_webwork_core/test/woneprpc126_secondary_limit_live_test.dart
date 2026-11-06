/// WONEPRPC126 — earn **real** secondary rate limits and check GitHub's
/// refusal is still recognised, on both paths that can meet one.
///
/// Everything woneprpb36 built — recognising a secondary limit, choosing a
/// wait per kind, spreading it, deferring the backend — is proven offline
/// against `FakeGitHubServer`, which answers exactly the response the test
/// hands it. That proves what the code does with a secondary-limit response;
/// it cannot prove GitHub's response still *looks* like one. Recognition hangs
/// on unversioned body text ("secondary rate limit", "blocked from content
/// creation"), and if GitHub rewords it every secondary limit silently becomes
/// an authorization failure again while the offline suite stays green.
///
/// **The two paths meet different limits, and that is the first thing this
/// suite measured.** A content-creation *block* — earned by an unpaced burst
/// of issue comments — refuses issue and comment writes and does **not**
/// refuse git-data writes: during one, the storage still created a ref and
/// committed twice. So the sync loop never meets a block from its own writes.
/// What it can meet is the general *points* throttle (GitHub counts a GET as
/// one point, a write as five, and allows about 900 a minute), and the
/// cheapest way to earn that is a burst of conditional head reads: they are
/// answered `304` and cost no primary quota at all, and they create nothing.
///
/// * **L1** earns the throttle through `TomGitHubStorage` itself and checks
///   the refusal reaches the loop as `TomRateLimitException` with a reset
///   instant, and that the scheduler's `deferredUntil` moves.
/// * **L2** earns the block through the issues API, checks it is recognised as
///   `blocked` from its body text, and guards the finding above: if GitHub ever
///   starts blocking git-data writes too, the storage's block fallback stops
///   being dormant and this is where it will show.
///
/// Both **stop at the first refusal** — continuing to send is what extends a
/// limit — then probe once a minute and finish only once the credential works
/// again. The probing runs in a `finally`, so a failed assertion cannot leave
/// the account refused with nobody watching.
///
/// **Measured** (each run prints `OBSERVED` lines; this list is updated
/// whenever a run disagrees with it):
///
/// * throttle, 2026-09-28 — 910 conditional GETs in 29 s from 8 workers;
///   `Retry-After: 60`; 894 of them `304`, primary quota untouched. Two suite
///   runs: 912 and 910 reads in 30 s; **cleared by 73 s and 69 s** (each the
///   first probe, after the stated minute).
/// * throttle, 2026-10-01 — 903 reads in 28 s (890 `304`); **cleared by 61 s**.
/// * block, 2026-09-28 — three runs: 83, 82 and 82 comments in 13–14 s from 4
///   workers; no `Retry-After` any time; still in force 52 s after the first,
///   **cleared by 113 s, 70 s and 71 s**.
/// * block, 2026-10-01 — three runs: 83 comments in 12 s each; no
///   `Retry-After`; **cleared by 70 s, 70 s and 70 s**, each at the first
///   probe — so "by", an upper bound at the probe's resolution. A git-data
///   commit went through during each.
/// * block, 2026-10-07 (23:12 UTC the evening before) — one run: 81 comments
///   in 13 s; no `Retry-After`; **cleared by 71 s** at the first probe. A
///   git-data commit went through during it.
/// * throttle, 2026-11-06 — 904 reads in 34 s (893 `304`); **cleared by 67 s**
///   at the first probe.
/// * block, 2026-11-06 — one run: 83 comments in 19 s; no `Retry-After`;
///   **cleared by 71 s** at the first probe. A git-data commit went through
///   during it.
///
/// Eight of eight blocks, on four days, were over within two minutes for a
/// client that stopped at the first refusal, which is why
/// `TomBackoffPolicy.blockFallback` is five minutes: the D11 Issues store
/// pauses for it (woneprpd161), and one that kept sending was earlier seen to
/// hold a block for fifteen to twenty-four.
///
/// **Gates.** Three, on purpose. The token; `TOM_EARN_SECONDARY_LIMIT=1`,
/// because configuring the token for the round-trip suites is not agreeing to
/// have the account refused for a while; and — because L1 needs a document on
/// a per-run branch — `TOM_ALLOW_WIDE_TOKEN=1` on a classic PAT (see
/// `testaccounts.webwork.md` §1.3). Serialised against every other live suite
/// — on every machine sharing the token — by `LiveGitHubLock`, a ref in the
/// scratch repository, since a limit earned here is account-wide.
@Timeout(Duration(minutes: 75))
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/github_live.dart';

const idRoot = 'c1260000-1111-4a5b-8c6d-000000000001';
const idIntro = 'c1260000-2222-4a5b-8c6d-000000000002';

/// The probe issue every run comments on, so the burst never creates issues.
const probeTitle = 'Webwork secondary-limit probe (woneprpc126)';

/// Found by label, not by title: the scratch repository holds hundreds of
/// issues, and a title match on the first page would miss an old probe issue
/// and mint a second one every run.
/// Only an issue the token's own account opened is used (see setUpAll), so the
/// burst never mails a person subscribed as the issue's author.
const probeLabel = 'webwork-secondary-probe';

/// Bursts are capped: a run that cannot earn a limit inside these bounds has
/// learned something (a threshold moved) and must say so rather than keep
/// sending.
const commentBurstCap = 400;
const commentWorkers = 4;
const getBurstCap = 2500;
const getWorkers = 8;
const burstWindow = Duration(minutes: 3);

/// How long to keep probing for the limit to clear before declaring the
/// credential blocked. Above the longest block ever measured on this account.
const clearCap = Duration(minutes: 45);
const probeEvery = Duration(minutes: 1);

WebworkDocument sampleDoc() {
  final t0 = DateTime.utc(2026, 9, 28, 9);
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(
    WebworkSection(
      id: idRoot,
      headline: 'Secondary limit probe',
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
    ),
  );
  doc.attachSection(
    WebworkSection(
      id: idIntro,
      headline: 'Body',
      type: WebworkSectionType.text,
      created: t0,
      modified: t0,
      content: {'text': 'v0'},
    ),
  );
  return doc;
}

void main() {
  final config = TomGitHubLiveConfig.fromEnvironment();
  if (config == null || !tomEarnSecondaryLimitEnabled) {
    registerLiveSkip(
      'WONEPRPC126-LIVE',
      'the live secondary-limit probe',
      extraVars: ['$tomEarnSecondaryLimitVar=1', '$tomWideTokenVar=1'],
      because:
          'This suite deliberately earns an account-wide secondary rate '
          'limit, refusing every other client of the token until it clears',
    );
    return;
  }
  final token = config.token;
  final owner = config.repo.split('/').first;
  final repo = config.repo.split('/').last;

  late LiveGitHubLock lock;
  late GitHubApiClient observer;
  late GitHubLiveBranch branch;
  // False until `setUpAll` has made the branch. A run the credential
  // preflight refuses never does, and `tearDownAll` runs all the same: it
  // must still reach the lock's release, or the next suite waits for the
  // lock to go stale.
  var branchMade = false;
  late int probeIssue;

  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprpc126-secondary');
    observer = GitHubApiClient(token: token);
    branch = await GitHubLiveBranch.create(
      observer,
      repoSlug: config.repo,
      suite: 'secondary',
    );
    branchMade = true;
    // Only an issue this token's own account opened: GitHub subscribes an
    // issue's author to it, so a probe issue opened by a person mails that
    // person once per burst comment — #711, opened by the owner's account,
    // had sent 725 such mails by 2026-11-06. An issue the test account
    // opened notifies nobody else.
    final me = (await observer.credential()).login;
    final found = (await observer.listIssues(
      owner: owner,
      repo: repo,
      state: 'all',
      labels: [probeLabel],
    )).where((issue) => issue.user.login == me).toList();
    probeIssue = found.isNotEmpty
        ? found.first.number
        : (await observer.createIssue(
            owner: owner,
            repo: repo,
            title: probeTitle,
            labels: [probeLabel],
            body:
                'Comment target for the woneprpc126 live test. Each run '
                'posts a burst of comments here to earn a secondary rate '
                'limit on purpose.',
          )).number;
  });

  tearDownAll(() async {
    if (branchMade) await branch.dispose();
    observer.close();
    await lock.release();
  });

  final report = <String>[];
  void line(String s) {
    report.add(s);
    // ignore: avoid_print
    print('[woneprpc126] $s');
  }

  /// Probes [attempt] once per [probeEvery] until it succeeds, from
  /// [refusedAt], and reports how long the limit took to clear. Fails — loudly
  /// and by name — if it has not cleared inside [clearCap].
  Future<Duration> waitForClear(
    String what,
    DateTime refusedAt,
    Duration firstWait,
    Future<void> Function() attempt,
  ) async {
    var wait = firstWait < probeEvery ? probeEvery : firstWait;
    var probes = 0;
    while (DateTime.now().toUtc().difference(refusedAt) < clearCap) {
      await Future<void>.delayed(wait);
      probes++;
      try {
        await attempt();
        final cleared = DateTime.now().toUtc().difference(refusedAt);
        line(
          'OBSERVED: $what cleared after ${cleared.inSeconds}s '
          '($probes probe(s))',
        );
        return cleared;
      } on GitHubSecondaryRateLimitException {
        wait = probeEvery;
      } on TomRateLimitException {
        wait = probeEvery;
      }
      line(
        '$what: probe $probes at '
        '${DateTime.now().toUtc().difference(refusedAt).inSeconds}s still '
        'refused',
      );
    }
    fail(
      'THE CREDENTIAL IS STILL REFUSED ($what) ${clearCap.inMinutes} '
      'minutes after the burst. Anything using this token for that kind of '
      'request will be refused until GitHub lifts it.',
    );
  }

  test('WONEPRPC126-L1: a real throttle on the storage path reaches the loop '
      'as a wait and defers the backend [0928]', () async {
    final storage = TomGitHubStorage.withClient(
      GitHubApiClient(token: token, retryPolicy: GitHubRetryPolicy.none),
    );
    addTearDown(storage.close);
    final store = WebworkDocumentStore(
      backends: [storage],
      codecs: const [WebworkBundleDocumentCodec()],
    );
    final open = WebworkOpenDocument(
      locator: branch.locator('woneprpc126/throttle.webwork'),
      document: sampleDoc(),
    );
    final engine = TomSyncEngine(
      unit: WebworkDocumentSyncUnit(store: store, open: open),
      journal: TomMemoryCommitJournal(),
    );
    addTearDown(engine.dispose);
    final scheduler = TomSyncScheduler()..add(engine);
    addTearDown(scheduler.dispose);
    await engine.syncNow();
    expect(
      engine.state,
      TomSyncState.clean,
      reason: 'the document must be on the remote before the burst',
    );

    // Earn it: unpaced conditional head reads, stopping at the first refusal.
    var sent = 0;
    TomRateLimitException? refusal;
    final started = DateTime.now().toUtc();
    Future<void> worker() async {
      while (refusal == null &&
          sent < getBurstCap &&
          DateTime.now().toUtc().difference(started) < burstWindow) {
        sent++;
        try {
          await storage.headOf(open.locator);
        } on TomRateLimitException catch (error) {
          refusal ??= error;
        }
      }
    }

    await Future.wait([for (var w = 0; w < getWorkers; w++) worker()]);
    final refusedAt = DateTime.now().toUtc();
    final earned = refusal;
    final counts = storage.requestCounts;
    if (earned == null) {
      fail(
        'no throttle after $sent conditional reads in '
        '${refusedAt.difference(started).inSeconds}s — the points budget '
        'moved, or the refusal is no longer recognised ($counts)',
      );
    }
    line(
      'L1 earned a ${earned.kind.name} limit after $sent reads in '
      '${refusedAt.difference(started).inSeconds}s ($counts); resetAt '
      '${earned.resetAt?.toIso8601String()}',
    );

    try {
      expect(
        earned.kind,
        isNot(TomRateLimitKind.quota),
        reason:
            'a 304 costs no primary quota, so this must be a secondary '
            'limit — a quota refusal here means the premise has changed',
      );
      expect(
        earned.resetAt,
        isNotNull,
        reason: 'a refusal must carry a reset instant, stated or chosen',
      );

      // The loop meets it through the scheduler's batched read.
      await scheduler.tick();
      final status = engine.status;
      line(
        'L1 engine after tick: offline=${status.offline}, '
        'rateLimitedUntil=${status.rateLimitedUntil?.toIso8601String()}, '
        'kind=${status.rateLimitKind?.name}',
      );
      expect(
        status.lastError,
        isA<TomRateLimitException>(),
        reason: 'the batched head read must be refused as a wait',
      );
      expect(
        status.offline,
        isFalse,
        reason: 'the remote answered; it is refusing, not absent',
      );
      expect(
        scheduler.deferredUntil,
        isNotNull,
        reason: 'the backend must be deferred, or every tick re-earns it',
      );
    } finally {
      await waitForClear(
        'L1 throttle',
        refusedAt,
        earned.resetAt!.difference(refusedAt),
        () => storage.headOf(open.locator),
      );
    }

    // And the loop itself works again once the account does.
    open.document.updateContent(idIntro, {'text': 'after the throttle'});
    await engine.syncNow();
    expect(
      engine.state,
      TomSyncState.clean,
      reason: 'the credential must be usable for the next run',
    );
  });

  test('WONEPRPC126-L2: a real content-creation block is recognised from its '
      'body text, and does not block git-data writes [0928]', () async {
    final burster = GitHubApiClient(
      token: token,
      retryPolicy: GitHubRetryPolicy.none,
      minMutativeInterval: Duration.zero,
    );
    addTearDown(burster.close);
    var sent = 0;
    GitHubSecondaryRateLimitException? refusal;
    final started = DateTime.now().toUtc();

    Future<void> worker(int id) async {
      while (refusal == null && sent < commentBurstCap) {
        sent++;
        try {
          await burster.addComment(
            owner: owner,
            repo: repo,
            issueNumber: probeIssue,
            body: 'burst ${started.toIso8601String()} #$sent (w$id)',
          );
        } on GitHubSecondaryRateLimitException catch (error) {
          refusal ??= error;
        } on GitHubRateLimitException catch (error) {
          fail(
            'the burst met the PRIMARY hourly quota instead '
            '(${error.message}) — not the limit this test is about',
          );
        }
      }
    }

    await Future.wait([for (var w = 0; w < commentWorkers; w++) worker(w)]);
    final refusedAt = DateTime.now().toUtc();
    final earned = refusal;
    if (earned == null) {
      fail(
        'no secondary limit after $sent comments in '
        '${refusedAt.difference(started).inSeconds}s — the threshold has '
        'moved, or the refusal is no longer recognised as secondary',
      );
    }
    line(
      'L2 earned a ${earned.kind.name} limit after $sent comments in '
      '${refusedAt.difference(started).inSeconds}s; Retry-After: '
      '${earned.retryAfter?.inSeconds ?? 'none'}; "${earned.message}"',
    );

    try {
      expect(
        earned.kind,
        GitHubSecondaryLimitKind.blocked,
        reason:
            'an unpaced comment burst earns the content-creation block; '
            'anything else means GitHub reworded it or changed the limit',
      );

      // The finding this suite rests on: a git-data write goes through.
      final storage = TomGitHubStorage.withClient(
        GitHubApiClient(token: token, retryPolicy: GitHubRetryPolicy.none),
      );
      addTearDown(storage.close);
      final store = WebworkDocumentStore(
        backends: [storage],
        codecs: const [WebworkBundleDocumentCodec()],
      );
      final open = WebworkOpenDocument(
        locator: branch.locator('woneprpc126/during-block.webwork'),
        document: sampleDoc(),
      );
      // Content unique to this run: git objects are content-addressed, so a
      // fixed document on the same parent produces a commit that may already
      // exist, and "it landed" would then prove nothing about the block.
      open.document.updateContent(idIntro, {
        'text': 'written during the block at $refusedAt',
      });
      final base = await observer.git.getRef(
        owner: owner,
        repo: repo,
        ref: 'heads/${branch.name}',
      );
      final saved = await store.save(open);
      final after = await observer.git.getRef(
        owner: owner,
        repo: repo,
        ref: 'heads/${branch.name}',
      );
      line(
        'L2 git-data commit during the block: ${base.sha} -> ${after.sha} '
        '(save reported ${saved.head})',
      );
      // Only "moved", not "moved to exactly `saved.head`": a second client
      // reading a ref just after a write can be served a lagging replica
      // (wonecodeprpc11/13), which is that suite's subject, not this one's.
      expect(
        after.sha,
        isNot(base.sha),
        reason:
            'git-data writes are not content creation — the branch '
            'must move during the block. If this starts failing, the '
            'storage block fallback is no longer dormant.',
      );
    } finally {
      await waitForClear(
        'L2 block',
        refusedAt,
        earned.retryAfter ?? probeEvery,
        () => burster.addComment(
          owner: owner,
          repo: repo,
          issueNumber: probeIssue,
          body:
              'clear probe after '
              '${DateTime.now().toUtc().difference(refusedAt).inSeconds}s',
        ),
      );
    }
  });
}
