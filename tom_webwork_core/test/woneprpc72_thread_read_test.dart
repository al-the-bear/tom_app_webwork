/// woneprpc72 — why an edit-flush's second thread read stays.
///
/// woneprpb20 measured an edit-flush at 4 requests per section — the issue,
/// the comment thread read twice, and the write — and the item that asked for
/// this work reasoned that the second read "buys nothing: nothing between them
/// can have changed the thread that the reconcile is not about to overwrite
/// anyway".
///
/// **It buys convergence, and it is the only thing that does.** `loadSection`
/// fetches a section's thread once and records it in `_threadsLoaded`, which
/// never expires, so every later call returns early. `_reconcile`'s read is
/// therefore the *only* path by which a store ever sees a colleague's comment
/// after the first load. Drop it and a long-lived store is blind to remote
/// comment changes for its whole life — and for an Issues-backed folder there
/// is no second route, because D28 §9 puts no sync unit on one (Issues being
/// neither a CAS object nor a thing with a head).
///
/// The obvious way to keep convergence while dropping the read is to prove the
/// thread unchanged from the issue's `updated_at`, which `_reconcile` already
/// has from the request before it. That proof does not hold, and the
/// measurement is in `woneprpc72_updated_at_live_test.dart`: GitHub bumps an
/// issue's `updated_at` when a comment is **created** and when one is
/// **deleted**, and *not* when one is **edited**. A store trusting it would
/// never see a corrected comment.
///
/// These cases exist so the saving cannot be reintroduced by reasoning. Each
/// one fails if the second read is removed.
library;

import 'package:test/test.dart';

import 'woneprp6_github_issue_store_test.dart' as h;

void main() {
  group('woneprpc72 the shape the item measured', () {
    test(
      'C72-01: an edit-flush is four requests, and these four [0921]',
      () async {
        final server = h.serverWithRepos();
        final seed = h.storeOn(server);
        await seed.addTodo(h.idTasks, h.fullTodo());
        await seed.flush();
        await seed.dispose();

        final store = h.storeOn(server);
        addTearDown(store.dispose);
        await store.load();

        final mark = server.requestLog.length;
        await store.addComment(h.idTasks, h.comment());
        await store.flush();

        expect(
          server.requestLog.skip(mark).toList(),
          [
            'GET /repos/al-the-bear/docs/issues/1/comments', // loadSection
            'GET /repos/al-the-bear/docs/issues/1', // reconcile: the issue
            'GET /repos/al-the-bear/docs/issues/1/comments', // reconcile: thread
            'POST /repos/al-the-bear/docs/issues/1/comments', // the write
          ],
          reason:
              'the woneprpb20 measurement, pinned — so a change to it is a '
              'change somebody made on purpose',
        );
      },
    );
  });

  group('woneprpc72 what the second read buys', () {
    test('C72-02: a comment added remotely after the load reaches the store '
        '[0921]', () async {
      // The convergence property. The store loaded the thread, a colleague
      // commented, and the flush must come back holding both.
      final server = h.serverWithRepos();
      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.addComment(h.idTasks, h.comment());
      await store.flush();

      final colleague = h.storeOn(server);
      await colleague.addComment(
        h.idTasks,
        h.comment(
          id: 'c0000000-0000-4000-8000-0000000000ff',
          body: 'from a colleague',
        ),
      );
      await colleague.flush();
      await colleague.dispose();

      await store.addComment(
        h.idTasks,
        h.comment(id: 'c0000000-0000-4000-8000-0000000000ee', body: 'and mine'),
      );
      await store.flush();

      expect(
        store.annotationsFor(h.idTasks).comments.map((c) => c.body),
        containsAll(<String>['from a colleague', 'and mine']),
        reason:
            'the reconcile read is the only refresh — `loadSection` '
            'returns early for ever once `_threadsLoaded` holds the section',
      );
    });

    test(
      'C72-03: and so does a comment the colleague *edited* [0921]',
      () async {
        // The case that decides against an `updated_at` freshness proof: GitHub
        // does not bump the issue when a comment body changes (measured live in
        // the companion suite), so a store that skipped the read on an unchanged
        // stamp would keep showing the old text indefinitely.
        final server = h.serverWithRepos();
        final store = h.storeOn(server);
        addTearDown(store.dispose);
        await store.addComment(h.idTasks, h.comment(body: 'first draft'));
        await store.flush();

        final colleague = h.storeOn(server);
        await colleague.loadSection(h.idTasks);
        final theirs = colleague.annotationsFor(h.idTasks).comments.single;
        await colleague.updateComment(
          h.idTasks,
          theirs.copyWith(body: 'corrected'),
        );
        await colleague.flush();
        await colleague.dispose();

        await store.addComment(
          h.idTasks,
          h.comment(
            id: 'c0000000-0000-4000-8000-0000000000dd',
            body: 'unrelated',
          ),
        );
        await store.flush();

        expect(
          store.annotationsFor(h.idTasks).comments.map((c) => c.body),
          contains('corrected'),
          reason:
              'an edit is invisible to the issue stamp, so only re-reading '
              'the thread can find it',
        );
      },
    );
  });

  group('woneprpc72 the thread is lazy, by design', () {
    test('C72-04: a whole-scope load brings the body, never the threads '
        '[0921]', () async {
      // D11 §6: the Issues backend learns the folder from one label query and
      // fetches each native thread on demand — which is why a section whose
      // only annotations are comments is *known* and absent from
      // `allSections` at the same time. Pinned because it is the premise of
      // both the cost table and `woneprpd89`.
      final server = h.serverWithRepos();
      final seed = h.storeOn(server);
      await seed.addTodo(h.idTasks, h.fullTodo());
      await seed.addComment(h.idTasks, h.comment());
      await seed.flush();
      await seed.dispose();

      final reader = h.storeOn(server);
      addTearDown(reader.dispose);
      await reader.load();

      expect(
        reader.annotationsFor(h.idTasks).todos,
        hasLength(1),
        reason: 'the body came with the label walk',
      );
      expect(
        reader.annotationsFor(h.idTasks).comments,
        isEmpty,
        reason: 'the thread did not — it is fetched on demand',
      );

      await reader.loadSection(h.idTasks);
      expect(reader.annotationsFor(h.idTasks).comments, hasLength(1));
    });
  });
}
