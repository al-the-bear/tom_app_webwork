/// woneprpb21 — the second half of D11 §5: **retiring the source** of a
/// completed migration.
///
/// §5 says switching backends is "an explicit migration, never an automatic
/// sync", and that "retiring the source is a separate, deliberate step: the
/// report is what makes it verifiable". `webworkMigrateAnnotations` only ever did the
/// first half. This file pins the second.
///
/// The contract is one sentence, and every backend answers it differently:
/// **make the durable state undiscoverable as this folder's annotation source,
/// without destroying it.** So the tests are written twice over — once as the
/// uniform property (§4.1 discovery finds nothing; a freshly constructed store
/// on the same folder loads zero buckets), and once as the per-backend
/// mechanics, because "undiscoverable" is a file move on two backends and a
/// body rewrite on the third, and only the mechanics can prove that nothing was
/// destroyed along the way.
///
/// The one asymmetry worth stating up front: the sidecar and the KDBX container
/// retire by moving a file into `.history/collaboration/`, which Webwork owns.
/// The GitHub backend cannot — the annotations are issue threads a team is
/// reading, and GitHub is the system of record for them — so it retires by
/// neutralising the two things that make an issue *ours*: the body marker and
/// the labels. Everything else on the issue is left byte-for-byte alone, and
/// that is asserted rather than assumed.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_github_api/tom_github_api.dart';

import 'package:tom_github_api/testing.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';

const idComment = 'c0000000-0000-4000-8000-000000000001';
const idTodo = 'd0000000-0000-4000-8000-000000000001';
const idAppointment = 'a0000000-0000-4000-8000-000000000001';

const slug = 'al-the-bear/docs';

final t0 = DateTime.utc(2026, 7, 27, 9);

DateTime fixedNow() => DateTime.utc(2026, 7, 27, 12);

WebworkComment comment({String id = idComment, String body = 'Looks good.'}) =>
    WebworkComment(id: id, created: t0, author: 'alexis', body: body);

WebworkAnnotatedTodo annotatedTodo({String id = idTodo}) => WebworkAnnotatedTodo(
      todo: TomItem(
        id: id,
        headline: 'Draft the migration note',
        status: TomTodoStatus.inProgress,
        priority: TomTodoPriority.high,
        estimate: 'PT2H',
        tags: const ['docs', 'wave1'],
      ),
      envelope: WebworkAnnotationEnvelope(created: t0, author: 'alexis'),
    );

CalendarAppointment appointment({String id = idAppointment}) =>
    CalendarAppointment(
      id: id,
      title: 'Review call',
      start: DateTime.utc(2026, 8, 4, 14),
      end: DateTime.utc(2026, 8, 4, 15),
    );

Credentials key(String pass) => Credentials(ProtectedValue.fromString(pass));

WebworkSidecarAnnotationStore sidecar(
  TomBundleMedium medium, {
  String folder = '/folder',
  DateTime Function()? clock,
}) =>
    WebworkSidecarAnnotationStore(
      medium: medium,
      scope: WebworkAnnotationScope(folder),
      clock: clock,
    );

/// A sidecar carrying all three annotation kinds across two sections, flushed.
///
/// Retirement is a whole-folder act, so a one-bucket fixture would leave the
/// "every bucket" half of every assertion untested.
Future<WebworkSidecarAnnotationStore> populatedSidecar(
  TomBundleMedium medium, {
  DateTime Function()? clock,
}) async {
  final store = sidecar(medium, clock: clock);
  await store.addComment(idIntro, comment());
  await store.addTodo(idTasks, annotatedTodo());
  await store.addAppointment(idTasks, appointment());
  await store.flush();
  return store;
}

GitHubApiClient apiClient(FakeGitHubServer server) => GitHubApiClient(
      token: 'test-token',
      httpClient: server.client,
      baseUrl: FakeGitHubServer.baseUrl,
      retryPolicy: GitHubRetryPolicy.none,
      minMutativeInterval: Duration.zero,
    );

WebworkGitHubIssueAnnotationStore issueStore(
  FakeGitHubServer server, {
  String Function(String)? headlineOf,
}) {
  final parts = slug.split('/');
  return WebworkGitHubIssueAnnotationStore(
    client: apiClient(server),
    owner: parts[0],
    repo: parts[1],
    scope: const WebworkAnnotationScope('github:$slug/handbook'),
    clock: fixedNow,
    headlineOf: headlineOf,
    listConsistencyWindow: Duration.zero,
  );
}

FakeGitHubServer serverWithRepo() {
  final server = FakeGitHubServer();
  server.repo(slug);
  return server;
}

void main() {
  // ── The sidecar (D11 §2.1) ───────────────────────────────────────────────

  group('woneprpb21 sidecar retirement (D11 §5)', () {
    test(
        'WONEPRPB21-01: retiring deletes the sidecar and snapshots it into '
        '.history/collaboration [0809]', () async {
      final medium = TomMemoryBundleMedium();
      final store = await populatedSidecar(medium, clock: () => t0);
      final before = await medium.readString(WebworkCollaborationFiles.yaml);

      await store.retire();

      expect(await medium.exists(WebworkCollaborationFiles.yaml), isFalse,
          reason: 'an emptied file would still claim the folder for §4.1');
      final stamp = tomHistoryStamp(t0);
      final snapshot = '${WebworkCollaborationFiles.historyDir}/'
          '$stamp.retired.webwork.yaml';
      expect(await medium.exists(snapshot), isTrue);
      expect(await medium.readString(snapshot), before,
          reason: 'retirement preserves; only the copy loses its claim');

      await store.dispose();
    });

    test(
        'WONEPRPB21-02: a fresh store on a retired folder loads nothing, and '
        'the folder discovers no container [0809]', () async {
      final medium = TomMemoryBundleMedium();
      final store = await populatedSidecar(medium);
      await store.retire();
      await store.dispose();

      final reader = sidecar(medium);
      await reader.load();
      expect(reader.state.sections, isEmpty);
      expect(await reader.exists, isFalse);
      await reader.dispose();
    });

    test(
        'WONEPRPB21-03: a retired store is spent — it holds no buckets and a '
        'stray flush writes nothing back [0809]', () async {
      final medium = TomMemoryBundleMedium();
      final store = await populatedSidecar(medium);

      await store.retire();
      expect(store.state.sections, isEmpty);
      expect(store.dirtySections, isEmpty);

      // The panel flushes on every mutation, so a spent store that still held
      // its buckets would resurrect the file on the next unrelated flush.
      await store.flush();
      expect(await medium.exists(WebworkCollaborationFiles.yaml), isFalse);

      await store.dispose();
    });

    test(
        'WONEPRPB21-04: retiring a folder that has no sidecar is a no-op, not '
        'an error [0809]', () async {
      final medium = TomMemoryBundleMedium();
      final store = sidecar(medium);
      await store.load();

      await store.retire();

      expect(await medium.listFiles(), isEmpty,
          reason: 'nothing to snapshot, so nothing is written');
      await store.dispose();
    });
  });

  // ── The encrypted container (D11 §2.2) ───────────────────────────────────

  group('woneprpb21 KDBX container retirement (D11 §5)', () {
    late Directory root;
    late String folder;
    const storage = TomLocalFileSystemStorage();

    WebworkKdbxAnnotationStore store({DateTime Function()? clock}) =>
        WebworkKdbxAnnotationStore(
          storage: storage,
          scope: WebworkAnnotationScope(folder),
          keys: TomKdbxKeyProvider(defaultKey: key('c')),
          clock: clock,
        );

    setUp(() {
      root = Directory.systemTemp.createTempSync('woneprpb21');
      folder = (Directory('${root.path}/notes')..createSync(recursive: true))
          .path;
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test(
        'WONEPRPB21-05: retiring deletes the container and snapshots its bytes '
        'into .history/collaboration [0809]', () async {
      final s = store(clock: () => t0);
      await s.addComment(idIntro, comment());
      await s.addTodo(idTasks, annotatedTodo());
      await s.flush();
      final before = await storage.readBytes(s.locator);

      await s.retire();
      await s.dispose();

      expect(File('$folder/${WebworkCollaborationFiles.kdbx}').existsSync(),
          isFalse);
      final stamp = tomHistoryStamp(t0);
      final snapshot = File('$folder/${WebworkCollaborationFiles.historyDir}/'
          '$stamp.retired.webwork.kdbx');
      expect(snapshot.existsSync(), isTrue);
      // Bytes, not decoded content: the per-bucket KDBX history lives *inside*
      // the container, and a decoded snapshot would keep only the newest
      // version of every bucket.
      expect(snapshot.readAsBytesSync(), before);
    });

    test(
        'WONEPRPB21-06: the snapshot still opens as a KDBX file, so a '
        'mis-targeted migration is recoverable [0809]', () async {
      final s = store(clock: () => t0);
      await s.addComment(idIntro, comment(body: 'Recoverable.'));
      await s.flush();
      await s.retire();
      await s.dispose();

      final stamp = tomHistoryStamp(t0);
      final bytes = File('$folder/${WebworkCollaborationFiles.historyDir}/'
              '$stamp.retired.webwork.kdbx')
          .readAsBytesSync();
      final file = await KdbxFormat().read(Uint8List.fromList(bytes), key('c'));
      expect(
        file.body.rootGroup.getAllEntries().any((e) =>
            (e.getString(KdbxKey('webwork.content'))?.getText() ?? '')
                .contains('Recoverable.')),
        isTrue,
      );
    });

    test(
        'WONEPRPB21-07: a retired folder discovers no container and a fresh '
        'store loads nothing [0809]', () async {
      final s = store();
      await s.addComment(idIntro, comment());
      await s.flush();
      await s.retire();
      await s.dispose();

      final found = await webworkDiscoverCollaboration(
          storage: storage, scope: WebworkAnnotationScope(folder));
      expect(found.exists, isFalse);

      final reader = store();
      await reader.load();
      expect(reader.state.sections, isEmpty);
      await reader.dispose();
    });

    test(
        'WONEPRPB21-08: a folder holding a retired .webwork.kdbx snapshot still '
        'converts YAML→KDBX [0809]', () async {
      // The regression this pins: the conversion collects the folder's history
      // snapshots to carry them across, and used to take every file under
      // `.history/collaboration/`. Once a §5 retirement can put a `.webwork.kdbx`
      // there, feeding that to the YAML codec is a crash — and the folder that
      // hits it is exactly the one that was migrated *away* from KDBX and is now
      // being migrated back.
      final s = store(clock: () => t0);
      await s.addComment(idIntro, comment(body: 'Encrypted era.'));
      await s.flush();
      await s.retire();
      await s.dispose();

      // On disk, not `readBundle`'s detached copy: the conversion reads the
      // folder itself.
      final plain =
          sidecar(TomDirectoryBundleMedium(Directory(folder)), folder: folder);
      await plain.addComment(idTasks, comment(body: 'Plaintext era.'));
      await plain.flush();
      await plain.dispose();

      final form = await webworkConvertCollaborationContainer(
        storage: storage,
        scope: WebworkAnnotationScope(folder),
        target: WebworkCollaborationForm.kdbx,
        keys: TomKdbxKeyProvider(defaultKey: key('c')),
      );
      expect(form, WebworkCollaborationForm.kdbx);

      final reader = store();
      await reader.load();
      expect(reader.annotationsFor(idTasks).comments.single.body,
          'Plaintext era.');
      await reader.dispose();
    });
  });

  // ── The GitHub-Issues backend (D11 §6) ───────────────────────────────────

  group('woneprpb21 GitHub-Issues retirement (D11 §5/§6)', () {
    test(
        'WONEPRPB21-09: retiring neutralises the marker and drops both labels, '
        'and touches nothing else [0809]', () async {
      final server = serverWithRepo();
      final store = issueStore(server, headlineOf: (_) => 'Open Tasks');
      await store.addTodo(idTasks, annotatedTodo());
      await store.addComment(idTasks, comment());
      await store.flush();

      final issue = server.repo(slug).issues.values.single;
      final title = issue.title;
      final comments = issue.comments.map((c) => c.body).toList();
      final fenced = issue.body
          .split('\n')
          .where((l) => !l.trim().startsWith('<!-- webwork:'))
          .join('\n');
      final state = issue.state;

      await store.retire();

      expect(WebworkGitHubIssueAnnotationStore.sectionIdOf(issue.body), isNull,
          reason: 'the marker is what makes the issue findable');
      expect(WebworkGitHubIssueAnnotationStore.retiredSectionIdOf(issue.body),
          idTasks,
          reason: 'the id survives, so un-retiring is a reverse not a rebuild');
      expect(issue.labels, isEmpty);

      // Nothing but the marker line moved: the thread and the §6.2 block are
      // the annotations themselves, and §5 forbids destroying them.
      expect(issue.title, title);
      expect(issue.comments.map((c) => c.body).toList(), comments);
      expect(issue.state, state);
      expect(
        issue.body
            .split('\n')
            .where((l) => !l.trim().startsWith('<!-- webwork:'))
            .join('\n'),
        fenced,
      );

      await store.dispose();
    });

    test(
        'WONEPRPB21-10: after retirement a second store finds nothing, and '
        'looking for a section does not re-label the issue [0809]', () async {
      final server = serverWithRepo();
      final store = issueStore(server);
      await store.addComment(idIntro, comment());
      await store.addComment(idTasks, comment(id: idAppointment));
      await store.flush();
      await store.retire();
      await store.dispose();

      final reader = issueStore(server);
      await reader.load();
      expect(reader.state.sections, isEmpty);

      // The self-healing path is the trap: `_resolveIssue`'s marker fallback
      // re-applies both labels, so a retirement that stripped labels *without*
      // neutralising the marker would put the folder straight back into
      // discovery on the next read.
      await reader.loadSection(idTasks);
      expect(reader.annotationsFor(idTasks).isEmpty, isTrue);
      for (final issue in server.repo(slug).issues.values) {
        expect(issue.labels, isEmpty);
      }
      await reader.dispose();
    });

    test(
        'WONEPRPB21-11: a retired store is spent — a stray flush creates no '
        'issue [0809]', () async {
      final server = serverWithRepo();
      final store = issueStore(server);
      await store.addComment(idIntro, comment());
      await store.flush();
      final numbers = server.repo(slug).issues.keys.toSet();

      await store.retire();
      await store.flush();

      expect(server.repo(slug).issues.keys.toSet(), numbers,
          reason: 'a spent store must not write annotations back into issues '
              'it just retired');
      await store.dispose();
    });

    test(
        'WONEPRPB21-12: retirement resumes cleanly after an interruption '
        '[0809]', () async {
      final server = serverWithRepo();
      final store = issueStore(server);
      await store.addComment(idIntro, comment());
      await store.flush();

      // The half-done state an interruption after the marker write leaves: the
      // labels are still on the issue. Removing them blind would 404 for a
      // label that is already gone, so the store consults `issue.labels` first
      // — and this is the case that proves it.
      final issue = server.repo(slug).issues.values.single;
      issue.body = WebworkGitHubIssueAnnotationStore.retireIssueBody(
          issue.body, idIntro);

      await store.retire();
      expect(issue.labels, isEmpty);

      // And again, now that nothing at all is left to do.
      final resumed = issueStore(server);
      await resumed.load();
      await resumed.retire();
      expect(issue.labels, isEmpty);
      await resumed.dispose();
      await store.dispose();
    });
  });

  // ── Migration then retirement (D11 §5, both halves) ──────────────────────

  group('woneprpb21 migrate-then-retire (D11 §5)', () {
    test(
        'WONEPRPB21-13: retiring against a report from a different source is '
        'refused [0809]', () async {
      final from = await populatedSidecar(TomMemoryBundleMedium());
      final to = sidecar(TomMemoryBundleMedium());
      final report = await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.sidecar,
        to: to,
        toBackend: WebworkAnnotationBackend.githubIssues,
      );

      // The mistake this catches is the expensive one: migrating one way and
      // then retiring the *other* end — the store that now holds the only copy.
      await expectLater(
        webworkRetireMigrationSource(
          source: to,
          sourceBackend: WebworkAnnotationBackend.githubIssues,
          report: report,
          heldSections: const {},
        ),
        throwsArgumentError,
      );
      expect(to.annotationsFor(idTasks).todos, hasLength(1),
          reason: 'the refusal is before the act, not after it');

      await from.dispose();
      await to.dispose();
    });

    test(
        'WONEPRPB21-14: sidecar → issues: the report is readable first, then '
        'the source is retired and the target is intact [0809]', () async {
      final medium = TomMemoryBundleMedium();
      final from = await populatedSidecar(medium);
      final server = serverWithRepo();
      final to = issueStore(server);

      final report = await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.sidecar,
        to: to,
        toBackend: WebworkAnnotationBackend.githubIssues,
      );
      expect(report.sections, 2);
      expect(report.total, 3);
      expect(report.skipped, isEmpty);
      expect(await medium.exists(WebworkCollaborationFiles.yaml), isTrue,
          reason: 'the copy retires nothing — that is the second step');

      await webworkRetireMigrationSource(
        source: from,
        sourceBackend: WebworkAnnotationBackend.sidecar,
        report: report,
        heldSections: const {},
      );

      expect(await medium.exists(WebworkCollaborationFiles.yaml), isFalse);
      final reader = issueStore(server);
      await reader.load();
      expect(reader.annotationsFor(idTasks).todos.single, annotatedTodo());
      // `loadAll` returns the issue bodies; the native comment thread is one
      // request per section and §6 fetches it on demand. So asking for the
      // section is part of reading a comment, not a workaround.
      await reader.loadSection(idIntro);
      expect(reader.annotationsFor(idIntro).comments.single.body, 'Looks good.');

      await reader.dispose();
      await from.dispose();
      await to.dispose();
    });

    test(
        'WONEPRPB21-15: issues → sidecar: the same sequence in the other '
        'direction [0809]', () async {
      final server = serverWithRepo();
      final author = issueStore(server);
      await author.addComment(idIntro, comment());
      await author.addTodo(idTasks, annotatedTodo());
      await author.flush();
      await author.dispose();

      // A **fresh** source store, because that is the only honest model of the
      // act: the user opens the folder and then migrates it. The store that
      // wrote the annotations still has every thread in memory, so migrating
      // from it would prove nothing about what a migration actually reads.
      final from = issueStore(server);
      final medium = TomMemoryBundleMedium();
      final to = sidecar(medium);
      final report = await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.githubIssues,
        to: to,
        toBackend: WebworkAnnotationBackend.sidecar,
      );
      expect(report.sections, 2);
      expect(report.total, 2);

      await webworkRetireMigrationSource(
        source: from,
        sourceBackend: WebworkAnnotationBackend.githubIssues,
        report: report,
        // Every section the copy carried is this folder's: the repository
        // holds no other folder.
        heldSections: report.sectionIds,
      );

      final reader = issueStore(server);
      await reader.load();
      expect(reader.state.sections, isEmpty,
          reason: 'the folder no longer answers on the Issues backend');
      await reader.dispose();

      final plain = sidecar(medium);
      await plain.load();
      expect(plain.annotationsFor(idTasks).todos.single, annotatedTodo());
      // The comment matters more than the todo here. A todo lives in the issue
      // *body*, which the family-label query already returns; a comment lives in
      // the native thread, which §6 fetches lazily, per section. So a migration
      // that read the source with `load()` alone would carry every todo across
      // and silently drop every comment — and the source is retired straight
      // afterwards.
      expect(plain.annotationsFor(idIntro).comments.single.body, 'Looks good.');
      await plain.dispose();
      await from.dispose();
      await to.dispose();
    });

    test(
        'WONEPRPB21-16: re-running an interrupted migration before retirement '
        'reports the overlap and changes nothing [0809]', () async {
      final medium = TomMemoryBundleMedium();
      final from = await populatedSidecar(medium);
      final server = serverWithRepo();
      final to = issueStore(server);

      await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.sidecar,
        to: to,
        toBackend: WebworkAnnotationBackend.githubIssues,
      );
      final second = await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.sidecar,
        to: to,
        toBackend: WebworkAnnotationBackend.githubIssues,
      );

      // The skipped list is the number that tells an operator the target was
      // not as empty as they thought — here, because they ran it twice.
      expect(second.total, 0);
      expect(second.skipped, hasLength(3));
      expect(to.annotationsFor(idTasks).todos, hasLength(1));
      expect(to.annotationsFor(idIntro).comments, hasLength(1));

      await from.dispose();
      await to.dispose();
    });
  });
}
