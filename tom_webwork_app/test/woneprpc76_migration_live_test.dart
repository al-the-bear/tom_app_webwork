/// woneprpc76 — the D11 §5 migration and its retirement, against a **real
/// repository**, through the composition root; and woneprpd96, the
/// sidecar ↔ Issues **round trip** through the same factory.
///
/// `woneprpb21` tested the copy and the retirement against `FakeGitHubServer`,
/// which answers label queries from a map and is therefore perfectly
/// consistent. Real GitHub is not, and §5 states retirement as an
/// **observable**: "a freshly constructed store of the source backend on the
/// same folder loads **zero** buckets". That is the sentence the retirement UI
/// asks an operator to verify, so if reconstructing the store right after
/// retiring still shows the old annotations, the operator's natural
/// verification step tells them the retirement failed when it did not — and
/// the likely next act is to retire again or migrate back.
///
/// **What this measures.** How long a newly constructed store keeps finding the
/// retired sections. The answer decides whether §5's observable is immediate or
/// only eventual, and the amendment has to say which with the measurement
/// behind it rather than the other way round.
///
/// The relevant lag is **not** the one D11 §6.1 sizes. That is the *list*
/// index, measured at 5.7–7.4 s. Retirement also has to clear the **search**
/// index, because a load enumerates section markers and rescues anything the
/// labels missed — and `woneprpc73` measured that index two-thirds complete at
/// best (283 of 460 in one repository, 293 of 464 in another). A retired
/// issue's neutralised body reaching search is a different quantity from a
/// removed label reaching the list.
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…              # Contents RW + Issues RW
/// export GITHUB_TEST_REPO=owner/repo      # optional; workspace default
/// flutter test test/woneprpc76_migration_live_test.dart
/// ```
///
/// **Which credential.** The requirement is **Contents: read & write and
/// Issues: read & write** on that one repository — a permission set, not a kind
/// of token. Exercised under the fleet's **classic** PAT (`ghp_` carrying
/// `repo`, measured by `woneprpb22`); this suite creates no branch, so
/// `GitHubLiveBranch`'s scope refusal does not reach it. A fine-grained PAT
/// with the same permission should also work and has **not** been tried — this
/// fleet has never held one. See `package:tom_test_support/github_live.dart`.
library;
// Section references: D11

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

import 'package:tom_test_support/github_live.dart';
import 'package:tom_test_support/settle.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _uuid = Uuid();
final _t0 = DateTime.utc(2026, 9, 22, 9);

/// How long to keep asking whether the retired sections are gone.
///
/// Generous on purpose: the point is to **measure**, and a deadline shorter
/// than the answer would report "never converged" about a quantity that simply
/// takes longer than somebody guessed.
const _convergenceDeadline = Duration(minutes: 4);

/// How often to ask again.
const _samplePeriod = Duration(seconds: 10);

/// The two indexes a fresh store consults, asked **directly**.
///
/// The obvious probe — build a whole store per sample and read
/// `issueNumberFor` — is what the first run did, and it timed out: a rebuild
/// is a paginated label walk *plus* a marker enumeration over the entire
/// repository, which at ~600 annotated issues is a dozen requests and several
/// seconds, for a question about three sections.
///
/// Asking the two queries directly is cheaper **and says more**. §6.1's
/// resolution order is number cache → label list → marker search, so a fresh
/// store still resolves a retired section iff one of the latter two still
/// answers. Sampling them separately therefore reports *which* index is the
/// laggard, which is the thing D11 §5's observable actually turns on — and the
/// whole-store check still runs, once, at the end, so the observable is
/// confirmed in the terms §5 states it.
enum _Index { label, marker }

/// How many of [sections] the given [index] answers for.
///
/// Two queries rather than a store build: §6.1's resolution order is number
/// cache → label list → marker search, so a fresh store resolves a section iff
/// one of the latter two still answers. Sampling them separately is cheaper —
/// a store build walks the whole repository — and says *which* index is the
/// laggard, which is what D11 §5's observable turns on.
Future<int> _countIn(
  GitHubApiClient client,
  String owner,
  String repo,
  _Index index,
  List<String> sections,
) async {
  var seen = 0;
  for (final sectionId in sections) {
    switch (index) {
      case _Index.label:
        final found = await client.listAllIssues(
          owner: owner,
          repo: repo,
          state: 'all',
          labels: [
            TomIssueFormat(webworkCollaborationNames).anchorLabel(sectionId),
          ],
        );
        if (found.isNotEmpty) seen++;
      case _Index.marker:
        final found = await client.searchIssues(
          query:
              'repo:$owner/$repo is:issue '
              '"${TomIssueFormat(webworkCollaborationNames).anchorMarker(sectionId)}"'
              ' in:body',
          perPage: 1,
        );
        if (found.totalCount > 0) seen++;
    }
  }
  return seen;
}

void main() {
  final config = TomGitHubLiveConfig.fromEnvironment();
  if (config == null) {
    test(
      'WONEPRPC76-LIVE: skipped — '
      '${tomLiveSkipTitle('the §5 migration against real Issues')} [0922]',
      () {},
      skip: tomLiveSkipReason(),
    );
    return;
  }

  final owner = config.repo.split('/')[0];
  final name = config.repo.split('/')[1];
  final run = _uuid.v4().substring(0, 8);
  final folder = 'github:${config.repo}/woneprpc76-$run';
  final locator = '$folder/handbook.webwork.kdbx';

  final opened = <int>[];
  final controllers = <TomAnnotationController>[];

  TomAnnotationController controllerWith({
    TomAnnotationBackend backend = TomAnnotationBackend.githubIssues,
    String? scope,
  }) {
    final controller = TomAnnotationController(
      scopeFor: webworkAnnotationScopeFor,
      settings: TomCollaborationSettings(backends: {scope ?? folder: backend}),
      createStore: webworkAnnotationStores(
        // A default key, so the §4.2 encrypted sidecar — the only form a
        // remote folder can hold (woneprpc76) — can actually be opened.
        keys: TomKdbxKeyProvider(
          defaultKey: Credentials(ProtectedValue.fromString('woneprpc76')),
        ),
        tokens: TomInMemoryTokenSource([
          TomToken(host: TomGitHubStorage.host, secret: config.token),
        ]),
        journalMedium: TomMemoryBundleMedium(),
        storageBackends: [
          const TomLocalFileSystemStorage(),
          TomGitHubStorage(
            tokens: TomInMemoryTokenSource([
              TomToken(host: TomGitHubStorage.host, secret: config.token),
            ]),
          ),
        ],
      ),
      persistSettings: (_) async => true,
    );
    controllers.add(controller);
    return controller;
  }

  tearDownAll(() async {
    for (final controller in controllers) {
      controller.dispose();
    }
    controllers.clear();
    if (opened.isEmpty) return;
    final client = GitHubApiClient(token: config.token);
    for (final number in opened) {
      try {
        await client.closeIssue(owner: owner, repo: name, number: number);
      } on GitHubException {
        // Best effort: GitHub cannot delete an issue, and one left open is
        // untidy rather than harmful.
      }
    }
    client.close();
  });

  TomGitHubIssueAnnotationStore issueStoreOf(
    TomAnnotationController controller, {
    TomAnnotationScope? scope,
  }) {
    final store = controller.storeForScope(
      scope ?? TomAnnotationScope(names: webworkCollaborationNames, folder),
    );
    expect(store, isA<TomGitHubIssueAnnotationStore>());
    return store! as TomGitHubIssueAnnotationStore;
  }

  /// Seeds [sections] sections with all three annotation kinds and flushes.
  Future<void> seed(TomAnnotationStore store, List<String> sections) async {
    for (final sectionId in sections) {
      await store.addComment(
        sectionId,
        TomComment(
          id: _uuid.v4(),
          created: _t0,
          author: 'woneprpc76',
          body: 'Seeded for the retirement measurement.',
        ),
      );
      await store.addTodo(
        sectionId,
        TomAnnotatedTodo(
          item: TomItem(
            id: _uuid.v4(),
            headline: 'Verify the retirement',
            created: _t0,
            author: 'woneprpc76',
          ),
        ),
      );
      await store.addAppointment(
        sectionId,
        CalendarAppointment(
          id: _uuid.v4(),
          title: 'Read the report',
          start: DateTime.utc(2026, 9, 23, 10),
          end: DateTime.utc(2026, 9, 23, 11),
        ),
      );
    }
    await store.flush();
  }

  test('WONEPRPC76-L1: after a retirement, how long does a freshly constructed '
      'store keep finding the retired sections? [0922]', () async {
    final sections = [for (var i = 0; i < 3; i++) _uuid.v4()];

    final seeder = controllerWith();
    await seeder.retain(locator);
    final store = issueStoreOf(seeder);
    await seed(store, sections);
    for (final sectionId in sections) {
      final number = store.issueNumberFor(sectionId);
      expect(number, isNotNull, reason: 'every section got an issue');
      opened.add(number!);
    }

    final client = GitHubApiClient(token: config.token);
    addTearDown(client.close);

    /// How many of [sections] the given index still answers for.
    Future<int> stillIn(_Index index) =>
        _countIn(client, owner, name, index, sections);

    // ANTI-VACUITY, and it is the whole difference between a measurement and
    // a coincidence. These sections were created moments ago, and GitHub's
    // **search** index lags creation badly — `woneprpc73` measured it holding
    // 283 of 460 markered issues in one repository and 293 of 464 in another.
    // If search never held them, then searching for their markers after the
    // retirement finds nothing *because they were never there*, and the run
    // would report a clean convergence having proved nothing about the index
    // a retirement actually has to clear.
    //
    // So the two indexes are asked BEFORE the act, and what each answers
    // decides what this run is entitled to conclude.
    // Waited for, not merely checked. A section reaches both indexes on
    // GitHub's own schedule — D11 §6.1 measures 5–7 s for the label list — so
    // sampling immediately after the seed finds a mixture, and the first run
    // of this measurement did exactly that: 2 of 3. Retiring then would have
    // reported a clean convergence for a section the indexes never held.
    var labelBefore = 0;
    var markerBefore = 0;
    final indexedBy = DateTime.now().add(const Duration(minutes: 3));
    while (DateTime.now().isBefore(indexedBy)) {
      labelBefore = await stillIn(_Index.label);
      markerBefore = await stillIn(_Index.marker);
      if (labelBefore == sections.length && markerBefore == sections.length) {
        break;
      }
      await Future<void>.delayed(const Duration(seconds: 5));
    }

    // The act under measurement. `retire()` neutralises each body marker and
    // drops the family and section labels.
    await store.retire();
    final retiredAt = DateTime.now();

    final samples = <String>[];
    var converged = false;
    Duration? convergedAfter;
    while (DateTime.now().difference(retiredAt) < _convergenceDeadline) {
      final elapsed = DateTime.now().difference(retiredAt);
      final byLabel = await stillIn(_Index.label);
      final byMarker = await stillIn(_Index.marker);
      samples.add(
        '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s: '
        'label $byLabel/${sections.length}, '
        'marker $byMarker/${sections.length}',
      );
      if (byLabel == 0 && byMarker == 0) {
        converged = true;
        convergedAfter = DateTime.now().difference(retiredAt);
        break;
      }
      await Future<void>.delayed(_samplePeriod);
    }

    // The observable §5 actually states, checked ONCE — a whole-store build is
    // a dozen requests over the repository, which is why it is not the thing
    // sampled, but it is the thing claimed.
    // Not `addTearDown(fresh.dispose)`: `controllerWith` already registers
    // every controller it builds with `tearDownAll`, and disposing twice
    // throws — `ChangeNotifier.dispose` asserts on it, by Flutter's
    // convention that dispose happens once. Making the controller's dispose
    // idempotent would have hidden that, so the duplicate registration is what
    // moved.
    final fresh = controllerWith();
    await fresh.retain(locator);
    final probe = issueStoreOf(fresh);
    final resolvedByAFreshStore = sections
        .where((s) => probe.issueNumberFor(s) != null)
        .length;
    await fresh.release(locator);

    // The numbers are the deliverable — they decide what D11 §5's observable
    // may claim — so they are printed whatever the verdict.
    // ignore: avoid_print
    print(
      'WONEPRPC76-L1 retirement convergence on ${config.repo}:\n'
      'BEFORE the retirement: label $labelBefore/${sections.length}, '
      'marker $markerBefore/${sections.length}'
      '${markerBefore == 0 ? '  <-- search never held these sections, so '
                'this run measures the LABEL index only' : ''}\n'
      '${samples.join('\n')}\n'
      '${converged ? 'CONVERGED after '
                '${(convergedAfter!.inMilliseconds / 1000).toStringAsFixed(1)} s' : 'DID NOT CONVERGE within '
                '${_convergenceDeadline.inSeconds} s'}\n'
      'a freshly constructed store resolved $resolvedByAFreshStore of '
      '${sections.length}',
    );

    expect(
      labelBefore,
      sections.length,
      reason:
          'every section must be resolvable BEFORE the retirement, or '
          'finding it gone afterwards says nothing about the act',
    );
    expect(
      markerBefore,
      sections.length,
      reason:
          'and the SEARCH index must hold them too — it is the one a '
          'retirement has to clear by neutralising the body marker, and a '
          'section it never indexed would make that half of the measurement '
          'vacuous',
    );
    expect(
      resolvedByAFreshStore,
      0,
      reason:
          'D11 §5 states the observable as "a freshly constructed store '
          'loads zero buckets". This is that sentence, checked once at the '
          'end; the samples above say which index took the longest to get '
          'there.',
    );
    // THE CONTRACT, after the measurement decided it. `retireSource` now waits
    // out the consistency window before returning, so §5's observable holds as
    // written: the **first** sample, taken the instant `retire()` returns,
    // must already be clean. Before the wait it was not — 1 of 3 still
    // resolved at t=0, converging at 13.7 s — and an operator verifying in
    // that gap would have been told the retirement failed when it had not.
    expect(
      samples.first,
      endsWith('label 0/3, marker 0/3'),
      reason:
          'the first sample is taken the instant `retire()` returns, and '
          'D11 §5 says a freshly constructed store loads zero buckets THEN. '
          'Samples:\n${samples.join('\n')}',
    );
    expect(
      converged,
      isTrue,
      reason: 'and it must stay converged for the rest of the window',
    );
  }, timeout: const Timeout(Duration(minutes: 12)));

  test(
    'WONEPRPD96-L1: the sidecar ↔ Issues round trip, both directions '
    'through webworkAnnotationStores, against a real repository [0930]',
    () async {
      // Its own folder, so this case and L1 above share nothing in the
      // repository: L1 measures a retirement's convergence and a second store
      // over the same folder would be a second writer of the same labels.
      final roundTripFolder = 'github:${config.repo}/woneprpd96-$run';
      final roundTripLocator = '$roundTripFolder/handbook.webwork.kdbx';
      final scope = TomAnnotationScope(
        names: webworkCollaborationNames,
        roundTripFolder,
      );
      final sections = [for (var i = 0; i < 3; i++) _uuid.v4()];

      // The storage the factory itself resolves for this folder, held here
      // only to ASK the repository what it holds — never to write.
      final storage = TomGitHubStorage(
        tokens: TomInMemoryTokenSource([
          TomToken(host: TomGitHubStorage.host, secret: config.token),
        ]),
      );
      final container = TomCollaborationForm.kdbx.locatorIn(
        TomAnnotationScope(roundTripFolder, names: webworkCollaborationNames),
      );
      Future<bool> containerExists() async =>
          await storage.headOf(container) != null;

      // This client is not the one that wrote, so the store's own replica
      // window does not cover it: right after a commit, GitHub may answer it
      // from a replica that has not seen the commit yet. That window is not
      // what this case measures, so each check settles to the state the step
      // should have produced, and a container that never reaches it is still a
      // failure, below (wonecmpc5: the one red run read "STILL THERE" at the
      // end this way).
      //
      // Every check prints how many reads it took, so a run that needed more
      // than one shows the lag it absorbed instead of hiding it.
      Future<bool> containerSettlesTo(bool expected, String what) async {
        final clock = Stopwatch()..start();
        var reads = 0;
        try {
          return await tomSettleUntil(
            what: what,
            read: () {
              reads++;
              return containerExists();
            },
            done: (present) => present == expected,
          );
        } on TomSettleTimeout {
          return !expected;
        } finally {
          // ignore: avoid_print
          print(
            'WONEPRPD96-L1 check "$what": $reads read(s) over '
            '${clock.elapsedMilliseconds} ms',
          );
        }
      }

      // 1. The folder starts on the SIDECAR. A remote folder can only hold the
      //    §4.2 encrypted form, and the factory is what decides that — this
      //    test hands it the backend and the key and nothing else.
      final controller = controllerWith(
        backend: TomAnnotationBackend.sidecar,
        scope: roundTripFolder,
      );
      await controller.retain(roundTripLocator);
      final seededStore = controller.storeForScope(scope);
      expect(
        seededStore,
        isA<WebworkKdbxAnnotationStore>(),
        reason:
            'the factory must build the encrypted sidecar over GitHub '
            'storage for a github: folder (woneprpc76)',
      );
      await seed(seededStore!, sections);
      expect(
        await containerSettlesTo(true, 'the seeded sidecar present'),
        isTrue,
        reason:
            'the seed is a collaboration.webwork.kdbx in the scratch '
            'repository, or the first direction has nothing to read',
      );

      // 2. Sidecar → Issues. The copy reads the source through `loadSection`
      //    per section and writes the target the same way; on the Issues side
      //    that is where a bucket's comments actually arrive, which a fake
      //    answering everything from `load()` cannot fail.
      final toIssues = await controller.beginMigration(
        scope: scope,
        to: TomAnnotationBackend.githubIssues,
      );
      final issueStore = issueStoreOf(controller, scope: scope);
      for (final sectionId in sections) {
        final number = issueStore.issueNumberFor(sectionId);
        expect(number, isNotNull, reason: 'every section got an issue');
        opened.add(number!);
      }

      // 3. Retire the sidecar: the container leaves the folder for
      //    `.history/collaboration/<stamp>.retired.webwork.kdbx`, which is what
      //    "retired rather than lying about" means for this form.
      await toIssues.retireSource(heldSections: toIssues.report.anchors);
      final containerAfterRetire = await containerSettlesTo(
        false,
        'the retired sidecar gone',
      );

      // 4. Issues → sidecar. The factory builds a FRESH encrypted store — the
      //    retired container is not discoverable — so the second report must
      //    be a full copy with nothing skipped, not an overlap.
      //
      //    What it copies is MORE than was seeded, and the first run of this
      //    case is what established it: an issue is keyed by the section UUID
      //    and names no folder, so an Issues source is the **repository**, and
      //    a migration out of Issues carries every annotated section the
      //    repository holds — here, this run's three plus whatever earlier
      //    live suites left un-retired (22 sections on 2026-09-30). The test
      //    therefore asserts the seeded sections came back complete and that
      //    the report covers at least them; it does not assert equality, which
      //    would be asserting that the scratch repository is empty.
      final toSidecar = await controller.beginMigration(
        scope: scope,
        to: TomAnnotationBackend.sidecar,
      );
      final returned = controller.storeForScope(scope);
      expect(returned, isA<WebworkKdbxAnnotationStore>());
      final returnedCounts = {
        for (final sectionId in sections)
          sectionId: (
            comments: returned!.annotationsFor(sectionId).comments.length,
            todos: returned.annotationsFor(sectionId).todos.length,
            appointments: returned
                .annotationsFor(sectionId)
                .appointments
                .length,
          ),
      };
      final containerAfterReturn = await containerSettlesTo(
        true,
        'the returned sidecar present',
      );

      // 5. Retire the Issues source: markers neutralised, labels dropped, and
      //    `retireSource` waits out the consistency window before returning.
      //    Repository-wide, for the reason step 4 states — which in the scratch
      //    repository retires other suites' residue, and in a repository with
      //    two folders on Issues would retire the other folder's annotations.
      //    Every carried section is passed as held on purpose: the scratch
      //    repository belongs to the suites, and clearing their residue is the
      //    point. In a user's repository the panel passes the open documents'
      //    sections and refuses this (D11 §5).
      await toSidecar.retireSource(heldSections: toSidecar.report.anchors);

      // 6. Leave nothing live in the scratch repository: the sidecar that is
      //    now serving the folder is retired the way §5 retires any source, so
      //    the container is gone from the folder and a snapshot sits in
      //    `.history/`. Done on the store directly, since the controller
      //    refuses to retire the backend that is serving the folder — this is
      //    cleanup, not the act under test.
      await returned!.retire();
      final containerAtEnd = await containerSettlesTo(
        false,
        'the final sidecar retired',
      );
      await controller.release(roundTripLocator);

      // ignore: avoid_print
      print(
        'WONEPRPD96-L1 round trip on ${config.repo} ($roundTripFolder):\n'
        'sidecar -> issues: sections ${toIssues.report.anchorCount}, '
        'comments ${toIssues.report.comments}, todos ${toIssues.report.todos}, '
        'appointments ${toIssues.report.appointments}, '
        'skipped ${toIssues.report.skipped.length}, '
        'pin persisted ${toIssues.pinPersisted}\n'
        'container after retiring the sidecar: '
        '${containerAfterRetire ? 'STILL THERE' : 'gone'}\n'
        'issues -> sidecar (the REPOSITORY, not the folder): '
        'sections ${toSidecar.report.anchorCount}, '
        'comments ${toSidecar.report.comments}, '
        'todos ${toSidecar.report.todos}, '
        'appointments ${toSidecar.report.appointments}, '
        'skipped ${toSidecar.report.skipped.length}\n'
        'container after the return: '
        '${containerAfterReturn ? 'present' : 'MISSING'}; '
        'at the end: ${containerAtEnd ? 'STILL THERE' : 'retired'}',
      );

      expect(toIssues.from, TomAnnotationBackend.sidecar);
      expect(toIssues.to, TomAnnotationBackend.githubIssues);
      expect(toIssues.report.anchorCount, sections.length);
      expect(toIssues.report.comments, sections.length);
      expect(toIssues.report.todos, sections.length);
      expect(toIssues.report.appointments, sections.length);
      expect(
        toIssues.report.skipped,
        isEmpty,
        reason:
            'the Issues target was empty: a skip here means a section '
            'of an earlier run answered for one of these fresh uuids',
      );
      expect(
        containerAfterRetire,
        isFalse,
        reason:
            'retiring the encrypted sidecar deletes the container from '
            'the folder (a snapshot goes to .history/)',
      );

      expect(toSidecar.from, TomAnnotationBackend.githubIssues);
      expect(toSidecar.to, TomAnnotationBackend.sidecar);
      expect(
        toSidecar.report.anchorCount,
        greaterThanOrEqualTo(sections.length),
        reason:
            'an Issues source is the repository (D11 §6): the return '
            'carries at least the sections this run seeded',
      );
      expect(toSidecar.report.comments, greaterThanOrEqualTo(sections.length));
      expect(toSidecar.report.todos, greaterThanOrEqualTo(sections.length));
      expect(
        toSidecar.report.appointments,
        greaterThanOrEqualTo(sections.length),
      );
      expect(
        toSidecar.report.skipped,
        isEmpty,
        reason:
            'the return lands in a FRESH container; an overlap here means '
            'the retired one was discovered and served again',
      );
      for (final sectionId in sections) {
        expect(returnedCounts[sectionId], (
          comments: 1,
          todos: 1,
          appointments: 1,
        ), reason: 'section $sectionId came back with every kind');
      }
      expect(
        containerAfterReturn,
        isTrue,
        reason: 'the return wrote a collaboration.webwork.kdbx to the folder',
      );
      expect(
        containerAtEnd,
        isFalse,
        reason: 'and the scratch repository is left with it retired',
      );
    },
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
