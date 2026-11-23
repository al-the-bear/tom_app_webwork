/// woneprp6 — the GitHub-Issues annotation backend against a **real
/// repository**, and the discharge of woneprp6's definition of done.
///
/// `woneprp6_github_issue_store_test.dart` proves the mechanics against a fake.
/// This proves the *assumptions the fake encodes* — and they are exactly the
/// assumptions the whole correspondence scheme rests on:
///
/// - GitHub really does copy an issue body **verbatim** through a transfer, and
///   really does **drop labels the target repository does not have**. If either
///   were false, the marker-over-label design would be either unnecessary or
///   insufficient.
/// - Renaming an issue really does leave the body untouched, so a human tidying
///   up titles cannot orphan a section's annotations.
/// - Labels named in `createIssue` really are created on demand, so the backend
///   does not have to provision a label per section up front.
///
/// The whole file is skipped unless a token is configured, so a normal
/// `dart test` run neither touches the network nor needs a credential:
///
/// ```bash
/// export GITHUB_TEST_TOKEN=…                   # Contents RW + Issues RW
/// export GITHUB_TEST_REPO=owner/repo           # optional; workspace default
/// export GITHUB_TEST_REPO_2=owner/other        # optional: transfer target
/// dart test test/woneprp6_github_issue_store_live_test.dart
/// ```
///
/// **Which credential.** The requirement is **Contents: read & write and Issues: read & write** on that one repository —
/// a permission set, not a kind of token. Exercised under the fleet's
/// **classic** PAT (`ghp_` carrying `repo`, measured by `woneprpb22`); this
/// suite creates no branch, so `GitHubLiveBranch`'s scope refusal does not
/// reach it. A fine-grained PAT with the same permission should also work and
/// has **not** been tried — this fleet has never held one. See
/// `package:tom_test_support/github_live.dart` for the whole contract.
///
/// **The token needs Issues: read & write on that repository, and the tests
/// create issues in it.** Point them at a throwaway repo. Every run works under
/// freshly minted section UUIDs, so two runs cannot collide, and `tearDown`
/// closes what it opened — issues cannot be deleted through the REST API, so
/// closing is the tidiest exit available.
///
/// `GITHUB_TEST_REPO_2` gates only the transfer test (L5). It must be a second
/// repository **owned by the same account** and writable by the same token;
/// GitHub refuses a transfer across owners. Without it, L5 skips and the
/// transfer half of the definition of done stays proven only against the fake.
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

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:uuid/uuid.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'support/github_live.dart';

final _uuid = const Uuid();
final t0 = DateTime.utc(2026, 7, 27, 9);

WebworkComment comment(String id, String body, {DateTime? updated}) =>
    WebworkComment(
      id: id,
      created: t0,
      updated: updated,
      author: 'webwork-live-test',
      body: body,
    );

WebworkAnnotatedTodo todo(
  String id, {
  String title = 'Draft the migration note',
  TomTodoStatus status = TomTodoStatus.inProgress,
  DateTime? updated,
}) =>
    WebworkAnnotatedTodo(
      todo: TomItem(
        id: id,
        headline: title,
        description: 'Two paragraphs, no more.',
        status: status,
        priority: TomTodoPriority.high,
        due: DateTime.utc(2026, 8, 3),
        estimate: 'PT2H',
        tags: const ['docs', 'wave1'],
        dependencies: const ['d0000000-0000-4000-8000-000000000099'],
      ),
      envelope: WebworkAnnotationEnvelope(
        created: t0,
        updated: updated,
        author: 'webwork-live-test',
        blockId: 'block-7',
      ),
    );

CalendarAppointment appointment(String id) => CalendarAppointment(
      id: id,
      title: 'Review call',
      start: DateTime.utc(2026, 8, 4, 14),
      end: DateTime.utc(2026, 8, 4, 15),
      location: 'Meet',
    );

void main() {
  final config = TomGitHubLiveConfig.fromEnvironment();
  if (config == null) {
    // A skip rather than a failure: the suite is opt-in, and a developer
    // without a credential must still get a green `dart test`.
    registerLiveSkip('WONEPRP6-LIVE', 'the live GitHub-Issues round-trip');
    return;
  }
  final repo = config.repo;
  final token = config.token;
  final repo2 = config.repo2;

  final owner = repo.split('/')[0];
  final name = repo.split('/')[1];

  // Serialised against every other live suite (woneprpc80): they share one
  // repository, one hourly quota and one 30/minute search budget.
  late LiveGitHubLock lock;
  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprp6-issue-store');
  });
  tearDownAll(() => lock.release());

  /// Every issue this run opened, so `tearDown` can close them all even when a
  /// test failed halfway through.
  final opened = <int>[];
  final stores = <WebworkGitHubIssueAnnotationStore>[];

  GitHubApiClient api() => GitHubApiClient(token: token);

  WebworkGitHubIssueAnnotationStore storeOn(
    String slug, {
    String Function(String)? headlineOf,
  }) {
    final parts = slug.split('/');
    final store = WebworkGitHubIssueAnnotationStore(
      client: api(),
      owner: parts[0],
      repo: parts[1],
      scope: WebworkAnnotationScope('github:$slug/handbook'),
      headlineOf: headlineOf,
    );
    stores.add(store);
    return store;
  }

  /// A section id nobody has used before, so a second run of this suite does
  /// not adopt the first run's issues.
  String freshSection() => _uuid.v4();

  tearDown(() async {
    for (final store in stores) {
      await store.dispose();
    }
    stores.clear();

    if (opened.isEmpty) return;
    final client = api();
    for (final number in opened) {
      try {
        await client.closeIssue(owner: owner, repo: name, number: number);
      } on GitHubException {
        // Best effort: an issue left open is untidy, not harmful. It may also
        // already have been transferred away, which is L5's whole point.
      }
    }
    opened.clear();
    client.close();
  });

  /// Records the issue the store just created for [sectionId], so it is closed
  /// again, and returns its number.
  int track(WebworkGitHubIssueAnnotationStore store, String sectionId) {
    final number = store.issueNumberFor(sectionId);
    expect(number, isNotNull, reason: 'the store should have created an issue');
    opened.add(number!);
    return number;
  }

  /// A brand-new clone that has actually found [sectionId]'s issue.
  ///
  /// GitHub's issue *list* and *search* lag its writes: measured here, an issue
  /// created at t=0 was missing from the label-filtered list at 0.9 s, 2.3 s
  /// and 3.5 s and present at 4.8 s, while `GET /issues/{n}` was fresh
  /// immediately. So a clone built the instant after a write legitimately sees
  /// nothing, and asserting otherwise would be asserting something GitHub does
  /// not promise.
  ///
  /// The retry is therefore a claim about *eventual* consistency, not a way of
  /// papering over the store: each attempt is a genuinely fresh clone with an
  /// empty cache, and the loop fails outright if the annotations never arrive.
  Future<WebworkGitHubIssueAnnotationStore> cloneSeeing(
    String slug,
    String sectionId, {
    String Function(String)? headlineOf,
  }) async {
    Object? lastFailure;
    for (var attempt = 1; attempt <= 8; attempt++) {
      final clone = storeOn(slug, headlineOf: headlineOf);
      await clone.loadSection(sectionId);
      if (clone.issueNumberFor(sectionId) != null) return clone;
      lastFailure = clone.offlineFailures[sectionId];
      await clone.dispose();
      stores.remove(clone);
      await Future<void>.delayed(Duration(seconds: attempt));
    }
    fail('no clone resolved an issue for section $sectionId within 36s'
        '${lastFailure == null ? '' : ' (last transport error: $lastFailure)'}');
  }

  group('woneprp6 live GitHub-Issues annotations', () {
    test(
        'WONEPRP6-L1: annotating a section creates one labelled, marked issue '
        'carrying the comment thread and the fenced block [0727]', () async {
      final section = freshSection();
      final store = storeOn(repo, headlineOf: (_) => 'Open Tasks');

      await store.addComment(section, comment(_uuid.v4(), 'Looks good.'));
      await store.addTodo(section, todo(_uuid.v4()));
      await store.addAppointment(section, appointment(_uuid.v4()));
      await store.flush();

      final number = track(store, section);
      final client = api();
      addTearDown(client.close);

      final issue =
          await client.getIssue(owner: owner, repo: name, number: number);
      expect(issue.title, 'Open Tasks',
          reason: 'the headline is the human hint');
      expect(
        WebworkGitHubIssueAnnotationStore.sectionIdOf(issue.body),
        section,
        reason: 'the marker is the key, and it is in the body',
      );
      expect(
        issue.labels.map((l) => l.name),
        containsAll([
          WebworkGitHubIssueAnnotationStore.familyLabel,
          WebworkGitHubIssueAnnotationStore.sectionLabel(section),
        ]),
        reason: 'GitHub creates labels named at issue creation on demand — the '
            'backend never provisions them itself',
      );
      expect(issue.body, contains('```webwork-collaboration'),
          reason: 'todos and appointments are canonical in the fence');

      final thread = await client.listAllComments(
          owner: owner, repo: name, issueNumber: number);
      expect(thread.single.body, contains('Looks good.'),
          reason: 'comments are canonical in the native thread');
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
        'WONEPRP6-L2: a second clone sees every annotation, with GitHub as the '
        'author of record [0727]', () async {
      final section = freshSection();
      final first = storeOn(repo, headlineOf: (_) => 'Open Tasks');
      final commentId = _uuid.v4();
      final todoId = _uuid.v4();
      final appointmentId = _uuid.v4();

      await first.addComment(section, comment(commentId, 'Looks good.'));
      await first.addTodo(section, todo(todoId));
      await first.addAppointment(section, appointment(appointmentId));
      await first.flush();
      track(first, section);

      final second = await cloneSeeing(repo, section);
      final seen = second.annotationsFor(section);

      expect(seen.comments.single.id, commentId);
      expect(seen.comments.single.body, 'Looks good.');
      expect(seen.comments.single.author, isNotEmpty,
          reason: 'GitHub owns authorship — the marker never carries it');
      expect(seen.todos.single.id, todoId);
      expect(seen.todos.single.todo.estimate, 'PT2H',
          reason: 'the fields GitHub has no column for survive the round trip');
      expect(seen.todos.single.todo.tags, ['docs', 'wave1']);
      expect(seen.todos.single.todo.dependencies,
          ['d0000000-0000-4000-8000-000000000099']);
      expect(seen.appointments.single.id, appointmentId);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
        'WONEPRP6-L3: create → edit → resolve → delete lands on GitHub and a '
        'fresh clone agrees at every step [0727]', () async {
      final section = freshSection();
      final commentId = _uuid.v4();
      final todoId = _uuid.v4();
      final store = storeOn(repo, headlineOf: (_) => 'Open Tasks');

      await store.addComment(section, comment(commentId, 'First pass.'));
      await store.addTodo(section, todo(todoId));
      await store.flush();
      final number = track(store, section);

      final client = api();
      addTearDown(client.close);
      expect(
        ((await client.getIssue(owner: owner, repo: name, number: number))).state,
        'open',
        reason: 'an outstanding todo projects onto an open issue',
      );

      // Edit.
      await store.updateComment(
          section,
          comment(commentId, 'Second pass, with detail.',
              updated: t0.add(const Duration(hours: 1))));
      await store.flush();

      final afterEdit = await cloneSeeing(repo, section);
      expect(afterEdit.annotationsFor(section).comments.single.body,
          'Second pass, with detail.');
      final thread = await client.listAllComments(
          owner: owner, repo: name, issueNumber: number);
      expect(thread, hasLength(1),
          reason: 'an edit patches the comment; it does not post another');

      // Resolve.
      await store.updateTodo(
        section,
        todo(todoId,
            status: TomTodoStatus.completed,
            updated: t0.add(const Duration(hours: 2))),
      );
      await store.flush();
      expect(
        ((await client.getIssue(owner: owner, repo: name, number: number))).state,
        'closed',
        reason: 'no outstanding todo and no future appointment closes it',
      );

      // Delete.
      await store.removeComment(section, commentId);
      await store.removeTodo(section, todoId);
      await store.flush();

      final afterDelete = await cloneSeeing(repo, section);
      final left = afterDelete.annotationsFor(section);
      expect(left.comments, isEmpty);
      expect(left.todos, isEmpty);
      expect(
        await client.listAllComments(
            owner: owner, repo: name, issueNumber: number),
        isEmpty,
        reason: 'a deleted annotation is a deleted GitHub comment',
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
        'WONEPRP6-L4: the correspondence survives a human renaming the issue '
        '[0727]', () async {
      final section = freshSection();
      final todoId = _uuid.v4();
      final store = storeOn(repo, headlineOf: (_) => 'Open Tasks');
      await store.addTodo(section, todo(todoId));
      await store.flush();
      final number = track(store, section);

      // A human tidies up. This is the single most likely thing to happen to a
      // Webwork issue, and the reason the title is never the key.
      final client = api();
      addTearDown(client.close);
      await client.updateIssue(
        owner: owner,
        repo: name,
        number: number,
        title: 'Renamed by a human being',
      );

      final clone =
          await cloneSeeing(repo, section, headlineOf: (_) => 'Open Tasks');
      expect(clone.issueNumberFor(section), number,
          reason: 'resolved by label + marker, never by title');
      expect(clone.annotationsFor(section).todos.single.id, todoId);

      await clone.addComment(section, comment(_uuid.v4(), 'Still here.'));
      await clone.flush();
      expect(
        ((await client.getIssue(owner: owner, repo: name, number: number))).title,
        'Renamed by a human being',
        reason: 'the title is the human’s; Webwork never writes it back',
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
        'WONEPRP6-L5: the correspondence survives an issue transfer — new '
        'number, dropped labels, body copied verbatim [0727]', () async {
      final section = freshSection();
      final todoId = _uuid.v4();
      final commentId = _uuid.v4();
      final store = storeOn(repo, headlineOf: (_) => 'Open Tasks');
      await store.addTodo(section, todo(todoId));
      await store.addComment(section, comment(commentId, 'Travelling.'));
      await store.flush();
      final before = track(store, section);

      final client = api();
      addTearDown(client.close);
      final after = await client.transferIssue(
        owner: owner,
        repo: name,
        number: before,
        targetRepoSlug: repo2!,
      );
      opened.remove(before); // It no longer lives in the source repository.

      final target = await client.getIssue(
        owner: repo2.split('/')[0],
        repo: repo2.split('/')[1],
        number: after,
      );
      expect(
        WebworkGitHubIssueAnnotationStore.sectionIdOf(target.body),
        section,
        reason: 'the body — and therefore the marker — is copied verbatim',
      );
      expect(
        target.labels.map((l) => l.name),
        isNot(contains(
            WebworkGitHubIssueAnnotationStore.sectionLabel(section))),
        reason: 'GitHub drops labels the target repository does not have; this '
            'is the assumption the marker exists to survive',
      );

      // A clone pointed at the target repository finds it by marker alone, and
      // heals the labels so the next lookup is a cheap label query again.
      final moved = await cloneSeeing(repo2, section);
      expect(moved.issueNumberFor(section), after);
      expect(moved.annotationsFor(section).todos.single.id, todoId);
      expect(moved.annotationsFor(section).comments.single.id, commentId);

      final healed = await client.getIssue(
        owner: repo2.split('/')[0],
        repo: repo2.split('/')[1],
        number: after,
      );
      expect(
        healed.labels.map((l) => l.name),
        containsAll([
          WebworkGitHubIssueAnnotationStore.familyLabel,
          WebworkGitHubIssueAnnotationStore.sectionLabel(section),
        ]),
        reason: 'found by marker, then repaired',
      );

      // Tidy up in the *target* repository, where the issue now lives.
      addTearDown(() async {
        final c = api();
        try {
          await c.closeIssue(
            owner: repo2.split('/')[0],
            repo: repo2.split('/')[1],
            number: after,
          );
        } on GitHubException {
          // Best effort.
        }
        c.close();
      });
    },
        timeout: const Timeout(Duration(minutes: 3)),
        skip: repo2 == null
            ? 'set $tomGitHubRepo2Var (a second repo owned by the same account) '
                'to exercise the transfer half of the definition of done'
            : null);
  });
}
