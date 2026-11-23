/// woneprpc68 — the two things that made annotation undo less than undo.
///
/// woneprpc61 built the reversal (`WebworkAnnotationEdit`) and put it on the
/// document's one history. Two properties the D11 §7.3 offline path owes it
/// were missing, and both are invisible until the network is down:
///
///  * **the store and the journal must agree.** A replay applies its entries
///    into memory, which is right when the queue outlived the process that
///    wrote it and wrong when this run wrote it — because the mutation was
///    applied to memory when the user made it, and memory may since have moved
///    past it. Undo is exactly that case: a delete that failed offline sits in
///    the queue, the user presses Ctrl-Z, and the next flush re-applies the
///    queued delete on top of the restoration. The store then shows the
///    comment gone while the queue's net effect is that it exists, and which
///    of the two wins depends on where a later replay is run from.
///
///  * **a reversal reached through `WebworkTodoIndex` must be a reversal.**
///    The index wrote straight at `store.updateTodo` and hand-rolled a
///    one-directional `undo()` — it restored, and produced nothing to restore
///    *from*, so a write made through the D8 §3.3 write-through could be
///    undone and never redone. It is now the same `WebworkAnnotationEdit` the
///    §8.1 panel produces, which is also what takes `todo_index.dart` off seam
///    S8-A's exempt list.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'woneprp6_github_issue_store_test.dart' as gh;

final t0 = DateTime.utc(2026, 9, 21, 10);

const idSection = 'c6800000-0000-4000-8000-000000000001';
const idTheirComment = 'c6800000-0000-4000-8000-0000000000bb';

/// What the journal's entries add up to for [commentId] — present or absent.
///
/// The question a cold replay would answer, asked without running one: entries
/// are ordered, so the last one naming the id decides. This is the *other*
/// half of "the store and the journal agree", and it has to be computed rather
/// than read off a count, because [removed, added] and [] are both consistent
/// with the comment existing while only one of them is empty.
Future<bool> journalSaysPresent(
  WebworkAnnotationJournal journal,
  String commentId,
) async {
  var present = false;
  var named = false;
  for (final entry in await journal.pending()) {
    if (entry.id != commentId) continue;
    named = true;
    present = entry.change != WebworkAnnotationChangeKind.removed;
  }
  // Nothing queued about it means the queue has no opinion, and the remote is
  // the authority — which the caller checks separately.
  return named ? present : true;
}

WebworkAnnotatedTodo anchoredTodo({String title = 'Review the draft'}) =>
    WebworkAnnotatedTodo(
      todo: TomItem(
        id: 'c6800000-0000-4000-8000-0000000000aa',
        headline: title,
      ),
      envelope: WebworkAnnotationEnvelope(created: t0, author: 'alexis'),
    );

final class _Store extends WebworkAnnotationStoreBase {
  @override
  final WebworkAnnotationScope scope = const WebworkAnnotationScope('/docs');

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

final DateTime _today = DateTime.utc(2026, 10, 13);

void main() {
  group('woneprpc68 an undo agrees with the offline queue', () {
    test('C68-01: undoing an offline delete leaves store and journal saying '
        'the same thing [0921]', () async {
      final server = gh.serverWithRepos();
      final http = gh.SwitchableClient(server.client);
      final journal = WebworkMemoryAnnotationJournal();
      final store = gh.storeOn(server, httpClient: http, journal: journal);
      addTearDown(store.dispose);

      await store.load();
      await store.addComment(gh.idTasks, gh.comment());
      await store.flush();

      http.offline = true;
      final edit = await WebworkCommentEdit.remove(
        store,
        gh.idTasks,
        gh.comment().id,
      );
      await store.flush();
      expect(store.annotationsFor(gh.idTasks).comments, isEmpty);
      expect(
        await journalSaysPresent(journal, gh.comment().id),
        isFalse,
        reason: 'the premise: the delete is durable and not yet delivered',
      );

      await edit!.undo();
      await store.flush();

      expect(
        store.annotationsFor(gh.idTasks).comments,
        hasLength(1),
        reason: 'the user undid the delete, so the comment is back',
      );
      expect(
        await journalSaysPresent(journal, gh.comment().id),
        isTrue,
        reason:
            'and the queue must say so too — otherwise a replay from a '
            'later process deletes a comment the user restored',
      );
    });

    test('C68-02: undoing after the network returns does not let the queued '
        'delete win [0921]', () async {
      final server = gh.serverWithRepos();
      final http = gh.SwitchableClient(server.client);
      final journal = WebworkMemoryAnnotationJournal();
      final store = gh.storeOn(server, httpClient: http, journal: journal);
      addTearDown(store.dispose);

      await store.load();
      await store.addComment(gh.idTasks, gh.comment());
      await store.flush();

      http.offline = true;
      final edit = await WebworkCommentEdit.remove(
        store,
        gh.idTasks,
        gh.comment().id,
      );
      await store.flush();

      // Back online *before* the undo — so the flush that follows drains the
      // queue, and the queued delete is applied against a store that has just
      // put the comment back.
      http.offline = false;
      await edit!.undo();
      await store.flush();

      expect(await journal.pending(), isEmpty, reason: 'the queue delivered');
      expect(store.annotationsFor(gh.idTasks).comments, hasLength(1));
      expect(
        gh.onlyIssue(server).comments,
        hasLength(1),
        reason:
            'and the remote agrees — the delete was retracted before it '
            'was ever delivered, so nothing should have deleted it',
      );
    });

    test(
      'C68-03: a queue that outlived its process is still applied [0921]',
      () async {
        // The anti-vacuity half. Skipping the re-apply must be scoped to entries
        // *this* instance queued; a blanket skip would turn the journal into a
        // record of work that is never replayed, which is the same data loss
        // §7.3 exists to prevent and would pass C68-01 and C68-02 both.
        final server = gh.serverWithRepos();
        final journal = WebworkMemoryAnnotationJournal();

        final firstHttp = gh.SwitchableClient(server.client);
        final first = gh.storeOn(
          server,
          httpClient: firstHttp,
          journal: journal,
        );
        await first.load();
        firstHttp.offline = true;
        await first.addComment(gh.idTasks, gh.comment());
        await first.flush();
        expect(await journal.pending(), hasLength(1));
        await first.dispose();

        // A new process over the same durable queue: memory knows nothing.
        final second = gh.storeOn(server, journal: journal);
        addTearDown(second.dispose);
        await second.load();
        expect(
          second.annotationsFor(gh.idTasks).comments,
          isEmpty,
          reason: 'the premise: the remote never received it',
        );

        await second.replayJournal();

        expect(await journal.pending(), isEmpty);
        expect(
          second.annotationsFor(gh.idTasks).comments,
          hasLength(1),
          reason:
              'the queue is the only record of the work, so it must be '
              'applied',
        );
        expect(gh.onlyIssue(server).comments, hasLength(1));
      },
    );

    test(
      'C68-13: another writer\'s entry, queued after our drain, is still '
      'applied [0921]',
      () async {
        // The other half of scoping the skip. Until woneprpd85 the journal
        // numbered an entry `max(existing) + 1`, so a drained queue started
        // again at 1 and a store that remembered every number it had ever
        // queued would skip *someone else's* entry 1. Keys are minted now and
        // never come round again, so the collision cannot happen — what this
        // case still holds is the property the collision would have broken: a
        // store must apply an entry it did not queue itself, because the
        // replay is the only thing that can.
        final server = gh.serverWithRepos();
        final medium = TomMemoryBundleMedium();
        final journal = WebworkMediumAnnotationJournal(medium: medium);

        final mineHttp = gh.SwitchableClient(server.client);
        final mine = gh.storeOn(server, httpClient: mineHttp, journal: journal);
        addTearDown(mine.dispose);
        await mine.load();

        mineHttp.offline = true;
        await mine.addComment(gh.idTasks, gh.comment());
        await mine.flush();
        final ours = ((await journal.pending())).single.key;

        mineHttp.offline = false;
        await mine.retryUndelivered();
        expect(await journal.pending(), isEmpty, reason: 'the queue drained');

        // Another writer over the same folder queues while we are idle, and the
        // empty file hands it the number we have just finished with.
        final theirsHttp = gh.SwitchableClient(server.client);
        final theirs = gh.storeOn(
          server,
          httpClient: theirsHttp,
          journal: journal,
        );
        await theirs.load();
        theirsHttp.offline = true;
        await theirs.addComment(gh.idTasks, gh.comment(id: idTheirComment));
        await theirs.flush();
        expect(
          ((await journal.pending())).single.key,
          isNot(ours),
          reason: 'a key is never reused, even after a drain',
        );
        await theirs.dispose();

        await mine.replayJournal();

        expect(
          mine
              .annotationsFor(gh.idTasks)
              .comments
              .map((c) => c.id)
              .contains(idTheirComment),
          isTrue,
          reason:
              'this store never applied that entry itself, so the replay '
              'is the only thing that can — a stale sequence must not veto it',
        );
      },
    );
  });

  group('woneprpc68 the write-through produces a real reversal', () {
    late _Store store;
    late WebworkTodoIndex index;

    WebworkTodoIndex build() => WebworkTodoIndex.build(
      sections: const [],
      annotations: store,
      author: 'alexis',
      clock: () => t0.add(const Duration(hours: 1)),
    );

    setUp(() async {
      store = _Store();
      await store.addTodo(idSection, anchoredTodo());
      index = build();
    });

    test('C68-04: the reversal is a WebworkAnnotationEdit the shell can '
        'record [0921]', () async {
      final edit = await index.setStatus(
        anchoredTodo().id,
        TomTodoStatus.completed,
        on: _today,
      );
      final collaboration = edit as WebworkCollaborationTodoEdit;

      expect(
        collaboration.contentEdit,
        isNull,
        reason:
            'it touched no section body — which is exactly why it needs '
            'a reversal of its own',
      );
      expect(
        collaboration.annotationEdit,
        isA<WebworkTodoAnnotationEdit>(),
        reason:
            'the same type the §8.1 panel produces, so one history holds '
            'both and a board edit and a panel edit reverse alike',
      );
      expect(collaboration.annotationEdit.sectionId, idSection);
      expect(collaboration.annotationEdit.annotationId, anchoredTodo().id);
    });

    test('C68-05: the write is undoable AND redoable [0921]', () async {
      final edit = await index.setStatus(
        anchoredTodo().id,
        TomTodoStatus.completed,
        on: _today,
      );
      expect(
        store.annotationsFor(idSection).todos.single.todo.status,
        TomTodoStatus.completed,
      );

      await edit!.undo();
      expect(
        store.annotationsFor(idSection).todos.single.todo.status,
        TomTodoStatus.notStarted,
        reason: 'undo restores the previous status',
      );

      await edit.undo();
      expect(
        store.annotationsFor(idSection).todos.single.todo.status,
        TomTodoStatus.completed,
        reason:
            'and the same call again is the redo — the reversal it '
            'produced is kept, which the hand-rolled one never was',
      );
    });

    test(
      'C68-06: undo restores payload and envelope together [0921]',
      () async {
        final before = store.annotationsFor(idSection).todos.single;
        final edit = await index.setStatus(
          anchoredTodo().id,
          TomTodoStatus.completed,
        on: _today,
        );
        expect(
          store.annotationsFor(idSection).todos.single.envelope.editedAt,
          isNot(before.envelope.editedAt),
          reason: 'the premise: a write moves the stamp §7.2 merges on',
        );

        await edit!.undo();
        final after = store.annotationsFor(idSection).todos.single;
        expect(after.todo, before.todo);
        expect(
          after.envelope.editedAt,
          before.envelope.editedAt,
          reason:
              'restoring the payload while leaving a newer stamp behind '
              'would let the undone edit win a later merge against the value '
              'it was undone back to',
        );
      },
    );

    test(
      'C68-07: a write that changes nothing is still not a write [0921]',
      () async {
        final before = store.annotationsFor(idSection).todos.single;
        final edit = await index.setStatus(
          anchoredTodo().id,
          TomTodoStatus.notStarted,
        on: _today,
        );
        expect(edit, isNull);
        expect(
          store.annotationsFor(idSection).todos.single.envelope.editedAt,
          before.envelope.editedAt,
          reason:
              'the guard has to survive the move onto the shared path: '
              'stamping here would move this device ahead of a remote edit it '
              'never saw',
        );
      },
    );
  });
}
