/// woneprpd88 — concurrent flushes are serialised: each dirty section is
/// written exactly once, a section dirtied mid-flush is written by the next
/// one, and a failed flush leaves its sections for the waiter.
///
/// Measured under woneprpc71 with the same probe that found the `load()`
/// defect: two `flush()` calls in flight snapshotted the same dirty set and
/// each called `persist` on it. The read fix (share the walk) does not
/// transfer — a second flush may be asking for work the first never saw —
/// so a waiter waits and then flushes what is dirty *then*.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'woneprp6_github_issue_store_test.dart' as h;

const idA = 'd8800000-0000-4000-8000-00000000000a';
const idB = 'd8800000-0000-4000-8000-00000000000b';

final class _CountingStore extends WebworkAnnotationStoreBase {
  @override
  final WebworkAnnotationScope scope = const WebworkAnnotationScope('/docs');

  final List<Set<String>> persists = [];

  /// Held open while set: the persist in flight waits on it.
  Completer<void>? gate;

  Object? failNext;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {
    persists.add(Set.of(sections));
    if (gate != null) await gate!.future;
    final failure = failNext;
    if (failure != null) {
      failNext = null;
      throw failure;
    }
  }

  @override
  Future<void> retireSource() async {}
}

WebworkComment comment(String id) => WebworkComment(
  id: id,
  created: DateTime.utc(2026, 9, 30),
  author: 'ada',
  body: 'note $id',
);

void main() {
  test('D88-01: two concurrent flushes persist each dirty section exactly '
      'once [0930]', () async {
    final store = _CountingStore();
    await store.addComment(idA, comment('c1'));
    store.gate = Completer<void>();

    final first = store.flush();
    final second = store.flush();
    // The premise: one persist has started (after the journal read that
    // precedes it), it holds the section, and the second is waiting.
    await Future<void>.delayed(Duration.zero);
    expect(store.persists, [{idA}]);
    store.gate!.complete();
    await Future.wait([first, second]);

    expect(store.persists, [{idA}], reason: 'the waiter found nothing dirty');
    expect(store.dirtySections, isEmpty);
  });

  test('D88-02: a section dirtied during a flush is written by the next one '
      'and not lost [0930]', () async {
    final store = _CountingStore();
    await store.addComment(idA, comment('c1'));
    store.gate = Completer<void>();

    final first = store.flush();
    await store.addComment(idB, comment('c2')); // arrives mid-flight
    final second = store.flush();
    store.gate!.complete();
    store.gate = null;
    await Future.wait([first, second]);

    expect(store.persists, [{idA}, {idB}],
        reason: 'b was not in the first snapshot and is not dropped');
    expect(store.dirtySections, isEmpty);
  });

  test('D88-03: a failing flush leaves its sections dirty, and the waiter '
      'writes them [0930]', () async {
    final store = _CountingStore();
    await store.addComment(idA, comment('c1'));
    store.gate = Completer<void>();
    store.failNext = StateError('backend refused');

    final first = store.flush();
    final second = store.flush();
    store.gate!.complete();
    store.gate = null;

    await expectLater(first, throwsStateError,
        reason: 'the first caller gets its own verdict');
    await second;

    expect(store.persists, [{idA}, {idA}],
        reason: 'the waiter inherited the section the failure left dirty');
    expect(store.dirtySections, isEmpty);
  });

  test('D88-04: over the fake, two concurrent flushes create one issue and '
      'one comment, and a mid-flight write is delivered [0930]', () async {
    final server = h.serverWithRepos();
    final store = h.storeOn(server);
    addTearDown(store.dispose);
    await store.load();
    await store.addComment(h.idTasks, comment('c1'));

    final first = store.flush();
    final second = store.flush();
    await store.addComment(h.idTasks, comment('c2'));
    final third = store.flush();
    await Future.wait([first, second, third]);

    final issue = h.onlyIssue(server);
    expect(issue.comments.map((c) => c.body).where((b) => b.contains('c1')),
        hasLength(1), reason: 'no duplicated comment');
    expect(issue.comments.map((c) => c.body).where((b) => b.contains('c2')),
        hasLength(1), reason: 'the mid-flight write was delivered');
    expect(store.dirtySections, isEmpty);
  });
}
