/// woneprp6 — the D11 §6 GitHub-Issues annotation backend, over the in-memory
/// [FakeGitHubServer].
///
/// This file proves the **mapping**: how a section becomes an issue, how the
/// three annotation kinds land on the two surfaces GitHub offers (the native
/// comment thread and the issue body), and what happens when the transport
/// misbehaves. Everything transport-free — the model, the sidecar, backend
/// selection, the journal's own semantics — is proved in
/// `woneprp6_annotation_model_test.dart`, so a failure here is a failure of the
/// mapping and one there is a failure of the model.
///
/// The five requirements of woneprp6, and where each is discharged:
///
/// 1. **Correspondence** — WONEPRP6-25…32. A section is found by a hidden body
///    marker, which is what survives a title rename, a label strip and an issue
///    transfer; the label is only the fast path, and it is re-applied when the
///    marker had to do the work.
/// 2. **CRUD mapping** — WONEPRP6-33…42. Comments are the native thread;
///    todos and appointments are the fenced `webwork-collaboration` block, which
///    is what keeps `estimate`, `tags` and `dependencies` — the D8 fields GitHub
///    has no equivalent for. Open/closed is a *write-only projection*.
/// 3. **Backend selection** — proved in the model suite (WONEPRP6-14…20): it is
///    a resolution question with no transport in it.
/// 4. **Concurrency and offline** — WONEPRP6-43…48: a concurrent remote edit
///    merges rather than overwrites, mutations made with no network queue and
///    replay, and a *refusal* is distinguished from an unreachable network.
/// 5. **Limits and scale** — WONEPRP6-49…50: one paginated family query for a
///    whole folder, and rate-limit backoff.
///
/// WONEPRP6-51…53 sit under requirement 1 but were written last, from a live
/// run: GitHub's issue *list* and *search* lag its writes by seconds, so "no
/// issue for this section" is an answer that can be wrong. The fake models the
/// lag, because a fake that does not lets a duplicate-issue bug ship green.
///
/// The live counterpart, which carries the definition of done against a real
/// repository, is `woneprp6_github_issue_store_live_test.dart`.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_github_api/testing.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';
const idComment = 'c0000000-0000-4000-8000-000000000001';
const idComment2 = 'c0000000-0000-4000-8000-000000000002';
const idTodo = 'd0000000-0000-4000-8000-000000000001';
const idTodo2 = 'd0000000-0000-4000-8000-000000000002';
const idAppointment = 'a0000000-0000-4000-8000-000000000001';

const slug = 'al-the-bear/docs';
const archiveSlug = 'al-the-bear/archive';

final t0 = DateTime.utc(2026, 7, 27, 9);
final t1 = DateTime.utc(2026, 7, 27, 10);
final t2 = DateTime.utc(2026, 7, 27, 11);

/// The store's clock. Fixed so "is this appointment still outstanding" is a
/// property of the fixture rather than of when the suite happens to run.
DateTime fixedNow() => DateTime.utc(2026, 7, 27, 12);

WebworkComment comment({
  String id = idComment,
  String body = 'Looks good.',
  String? blockId,
  String? replyTo,
  bool resolved = false,
  DateTime? updated,
}) => WebworkComment(
  id: id,
  created: t0,
  updated: updated,
  author: 'alexis',
  blockId: blockId,
  body: body,
  replyTo: replyTo,
  resolved: resolved,
);

/// A todo carrying **every** D8 §2.1 field. The whole argument for the fenced
/// block rather than a checkbox list is that none of these is dropped.
WebworkAnnotatedTodo fullTodo({
  String id = idTodo,
  String title = 'Draft the migration note',
  TomTodoStatus status = TomTodoStatus.inProgress,
  DateTime? updated,
}) => WebworkAnnotatedTodo(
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
    author: 'alexis',
    blockId: 'block-7',
  ),
);

CalendarAppointment appointment({String id = idAppointment, DateTime? end}) =>
    CalendarAppointment(
      id: id,
      title: 'Review call',
      start: DateTime.utc(2026, 8, 4, 14),
      end: end ?? DateTime.utc(2026, 8, 4, 15),
      location: 'Meet',
    );

/// An HTTP client that can be unplugged mid-test.
///
/// Modelled as a transport failure (`ClientException`), not as an HTTP status,
/// because that is exactly the distinction the store makes: a status is GitHub
/// *answering*, and answers are not journalled.
class SwitchableClient extends http.BaseClient {
  SwitchableClient(this.inner);

  final http.Client inner;
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (offline) {
      return Future.error(
        http.ClientException('the network is unreachable', request.url),
      );
    }
    return inner.send(request);
  }
}

GitHubApiClient apiClient(
  FakeGitHubServer server, {
  http.Client? httpClient,
  GitHubRetryPolicy? retryPolicy,
}) => GitHubApiClient(
  token: 'test-token',
  httpClient: httpClient ?? server.client,
  baseUrl: FakeGitHubServer.baseUrl,
  retryPolicy: retryPolicy ?? GitHubRetryPolicy.none,
  // The fake has no secondary rate limit to earn, so the second-per-
  // mutation the real client paces itself by would only buy wall time.
  minMutativeInterval: Duration.zero,
);

/// A store over [server]. `repoSlug` is separate from the scope so a test can
/// point a second clone at the repository an issue was *transferred into*.
WebworkGitHubIssueAnnotationStore storeOn(
  FakeGitHubServer server, {
  String repoSlug = slug,
  http.Client? httpClient,
  GitHubRetryPolicy? retryPolicy,
  WebworkAnnotationJournal? journal,
  String Function(String)? headlineOf,
  Duration listConsistencyWindow = Duration.zero,
}) {
  final parts = repoSlug.split('/');
  return WebworkGitHubIssueAnnotationStore(
    client: apiClient(server, httpClient: httpClient, retryPolicy: retryPolicy),
    owner: parts[0],
    repo: parts[1],
    scope: WebworkAnnotationScope('github:$repoSlug/handbook'),
    journal: journal,
    clock: fixedNow,
    headlineOf: headlineOf,
    // Zero unless a test is *about* the index lag: the window is a real
    // `Future.delayed`, so the default would add ten seconds to every fixture
    // that creates an issue.
    listConsistencyWindow: listConsistencyWindow,
  );
}

FakeGitHubServer serverWithRepos([List<String> slugs = const [slug]]) {
  final server = FakeGitHubServer();
  for (final s in slugs) {
    server.repo(s);
  }
  return server;
}

/// The one issue in [repoSlug] — every fixture here annotates a single section.
FakeIssue onlyIssue(FakeGitHubServer server, [String repoSlug = slug]) =>
    server.repo(repoSlug).issues.values.single;

void main() {
  // ── Requirement 1: correspondence (D11 §6.1) ─────────────────────────────

  group('woneprp6 section ↔ issue correspondence (D11 §6.1)', () {
    test('WONEPRP6-25: the first annotation on a section creates one issue, '
        'labelled and marked [0727]', () async {
      final server = serverWithRepos();
      final store = storeOn(server, headlineOf: (_) => 'Open Tasks');
      await store.addTodo(idTasks, fullTodo());
      await store.flush();

      final issue = onlyIssue(server);
      expect(
        issue.title,
        'Open Tasks',
        reason: 'the headline is the human hint',
      );
      expect(
        issue.labels,
        {
          WebworkGitHubIssueAnnotationStore.familyLabel,
          WebworkGitHubIssueAnnotationStore.sectionLabel(idTasks),
        },
        reason:
            'the family label makes one query load the folder; the section '
            'label makes one query find the section',
      );
      expect(
        issue.body,
        startsWith(WebworkGitHubIssueAnnotationStore.sectionMarker(idTasks)),
        reason: 'the marker is the first line, before anything a human writes',
      );
      expect(store.issueNumberFor(idTasks), issue.number);
      await store.dispose();
    });

    test(
      'WONEPRP6-26: a second annotation on the same section reuses the issue '
      'instead of opening another [0727]',
      () async {
        final server = serverWithRepos();
        final store = storeOn(server);
        await store.addTodo(idTasks, fullTodo());
        await store.flush();
        await store.addComment(idTasks, comment());
        await store.flush();

        expect(server.repo(slug).issues, hasLength(1));
        expect(onlyIssue(server).comments, hasLength(1));
        await store.dispose();
      },
    );

    test('WONEPRP6-27: a section with no headline still gets an identifiable '
        'title [0727]', () async {
      final server = serverWithRepos();
      final store = storeOn(server);
      await store.addComment(idIntro, comment());
      await store.flush();

      expect(
        onlyIssue(server).title,
        contains(idIntro),
        reason:
            'a title is for humans, so it must say *something* even '
            'without a headline to hand',
      );
      await store.dispose();
    });

    test('WONEPRP6-28: the correspondence survives an issue title rename — the '
        'title is a hint, never the key [0727]', () async {
      final server = serverWithRepos();
      final first = storeOn(server, headlineOf: (_) => 'Open Tasks');
      await first.addTodo(idTasks, fullTodo());
      await first.flush();
      await first.dispose();

      // What a human does the moment an issue appears in their notifications.
      onlyIssue(server).title = 'Re: those tasks — see thread';

      final second = storeOn(server);
      await second.loadSection(idTasks);
      expect(second.annotationsFor(idTasks).todos.single, fullTodo());

      await second.updateTodo(
        idTasks,
        fullTodo(status: TomTodoStatus.completed, updated: t1),
      );
      await second.flush();

      expect(
        onlyIssue(server).title,
        'Re: those tasks — see thread',
        reason:
            'the store writes the body and the state, never the title '
            'back over the human who edited it',
      );
      await second.dispose();
    });

    test('WONEPRP6-29: an issue whose labels were stripped is found by its '
        'marker, and its labels are put back [0727]', () async {
      final server = serverWithRepos();
      final first = storeOn(server);
      await first.addTodo(idTasks, fullTodo());
      await first.flush();
      await first.dispose();

      onlyIssue(server).labels.clear();

      final second = storeOn(server);
      await second.loadSection(idTasks);

      expect(second.issueNumberFor(idTasks), onlyIssue(server).number);
      expect(
        second.annotationsFor(idTasks).todos.single,
        fullTodo(),
        reason: 'the fenced block was read back off the marked issue',
      );
      expect(
        onlyIssue(server).labels,
        {
          WebworkGitHubIssueAnnotationStore.familyLabel,
          WebworkGitHubIssueAnnotationStore.sectionLabel(idTasks),
        },
        reason: 'self-healing: the next lookup is a cheap label query again',
      );
      await second.dispose();
    });

    test('WONEPRP6-30: the correspondence survives an issue transfer — new '
        'number, dropped labels, body copied verbatim [0727]', () async {
      final server = serverWithRepos([slug, archiveSlug]);
      final first = storeOn(server);
      await first.addTodo(idTasks, fullTodo());
      await first.addComment(idTasks, comment());
      await first.flush();
      final originalNumber = onlyIssue(server).number;
      await first.dispose();

      // The transfer itself, through the same API a user's tooling would use.
      final mover = apiClient(server);
      final newNumber = await mover.transferIssue(
        owner: 'al-the-bear',
        repo: 'docs',
        number: originalNumber,
        targetRepoSlug: archiveSlug,
      );
      mover.close();

      expect(server.repo(slug).issues, isEmpty);
      expect(
        onlyIssue(server, archiveSlug).labels,
        isEmpty,
        reason:
            'GitHub drops labels the target repository does not define — '
            'which is exactly why the label cannot be the key',
      );

      final second = storeOn(server, repoSlug: archiveSlug);
      await second.loadSection(idTasks);

      expect(second.issueNumberFor(idTasks), newNumber);
      expect(second.annotationsFor(idTasks).todos.single, fullTodo());
      expect(
        second.annotationsFor(idTasks).comments.single.body,
        'Looks good.',
      );
      expect(
        onlyIssue(server, archiveSlug).labels,
        contains(WebworkGitHubIssueAnnotationStore.sectionLabel(idTasks)),
        reason: 'restored in the new repository, so the search is paid once',
      );
      await second.dispose();
    });

    test('WONEPRP6-54: a transfer into a repository that already has the '
        'family label keeps only that label, and the section label is still '
        'restored [1020]', () async {
      // GitHub keeps the labels the target repository defines. Once the
      // family label exists there, a transferred issue arrives carrying it,
      // the label walk finds it, and nothing else marks it as missing its
      // section label (observed live on 2026-10-20).
      final server = serverWithRepos([slug, archiveSlug]);
      server.repo(archiveSlug).labels
          .add(WebworkGitHubIssueAnnotationStore.familyLabel);
      final first = storeOn(server);
      await first.addTodo(idTasks, fullTodo());
      await first.flush();
      await first.dispose();

      final mover = apiClient(server);
      await mover.transferIssue(
        owner: 'al-the-bear',
        repo: 'docs',
        number: onlyIssue(server).number,
        targetRepoSlug: archiveSlug,
      );
      mover.close();
      expect(
        onlyIssue(server, archiveSlug).labels,
        {WebworkGitHubIssueAnnotationStore.familyLabel},
      );

      final second = storeOn(server, repoSlug: archiveSlug);
      await second.loadSection(idTasks);
      expect(
        onlyIssue(server, archiveSlug).labels,
        contains(WebworkGitHubIssueAnnotationStore.sectionLabel(idTasks)),
        reason: 'the label walk found the issue by its family label; its '
            'section label is restored all the same',
      );
      await second.dispose();
    });

    test('WONEPRP6-31: after the marker did the work, the next clone takes the '
        'cheap label path and issues no search [0727]', () async {
      final server = serverWithRepos([slug, archiveSlug]);
      final first = storeOn(server);
      await first.addTodo(idTasks, fullTodo());
      await first.flush();
      await first.dispose();

      final mover = apiClient(server);
      await mover.transferIssue(
        owner: 'al-the-bear',
        repo: 'docs',
        number: onlyIssue(server).number,
        targetRepoSlug: archiveSlug,
      );
      mover.close();

      final healer = storeOn(server, repoSlug: archiveSlug);
      await healer.loadSection(idTasks);
      await healer.dispose();
      final searchesSoFar = server.requestLog
          .where((r) => r.startsWith('GET /search/issues'))
          .length;
      expect(searchesSoFar, greaterThan(0), reason: 'the marker was needed');

      final third = storeOn(server, repoSlug: archiveSlug);
      await third.loadSection(idTasks);
      expect(third.annotationsFor(idTasks).todos.single, fullTodo());
      expect(
        server.requestLog
            .where((r) => r.startsWith('GET /search/issues'))
            .length,
        searchesSoFar + 1,
        reason:
            'the labels are back, so the family query alone finds it — the '
            'one search is the load\'s marker enumeration (woneprpc70), which '
            'a clone pays once for the whole repository rather than once per '
            'section resolved',
      );
      await third.dispose();
    });

    test('WONEPRP6-32: an issue carrying the family label but no marker is not '
        'adopted [0727]', () async {
      final server = serverWithRepos();
      server.seedIssue(
        slug,
        title: 'Someone labelled this by hand',
        body: 'No marker here.',
        labels: {WebworkGitHubIssueAnnotationStore.familyLabel},
      );

      final store = storeOn(server);
      await store.load();
      expect(
        store.allSections(),
        isEmpty,
        reason: 'the marker is the truth; a label alone claims nothing',
      );
      expect(
        WebworkGitHubIssueAnnotationStore.sectionIdOf('No marker here.'),
        isNull,
      );
      await store.dispose();
    });

    test('WONEPRP6-32b: the section label fits inside GitHub’s 50-character '
        'label limit [0727]', () async {
      // Found against a real repository, not against the fake: GitHub answers
      // 422 `resource: Label, code: invalid` above 50 characters, and the
      // readable `webwork:section:` + a 36-character UUID is 52. The offline
      // suite passed anyway, so the fake now enforces the cap and this pins
      // the prefix that made it fit — with the *whole* id still in the label,
      // because a truncated one would make a label hit ambiguous.
      final label = WebworkGitHubIssueAnnotationStore.sectionLabel(idTasks);
      expect(
        label.length,
        lessThanOrEqualTo(FakeGitHubServer.labelNameLimit),
        reason: 'GitHub refuses a longer label name outright',
      );
      expect(
        label,
        endsWith(idTasks),
        reason: 'the id is carried whole, never truncated',
      );

      // And the marker — which lives in an uncapped body — stays spelled out.
      expect(
        WebworkGitHubIssueAnnotationStore.sectionMarker(idTasks),
        contains('webwork:section:$idTasks'),
      );
    });
  });

  // ── Requirement 2: CRUD mapping (D11 §6.2) ───────────────────────────────

  group('woneprp6 annotation ↔ issue CRUD mapping (D11 §6.2)', () {
    test('WONEPRP6-33: a comment becomes a native issue comment carrying the '
        'fields GitHub has no column for [0727]', () async {
      final server = serverWithRepos();
      final store = storeOn(server);
      await store.addComment(
        idIntro,
        comment(blockId: 'block-3', replyTo: idComment2, resolved: true),
      );
      await store.flush();

      final posted = onlyIssue(server).comments.single;
      expect(posted.body, startsWith('Looks good.'));
      expect(posted.body, contains('webwork:comment=$idComment'));
      expect(posted.body, contains('block=block-3'));
      expect(posted.body, contains('reply=$idComment2'));
      expect(posted.body, contains('resolved=1'));
      expect(
        posted.body,
        isNot(contains('author=')),
        reason:
            'GitHub owns author and timestamps; a second copy would be a '
            'second truth',
      );
      await store.dispose();
    });

    test('WONEPRP6-34: a comment round-trips through the thread into a second '
        'clone [0727]', () async {
      final server = serverWithRepos();
      final first = storeOn(server);
      await first.addComment(
        idIntro,
        comment(blockId: 'block-3', resolved: true),
      );
      await first.flush();
      await first.dispose();

      final second = storeOn(server);
      await second.loadSection(idIntro);
      final read = second.annotationsFor(idIntro).comments.single;
      expect(read.id, idComment);
      expect(read.body, 'Looks good.');
      expect(read.blockId, 'block-3');
      expect(read.resolved, isTrue);
      expect(
        read.author,
        server.actor,
        reason: 'the author is whoever GitHub says posted it',
      );
      await second.dispose();
    });

    test('WONEPRP6-35: editing a comment patches the same GitHub comment; '
        'deleting removes it [0727]', () async {
      final server = serverWithRepos();
      final store = storeOn(server);
      await store.addComment(idIntro, comment());
      await store.flush();
      final githubId = onlyIssue(server).comments.single.id;

      await store.updateComment(
        idIntro,
        comment(body: 'Actually, reword the second half.'),
      );
      await store.flush();

      expect(
        onlyIssue(server).comments,
        hasLength(1),
        reason: 'an edit is an edit, not a second comment',
      );
      expect(onlyIssue(server).comments.single.id, githubId);
      expect(
        onlyIssue(server).comments.single.body,
        startsWith('Actually, reword the second half.'),
      );

      await store.removeComment(idIntro, idComment);
      await store.flush();
      expect(onlyIssue(server).comments, isEmpty);
      await store.dispose();
    });

    test('WONEPRP6-36: todos and appointments land in the fenced block, not in '
        'the thread [0727]', () async {
      final server = serverWithRepos();
      final store = storeOn(server);
      await store.addTodo(idTasks, fullTodo());
      await store.addAppointment(idTasks, appointment());
      await store.flush();

      final issue = onlyIssue(server);
      expect(issue.comments, isEmpty);
      expect(issue.body, contains('```webwork-collaboration'));
      expect(issue.body, contains('todos:'));
      expect(issue.body, contains('appointments:'));
      await store.dispose();
    });

    test('WONEPRP6-37: the whole D8 §2.1 field set survives a round trip — '
        'estimate, tags and dependencies included [0727]', () async {
      final server = serverWithRepos();
      final first = storeOn(server);
      await first.addTodo(idTasks, fullTodo());
      await first.flush();
      await first.dispose();

      final second = storeOn(server);
      await second.load();
      final read = second.annotationsFor(idTasks).todos.single;
      expect(
        read,
        fullTodo(),
        reason:
            'the fenced block is what keeps the fields GitHub has no '
            'equivalent for; a checkbox list would have lost three of them',
      );
      expect(read.todo.estimate, 'PT2H');
      expect(read.todo.tags, ['docs', 'wave1']);
      expect(read.todo.dependencies, ['d0000000-0000-4000-8000-000000000099']);
      expect(
        read.envelope.blockId,
        'block-7',
        reason: 'the anchor within the section survives too',
      );
      await second.dispose();
    });

    test(
      'WONEPRP6-38: editing a todo rewrites the fence and leaves human prose '
      'in the body alone [0727]',
      () async {
        final server = serverWithRepos();
        final store = storeOn(server);
        await store.addTodo(idTasks, fullTodo());
        await store.flush();

        // A colleague adds a note in the issue body, outside the fence.
        onlyIssue(server).body =
            '${onlyIssue(server).body}\nPlease also check the index.\n';

        await store.updateTodo(
          idTasks,
          fullTodo(title: 'Draft the migration note (v2)', updated: t1),
        );
        await store.flush();

        final body = onlyIssue(server).body;
        expect(
          body,
          contains('Please also check the index.'),
          reason: 'a todo edit must not be a silent delete of their note',
        );
        expect(body, contains('Draft the migration note (v2)'));
        expect(
          body,
          startsWith(WebworkGitHubIssueAnnotationStore.sectionMarker(idTasks)),
        );
        await store.dispose();
      },
    );

    test(
      'WONEPRP6-39: issue open/closed is a projection of todo state, written '
      'and never read back [0727]',
      () async {
        final server = serverWithRepos();
        final store = storeOn(server);
        await store.addTodo(idTasks, fullTodo());
        await store.addTodo(
          idTasks,
          fullTodo(id: idTodo2, title: 'Second thing'),
        );
        await store.flush();
        expect(onlyIssue(server).state, 'open');

        await store.updateTodo(
          idTasks,
          fullTodo(status: TomTodoStatus.completed, updated: t1),
        );
        await store.flush();
        expect(
          onlyIssue(server).state,
          'open',
          reason: 'one of the two todos is still open',
        );

        await store.updateTodo(
          idTasks,
          fullTodo(
            id: idTodo2,
            title: 'Second thing',
            status: TomTodoStatus.completed,
            updated: t2,
          ),
        );
        await store.flush();
        expect(onlyIssue(server).state, 'closed');

        await store.updateTodo(
          idTasks,
          fullTodo(
            id: idTodo2,
            title: 'Second thing',
            status: TomTodoStatus.inProgress,
            updated: t2.add(const Duration(hours: 1)),
          ),
        );
        await store.flush();
        expect(
          onlyIssue(server).state,
          'open',
          reason: 'the projection is live, not one-way-to-closed',
        );
        await store.dispose();
      },
    );

    test('WONEPRP6-40: an outstanding appointment holds the issue open even '
        'when every todo is done [0727]', () async {
      final server = serverWithRepos();
      final store = storeOn(server);
      await store.addTodo(
        idTasks,
        fullTodo(status: TomTodoStatus.completed),
      );
      await store.addAppointment(idTasks, appointment());
      await store.flush();
      expect(
        onlyIssue(server).state,
        'open',
        reason: 'the meeting has not happened yet',
      );

      await store.removeAppointment(idTasks, idAppointment);
      await store.flush();
      expect(onlyIssue(server).state, 'closed');
      await store.dispose();
    });

    test('WONEPRP6-41: a comments-only issue is left exactly as the human set '
        'it — Webwork has no opinion [0727]', () async {
      final server = serverWithRepos();
      final store = storeOn(server);
      await store.addComment(idIntro, comment());
      await store.flush();

      onlyIssue(server).state = 'closed';

      await store.addComment(
        idIntro,
        comment(id: idComment2, body: 'One more thought.'),
      );
      await store.flush();

      expect(
        onlyIssue(server).state,
        'closed',
        reason:
            'no todo means no obligation, and closing or reopening would '
            'be overruling whoever set it',
      );
      expect(onlyIssue(server).comments, hasLength(2));
      await store.dispose();
    });

    test('WONEPRP6-42: a comment written in the GitHub UI is ingested under an '
        'id both clones derive identically [0727]', () async {
      final server = serverWithRepos();
      final writer = storeOn(server);
      await writer.addTodo(idTasks, fullTodo());
      await writer.flush();
      await writer.dispose();
      server.seedComment(
        slug,
        onlyIssue(server).number,
        'Dropping a note straight into the issue.',
        author: 'colleague',
      );

      // Two *fresh* clones, because "every host derives the same id" is a claim
      // about independent readers. Asking the writing store would only re-read
      // its own memory — it has had the thread loaded since it created it.
      final first = storeOn(server);
      await first.loadSection(idTasks);
      final mine = first.annotationsFor(idTasks).comments.single;
      await first.dispose();

      final second = storeOn(server);
      await second.loadSection(idTasks);
      final theirs = second.annotationsFor(idTasks).comments.single;
      await second.dispose();

      expect(mine.body, 'Dropping a note straight into the issue.');
      expect(mine.author, 'colleague');
      expect(
        theirs.id,
        mine.id,
        reason:
            'derived, not minted — a random id would make the same human '
            'comment a different annotation on every host',
      );
    });
  });

  // ── Requirement 4 (concurrency half): merge, not overwrite (D11 §7.2) ─────

  group('woneprp6 concurrent editing (D11 §7.2)', () {
    test(
      'WONEPRP6-43: a colleague\'s annotation added between our read and our '
      'write is merged in, not overwritten [0727]',
      () async {
        final server = serverWithRepos();
        final a = storeOn(server);
        await a.addTodo(idTasks, fullTodo());
        await a.flush();

        // A second clone, loaded from the same issue.
        final b = storeOn(server);
        await b.loadSection(idTasks);

        await a.addTodo(idTasks, fullTodo(id: idTodo2, title: 'From A'));
        await a.flush();

        // B never saw A's addition; its flush must not undo it.
        await b.addComment(idTasks, comment(body: 'From B'));
        await b.addTodo(
          idTasks,
          fullTodo(id: 'd0000000-0000-4000-8000-000000000003', title: 'From B'),
        );
        await b.flush();

        expect(
          b.conflicts,
          isEmpty,
          reason:
              'two people annotating one section is the ordinary case, not '
              'a conflict',
        );
        final ids = b.annotationsFor(idTasks).todos.map((t) => t.id).toSet();
        expect(ids, hasLength(3));
        expect(ids, contains(idTodo2), reason: "A's todo survived B's flush");

        final fresh = storeOn(server);
        await fresh.loadSection(idTasks);
        expect(
          fresh.annotationsFor(idTasks).todos.map((t) => t.id).toSet(),
          ids,
        );
        expect(fresh.annotationsFor(idTasks).comments, hasLength(1));
        await a.dispose();
        await b.dispose();
        await fresh.dispose();
      },
    );

    test(
      'WONEPRP6-44: two clones editing the same todo differently surface one '
      'conflict, resolved to the newer edit [0727]',
      () async {
        final server = serverWithRepos();
        final a = storeOn(server);
        await a.addTodo(idTasks, fullTodo());
        await a.flush();

        final b = storeOn(server);
        await b.loadSection(idTasks);

        await a.updateTodo(
          idTasks,
          fullTodo(title: 'A renamed it', updated: t1),
        );
        await a.flush();

        await b.updateTodo(
          idTasks,
          fullTodo(title: 'B renamed it', updated: t2),
        );
        await b.flush();

        expect(b.conflicts, hasLength(1));
        final conflict = b.conflicts.single;
        expect(conflict.kind, WebworkAnnotationKind.todo);
        expect(conflict.id, idTodo);
        expect(
          conflict.winner,
          WebworkAnnotationSide.ours,
          reason: "B's edit carries the later `updated`",
        );
        expect(
          b.annotationsFor(idTasks).todos.single.todo.headline,
          'B renamed it',
        );

        final fresh = storeOn(server);
        await fresh.loadSection(idTasks);
        expect(
          fresh.annotationsFor(idTasks).todos.single.todo.headline,
          'B renamed it',
          reason: 'the resolution is what was written, not only what was shown',
        );
        await a.dispose();
        await b.dispose();
        await fresh.dispose();
      },
    );

    test('WONEPRP6-45: a body that moved under the write is re-read, re-merged '
        'and written again [0727]', () async {
      final server = serverWithRepos();
      final store = storeOn(server);
      await store.addTodo(idTasks, fullTodo());
      await store.flush();

      final repo = server.repo(slug);
      final original = onlyIssue(server);

      // The one shape of race GitHub gives no compare-and-swap against: our
      // PATCH lands, and a colleague's landed *after* it. Modelled by swapping
      // the issue object out from under the patch, so the write we verify is
      // not the write we made.
      server.beforeIssueUpdate = () {
        repo.issues[original.number] = FakeIssue(
          number: original.number,
          nodeId: original.nodeId,
          title: original.title,
          body: '${original.body}\nA colleague was here.\n',
          author: original.author,
          createdAt: original.createdAt,
          updatedAt: original.updatedAt,
          state: original.state,
          labels: {...original.labels},
          comments: original.comments,
        );
      };

      await store.updateTodo(idTasks, fullTodo(title: 'Retried', updated: t1));
      await store.flush();

      final body = onlyIssue(server).body;
      expect(
        body,
        contains('A colleague was here.'),
        reason:
            'the retry re-read their version rather than insisting on '
            'ours',
      );
      expect(body, contains('Retried'), reason: 'and our edit still landed');
      await store.dispose();
    });
  });

  // ── Requirement 4 (offline half): queue and replay (D11 §7.3) ────────────

  group('woneprp6 offline behaviour (D11 §7.3)', () {
    test('WONEPRP6-46: an unreachable network queues the mutations and reports '
        'why, instead of failing the flush [0727]', () async {
      final server = serverWithRepos();
      final http = SwitchableClient(server.client);
      final journal = WebworkMemoryAnnotationJournal();
      final store = storeOn(server, httpClient: http, journal: journal);

      await store.load();
      http.offline = true;

      await store.addTodo(idTasks, fullTodo());
      await store.addComment(idTasks, comment());
      await store.flush();

      expect(store.offlineFailures.keys, [idTasks]);
      expect(store.offlineFailures[idTasks], isA<Object>());
      expect(
        server.repo(slug).issues,
        isEmpty,
        reason: 'nothing reached GitHub',
      );
      expect(
        (await journal.pending()).map((e) => e.id),
        [idTodo, idComment],
        reason: 'the work is durable in the queue, in the order it was made',
      );
      expect(
        store.annotationsFor(idTasks).todos,
        hasLength(1),
        reason:
            'and still visible to the user, which is the whole point of '
            'write-behind',
      );
      await store.dispose();
    });

    test('WONEPRP6-47: reconnecting replays the queue once and drains it '
        '[0727]', () async {
      final server = serverWithRepos();
      final http = SwitchableClient(server.client);
      final journal = WebworkMemoryAnnotationJournal();
      final store = storeOn(server, httpClient: http, journal: journal);

      await store.load();
      http.offline = true;
      await store.addTodo(idTasks, fullTodo());
      await store.addComment(idTasks, comment());
      await store.flush();

      http.offline = false;
      await store.replayJournal();

      expect(await journal.pending(), isEmpty);
      expect(server.repo(slug).issues, hasLength(1));
      expect(onlyIssue(server).comments, hasLength(1));

      final fresh = storeOn(server);
      await fresh.loadSection(idTasks);
      expect(fresh.annotationsFor(idTasks).todos.single, fullTodo());
      expect(fresh.annotationsFor(idTasks).comments, hasLength(1));

      // Replaying a drained journal is a no-op, not a second issue.
      await store.replayJournal();
      expect(server.repo(slug).issues, hasLength(1));
      await store.dispose();
      await fresh.dispose();
    });

    test('WONEPRP6-48: a refusal is not an outage — GitHub answering "no" '
        'surfaces, it does not queue [0727]', () async {
      final server = serverWithRepos();
      final journal = WebworkMemoryAnnotationJournal();
      final store = storeOn(server, journal: journal);

      await store.load();
      await store.addTodo(idTasks, fullTodo());
      server.canned.add(unauthorized());

      await expectLater(
        store.flush(),
        throwsA(
          isA<WebworkGitHubAnnotationException>().having(
            (e) => e.sectionId,
            'sectionId',
            idTasks,
          ),
        ),
      );
      expect(
        await journal.pending(),
        isEmpty,
        reason:
            'a replay would fail identically; queueing it would only '
            'hide the credential problem',
      );
      await store.dispose();
    });
  });

  // ── Requirement 5: limits and scale (D11 §6.4) ───────────────────────────

  group('woneprp6 pagination and rate limits (D11 §6.4)', () {
    test('WONEPRP6-49: a folder loads through one paginated family query, not '
        'one query per section [0727]', () async {
      final server = serverWithRepos();
      final writer = storeOn(server);
      final sections = [
        for (var i = 1; i <= 7; i++)
          '7f3c9e21-0000-4a5b-8c6d-${i.toString().padLeft(12, '0')}',
      ];
      for (final sectionId in sections) {
        await writer.addTodo(sectionId, fullTodo(title: 'Task $sectionId'));
      }
      await writer.flush();
      await writer.dispose();
      expect(server.repo(slug).issues, hasLength(7));

      server.pageSizeOverride = 2;
      final before = server.requestLog.length;
      final reader = storeOn(server);
      await reader.load();

      expect(reader.allSections().map((e) => e.key).toSet(), sections.toSet());
      final requests = server.requestLog.length - before;
      // Two paginated walks since woneprpc70: the family label, which is
      // fresh, and the section markers, which also see an issue that arrived
      // by transfer with its labels dropped. Four pages each at this page
      // size.
      const pages = 4; // ceil(7 / 2)
      expect(
        requests,
        lessThanOrEqualTo(pages * 2 + 1),
        reason: 'pages of the repository, not one query per section',
      );
      await reader.dispose();

      // And the claim that actually matters, shown at GitHub's own page size:
      // seven sections cost **two** requests, one walk each. That is the
      // O(pages) property — the page size is what varies, never the section
      // count.
      server.pageSizeOverride = null;
      final atRealPageSize = server.requestLog.length;
      final second = storeOn(server);
      await second.load();
      expect(second.allSections().map((e) => e.key).toSet(), sections.toSet());
      expect(
        server.requestLog.length - atRealPageSize,
        2,
        reason: 'one family page and one marker page',
      );
      await second.dispose();
    });

    test('WONEPRP6-50: a primary rate limit is waited out and the write then '
        'lands [0727]', () async {
      final server = serverWithRepos();
      final slept = <Duration>[];
      final store = storeOn(
        server,
        retryPolicy: GitHubRetryPolicy(sleep: (d) async => slept.add(d)),
      );

      await store.load();
      await store.addTodo(idTasks, fullTodo());
      server.canned.add(
        rateLimited(DateTime.now().add(const Duration(seconds: 60))),
      );

      await store.flush();

      expect(slept, isNotEmpty, reason: 'the policy waited for the reset');
      expect(server.repo(slug).issues, hasLength(1));
      expect(
        store.offlineFailures,
        isEmpty,
        reason: 'a rate limit is neither an outage nor a refusal',
      );
      await store.dispose();
    });
  });

  // ── Requirement 1, continued: GitHub's read-after-write lag ──────────────

  group('woneprp6 index consistency (D11 §6.1)', () {
    test('WONEPRP6-51: a clone writing seconds after another created the issue '
        'joins it instead of opening a second one [0727]', () async {
      // Measured against a real repository, not imagined: an issue created at
      // t=0 was absent from the label-filtered list at 0.9 s, 2.3 s and 3.5 s
      // and present at 4.8 s, and the unfiltered list was no fresher. So the
      // second clone below genuinely cannot see the issue when it asks — and
      // acting on that answer would give one section two issues, which nothing
      // afterwards merges.
      final server = serverWithRepos()
        ..indexLag = const Duration(milliseconds: 400);

      final writer = storeOn(server);
      await writer.addTodo(idTasks, fullTodo());
      await writer.flush();
      await writer.dispose();
      expect(server.repo(slug).issues, hasLength(1));

      final latecomer = storeOn(
        server,
        listConsistencyWindow: const Duration(milliseconds: 700),
      );
      await latecomer.addComment(idTasks, comment());
      await latecomer.flush();

      expect(
        server.repo(slug).issues,
        hasLength(1),
        reason: 'the settle turned an unreliable "not found" into a real one',
      );
      expect(onlyIssue(server).comments, hasLength(1));
      expect(latecomer.issueNumberFor(idTasks), onlyIssue(server).number);
      expect(
        latecomer.annotationsFor(idTasks).todos.single,
        fullTodo(),
        reason: 'joining the issue also picked up what was already on it',
      );
      await latecomer.dispose();
    });

    test('WONEPRP6-52: the settle is paid once per flush, not once per section '
        '[0727]', () async {
      // The rule that keeps the fix affordable: annotating fifty fresh sections
      // in one flush waits one window, not fifty. Without the two-pass split
      // this test would take three windows, not one.
      const window = Duration(milliseconds: 400);
      final server = serverWithRepos();
      final store = storeOn(server, listConsistencyWindow: window);

      for (final sectionId in [idIntro, idTasks, idComment]) {
        await store.addTodo(sectionId, fullTodo(title: 'Task $sectionId'));
      }

      final watch = Stopwatch()..start();
      await store.flush();
      watch.stop();

      expect(server.repo(slug).issues, hasLength(3));
      expect(
        watch.elapsed,
        greaterThanOrEqualTo(window),
        reason: 'the window really was waited out',
      );
      expect(
        watch.elapsed,
        lessThan(window * 2),
        reason: 'once for the flush, not once per section',
      );
      await store.dispose();
    });

    test('WONEPRP6-53: a section whose issue was missed once is asked about '
        'again, not written off for the life of the store [0727]', () async {
      // `loadSection` used to mark a section “loaded” even when it found no
      // issue, which cached a *lagged* miss forever: a colleague’s brand-new
      // thread would stay invisible to this store until the app restarted.
      final server = serverWithRepos()
        ..indexLag = const Duration(milliseconds: 300);
      final writer = storeOn(server);
      await writer.addComment(idTasks, comment());
      await writer.flush();
      await writer.dispose();

      final reader = storeOn(server);
      await reader.loadSection(idTasks);
      expect(
        reader.annotationsFor(idTasks).comments,
        isEmpty,
        reason: 'the index has not caught up yet — a delay, not a lie',
      );

      await Future<void>.delayed(const Duration(milliseconds: 400));
      await reader.loadSection(idTasks);
      expect(
        reader.annotationsFor(idTasks).comments,
        hasLength(1),
        reason: 'asked again once the index had caught up',
      );
      await reader.dispose();
    });
  });

  group('woneprpc18 who a GitHub-backed annotation is attributed to', () {
    // The **comment** half is `WONEPRP6-34` above, which already asserts that a
    // comment read back carries `server.actor` — GitHub's login — rather than
    // the `alexis` the local identity sent. Not repeated here: a second test of
    // one fact is a second place to update when it changes.

    test('WONEPRPC18-9: a todo keeps the identity WEBWORK stamped, because the '
        'fenced block is ours [0918]', () async {
      final server = serverWithRepos()..actor = 'octocat';
      final store = storeOn(server);

      await store.addTodo(
        idIntro,
        WebworkAnnotatedTodo(
          todo: TomItem(id: idTodo, headline: 'Chase the vendor'),
          envelope: WebworkAnnotationEnvelope(author: 'alexis', created: t0),
        ),
      );
      await store.flush();
      await store.dispose();

      // The asymmetry with a comment is the point, and it is not a gap: an
      // issue **comment** has a GitHub author, and a todo inside the issue
      // *body* does not — GitHub offers no per-item author there. So §6's
      // two-source rule makes the fenced block authoritative and the envelope
      // keeps the D3 §1.2 identity. Attributing it to the account instead
      // would credit whoever last edited the issue with everything in it.
      final second = storeOn(server);
      await second.loadSection(idIntro);
      expect(
        second.annotationsFor(idIntro).todos.single.envelope.author,
        'alexis',
      );
      await second.dispose();
    });
  });

  group('woneprpc61 delivering what §7.3 queued', () {
    test('WONEPRPC61-13: the next flush delivers the queue first, without '
        'anyone asking [0921]', () async {
      final server = serverWithRepos();
      final http = SwitchableClient(server.client);
      final journal = WebworkMemoryAnnotationJournal();
      final store = storeOn(server, httpClient: http, journal: journal);

      await store.load();
      http.offline = true;
      await store.addComment(idTasks, comment());
      await store.flush();
      expect(await journal.pending(), hasLength(1));

      // The transport comes back, and the user does the next ordinary thing.
      http.offline = false;
      await store.addComment(idIntro, comment(id: idComment2));
      await store.flush();

      expect(
        await journal.pending(),
        isEmpty,
        reason:
            'a flush is when this store next talks to GitHub, so it is '
            'when it finds out the transport came back',
      );
      expect(store.offlineFailures, isEmpty);
      expect(server.repo(slug).issues, hasLength(2));
      await store.dispose();
    });

    test('WONEPRPC61-14: retryUndelivered delivers it when there is no next '
        'write — the case flush() cannot reach [0921]', () async {
      final server = serverWithRepos();
      final http = SwitchableClient(server.client);
      final journal = WebworkMemoryAnnotationJournal();
      final store = storeOn(server, httpClient: http, journal: journal);

      await store.load();
      http.offline = true;
      await store.addComment(idTasks, comment());
      await store.flush();
      expect(store.offlineFailures, isNotEmpty);

      http.offline = false;
      // `flush()` returns early on an empty dirty set, so without this there
      // is no path at all from "the network came back" to "the comment is
      // filed" — the indicator promised a delivery nothing performed.
      await store.flush();
      expect(
        await journal.pending(),
        hasLength(1),
        reason: 'a flush with nothing dirty does not reach persist',
      );

      await store.retryUndelivered();
      expect(await journal.pending(), isEmpty);
      expect(store.offlineFailures, isEmpty);
      expect(onlyIssue(server).comments, hasLength(1));
      await store.dispose();
    });

    test('WONEPRPC61-15: a retry while still offline keeps the queue and says '
        'so, rather than raising [0921]', () async {
      final server = serverWithRepos();
      final http = SwitchableClient(server.client);
      final journal = WebworkMemoryAnnotationJournal();
      final store = storeOn(server, httpClient: http, journal: journal);

      await store.load();
      http.offline = true;
      await store.addComment(idTasks, comment());
      await store.flush();

      await store.retryUndelivered();

      expect(await journal.pending(), hasLength(1));
      expect(
        store.offlineFailures.keys,
        [idTasks],
        reason:
            'a silent retry would empty the indicator while the work is '
            'still undelivered',
      );
      expect(server.repo(slug).issues, isEmpty);
      await store.dispose();
    });

    test('WONEPRPC61-16: a refusal during a retry surfaces — it is not queued '
        'and retried forever [0921]', () async {
      final server = serverWithRepos();
      final http = SwitchableClient(server.client);
      final journal = WebworkMemoryAnnotationJournal();
      final store = storeOn(server, httpClient: http, journal: journal);

      await store.load();
      http.offline = true;
      await store.addComment(idTasks, comment());
      await store.flush();

      // Back on the network, and GitHub says no. §7.3 draws the line here:
      // a refusal refuses identically on every replay, so journalling it
      // would hide a permanent error behind an "offline" label.
      http.offline = false;
      server.canned.add(unauthorized());
      await expectLater(
        store.retryUndelivered(),
        throwsA(isA<WebworkGitHubAnnotationException>()),
      );
      await store.dispose();
    });

    test('WONEPRPC61-17: the queue outlives the store — a fresh one over the '
        'same medium delivers what the old one journalled [0921]', () async {
      final server = serverWithRepos();
      final http = SwitchableClient(server.client);
      final medium = TomMemoryBundleMedium();
      final scope = WebworkAnnotationScope('github:$slug/handbook');
      WebworkAnnotationJournal durable() => WebworkMediumAnnotationJournal(
        medium: medium,
        path: WebworkMediumAnnotationJournal.pathFor(scope),
      );

      final before = storeOn(server, httpClient: http, journal: durable());
      await before.load();
      http.offline = true;
      await before.addComment(idTasks, comment());
      await before.flush();
      await before.dispose();

      // The process restarted. This is the property §7.3 exists for and the
      // one an in-memory queue cannot even be asked about.
      http.offline = false;
      final after = storeOn(server, httpClient: http, journal: durable());
      await after.retryUndelivered();

      expect(onlyIssue(server).comments, hasLength(1));
      expect(await durable().pending(), isEmpty);
      await after.dispose();
    });

    test('WONEPRPC61-27: a queue that outlived its process is reported on open, '
        'or the durability buys nothing [0921]', () async {
      final server = serverWithRepos();
      final http = SwitchableClient(server.client);
      final medium = TomMemoryBundleMedium();
      final scope = WebworkAnnotationScope('github:$slug/handbook');
      WebworkAnnotationJournal durable() => WebworkMediumAnnotationJournal(
        medium: medium,
        path: WebworkMediumAnnotationJournal.pathFor(scope),
      );

      final before = storeOn(server, httpClient: http, journal: durable());
      await before.load();
      http.offline = true;
      await before.addComment(idTasks, comment());
      await before.flush();
      await before.dispose();

      // A new process, with the network back — the ordinary shape of it: you
      // write on a train, quit, and open the folder again the next morning.
      // `offlineFailures` is written on the *flush* path, so without reporting
      // the queue at open the user would hold a durable queue, an empty status
      // line, and therefore no way to retry it.
      http.offline = false;
      final after = storeOn(server, httpClient: http, journal: durable());
      await after.load();
      expect(after.offlineFailures.keys, [idTasks]);
      expect(
        after.offlineFailures[idTasks],
        WebworkGitHubIssueAnnotationStore.queuedBeforeThisSession,
      );
      expect(
        server.repo(slug).issues,
        isEmpty,
        reason:
            'reported, not delivered: draining here would have to decide '
            'what opening a folder does about a GitHub refusal, and §7.3 '
            'has already answered that (woneprpd75)',
      );

      await after.retryUndelivered();
      expect(after.offlineFailures, isEmpty);
      expect(onlyIssue(server).comments, hasLength(1));
      await after.dispose();
    });

    test('WONEPRPC61-18: two folders get two queue files, because an entry '
        'names a section and nothing else [0921]', () {
      const a = WebworkAnnotationScope('github:acme/docs/handbook');
      const b = WebworkAnnotationScope('github:acme/docs/manual');

      final pathA = WebworkMediumAnnotationJournal.pathFor(a);
      expect(pathA, isNot(WebworkMediumAnnotationJournal.pathFor(b)));
      // Stable, because a queue nobody can find again after a restart is a
      // queue that lost the writes it existed to keep.
      expect(WebworkMediumAnnotationJournal.pathFor(a), pathA);
      expect(
        pathA,
        isNot(contains(':')),
        reason:
            'a folder locator is not a filename on every platform this '
            'ships to',
      );
    });
  });
}
