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
/// close it) and it spends most of an hour's core quota.
///
/// ```bash
/// export GITHUB_TEST_TOKEN=github_pat_…            # Issues: read & write
/// export WEBWORK_SCALE_TEST=1                      # the explicit opt-in
/// export WEBWORK_SCALE_REPO=al-the-bear/tom_webwork_livetest   # optional
/// export WEBWORK_SCALE_SECTIONS=250                # optional
/// dart test test/woneprpb20_github_issue_scale_live_test.dart
/// ```
///
/// **The seed is idempotent and resumable.** It counts the family-labelled
/// issues already present and tops up to the target, so a second run costs
/// nothing and a run interrupted by a rate limit resumes where it stopped. That
/// is what makes the corpus a standing fixture rather than a per-run cost — and
/// what makes "cold whole-scope load at N sections" a repeatable measurement
/// instead of a one-off anecdote.
///
/// Every measurement is appended to a report under `ztmp/` and echoed to the
/// console, because the numbers are the deliverable: they land in D11 §6.1.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:uuid/uuid.dart';

import 'support/github_live.dart';

import 'support/workspace_roots.dart';

/// The opt-in. A token alone is not enough — see the library doc.
const scaleOptInVar = 'WEBWORK_SCALE_TEST';

/// `owner/repo` of the corpus repository.
const scaleRepoVar = 'WEBWORK_SCALE_REPO';

/// How many annotated sections the corpus should hold.
const scaleSizeVar = 'WEBWORK_SCALE_SECTIONS';

const defaultScaleRepo = 'al-the-bear/tom_webwork_livetest';
const defaultScaleSections = 250;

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
          todo: WebworkTodo(
            id: _uuid.v4(),
            title: 'Corpus todo for $sectionId',
            status: WebworkTodoStatus.inProgress,
            priority: WebworkTodoPriority.medium,
          ),
          envelope: WebworkAnnotationEnvelope(
            created: _t0,
            author: 'webwork-scale-fixture',
          ),
        ),
      ],
      appointments: [
        WebworkAppointment(
          id: _uuid.v4(),
          title: 'Corpus appointment',
          start: DateTime.utc(2026, 8, 10, 14),
          end: DateTime.utc(2026, 8, 10, 15),
        ),
      ],
    );

/// Accumulates the report so a failure part way through still leaves the
/// measurements that did complete.
class ScaleReport {
  final File file;
  final StringBuffer _buffer = StringBuffer();

  ScaleReport(this.file);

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
  final Duration elapsed;
  final Map<String, int> byShape;

  const Measurement({
    required this.what,
    required this.requests,
    required this.searches,
    required this.throttled,
    required this.elapsed,
    required this.byShape,
  });

  @override
  String toString() => '$what: $requests requests '
      '($searches search, $throttled throttled) '
      'in ${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

void main() {
  final config = GitHubLiveConfig.fromEnvironment();
  final optIn = Platform.environment[scaleOptInVar];
  if (config == null || optIn == null || optIn.isEmpty || optIn == '0') {
    test(
      'WONEPRPB20-SCALE: skipped — set $githubTokenVar and $scaleOptInVar to '
      'run the GitHub-Issues scale measurement [0809]',
      () {},
      skip: 'set $githubTokenVar and $scaleOptInVar=1 (and optionally '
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
  final owner = slug.split('/')[0];
  final repo = slug.split('/')[1];
  final token = config.token;

  final report = ScaleReport(
    File('${workspaceZtmp().path}/woneprpb20_github_scale_report.md'),
  );

  late CountingHttpClient counter;
  late GitHubApiClient client;

  /// Section ids the corpus holds, discovered by the seed step and reused by
  /// every measurement that needs an *existing* section.
  final corpus = <String>[];

  /// Sections this run created that the corpus did not already have, so the
  /// duplicate check can distinguish "seeded" from "flushed".
  final createdHere = <String>[];

  final measurements = <Measurement>[];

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

  setUpAll(() {
    counter = CountingHttpClient();
    client = GitHubApiClient(token: token, httpClient: counter.shared);
    report.file.parent.createSync(recursive: true);
    report.line('# woneprpb20 — GitHub-Issues backend at scale');
    report.line('');
    report.line('Repository: `$slug` · target corpus: $target sections · '
        'run at ${DateTime.now().toUtc().toIso8601String()}');
  });

  tearDownAll(() {
    report.heading('Summary');
    for (final m in measurements) {
      report.line('- $m');
    }
    client.close();
    counter.close();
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
      final existing = await client.listAllIssues(
        owner: owner,
        repo: repo,
        state: 'all',
        labels: const [WebworkGitHubIssueAnnotationStore.familyLabel],
      );
      for (final issue in existing) {
        final sectionId =
            WebworkGitHubIssueAnnotationStore.sectionIdOf(issue.body);
        if (sectionId != null) corpus.add(sectionId);
      }
      report.line('- corpus already holds ${corpus.length} sections '
          '(${existing.length} family-labelled issues)');

      final missing = target - corpus.length;
      if (missing <= 0) {
        report.line('- nothing to seed');
        return;
      }

      // Seeded through `createIssue` + `encodeIssueBody` rather than through a
      // store flush, deliberately: a flush would pay the §6.1 search per
      // section, which is the *measurement* (S4), not the fixture. The fixture
      // has to be cheap enough to be affordable at all.
      final m = await measure('seed $missing sections', () async {
        for (var i = 0; i < missing; i++) {
          final sectionId = _uuid.v4();
          final issue = await client.createIssue(
            owner: owner,
            repo: repo,
            title: 'Webwork corpus section ${corpus.length + i + 1}',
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
        report.line('- **${m.throttled} requests were throttled and retried** — '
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
      report.heading('S2 — cold whole-scope load');

      /// One fresh store's view of the corpus: how many sections it resolved.
      Future<int> resolvedByAFreshLoad(String what) async {
        final store = storeOn();
        addTearDown(store.dispose);
        await measure(what, () => store.loadAll());
        return corpus.where((s) => store.issueNumberFor(s) != null).length;
      }

      final before = counter.count;
      final resolved = await resolvedByAFreshLoad(
          'cold loadAll() over ${corpus.length} sections');
      final m = measurements.last;
      report.line('- resolved $resolved of ${corpus.length} sections');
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
      expect(m.searches, lessThanOrEqualTo(pages + 1),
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
        final now = await resolvedByAFreshLoad(
            'catch-up load $attempt (${DateTime.now().difference(started).inSeconds} s '
            'after the first)');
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
      report.heading('S3 — edit-flush over existing sections');

      for (final n in const [1, 10, 100]) {
        if (corpus.length < n) continue;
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
      report.heading('S4 — create-flush of new sections');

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
        for (final n in const [1, 10, 50]) {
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
          }

          report.line('- ${(m.searches / n).toStringAsFixed(1)} searches per '
              'new section (the 30/minute budget is the binding one)');
          report.line('- ${(m.requests / n).toStringAsFixed(1)} requests per '
              'new section');
          if (loaded) {
            expect(m.searches, 0,
                reason: 'the load enumerated the markers, so a create resolves '
                    'without asking the search index anything');
          }
        }
      }
    }, timeout: const Timeout(Duration(hours: 2)));

    test(
        'WONEPRPB20-S5: the index lag at corpus scale, measured the same way '
        'as the quiet-repo numbers in D11 §6.1 [0809]', () async {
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
      report.line('- worst of ${lags.length} samples at corpus scale: '
          '${(worst.inMilliseconds / 1000).toStringAsFixed(1)} s');
      report.line('- quiet-repo baseline recorded in D11 §6.1: 5.7 s worst');
      report.line('- shipped default `listConsistencyWindow`: '
          '${window.inSeconds} s');

      // The margin is the assertion, not the bare comparison. D11 §6.1 sets the
      // window at "roughly double the worst measurement" precisely because the
      // failure is not symmetric — a window that merely *exceeds* the observed
      // lag is one bad day away from a duplicate issue, which nothing merges.
      // So this fails while the default is still nominally sufficient, which is
      // the only time raising it is cheap.
      expect(
        worst * 2,
        lessThanOrEqualTo(window),
        reason: 'the window must stay at roughly double the worst observed lag '
            '(D11 §6.1); at ${(worst.inMilliseconds / 1000).toStringAsFixed(1)} '
            's worst it no longer is, so raise the default and record the new '
            'measurement beside the existing ones',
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
  });
}
