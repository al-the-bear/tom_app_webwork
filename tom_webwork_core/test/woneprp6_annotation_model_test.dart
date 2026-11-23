/// woneprp6 — the D11 annotation layer that both backends stand on: the model
/// and its codec, the sidecar store, backend selection, migration, and the
/// offline journal.
///
/// The GitHub-Issues backend is proved separately
/// (`woneprp6_github_issue_store_test.dart` over the fake server,
/// `woneprp6_github_issue_store_live_test.dart` against a real repository).
/// The split is deliberate: everything here is transport-free, so a failure in
/// this file is a failure of the *model*, and one over there is a failure of
/// the mapping onto GitHub. Blending them would make every merge bug look like
/// a networking bug.
///
/// The item this file exists to nail down for woneprp6 is item (3), **backend
/// selection**: a folder pinned to the Issues backend must never quietly become
/// a sidecar folder, and moving between the two must be an explicit, reported
/// migration. The rest is the shared substrate those guarantees rest on.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';

const idComment = 'c0000000-0000-4000-8000-000000000001';
const idComment2 = 'c0000000-0000-4000-8000-000000000002';
const idTodo = 'd0000000-0000-4000-8000-000000000001';
const idAppointment = 'a0000000-0000-4000-8000-000000000001';

final t0 = DateTime.utc(2026, 7, 27, 9);
final t1 = DateTime.utc(2026, 7, 27, 10);
final t2 = DateTime.utc(2026, 7, 27, 11);

WebworkComment comment({
  String id = idComment,
  String body = 'Looks good.',
  DateTime? created,
  DateTime? updated,
  String author = 'alexis',
  String? blockId,
  String? replyTo,
  bool resolved = false,
}) =>
    WebworkComment(
      id: id,
      created: created ?? t0,
      updated: updated,
      author: author,
      blockId: blockId,
      body: body,
      replyTo: replyTo,
      resolved: resolved,
    );

/// A todo carrying **every** D8 §2.1 field, because the point of the shared
/// model is that no field is dropped by an annotation round trip.
WebworkAnnotatedTodo fullTodo({
  String id = idTodo,
  TomTodoStatus status = TomTodoStatus.inProgress,
  DateTime? updated,
}) =>
    WebworkAnnotatedTodo(
      todo: TomItem(
        id: id,
        headline: 'Draft the migration note',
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

CalendarAppointment appointment({String id = idAppointment}) =>
    CalendarAppointment(
      id: id,
      title: 'Review call',
      start: DateTime.utc(2026, 8, 4, 14),
      end: DateTime.utc(2026, 8, 4, 15),
      location: 'Meet',
    );

WebworkSidecarAnnotationStore sidecar(
  TomMemoryBundleMedium medium, {
  DateTime Function()? clock,
}) =>
    WebworkSidecarAnnotationStore(
      medium: medium,
      scope: const WebworkAnnotationScope('/folder'),
      clock: clock,
    );

void main() async {
  // ── The model and its codec (D11 §1) ─────────────────────────────────────

  group('woneprp6 annotation model (D11 §1)', () {
    test(
        'WONEPRP6-01: a comment round-trips through its map with the §1.5 '
        'field order, and omits absent optionals [0727]', () {
      final c = comment(
        updated: t1,
        blockId: 'block-3',
        replyTo: idComment2,
        resolved: true,
      );
      expect(c.toMap().keys.toList(), [
        'id',
        'created',
        'updated',
        'author',
        'blockId',
        'body',
        'replyTo',
        'resolved',
      ]);
      expect(WebworkComment.fromMap(c.toMap()), c);

      // `resolved: false` is the default and must not be emitted — two equal
      // comments that serialized differently would break the byte-identical
      // save the bundle history depends on.
      expect(comment().toMap().keys.toList(),
          ['id', 'created', 'author', 'body']);
    });

    test(
        'WONEPRP6-02: an unknown comment field is rejected rather than '
        'silently dropped [0727]', () {
      final map = comment().toMap()..['priority'] = 'high';
      expect(() => WebworkComment.fromMap(map),
          throwsA(isA<FormatException>()));
    });

    test(
        'WONEPRP6-03: an annotated todo carries the whole D8 §2.1 field set '
        'through the envelope wrapper without loss [0727]', () {
      final t = fullTodo(updated: t1);
      final back = WebworkAnnotatedTodo.fromMap(t.toMap());
      expect(back, t);
      // The payload is the *same* type a C3 section body holds — the swf9
      // unification — so every field is present, not a projection of it.
      expect(back.todo.estimate, 'PT2H');
      expect(back.todo.tags, ['docs', 'wave1']);
      expect(back.todo.dependencies,
          ['d0000000-0000-4000-8000-000000000099']);
      expect(back.envelope.blockId, 'block-7');
      expect(back.id, back.todo.id, reason: 'there is no second id');
    });

    test(
        'WONEPRP6-04: envelope keys are stripped before the todo payload gate '
        'runs, so "author" is not an unknown todo field [0727]', () {
      final map = fullTodo().toMap();
      expect(map.containsKey('author'), isTrue);
      expect(WebworkAnnotatedTodo.fromMap(map).todo.headline,
          'Draft the migration note');
    });

    test(
        'WONEPRP6-05: a non-canonical timestamp spelling is rejected, not '
        'coerced [0727]', () {
      final map = comment().toMap()..['created'] = '2026-07-27T09:00:00.000Z';
      expect(() => WebworkComment.fromMap(map),
          throwsA(isA<FormatException>()));
    });

    test('WONEPRP6-06: the collaboration codec is byte-stable [0727]', () {
      const codec = WebworkCollaborationCodec();
      final c = WebworkCollaboration();
      // Inserted out of order on purpose: the codec sorts, so insertion order
      // must not reach the file.
      c.bucketFor(idTasks)
        ..todos.add(fullTodo())
        ..appointments.add(appointment());
      c.bucketFor(idIntro).comments
        ..add(comment(id: idComment2, created: t1))
        ..add(comment());

      final text = codec.encode(c);
      expect(text.indexOf(idIntro), lessThan(text.indexOf(idTasks)));
      expect(text.indexOf(idComment), lessThan(text.indexOf(idComment2)),
          reason: 'comments sort chronologically — a thread reads in order');
      expect(codec.encode(codec.decode(text)), text);
    });
  });

  // ── The sidecar store (D11 §2, §4) ───────────────────────────────────────

  group('woneprp6 sidecar store (D11 §2)', () {
    test(
        'WONEPRP6-07: mutations are visible immediately and hit the file only '
        'on flush [0727]', () async {
      final medium = TomMemoryBundleMedium();
      final store = sidecar(medium);
      await store.addComment(idIntro, comment());

      expect(store.annotationsFor(idIntro).comments.single.body, 'Looks good.');
      expect(await medium.exists(WebworkCollaborationFiles.yaml), isFalse,
          reason: 'write-behind: nothing is persisted until flush');

      await store.flush();
      expect(await medium.readString(WebworkCollaborationFiles.yaml),
          contains('Looks good.'));
      await store.dispose();
    });

    test('WONEPRP6-08: every mutation emits one identity-only change [0727]',
        () async {
      final store = sidecar(TomMemoryBundleMedium());
      final seen = <WebworkAnnotationChange>[];
      final sub = store.changes.listen(seen.add);

      await store.addComment(idIntro, comment());
      await store.updateComment(idIntro, comment(body: 'Actually…', updated: t1));
      await store.addTodo(idTasks, fullTodo());
      await store.removeComment(idIntro, idComment);
      await Future<void>.delayed(Duration.zero);

      expect(seen, [
        const WebworkAnnotationChange(
          sectionId: idIntro,
          kind: WebworkAnnotationKind.comment,
          change: WebworkAnnotationChangeKind.added,
          id: idComment,
        ),
        const WebworkAnnotationChange(
          sectionId: idIntro,
          kind: WebworkAnnotationKind.comment,
          change: WebworkAnnotationChangeKind.updated,
          id: idComment,
        ),
        const WebworkAnnotationChange(
          sectionId: idTasks,
          kind: WebworkAnnotationKind.todo,
          change: WebworkAnnotationChangeKind.added,
          id: idTodo,
        ),
        const WebworkAnnotationChange(
          sectionId: idIntro,
          kind: WebworkAnnotationKind.comment,
          change: WebworkAnnotationChangeKind.removed,
          id: idComment,
        ),
      ]);
      // The emptied bucket is pruned, so an aggregator never sees a phantom.
      expect(store.allSections().map((e) => e.key), [idTasks]);

      await sub.cancel();
      await store.dispose();
    });

    test(
        'WONEPRP6-09: a duplicate add and an update of something absent are '
        'errors, not silent upserts [0727]', () async {
      final store = sidecar(TomMemoryBundleMedium());
      await store.addComment(idIntro, comment());
      expect(() => store.addComment(idIntro, comment()),
          throwsA(isA<WebworkAnnotationStateError>()));
      expect(() => store.updateTodo(idIntro, fullTodo()),
          throwsA(isA<WebworkAnnotationStateError>()));
      await store.dispose();
    });

    test('WONEPRP6-10: the handed-out bucket cannot be mutated [0727]',
        () async {
      final store = sidecar(TomMemoryBundleMedium());
      await store.addComment(idIntro, comment());
      expect(() => store.annotationsFor(idIntro).comments.add(comment()),
          throwsUnsupportedError);
      await store.dispose();
    });

    test(
        'WONEPRP6-11: a concurrent write to the same file merges per item '
        'instead of overwriting (D11 §7.2) [0727]', () async {
      final medium = TomMemoryBundleMedium();
      final ours = sidecar(medium);
      await ours.addComment(idIntro, comment());
      await ours.flush();

      // A second host, sharing the folder.
      final theirs = sidecar(medium);
      await theirs.addComment(idIntro, comment(id: idComment2, created: t1));
      await theirs.flush();

      // We now add a third comment against our stale base and flush.
      await ours.addTodo(idTasks, fullTodo());
      await ours.flush();

      final reader = sidecar(medium);
      await reader.load();
      expect(
        reader.annotationsFor(idIntro).comments.map((c) => c.id).toSet(),
        {idComment, idComment2},
        reason: 'their comment survived our flush',
      );
      expect(reader.annotationsFor(idTasks).todos.single.id, idTodo);
      expect(ours.conflicts, isEmpty,
          reason: 'two people annotating one section is not a conflict');

      await ours.dispose();
      await theirs.dispose();
      await reader.dispose();
    });

    test(
        'WONEPRP6-12: two hosts editing the same comment differently surface '
        'a conflict, resolved to the newer edit [0727]', () async {
      final medium = TomMemoryBundleMedium();
      final ours = sidecar(medium);
      await ours.addComment(idIntro, comment());
      await ours.flush();

      final theirs = sidecar(medium);
      await theirs.load();
      await theirs.updateComment(
          idIntro, comment(body: 'Their edit', updated: t2));
      await theirs.flush();

      await ours.updateComment(idIntro, comment(body: 'Our edit', updated: t1));
      await ours.flush();

      expect(ours.conflicts, hasLength(1));
      final conflict = ours.conflicts.single;
      expect(conflict.kind, WebworkAnnotationKind.comment);
      expect(conflict.id, idComment);
      expect(conflict.winner, WebworkAnnotationSide.theirs);
      expect(ours.annotationsFor(idIntro).comments.single.body, 'Their edit');

      await ours.dispose();
      await theirs.dispose();
    });

    test('WONEPRP6-13: a replaced sidecar is snapshotted into .history [0727]',
        () async {
      final medium = TomMemoryBundleMedium();
      final store = sidecar(medium, clock: () => t0);
      await store.addComment(idIntro, comment());
      await store.flush();
      expect(await store.historyFiles(), isEmpty,
          reason: 'the first write replaces nothing');

      await store.addComment(idIntro, comment(id: idComment2, created: t1));
      await store.flush();
      expect(await store.historyFiles(), hasLength(1));
      expect(
          await medium.readString((await store.historyFiles()).single),
          isNot(contains(idComment2)));

      await store.dispose();
    });
  });

  // ── Backend selection (D11 §5) — woneprp6 item (3) ───────────────────────

  group('woneprp6 backend selection (D11 §5)', () {
    const local = WebworkAnnotationScope('/Users/alexis/docs');
    const hosted =
        WebworkAnnotationScope('github:al-the-bear/docs/notes/handbook.webwork');

    test(
        'WONEPRP6-14: a GitHub-hosted folder defaults to the Issues backend; a '
        'local one can only be a sidecar [0727]', () {
      expect(webworkIsGitHubScope(hosted), isTrue);
      expect(webworkIsGitHubScope(local), isFalse);
      expect(webworkAvailableBackends(hosted).first,
          WebworkAnnotationBackend.githubIssues);
      expect(webworkAvailableBackends(local), [WebworkAnnotationBackend.sidecar]);
      expect(webworkResolveAnnotationBackend(hosted),
          WebworkAnnotationBackend.githubIssues);
      expect(webworkResolveAnnotationBackend(local),
          WebworkAnnotationBackend.sidecar);
    });

    test(
        'WONEPRP6-15: a folder pinned to the Issues backend NEVER falls back '
        'to the sidecar — it throws [0727]', () {
      expect(
        () => webworkResolveAnnotationBackend(
          local,
          configured: WebworkAnnotationBackend.githubIssues,
        ),
        throwsA(isA<WebworkAnnotationBackendUnavailable>().having(
          (e) => e.toString(),
          'message',
          contains('not GitHub-hosted'),
        )),
      );
    });

    test(
        'WONEPRP6-16: a GitHub folder may still be pinned to the sidecar — '
        'hosting offers the backend, it does not impose it [0727]', () {
      expect(
        webworkResolveAnnotationBackend(
          hosted,
          configured: WebworkAnnotationBackend.sidecar,
        ),
        WebworkAnnotationBackend.sidecar,
      );
    });

    test('WONEPRP6-17: the wire names are the settings vocabulary [0727]', () {
      expect(WebworkAnnotationBackend.githubIssues.wire, 'github-issues');
      expect(WebworkAnnotationBackend.fromWire('sidecar'),
          WebworkAnnotationBackend.sidecar);
      expect(() => WebworkAnnotationBackend.fromWire('issues'),
          throwsA(isA<FormatException>()));
    });
  });

  // ── Migration between backends (D11 §5) ──────────────────────────────────

  group('woneprp6 backend migration (D11 §5)', () {
    test(
        'WONEPRP6-18: migration copies every annotation and reports what it '
        'moved, leaving the source intact [0727]', () async {
      final from = sidecar(TomMemoryBundleMedium());
      await from.addComment(idIntro, comment());
      await from.addTodo(idTasks, fullTodo());
      await from.addAppointment(idTasks, appointment());
      await from.flush();

      final targetMedium = TomMemoryBundleMedium();
      final to = sidecar(targetMedium);

      final report = await webworkMigrateAnnotations(
        from: from,
        fromBackend: WebworkAnnotationBackend.sidecar,
        to: to,
        toBackend: WebworkAnnotationBackend.githubIssues,
      );

      expect(report.sections, 2);
      expect(report.comments, 1);
      expect(report.todos, 1);
      expect(report.appointments, 1);
      expect(report.total, 3);
      expect(report.skipped, isEmpty);
      expect(report.toString(), contains('from sidecar to github-issues'));

      expect(to.annotationsFor(idTasks).todos.single, fullTodo(),
          reason: 'the payload crosses backends unchanged');
      // Retiring the source is the caller's separate, deliberate step.
      expect(from.annotationsFor(idIntro).comments, hasLength(1));
      expect(await targetMedium.exists(WebworkCollaborationFiles.yaml), isTrue,
          reason: 'migration flushes the target');

      await from.dispose();
      await to.dispose();
    });

    test(
        'WONEPRP6-19: re-running an interrupted migration is safe — present '
        'items are skipped, not duplicated or overwritten [0727]', () async {
      final from = sidecar(TomMemoryBundleMedium());
      await from.addComment(idIntro, comment());
      await from.addTodo(idTasks, fullTodo());
      await from.flush();

      final to = sidecar(TomMemoryBundleMedium());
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

      expect(second.total, 0);
      expect(second.skipped, hasLength(2));
      expect(to.annotationsFor(idIntro).comments, hasLength(1));

      await from.dispose();
      await to.dispose();
    });

    test('WONEPRP6-20: migrating a backend onto itself is refused [0727]',
        () async {
      final store = sidecar(TomMemoryBundleMedium());
      expect(
        () => webworkMigrateAnnotations(
          from: store,
          fromBackend: WebworkAnnotationBackend.sidecar,
          to: store,
          toBackend: WebworkAnnotationBackend.sidecar,
        ),
        throwsArgumentError,
      );
      await store.dispose();
    });
  });

  // ── The offline journal (D11 §7.3) ───────────────────────────────────────

  group('woneprp6 offline journal (D11 §7.3)', () {
    test(
        'WONEPRP6-21: entries replay in the order they were made, across '
        'sections [0727]', () async {
      final journal = WebworkMemoryAnnotationJournal(clock: () => t0);
      await journal.append(
        sectionId: idIntro,
        kind: WebworkAnnotationKind.comment,
        change: WebworkAnnotationChangeKind.added,
        id: idComment,
        payload: comment().toMap(),
      );
      await journal.append(
        sectionId: idTasks,
        kind: WebworkAnnotationKind.todo,
        change: WebworkAnnotationChangeKind.added,
        id: idTodo,
        payload: fullTodo().toMap(),
      );
      await journal.append(
        sectionId: idIntro,
        kind: WebworkAnnotationKind.comment,
        change: WebworkAnnotationChangeKind.removed,
        id: idComment,
      );

      final pending = await journal.pending();
      expect(pending, hasLength(3));
      expect(pending.map((e) => e.key).toSet(), hasLength(3),
          reason: 'three minted keys, none reused');
      expect(pending.map((e) => e.key).toList(),
          pending.map((e) => e.key).toList()..sort(),
          reason: 'oldest first');
      expect(pending.last.payload, isNull);

      await journal.complete(pending[1].key);
      expect(((await journal.pending())).map((e) => e.id), [idComment, idComment]);
    });

    test(
        'WONEPRP6-22: a removal carries no payload and everything else must '
        '— the queue cannot describe a half-instruction [0727]', () {
      expect(
        () => WebworkAnnotationJournalEntry(
          key: "0000000000000001-00000000-00000000",
          sectionId: idIntro,
          kind: WebworkAnnotationKind.comment,
          change: WebworkAnnotationChangeKind.added,
          id: idComment,
          queuedAt: t0,
        ),
        throwsArgumentError,
      );
      expect(
        () => WebworkAnnotationJournalEntry(
          key: "0000000000000001-00000000-00000000",
          sectionId: idIntro,
          kind: WebworkAnnotationKind.comment,
          change: WebworkAnnotationChangeKind.removed,
          id: idComment,
          queuedAt: t0,
          payload: comment().toMap(),
        ),
        throwsArgumentError,
      );
    });

    test(
        'WONEPRP6-23: the medium-backed journal survives a restart and the '
        'payload comes back as plain Dart, not a YAML view [0727]', () async {
      final medium = TomMemoryBundleMedium();
      final first = WebworkMediumAnnotationJournal(
        medium: medium,
        clock: () => t0,
      );
      await first.append(
        sectionId: idTasks,
        kind: WebworkAnnotationKind.todo,
        change: WebworkAnnotationChangeKind.added,
        id: idTodo,
        payload: fullTodo().toMap(),
      );

      // A fresh journal over the same folder — a restarted process.
      final second =
          WebworkMediumAnnotationJournal(medium: medium, clock: () => t1);
      final pending = await second.pending();
      expect(pending, hasLength(1));
      final replayed = WebworkAnnotatedTodo.fromMap(pending.single.payload!);
      expect(replayed, fullTodo(),
          reason: 'a queued mutation needs nothing from the process that '
              'queued it');

      // A second writer's entry lands beside the first's, after it.
      await second.append(
        sectionId: idIntro,
        kind: WebworkAnnotationKind.comment,
        change: WebworkAnnotationChangeKind.removed,
        id: idComment,
      );
      expect(((await first.pending())).map((e) => e.id), [idTodo, idComment]);
    });

    test('WONEPRP6-24: a drained journal leaves no file behind [0727]',
        () async {
      final medium = TomMemoryBundleMedium();
      final journal =
          WebworkMediumAnnotationJournal(medium: medium, clock: () => t0);
      final entry = await journal.append(
        sectionId: idIntro,
        kind: WebworkAnnotationKind.comment,
        change: WebworkAnnotationChangeKind.removed,
        id: idComment,
      );
      const dir = '${WebworkMediumAnnotationJournal.defaultPath}/';
      expect((await medium.listFiles()).where((f) => f.startsWith(dir)),
          hasLength(1));
      await journal.complete(entry.key);
      expect((await medium.listFiles()).where((f) => f.startsWith(dir)),
          isEmpty);
    });
  });
}
