/// woneqr48 — the D11 residuals the wave-1 conformance pass found (F13 rows 2,
/// 12, 15–17), and the core half of woneqr24 item 7 (the extent of a migration
/// out of GitHub Issues).
///
/// - WONEQR48-2: an edit beats a concurrent delete of the same item, on every
///   backend — the plaintext sidecar, the KDBX container and the Issues store
///   (over the fake server) — for all three kinds and in both orders.
/// - WONEQR48-4: the migration report names what moved per section and kind.
/// - WONEQR48-5: a comment id is a UUID; a foreign non-UUID id is refused on
///   read.
/// - WONEQR48-6: an edit keeps the author and records the editor in
///   `editedBy`, for a comment and a todo alike, and the field survives every
///   backend's round trip.
/// - WONEQR24-M: a retirement out of Issues is refused, naming the count, when
///   the copy carried sections the folder's open documents do not hold.
///
/// The panel halves (an open reply under a resolved root, the report and the
/// extent line on the surface) are in `tom_webwork_ui`.
library;

import 'dart:io';

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'support/memory_annotation_store.dart';
import 'woneprp6_github_issue_store_test.dart' as gh;

const idIntro = '48480000-0000-4000-8000-000000000001';
const idTasks = '48480000-0000-4000-8000-000000000002';
const idOther = '48480000-0000-4000-8000-000000000003';

const idComment = '48480000-0000-4000-8000-0000000000c1';
const idTodo = '48480000-0000-4000-8000-0000000000d1';
const idAppointment = '48480000-0000-4000-8000-0000000000a1';

final t0 = DateTime.utc(2026, 10, 4, 9);
final t1 = DateTime.utc(2026, 10, 4, 10);
final t2 = DateTime.utc(2026, 10, 4, 11);

WebworkComment comment({
  String id = idComment,
  String body = 'Original remark.',
  DateTime? updated,
}) =>
    WebworkComment(
      id: id,
      created: t0,
      updated: updated,
      author: 'ada',
      body: body,
    );

WebworkAnnotatedTodo todo({String title = 'Original task', DateTime? updated}) =>
    WebworkAnnotatedTodo(
      todo: TomItem(
        id: idTodo,
        headline: title,
        status: TomTodoStatus.inProgress,
      ),
      envelope: WebworkAnnotationEnvelope(
        created: t0,
        updated: updated,
        author: 'ada',
      ),
    );

CalendarAppointment appointment({String title = 'Original call'}) =>
    CalendarAppointment(
      id: idAppointment,
      title: title,
      start: DateTime.utc(2026, 10, 9, 14),
      end: DateTime.utc(2026, 10, 9, 15),
    );

/// The one scenario WONEQR48-2 runs against every backend.
///
/// Two hosts, X and Y, have both read the section holding one item of each
/// kind. X deletes the comment and the appointment and edits the todo; Y
/// edits the comment and the appointment and deletes the todo. Y writes
/// second, so its merge meets each pair the other way round:
///
/// - comment and appointment — **the delete has already landed** and Y's edit
///   arrives on top of it;
/// - todo — **the edit has already landed** and Y's delete arrives on top of it.
///
/// D11 §7.2: in all three the edit survives. Content is never lost; the
/// deleting user can delete again, the editing user cannot retype what was
/// thrown away.
///
/// [conflictsOf] reads the store's conflict record, which each backend keeps
/// on its own class: the §3 interface has no member for it.
Future<void> editBeatsDelete<S extends WebworkAnnotationStore>({
  required Future<S> Function() open,
  required List<WebworkAnnotationConflict> Function(S store) conflictsOf,
}) async {
  final seed = await open();
  await seed.load();
  await seed.addComment(idTasks, comment());
  await seed.addTodo(idTasks, todo());
  await seed.addAppointment(idTasks, appointment());
  await seed.flush();
  await seed.dispose();

  final x = await open();
  final y = await open();
  await x.loadSection(idTasks);
  await y.loadSection(idTasks);

  await x.removeComment(idTasks, idComment);
  await x.updateTodo(idTasks, todo(title: 'Edited by X', updated: t1));
  await x.removeAppointment(idTasks, idAppointment);
  await x.flush();

  await y.updateComment(
      idTasks, comment(body: 'Edited by Y', updated: t2));
  await y.removeTodo(idTasks, idTodo);
  await y.updateAppointment(idTasks, appointment(title: 'Moved by Y'));
  await y.flush();

  expect(
    {for (final c in conflictsOf(y)) c.kind: c.winner},
    {
      WebworkAnnotationKind.comment: WebworkAnnotationSide.ours,
      WebworkAnnotationKind.todo: WebworkAnnotationSide.theirs,
      WebworkAnnotationKind.appointment: WebworkAnnotationSide.ours,
    },
    reason: 'each pair is a conflict, and the edit is the side that won it',
  );

  final reader = await open();
  await reader.loadSection(idTasks);
  final bucket = reader.annotationsFor(idTasks);
  expect(bucket.comments.single.body, 'Edited by Y',
      reason: 'an edit made after the delete landed brings the comment back');
  expect(bucket.todos.single.todo.headline, 'Edited by X',
      reason: 'a delete made after the edit landed does not take it away');
  expect(bucket.appointments.single.title, 'Moved by Y');

  await x.dispose();
  await y.dispose();
  await reader.dispose();
}

Credentials key(String pass) => Credentials(ProtectedValue.fromString(pass));

void main() {
  late Directory root;

  setUp(() {
    root = Directory('${tomWorkspaceZtmp().path}/woneqr48')
      ..createSync(recursive: true);
    root = root.createTempSync('run-');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  // ── 2. §7.2 edit beats delete ────────────────────────────────────────────

  group('WONEQR48-2 an edit beats a concurrent delete (D11 §7.2)', () {
    test('WONEQR48-2a: the plaintext sidecar [1004]', () async {
      final medium = TomMemoryBundleMedium();
      await editBeatsDelete(
        open: () async => WebworkSidecarAnnotationStore(
          medium: medium,
          scope: const WebworkAnnotationScope('/folder'),
        ),
        conflictsOf: (store) => store.conflicts,
      );
    });

    test('WONEQR48-2b: the KDBX container [1004]', () async {
      final folder = Directory('${root.path}/notes')..createSync();
      await editBeatsDelete(
        open: () async => WebworkKdbxAnnotationStore(
          storage: const TomLocalFileSystemStorage(),
          scope: WebworkAnnotationScope(folder.path),
          keys: TomKdbxKeyProvider(defaultKey: key('c')),
        ),
        conflictsOf: (store) => store.conflicts,
      );
    });

    test('WONEQR48-2c: the GitHub Issues store, over the fake server [1004]',
        () async {
      final server = gh.serverWithRepos();
      await editBeatsDelete(
        open: () async => gh.storeOn(server),
        conflictsOf: (store) => store.conflicts,
      );

      // On Issues the deleted comment cannot be undeleted — GitHub has no such
      // call — so the edit survives as a re-posted comment under the same
      // Webwork id. One comment, not two.
      expect(gh.onlyIssue(server).comments, hasLength(1));
    });
  });

  // ── 4. §5 the per-section report ─────────────────────────────────────────

  group('WONEQR48-4 the migration report names what moved per section', () {
    test(
        'WONEQR48-4a: each section the copy carried has its own counts per '
        'kind, and the totals are their sums [1004]', () async {
      final from = WebworkSidecarAnnotationStore(
        medium: TomMemoryBundleMedium(),
        scope: const WebworkAnnotationScope('/folder'),
      );
      await from.addComment(idIntro, comment());
      await from.addComment(
          idIntro, comment(id: '48480000-0000-4000-8000-0000000000c2'));
      await from.addTodo(idTasks, todo());
      await from.addAppointment(idTasks, appointment());
      await from.flush();

      final server = gh.serverWithRepos();
      final to = gh.storeOn(server);
      // One item already in the target: reported against its section.
      await to.addTodo(idTasks, todo());
      await to.flush();

      final report = await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.sidecar,
        to: to,
        toBackend: WebworkAnnotationBackend.githubIssues,
      );

      expect(report.bySection.map((s) => s.sectionId), [idIntro, idTasks]);
      final intro = report.bySection[0];
      expect((intro.comments, intro.todos, intro.appointments), (2, 0, 0));
      expect(intro.skipped, isEmpty);
      final tasks = report.bySection[1];
      expect((tasks.comments, tasks.todos, tasks.appointments), (0, 0, 1));
      expect(tasks.skipped, ['todo $idTodo'],
          reason: 'the overlap is named where it is');
      expect(report.sectionIds, {idIntro, idTasks},
          reason: 'a section whose only item was skipped was still carried');
      expect((report.sections, report.comments, report.todos,
              report.appointments, report.skipped.length),
          (2, 2, 0, 1, 1));

      await from.dispose();
      await to.dispose();
    });
  });

  // ── 5. §1.2 comment ids are UUIDs ────────────────────────────────────────

  group('WONEQR48-5 a comment id is a UUID (D11 §1.2)', () {
    Map<String, Object?> stored(String id) => {
          'id': id,
          'created': '2026-10-04T09:00:00Z',
          'author': 'ada',
          'body': 'x',
        };

    test('WONEQR48-5a: a non-UUID id is refused on read [1004]', () {
      expect(() => WebworkComment.fromMap(stored('c1')),
          throwsA(isA<FormatException>().having(
              (e) => e.message, 'message', contains('not a UUID'))));
      expect(WebworkComment.fromMap(stored(idComment.toUpperCase())).id,
          idComment, reason: 'case is not identity (format spec §2.3)');
    });

    test('WONEQR48-5b: a sidecar holding one is refused, not half-read [1004]',
        () async {
      final medium = TomMemoryBundleMedium();
      await medium.writeString(
        WebworkCollaborationFiles.yaml,
        'collaboration:\n'
        '  version: "1"\n'
        '  sections:\n'
        '    $idIntro:\n'
        '      comments:\n'
        '        - id: c1\n'
        '          created: 2026-10-04T09:00:00Z\n'
        '          author: ada\n'
        '          body: foreign\n',
      );
      final store = WebworkSidecarAnnotationStore(
        medium: medium,
        scope: const WebworkAnnotationScope('/folder'),
      );
      await expectLater(
          store.load(),
          throwsA(isA<FormatException>().having(
              (e) => e.message, 'message', contains('"c1" is not a UUID'))));
      await store.dispose();
    });

    test(
        'WONEQR48-5c: on Issues a marker naming a non-UUID id is refused as a '
        'marker — the comment is read as an unmarked one, never lost [1004]',
        () async {
      final server = gh.serverWithRepos();
      final writer = gh.storeOn(server);
      await writer.addComment(idTasks, comment(body: 'Hand-edited.'));
      await writer.flush();
      await writer.dispose();
      final thread = gh.onlyIssue(server).comments.single;
      thread.body = thread.body.replaceAll(idComment, 'c1');

      final reader = gh.storeOn(server);
      await reader.loadSection(idTasks);
      final read = reader.annotationsFor(idTasks).comments.single;
      expect(webworkIsUuid(read.id), isTrue);
      expect(read.id, isNot('c1'));
      expect(read.body, contains('Hand-edited.'));
      await reader.dispose();
    });
  });

  // ── 6. §8.1 rule 7: editedBy ─────────────────────────────────────────────

  group('WONEQR48-6 an edit keeps the author and names the editor', () {
    late InMemoryAnnotationStore store;

    setUp(() => store = InMemoryAnnotationStore(
        const WebworkAnnotationScope('/memory')));

    test('WONEQR48-6a: a comment edit, through the authoring path [1004]',
        () async {
      await store.addComment(idIntro, comment());
      await WebworkCommentEdit.update(
        store,
        idIntro,
        comment(body: 'Corrected.'),
        editedAt: t1,
        editor: 'bea',
      );
      final edited = store.annotationsFor(idIntro).comments.single;
      expect(edited.author, 'ada');
      expect(edited.editedBy, 'bea');
      expect(edited.updated, t1);
    });

    test('WONEQR48-6b: a todo edit records it the same way [1004]', () async {
      await store.addTodo(idIntro, todo());
      await WebworkTodoAnnotationEdit.update(
        store,
        idIntro,
        todo(title: 'Corrected'),
        editedAt: t1,
        editor: 'bea',
      );
      final envelope = store.annotationsFor(idIntro).todos.single.envelope;
      expect((envelope.author, envelope.editedBy), ('ada', 'bea'));
    });

    test(
        'WONEQR48-6c: an editor without the time of the edit is refused; a '
        'time without an editor leaves the edit unattributed [1004]',
        () async {
      await store.addComment(idIntro, comment().editedAt(t1, editor: 'bea'));
      expect(
        () => WebworkCommentEdit.update(
            store, idIntro, comment(body: 'x'), editor: 'bea'),
        throwsArgumentError,
      );
      await WebworkCommentEdit.update(
          store, idIntro, comment(body: 'y'), editedAt: t2);
      expect(store.annotationsFor(idIntro).comments.single.editedBy, isNull,
          reason: 'never credited to the previous editor');
    });

    test(
        'WONEQR48-6d: `editedBy` survives the codec in §1.5 order, and both '
        'parsers accept it [1004]', () {
      final c = comment().editedAt(t1, editor: 'bea');
      expect(c.toMap().keys,
          ['id', 'created', 'updated', 'author', 'editedBy', 'body']);
      expect(WebworkComment.fromMap(c.toMap()), c);
      final t = todo().withEnvelope(todo().envelope.editedAt(t1, editor: 'bea'));
      expect(t.toMap().keys.skip(3),
          ['created', 'updated', 'author', 'editedBy']);
      expect(WebworkAnnotatedTodo.fromMap(t.toMap()), t);
    });

    test('WONEQR48-6e: the KDBX container keeps it [1004]', () async {
      final folder = Directory('${root.path}/notes')..createSync();
      WebworkKdbxAnnotationStore open() => WebworkKdbxAnnotationStore(
            storage: const TomLocalFileSystemStorage(),
            scope: WebworkAnnotationScope(folder.path),
            keys: TomKdbxKeyProvider(defaultKey: key('c')),
          );
      final writer = open();
      await writer.load();
      await writer.addComment(idIntro, comment().editedAt(t1, editor: 'bea'));
      await writer.addTodo(idIntro,
          todo().withEnvelope(todo().envelope.editedAt(t1, editor: 'cy')));
      await writer.flush();
      await writer.dispose();

      final reader = open();
      await reader.load();
      final bucket = reader.annotationsFor(idIntro);
      expect(bucket.comments.single.editedBy, 'bea');
      expect(bucket.todos.single.envelope.editedBy, 'cy');
      await reader.dispose();
    });

    test(
        'WONEQR48-6f: the Issues store keeps it — in the comment marker, '
        'escaped, and in the fenced block [1004]', () async {
      final server = gh.serverWithRepos();
      final writer = gh.storeOn(server);
      const awkward = 'bea; -->x';
      await writer.addComment(
          idTasks, comment().editedAt(t1, editor: awkward));
      await writer.addTodo(idTasks,
          todo().withEnvelope(todo().envelope.editedAt(t1, editor: 'cy')));
      await writer.flush();
      await writer.dispose();
      expect(gh.onlyIssue(server).comments.single.body,
          isNot(contains(awkward)),
          reason: 'an editor id cannot end the marker it rides in');

      final reader = gh.storeOn(server);
      await reader.loadSection(idTasks);
      final bucket = reader.annotationsFor(idTasks);
      expect(bucket.comments.single.editedBy, awkward);
      expect(bucket.todos.single.envelope.editedBy, 'cy');
      await reader.dispose();
    });
  });

  // ── woneqr24 item 7: the extent of a migration out of Issues ─────────────

  group('WONEQR24-M a retirement out of Issues is bounded by the open '
      'documents (D11 §5)', () {
    /// A repository holding two sections of this folder and one of another.
    Future<({FakeGitHubServer server, WebworkAnnotationMigrationReport report,
            WebworkGitHubIssueAnnotationStore from})>
        migrated() async {
      final server = gh.serverWithRepos();
      final author = gh.storeOn(server);
      await author.addTodo(idIntro, todo());
      await author.addComment(idTasks, comment());
      await author.addAppointment(idOther, appointment());
      await author.flush();
      await author.dispose();

      final from = gh.storeOn(server);
      final to = WebworkSidecarAnnotationStore(
        medium: TomMemoryBundleMedium(),
        scope: const WebworkAnnotationScope('/folder'),
      );
      final report = await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.githubIssues,
        to: to,
        toBackend: WebworkAnnotationBackend.sidecar,
      );
      await to.dispose();
      return (server: server, report: report, from: from);
    }

    test(
        'WONEQR24-M1: a copy carrying a section no open document holds is '
        'refused, naming the count, and nothing is retired [1004]', () async {
      final m = await migrated();
      expect(m.report.sections, 3);

      await expectLater(
        webworkRetireMigrationSource(
          source: m.from,
          sourceBackend: WebworkAnnotationBackend.githubIssues,
          report: m.report,
          heldSections: {idIntro, idTasks},
        ),
        throwsA(isA<WebworkMigrationExtentRefused>()
            .having((e) => e.unheld, 'unheld', {idOther})
            .having((e) => e.carried, 'carried', 3)
            .having((e) => e.repository, 'repository', gh.slug)
            .having((e) => e.message, 'message',
                allOf(contains('1 section of ${gh.slug}'),
                    contains('open documents')))),
      );

      final fresh = gh.storeOn(m.server);
      await fresh.load();
      expect(fresh.knownSections().toSet(), {idIntro, idTasks, idOther},
          reason: 'the refusal comes before the act');
      await fresh.dispose();
      await m.from.dispose();
    });

    test(
        'WONEQR24-M2: when every carried section is held, the retirement '
        'goes ahead [1004]', () async {
      final m = await migrated();
      await webworkRetireMigrationSource(
        source: m.from,
        sourceBackend: WebworkAnnotationBackend.githubIssues,
        report: m.report,
        heldSections: {idIntro, idTasks, idOther, 'a-section-with-nothing'},
      );
      final fresh = gh.storeOn(m.server);
      await fresh.load();
      expect(fresh.knownSections(), isEmpty);
      await fresh.dispose();
      await m.from.dispose();
    });

    test(
        'WONEQR24-M3: a sidecar source is scoped to its folder, so the rule '
        'does not apply to it [1004]', () async {
      final from = WebworkSidecarAnnotationStore(
        medium: TomMemoryBundleMedium(),
        scope: const WebworkAnnotationScope('/folder'),
      );
      await from.addComment(idOther, comment());
      await from.flush();
      final to = gh.storeOn(gh.serverWithRepos());
      final report = await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.sidecar,
        to: to,
        toBackend: WebworkAnnotationBackend.githubIssues,
      );
      expect(webworkUnheldMigratedSections(report, const {}), isEmpty);
      await webworkRetireMigrationSource(
        source: from,
        sourceBackend: WebworkAnnotationBackend.sidecar,
        report: report,
        heldSections: const {},
      );
      expect(await from.exists, isFalse);
      await from.dispose();
      await to.dispose();
    });
  });
}
