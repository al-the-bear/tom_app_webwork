/// woneprpd90 — the reconcile's thread read is conditional: an unchanged
/// thread costs a request and no quota, a changed one is still picked up,
/// and our own writes never leave a stale tag.
///
/// woneprpc72 showed the read cannot be skipped (it is the only path by
/// which a store sees a colleague's comment after its first load) and that
/// the issue's `updated_at` cannot witness the thread (editing a comment
/// does not bump it). `If-None-Match` on the comments list is the proof that
/// holds — a `304` witnesses the thread itself, and GitHub does not charge
/// it. The request count is unchanged; its quota cost and its body are what
/// go.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/fake_github_server.dart';

import 'woneprp6_github_issue_store_test.dart' as h;
import 'support/annotation_ids.dart';

WebworkComment note(String id, String body) => WebworkComment(
  id: cid(id),
  created: DateTime.utc(2026, 9, 30),
  author: 'ada',
  body: body,
);

/// A store with one section whose issue and thread exist on the fake.
Future<({FakeGitHubServer server, dynamic store})> seeded() async {
  final server = h.serverWithRepos();
  final store = h.storeOn(server);
  await store.load();
  await store.addTodo(h.idTasks, h.fullTodo(title: 'Task'));
  await store.addComment(h.idTasks, note('c1', 'first'));
  await store.flush();
  return (server: server, store: store);
}

void main() {
  test('D90-01: an edit-flush whose thread is unchanged spends the read and '
      'no quota [0930]', () async {
    final s = await seeded();
    addTearDown(s.store.dispose);
    final store = s.store;
    // The flush above wrote the thread, so its tag was dropped; one more
    // reconcile reads the thread in full and tags it.
    await store.updateTodo(h.idTasks, h.fullTodo(title: 'Task, again'));
    await store.flush();
    final before = store.client.requestCounts;

    await store.updateTodo(h.idTasks, h.fullTodo(title: 'Task, once more'));
    await store.flush();

    final after = store.client.requestCounts;
    expect(after.notModified - before.notModified, 1,
        reason: 'the thread read answered 304');
    expect(s.server.notModifiedCount, 1);
    expect(store.annotationsFor(h.idTasks).comments.single.body, 'first',
        reason: 'the cached thread is the thread');
  });

  test('D90-02: a comment a colleague added is still picked up, and the tag '
      'moves on [0930]', () async {
    final s = await seeded();
    addTearDown(s.store.dispose);
    final store = s.store;
    await store.updateTodo(h.idTasks, h.fullTodo(title: 'tagged'));
    await store.flush();
    final colleague = h.storeOn(s.server);
    await colleague.load();
    await colleague.addComment(h.idTasks, note('c2', 'from a colleague'));
    await colleague.flush();
    await colleague.dispose();
    final before = store.client.requestCounts;

    await store.updateTodo(h.idTasks, h.fullTodo(title: 'and again'));
    await store.flush();

    expect(store.client.requestCounts.notModified, before.notModified,
        reason: 'the thread changed, so it was read in full');
    expect(store.annotationsFor(h.idTasks).comments.map((c) => c.body),
        containsAll(['first', 'from a colleague']));

    // …and the next unchanged read is a 304 against the *new* tag.
    await store.updateTodo(h.idTasks, h.fullTodo(title: 'once more'));
    await store.flush();
    expect(store.client.requestCounts.notModified, before.notModified + 1);
  });

  test('D90-03: our own comment write drops the tag, so the next read is '
      'unconditional and never a stale 304 [0930]', () async {
    final s = await seeded();
    addTearDown(s.store.dispose);
    final store = s.store;
    await store.updateTodo(h.idTasks, h.fullTodo(title: 'tagged'));
    await store.flush();
    final before = store.client.requestCounts;

    await store.addComment(h.idTasks, note('c3', 'mine'));
    // This flush reads the thread *before* writing c3 — unchanged, so a
    // 304, honestly — then creates c3 and drops the tag.
    await store.flush();
    expect(store.client.requestCounts.notModified, before.notModified + 1);
    await store.updateTodo(h.idTasks, h.fullTodo(title: 'then an edit'));
    await store.flush(); // must read in full: the tag was ours to drop

    expect(store.client.requestCounts.notModified, before.notModified + 1,
        reason: 'no 304 about a thread we changed');
    expect(h.onlyIssue(s.server).comments, hasLength(2));
    expect(store.annotationsFor(h.idTasks).comments, hasLength(2));
  });

  test('D90-04: a colleague\'s *edit* is seen, which updated_at could never '
      'witness (C72-03, conditionally) [0930]', () async {
    final s = await seeded();
    addTearDown(s.store.dispose);
    final store = s.store;
    await store.updateTodo(h.idTasks, h.fullTodo(title: 'tagged'));
    await store.flush();
    final colleague = h.storeOn(s.server);
    await colleague.load();
    await colleague.loadSection(h.idTasks);
    final theirs = colleague.annotationsFor(h.idTasks).comments.single;
    await colleague.updateComment(h.idTasks, theirs.copyWith(body: 'corrected'));
    await colleague.flush();
    await colleague.dispose();

    await store.updateTodo(h.idTasks, h.fullTodo(title: 'after the edit'));
    await store.flush();

    expect(store.annotationsFor(h.idTasks).comments.single.body, 'corrected');
  });
}
