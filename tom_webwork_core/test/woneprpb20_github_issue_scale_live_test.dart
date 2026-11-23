/// woneprpb20 — the GitHub-Issues annotation backend at **a few hundred
/// sections**, against a real repository.
///
/// `woneprp6_github_issue_store_live_test.dart` proves the *semantics* against
/// GitHub: markers survive transfers, labels are created on demand, a clone
/// sees what another clone wrote. It does all of that with a handful of
/// sections, which is exactly the regime in which the two questions this file
/// exists to answer cannot arise:
///
/// 1. **Quota.** A whole-scope `loadAll()` is a paginated family-label walk, and
///    a flush touching N sections is O(N) requests against a 5000/hour core
///    budget — *and*, for sections the store has never seen, O(N) requests
///    against the **separate 30/minute search budget**, which is three orders of
///    magnitude smaller and is the one that actually binds. Where a working
///    session starts to hurt is a number that has to be measured.
/// 2. **The consistency window.** D11 §6.1's 10 s default is double the worst of
///    six measurements taken on a *quiet* repository. If the index lag grows
///    with repository size, the default is wrong at scale — and the failure mode
///    of a too-short window is a **duplicate issue**: silent, permanent, and
///    merged by nothing.
///
/// ## Running it
///
/// The suite is doubly gated, because it is not something a credentialed
/// developer should trip over by accident: it **permanently seeds hundreds of
/// issues** into a repository (GitHub's REST API cannot delete an issue — only
/// close it) and it spends most of an hour's core quota. That is also why it
/// stays *off* inside a plain `dart run tool/run_live_tests.dart`, where it
/// reports its own skip reason rather than silently costing an hour.
///
/// One command runs it whole, and is the one a standing check is scheduled on:
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…                       # Issues: read & write
/// dart run tool/run_live_tests.dart --scale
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
/// `--scale` sets the opt-in for the child process and selects the scale suites
/// alone, so the run retains its full output under `testlog/live/` and
/// re-prints any failure's assertion last — the same harness every other live
/// suite is run through, rather than a second one. The corpus repository and
/// size are still environment-set when the defaults do not suit:
///
/// ```bash
/// export WEBWORK_SCALE_REPO=al-the-bear-automated/tom_webwork_livetest   # optional
/// export WEBWORK_SCALE_SECTIONS=250                            # optional
/// ```
///
/// ## Running it as a standing check
///
/// **Periodic, not per-commit.** It is account-gated and costs minutes, so it
/// belongs on a cadence somebody chooses — monthly is enough for a number that
/// moved 0.4 s in a hundred issues — and never on a hook.
///
/// **A margin failure is a request for a spec amendment, not a build break.**
/// The lag grows with the repository, and this suite grows the repository, so
/// the margin is the thing that eventually gives. When it does, the run prints
/// an `AMENDMENT REQUESTED` block naming the constant, the file, the value and
/// the spec section — see `amendmentRequest` in `tool/scale_check.dart` — and
/// then fails, because a check that asks politely and exits 0 is a check nobody
/// acts on.
///
/// **The seed is idempotent and resumable.** It counts the family-labelled
/// issues already present and tops up to the target, so a second run costs
/// nothing and a run interrupted by a rate limit resumes where it stopped. That
/// is what makes the corpus a standing fixture rather than a per-run cost — and
/// what makes "cold whole-scope load at N sections" a repeatable measurement
/// instead of a one-off anecdote.
///
/// Every measurement is written to a report under `ztmp/woneprpb20_scale/` and
/// echoed to the console, because the numbers are the deliverable: they land in
/// D11 §6.1. **One report per run**, named by the clock, plus a `ledger.md` the
/// runs append to — because the repository grows every time the suite runs, so
/// a single overwritten report answers "what was the lag" for the last run only
/// and cannot show the one thing the numbers exist for: whether the lag is
/// still inside the window as the corpus gets bigger.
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

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:uuid/uuid.dart';

import 'support/github_live.dart';

import 'package:tom_test_support/roots.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
// The gate names, the amendment arithmetic and the ledger's shape live beside
// the runner that has to agree with them, and are checked offline by
// `woneprpc73_scale_check_test.dart` — see that library's own doc for why.
import '../tool/scale_check.dart';

final _uuid = const Uuid();
final _t0 = DateTime.utc(2026, 8, 9, 9);

/// The one bucket shape the corpus is seeded with: one comment in the native
/// thread's place (in the fence, so seeding costs one request per section
/// rather than two) and one todo, which is what makes the issue's open/closed
/// projection meaningful.
WebworkSectionAnnotations seedBucket(String sectionId) =>
    WebworkSectionAnnotations(
      todos: [
        WebworkAnnotatedTodo(
          todo: TomItem(
            id: _uuid.v4(),
            headline: 'Corpus todo for $sectionId',
            status: TomTodoStatus.inProgress,
            priority: TomTodoPriority.medium,
          ),
          envelope: WebworkAnnotationEnvelope(
            created: _t0,
            author: 'webwork-scale-fixture',
          ),
        ),
      ],
      appointments: [
        CalendarAppointment(
          id: _uuid.v4(),
          title: 'Corpus appointment',
          start: DateTime.utc(2026, 8, 10, 14),
          end: DateTime.utc(2026, 8, 10, 15),
        ),
      ],
    );

/// Accumulates the report so a failure part way through still leaves the
/// measurements that did complete.
///
/// [file] is this run's own report; [ledger] is the one file every run appends
/// a single row to. The split is the point: the report says what one run found,
/// the ledger says what the *series* is doing, and only the second can answer
/// whether the lag is outgrowing the window.
class ScaleReport {
  final File file;
  final File ledger;
  final StringBuffer _buffer = StringBuffer();

  ScaleReport({required this.file, required this.ledger});

  /// Appends one row, writing the header first when the ledger is new.
  void recordRun(String row) {
    if (!ledger.existsSync()) {
      ledger.parent.createSync(recursive: true);
      ledger.writeAsStringSync(scaleLedgerHeader);
    }
    ledger.writeAsStringSync('$row\n', mode: FileMode.append);
    line('');
    line('Ledger row appended to `${ledger.path}`:');
    line('');
    line(row);
  }

  void line(String text) {
    // ignore: avoid_print — the numbers are the deliverable, not a debug aid.
    print(text);
    _buffer.writeln(text);
    file.writeAsStringSync(_buffer.toString());
  }

  void heading(String text) {
    line('');
    line('## $text');
  }
}

/// One measured operation: what it cost in requests, in searches, and in time.
class Measurement {
  final String what;
  final int requests;
  final int searches;
  final int throttled;

  /// The searches GitHub refused (`403`/`429`) and the retry policy sent
  /// again. Each is counted in [searches] twice — the refusal and the retry —
  /// for one search the store decided to make.
  final int throttledSearches;

  /// The searches the store decided to make: [searches] less the refused
  /// attempts the retry policy repeated.
  int get searchesMade => searches - throttledSearches;
  final Duration elapsed;
  final Map<String, int> byShape;

  const Measurement({
    required this.what,
    required this.requests,
    required this.searches,
    required this.throttled,
    required this.throttledSearches,
    required this.elapsed,
    required this.byShape,
  });

  @override
  String toString() => '$what: $requests requests '
      '($searches search, $throttled throttled'
      '${throttled > 0 ? ', $throttledSearches of them searches' : ''}) '
      'in ${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

void main() {
  final config = TomGitHubLiveConfig.fromEnvironment();
  final optIn = Platform.environment[scaleOptInVar];
  if (config == null || optIn == null || optIn.isEmpty || optIn == '0') {
    test(
      'WONEPRPB20-SCALE: skipped — set $tomGitHubTokenVar and $scaleOptInVar to '
      'run the GitHub-Issues scale measurement [0809]',
      () {},
      skip: 'set $tomGitHubTokenVar and $scaleOptInVar=1 (and optionally '
          '$scaleRepoVar, default $defaultScaleRepo) to enable. This suite '
          'permanently seeds hundreds of issues and spends most of an hour of '
          'core quota.',
    );
    return;
  }

  final slug = Platform.environment[scaleRepoVar]?.isNotEmpty == true
      ? Platform.environment[scaleRepoVar]!
      : defaultScaleRepo;
  final target = int.tryParse(Platform.environment[scaleSizeVar] ?? '') ??
      defaultScaleSections;
  final arms = scaleArms(Platform.environment[scaleArmsVar]);
  // The retirement's own opt-in: never implied by the suite's.
  final retire = Platform.environment[scaleRetireVar] == '1';
  final retireBudget = Duration(
    minutes: int.tryParse(Platform.environment[scaleRetireBudgetVar] ?? '') ??
        0,
  );
  final owner = slug.split('/')[0];
  final repo = slug.split('/')[1];
  final token = config.token;

  final startedAt = DateTime.now();
  final reportDir = Directory('${tomWorkspaceZtmp().path}/woneprpb20_scale');
  final report = ScaleReport(
    file: File('${reportDir.path}/${scaleReportName(startedAt)}'),
    ledger: File('${reportDir.path}/ledger.md'),
  );

  late CountingHttpClient counter;
  late GitHubApiClient client;

  /// Section ids the corpus holds, as the **repository** reports them — filled
  /// by whichever stage asks first, never inherited from a stage that may not
  /// have run.
  ///
  /// The stages are independently selectable (`--name S5`), and a list a
  /// previous stage happened to fill is empty when it did not. The visible half
  /// of that was a heading: S5 announced its lag "at 0 sections" while
  /// measuring one against several hundred. The invisible half was worse — S2
  /// derived its *request budget* from the same zero (one page, three requests)
  /// and S3 skipped every arm, so both passed while measuring nothing. A
  /// mislabelled measurement is a bad report; a vacuous green is a bad test.
  List<String>? observed;

  /// What S7 retired this run, and the corpus it left — the two ledger
  /// columns that show the series holding at its target instead of climbing.
  var retiredThisRun = 0;
  int? corpusAfter;

  /// The corpus as **this** stage observes it, walked once per run.
  ///
  /// The walk is the same paginated family-label list the store uses, so what a
  /// stage measures against is what the backend would tell the store — not a
  /// number a fixture asserted. S1 extends this list in place with what it
  /// creates, which is authoritative in a way a re-walk is not: a create that
  /// returned an issue number exists, whether or not the eventually-consistent
  /// index has caught up (§6.1), and re-listing to find out would measure the
  /// lag instead of the corpus.
  Future<List<String>> observedCorpus() async {
    final already = observed;
    if (already != null) return already;
    final issues = await client.listAllIssues(
      owner: owner,
      repo: repo,
      state: 'all',
      labels: const [WebworkGitHubIssueAnnotationStore.familyLabel],
    );
    final ids = <String>[
      for (final issue in issues)
        if (WebworkGitHubIssueAnnotationStore.sectionIdOf(issue.body)
            case final String id)
          id,
    ];
    report.line('- observed corpus: ${ids.length} annotated sections '
        '(${issues.length} family-labelled issues)');
    return observed = ids;
  }

  /// Sections this run created that the corpus did not already have, so the
  /// duplicate check can distinguish "seeded" from "flushed".
  final createdHere = <String>[];

  final measurements = <Measurement>[];

  /// What S5 found, kept where `tearDownAll` can reach it so the ledger records
  /// every run — including the one that failed, which is the row a reader most
  /// wants to find later.
  Duration? worstLag;
  var verdict = ScaleVerdict.notMeasured;

  /// Runs [body] with a clean request log and records what it cost.
  Future<Measurement> measure(String what, Future<void> Function() body) async {
    counter.reset();
    final started = DateTime.now();
    await body();
    final elapsed = DateTime.now().difference(started);
    final m = Measurement(
      what: what,
      requests: counter.count,
      searches: counter.requests
          .where((r) => r.shape.startsWith('/search/'))
          .length,
      throttled: counter.throttled,
      throttledSearches: counter.requests
          .where((r) =>
              r.shape.startsWith('/search/') &&
              (r.status == 403 || r.status == 429))
          .length,
      elapsed: elapsed,
      byShape: counter.byShape,
    );
    measurements.add(m);
    report.line('- $m');
    for (final entry in m.byShape.entries) {
      report.line('  - `${entry.key}` × ${entry.value}');
    }
    return m;
  }

  /// A store over its **own** API client, sharing the one instrument.
  ///
  /// `dispose()` closes a store's API client, which would close the HTTP client
  /// underneath it — so every store gets a borrowed view (see
  /// [CountingHttpClient.shared]) and the counter outlives them all. Sharing a
  /// single `GitHubApiClient` between stores would make the first teardown
  /// break every later measurement.
  WebworkGitHubIssueAnnotationStore storeOn({Duration? window}) =>
      WebworkGitHubIssueAnnotationStore(
        client: GitHubApiClient(token: token, httpClient: counter.shared),
        owner: owner,
        repo: repo,
        scope: WebworkAnnotationScope('github:$slug/handbook'),
        // The shipped default unless a caller says otherwise: the point of a
        // scale run is to measure what a user's store actually does, and the
        // window is the one setting a test would be most tempted to make
        // convenient.
        listConsistencyWindow: window ??
            WebworkGitHubIssueAnnotationStore.defaultListConsistencyWindow,
      );

  late LiveGitHubLock lock;
  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprpb20-scale');
    counter = CountingHttpClient();
    client = GitHubApiClient(token: token, httpClient: counter.shared);
    report.file.parent.createSync(recursive: true);
    report.line('# woneprpb20 — GitHub-Issues backend at scale');
    report.line('');
    report.line('Repository: `$slug` · target corpus: $target sections · '
        'arms: ${arms.join(', ')} · '
        'run at ${startedAt.toUtc().toIso8601String()}');
  });

  tearDownAll(() async {
    report.heading('Summary');
    for (final m in measurements) {
      report.line('- $m');
    }
    report.recordRun(scaleLedgerRow(
      at: startedAt,
      repository: slug,
      corpus: observed?.length ?? 0,
      worst: worstLag,
      window: WebworkGitHubIssueAnnotationStore.defaultListConsistencyWindow,
      verdict: verdict,
      retired: retiredThisRun,
      after: corpusAfter ?? observed?.length ?? 0,
    ));
    client.close();
    counter.close();
    await lock.release();
  });

  group('woneprpb20 GitHub-Issues at scale', () {
    test(
        'WONEPRPB20-S1: the corpus holds $target annotated sections, topped up '
        'idempotently, and creation backs off rather than refusing [0809]',
        () async {
      report.heading('S1 — corpus seed / top-up');

      // The existing corpus, read through the same paginated family-label walk
      // the store uses. Reading it here rather than trusting a marker file is
      // what makes the seed resumable: whatever survived a previous run counts.
      final corpus = await observedCorpus();
      final missing = target - corpus.length;
      if (missing <= 0) {
        report.line('- nothing to seed');
        return;
      }

      // Seeded through `createIssue` + `encodeIssueBody` rather than through a
      // store flush, deliberately: a flush would pay the §6.1 search per
      // section, which is the *measurement* (S4), not the fixture. The fixture
      // has to be cheap enough to be affordable at all.
      // Read before the loop, because the loop extends `corpus`: numbering off
      // a list that is growing under it numbered the second issue 3.
      final alreadyHeld = corpus.length;
      final m = await measure('seed $missing sections', () async {
        for (var i = 0; i < missing; i++) {
          final sectionId = _uuid.v4();
          final issue = await client.createIssue(
            owner: owner,
            repo: repo,
            title: 'Webwork corpus section ${alreadyHeld + i + 1}',
            body: WebworkGitHubIssueAnnotationStore.encodeIssueBody(
              sectionId,
              null,
              seedBucket(sectionId),
            ),
            labels: [
              WebworkGitHubIssueAnnotationStore.familyLabel,
              WebworkGitHubIssueAnnotationStore.sectionLabel(sectionId),
            ],
          );
          expect(issue.number, greaterThan(0));
          corpus.add(sectionId);
        }
      });

      report.line('- ${(m.elapsed.inMilliseconds / missing).round()} ms per '
          'created issue, end to end');
      if (m.throttled > 0) {
        report.line('- **${m.throttled} requests were throttled and retried** '
            '(${m.throttledSearches} of them searches) — '
            'the secondary-limit backoff completed the seed rather than '
            'refusing it');
      } else {
        report.line('- no throttling observed at this rate');
      }
      expect(corpus.length, greaterThanOrEqualTo(target));
    }, timeout: const Timeout(Duration(hours: 2)));

    test(
        'WONEPRPB20-S2: a cold whole-scope load is O(pages), not O(sections), '
        'and the index catches up with a burst [0809]', () async {
      final corpus = await observedCorpus();
      report.heading('S2 — cold whole-scope load at ${corpus.length} sections');

      // Anti-vacuity. With an empty corpus this stage measures a load over
      // nothing, derives its page budget from zero, finds "the index was
      // already complete", and passes — a green that means the repository was
      // not seeded, which is the one thing it must not be able to say silently.
      expect(corpus, isNotEmpty,
          reason: 'S2 measures a cold load over a seeded corpus and `$slug` '
              'holds no annotated sections. Run S1 first (or the whole suite: '
              '`dart run tool/run_live_tests.dart --scale`), or point '
              '$scaleRepoVar at the seeded repository.');

      /// One fresh store, loaded and measured. Handed back rather than
      /// reduced to a count, because what a load leaves behind — the number
      /// cache *and* the marker-index coverage — is two answers, and the
      /// second is what tells a later stage which regime it is in.
      Future<WebworkGitHubIssueAnnotationStore> freshLoad(String what) async {
        final store = storeOn();
        addTearDown(store.dispose);
        await measure(what, () => store.load());
        return store;
      }

      int resolvedBy(WebworkGitHubIssueAnnotationStore store) =>
          corpus.where((s) => store.issueNumberFor(s) != null).length;

      final before = counter.count;
      final probe =
          await freshLoad('cold loadAll() over ${corpus.length} sections');
      final resolved = resolvedBy(probe);
      final m = measurements.last;
      report.line('- resolved $resolved of ${corpus.length} sections');

      // Which regime this run measured, stated rather than inferred. GitHub's
      // *list* and *search* indexes lag independently: measured here at 460
      // sections, the label-filtered list served all 460 while the marker
      // search answered `total_count: 283` and `incomplete_results: false`.
      // A complete-looking answer about a smaller world is not a complete
      // answer, and §6.1.1's skip is licensed only by the former — so every
      // later stage's cost depends on which of the two this line reports.
      final coverage = probe.markerIndexCoverage;
      report.line('- marker index: ${coverage?.indexed} indexed of '
          '${coverage?.known} known — '
          '${probe.markerIndexComplete ? 'complete' : '**behind**'}');
      expect(coverage, isNotNull,
          reason: 'a load must always leave a coverage figure, or the stages '
              'after it cannot say which regime they measured');
      expect(probe.markerIndexComplete,
          coverage!.indexed >= coverage.known,
          reason: 'the flag and the figures it was derived from must agree, '
              'or one of the two is being reported for decoration');
      report.line('- ${(m.requests / (corpus.length / 100)).toStringAsFixed(2)} '
          'requests per 100 sections — the family label is doing its job iff '
          'this stays near 1');
      expect(counter.count, greaterThan(before - 1)); // instrument is live

      // The cost shape is what this test asserts. *Completeness* is a
      // different claim, and one GitHub does not make: the family-label list is
      // the same eventually-consistent index §6.1 measures, so a load issued
      // moments after a burst of creates legitimately sees fewer sections than
      // were created. Asserting equality here would be asserting something
      // GitHub never promised — which is precisely how the first run of this
      // suite failed.
      // Since woneprpc70 a load also enumerates the section markers, so that
      // every later resolution can skip a search of its own. The budget it
      // touches is therefore not zero — it is **O(pages)**, paid once for the
      // repository, in place of the 2 searches per new section a create-flush
      // used to pay. That is the trade the amendment records.
      final pages = (corpus.length / 100).ceil();
      expect(m.searchesMade, lessThanOrEqualTo(pages + 1),
          reason: 'the marker enumeration is one search per page of 100, not '
              'one per section');
      expect(m.requests, lessThanOrEqualTo(pages * 2 + 3),
          reason: 'one label page and one marker page per 100, plus slack');

      if (resolved == corpus.length) {
        report.line('- the index was already complete at the first load');
        return;
      }

      // The shortfall is the burst-lag measurement the todo asks for, and it is
      // the one the quiet-repo numbers in D11 §6.1 cannot produce: those
      // measure a *single* create, this measures the tail of 237.
      report.line('- **the index lagged the seed by ${corpus.length - resolved} '
          'sections** — measuring catch-up');
      final started = DateTime.now();
      var caughtUp = false;
      for (var attempt = 1; attempt <= 12; attempt++) {
        await Future<void>.delayed(const Duration(seconds: 5));
        final now = resolvedBy(await freshLoad(
            'catch-up load $attempt (${DateTime.now().difference(started).inSeconds} s '
            'after the first)'));
        report.line('  - attempt $attempt: $now of ${corpus.length}');
        if (now == corpus.length) {
          caughtUp = true;
          report.line('- **index caught up after '
              '${DateTime.now().difference(started).inSeconds} s**');
          break;
        }
      }
      expect(caughtUp, isTrue,
          reason: 'the family-label index must eventually hold every issue '
              'that was created — if it does not, the whole-scope load is not '
              'a complete answer and §6.1 is wrong about it');
    }, timeout: const Timeout(Duration(minutes: 15)));

    test(
        'WONEPRPB20-S3: an edit-flush costs per-section requests, and a loaded '
        'store pays none of the resolution [0809]', () async {
      final corpus = await observedCorpus();
      report.heading(
          'S3 — edit-flush over existing sections (corpus: ${corpus.length})');

      expect(corpus, isNotEmpty,
          reason: 'S3 measures a flush over sections that already have issues '
              'and `$slug` holds none. Run S1 first (or the whole suite: '
              '`dart run tool/run_live_tests.dart --scale`), or point '
              '$scaleRepoVar at the seeded repository.');

      for (final n in arms) {
        if (corpus.length < n) {
          // Said, not skipped. An arm that vanishes from the report leaves a
          // reader comparing two runs that measured different things without
          // either of them mentioning it.
          report.line('- **the $n-section arm did not run**: the corpus holds '
              'only ${corpus.length}');
          continue;
        }
        final sections = corpus.take(n).toList();

        // (a) A **cold** store: nothing cached, so every section pays its own
        // resolution. This is the shape a flush takes when the user annotated
        // a section the store never loaded — which the write-behind base makes
        // the *default*, since `flush()` does not call `load()`.
        final cold = storeOn();
        addTearDown(cold.dispose);
        await measure('edit-flush of $n existing sections, cold store',
            () async {
          for (final sectionId in sections) {
            await cold.addComment(
              sectionId,
              WebworkComment(
                id: _uuid.v4(),
                created: DateTime.now().toUtc(),
                author: 'webwork-scale',
                body: 'cold edit-flush of $n',
              ),
            );
          }
          await cold.flush();
        });

        // (b) A **loaded** store: `load()` has filled the number cache, so
        // resolution is free and the only cost is the write itself. The gap
        // between (a) and (b) is what a whole-scope load buys.
        //
        // `load()`, deliberately, and not `loadAll()`: the latter is the
        // subclass transport hook and does not set the base's loaded flag, so a
        // store primed through it is populated but not *marked* loaded — and
        // the very next `addComment` walks the family label all over again. The
        // first run of this test made exactly that mistake and reported a cold
        // and a loaded store costing the same, which is the measurement saying
        // the setup was wrong rather than the store being wrong.
        final warm = storeOn();
        addTearDown(warm.dispose);
        await warm.load();
        await measure('edit-flush of $n existing sections, loaded store',
            () async {
          for (final sectionId in sections) {
            await warm.addComment(
              sectionId,
              WebworkComment(
                id: _uuid.v4(),
                created: DateTime.now().toUtc(),
                author: 'webwork-scale',
                body: 'warm edit-flush of $n',
              ),
            );
          }
          await warm.flush();
        });
      }
    }, timeout: const Timeout(Duration(hours: 1)));

    test(
        'WONEPRPB20-S4: a create-flush pays the search budget twice per new '
        'section when cold, and nothing at all when loaded [0809]', () async {
      // Extended, not read: S4 does not measure against the corpus, it ADDS
      // to it — 122 issues across the two arms — and the stage after it
      // measures a lag whose size is a function of how big the repository is.
      // A heading that said "at 460 sections" while the repository held 582
      // would understate the thing being measured by a quarter, which is the
      // same defect as reading a stale list, one stage later.
      final corpus = await observedCorpus();
      report.heading('S4 — create-flush of new sections '
          '(corpus at entry: ${corpus.length})');

      // Both arms, because woneprpc70 made them differ — though less than the
      // names suggest, and the reason is worth recording. A store that has not
      // been loaded **loads itself on first touch**: every mutator goes
      // through `loadSection`, which implies `load()`. So the "cold" arm pays
      // the marker enumeration too, just later; what it does *not* pay is a
      // search per section, which is the 2n this item removed. The genuinely
      // unindexed path — the one §6.1.1 forbids skipping on — is reached only
      // when the enumeration could not complete, and is covered by `C70-07`
      // where it can be provoked without a repository of a thousand issues.
      for (final loaded in const [false, true]) {
        report.line(loaded ? '**loaded store**' : '**cold store**');
        for (final n in arms) {
          final sections = List.generate(n, (_) => _uuid.v4());
          final store = storeOn();
          addTearDown(store.dispose);
          if (loaded) await store.load();

          final m = await measure(
              'create-flush of $n new sections (${loaded ? 'loaded' : 'cold'})',
              () async {
            for (final sectionId in sections) {
              await store.addComment(
                sectionId,
                WebworkComment(
                  id: _uuid.v4(),
                  created: DateTime.now().toUtc(),
                  author: 'webwork-scale',
                  body: 'create-flush of $n',
                ),
              );
            }
            await store.flush();
          });

          for (final sectionId in sections) {
            final number = store.issueNumberFor(sectionId);
            expect(number, isNotNull,
                reason: 'every new section must have got an issue');
            createdHere.add(sectionId);
            corpus.add(sectionId);
          }

          report.line('- ${(m.searches / n).toStringAsFixed(1)} searches per '
              'new section (the 30/minute budget is the binding one)');
          report.line('- ${(m.requests / n).toStringAsFixed(1)} requests per '
              'new section');
          if (!store.markerIndexComplete) {
            // The incomplete-index regime: one search when the edit loads the
            // section and one confirming negative after the shared wait, and
            // for a cold store the enumeration's pages (at most ten). A third
            // per section is the first pass searching again once the edit's
            // negative expired — woneprpd167, measured at ~3 for fifty.
            // Counted as searches MADE: a search GitHub's secondary limit
            // refused and the retry policy sent again is one search, not two
            // (2026-11-04: 102 requests for fifty, two of them refusals).
            expect(m.searchesMade, lessThanOrEqualTo(2 * n + (loaded ? 0 : 10)),
                reason: 'more than two searches per new section with the '
                    'index behind');
          }
          if (loaded) {
            // Asserted BOTH ways, on the regime the load actually reached.
            // §6.1.1 licenses the skip only on a complete index, and against a
            // real repository the marker index is routinely behind — GitHub's
            // search absorbs issues far more slowly than its list does. A
            // stage that asserted zero searches unconditionally would fail on
            // correct behaviour; one that asserted nothing when the index was
            // behind would pass without checking the flag was honoured at all.
            final coverage = store.markerIndexCoverage!;
            report.line('- marker index: ${coverage.indexed} indexed of '
                '${coverage.known} known — '
                '${store.markerIndexComplete ? 'complete' : '**behind**'}');
            if (store.markerIndexComplete) {
              expect(m.searchesMade, 0,
                  reason: 'the load enumerated every marker, so a create '
                      'resolves without asking the search index anything');
            } else {
              expect(m.searchesMade, greaterThan(0),
                  reason: 'the index was behind, so the per-section search is '
                      'the transfer-recovery path and MUST still run — a zero '
                      'here would mean the incomplete flag was ignored, which '
                      'is how a section acquires a second issue');
            }
          }
        }
      }
    }, timeout: const Timeout(Duration(hours: 2)));

    test(
        'WONEPRPB20-S5: the index lag at corpus scale, measured the same way '
        'as the quiet-repo numbers in D11 §6.1 [0809]', () async {
      final corpus = await observedCorpus();
      report.heading('S5 — index-consistency lag at ${corpus.length} sections');

      final lags = <Duration>[];
      for (var sample = 0; sample < 3; sample++) {
        final sectionId = _uuid.v4();
        final created = await client.createIssue(
          owner: owner,
          repo: repo,
          title: 'Webwork lag probe $sample',
          body: WebworkGitHubIssueAnnotationStore.encodeIssueBody(
            sectionId,
            null,
            seedBucket(sectionId),
          ),
          labels: [
            WebworkGitHubIssueAnnotationStore.familyLabel,
            WebworkGitHubIssueAnnotationStore.sectionLabel(sectionId),
          ],
        );
        corpus.add(sectionId);
        final at = DateTime.now();

        // The label-filtered list is the query the *write* path depends on:
        // `_resolveIssue` asks it before deciding no issue exists. A negative
        // here is what a too-short window turns into a duplicate.
        Duration? lag;
        for (var attempt = 0; attempt < 60; attempt++) {
          final found = await client.listAllIssues(
            owner: owner,
            repo: repo,
            state: 'all',
            labels: [
              WebworkGitHubIssueAnnotationStore.sectionLabel(sectionId)
            ],
          );
          if (found.any((i) => i.number == created.number)) {
            lag = DateTime.now().difference(at);
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        expect(lag, isNotNull,
            reason: 'the label-filtered list never showed issue '
                '#${created.number} within 30 s');
        lags.add(lag!);
        report.line('- sample $sample: issue #${created.number} appeared in '
            'the label-filtered list after '
            '${(lag.inMilliseconds / 1000).toStringAsFixed(1)} s');
      }

      final worst = lags.reduce((a, b) => a > b ? a : b);
      const window =
          WebworkGitHubIssueAnnotationStore.defaultListConsistencyWindow;
      worstLag = worst;
      report.line('- worst of ${lags.length} samples at corpus scale: '
          '${(worst.inMilliseconds / 1000).toStringAsFixed(1)} s');
      report.line('- quiet-repo baseline recorded in D11 §6.1: 5.7 s worst');
      report.line('- shipped default `listConsistencyWindow`: '
          '${window.inSeconds} s');
      report.line('- margin: '
          '${marginOf(worst: worst, window: window).toStringAsFixed(2)}× '
          '(D11 §6.1 asks for 2×)');

      // The margin is the assertion, not the bare comparison. D11 §6.1 sets the
      // window at "roughly double the worst measurement" precisely because the
      // failure is not symmetric — a window that merely *exceeds* the observed
      // lag is one bad day away from a duplicate issue, which nothing merges.
      // So this fails while the default is still nominally sufficient, which is
      // the only time raising it is cheap.
      //
      // And it fails saying WHAT TO CHANGE. A margin breach is not a defect in
      // the code under test; it is this check noticing that a number in a
      // specification has been outgrown by a repository this very suite grew.
      // A failure that says "raise the default" and stops has handed the reader
      // a research task at the moment they are least likely to take it.
      verdict = marginHolds(worst: worst, window: window)
          ? ScaleVerdict.ok
          : ScaleVerdict.amend;
      if (verdict == ScaleVerdict.amend) {
        report.line('');
        report.line(amendmentRequest(
          corpus: corpus.length,
          samples: lags.length,
          worst: worst,
          window: window,
        ));
      }

      expect(
        marginHolds(worst: worst, window: window),
        isTrue,
        reason: 'D11 §6.1 keeps the window at roughly double the worst observed '
            'lag; at ${(worst.inMilliseconds / 1000).toStringAsFixed(1)} s over '
            '${corpus.length} sections it no longer is. Raise '
            '`WebworkGitHubIssueAnnotationStore.defaultListConsistencyWindow` '
            '(lib/src/github/github_issue_store.dart) to '
            '${nextConsistencyWindow(worst).inSeconds} s and amend D11 §6.1 of '
            'the collaboration specification '
            '(wave1.spec_collaboration.webwork.md). This is a '
            'spec amendment, not a build break — see the AMENDMENT REQUESTED '
            'block above and in ${report.file.path}',
      );
    }, timeout: const Timeout(Duration(minutes: 30)));

    test(
        'WONEPRPB20-S6: no section anywhere in the corpus has two issues '
        '[0809]', () async {
      report.heading('S6 — duplicate check across the whole family label');

      final all = await client.listAllIssues(
        owner: owner,
        repo: repo,
        state: 'all',
        labels: const [WebworkGitHubIssueAnnotationStore.familyLabel],
      );
      final bySection = <String, List<int>>{};
      for (final issue in all) {
        final sectionId =
            WebworkGitHubIssueAnnotationStore.sectionIdOf(issue.body);
        if (sectionId == null) continue;
        bySection.putIfAbsent(sectionId, () => []).add(issue.number);
      }
      final duplicates = {
        for (final e in bySection.entries)
          if (e.value.length > 1) e.key: e.value,
      };
      report.line('- ${all.length} family-labelled issues over '
          '${bySection.length} distinct sections');
      report.line('- ${createdHere.length} of them were created by a flush in '
          'this run');
      report.line(duplicates.isEmpty
          ? '- **no duplicates**'
          : '- **DUPLICATES: $duplicates**');

      expect(duplicates, isEmpty,
          reason: 'a duplicate is the failure mode of a too-short consistency '
              'window, and nothing merges it');
    }, timeout: const Timeout(Duration(minutes: 15)));

    // **After S6, and the order is load-bearing.** S4 and S5 measure a create
    // and have no further use for what they created; S6 is the one stage that
    // wants every issue the repository has ever held. So the run's own
    // creations are retired at its end, once S6 has seen them — S7 before S6
    // would hide from the duplicate check exactly the issues most likely to
    // be duplicates (woneprpd91).
    test(
        'WONEPRPB20-S7: the corpus is brought back to its target — the newest '
        'surplus issues retired and closed (opt-in, $scaleRetireVar=1) [0930]',
        () async {
      report.heading('S7 — retirement of the surplus');
      if (!retire) {
        report.line('- not requested: set $scaleRetireVar=1 to retire the '
            'surplus. A retirement is as irreversible as a create.');
        return;
      }
      final all = await client.listAllIssues(
        owner: owner,
        repo: repo,
        state: 'all',
        labels: const [WebworkGitHubIssueAnnotationStore.familyLabel],
      );
      final sectionOf = <int, String>{
        for (final issue in all)
          if (WebworkGitHubIssueAnnotationStore.sectionIdOf(issue.body)
              case final String id)
            issue.number: id,
      };
      final surplus =
          surplusToRetire(numbers: sectionOf.keys, target: target);
      report.line('- ${sectionOf.length} annotated sections, target $target: '
          '${surplus.length} to retire'
          '${retireBudget > Duration.zero ? ', budget $retireBudget' : ''}');
      if (surplus.isEmpty) {
        corpusAfter = sectionOf.length;
        return;
      }

      final store = storeOn();
      addTearDown(store.dispose);
      final deadline =
          retireBudget > Duration.zero ? DateTime.now().add(retireBudget) : null;
      final m = await measure('retire ${surplus.length} issues', () async {
        for (final number in surplus) {
          if (deadline != null && DateTime.now().isAfter(deadline)) break;
          // The same steps a folder retirement performs (D11 §5), per issue,
          // then closed — closing is the corpus's decision, not the store's.
          await store.retireIssue(sectionId: sectionOf[number]!, number: number);
          await client.closeIssue(owner: owner, repo: repo, number: number);
          retiredThisRun++;
        }
      });
      report.line('- retired $retiredThisRun of ${surplus.length} '
          '(${retiredThisRun == 0 ? 0 : (m.elapsed.inMilliseconds / retiredThisRun).round()} ms each)');
      if (retiredThisRun < surplus.length) {
        report.line('- **${surplus.length - retiredThisRun} still surplus**: '
            'the budget ran out; the next run resumes, since a retired issue '
            'is no longer family-labelled');
      }

      // Re-observed, not computed: the walk is what every later run trusts.
      observed = null;
      corpusAfter = (await observedCorpus()).length;
      report.line('- corpus after: $corpusAfter');
      if (retiredThisRun == surplus.length) {
        expect(corpusAfter, target,
            reason: 'a full retirement leaves the corpus at its target');
      }
    }, timeout: const Timeout(Duration(hours: 2)));
  });
}
