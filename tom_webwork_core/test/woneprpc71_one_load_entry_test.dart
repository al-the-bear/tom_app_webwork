/// woneprpc71 — one way to load a whole scope, and it holds under concurrency.
///
/// `load()` is the memoised public entry; `loadAll()` is the transport hook.
/// Both were public and both read as "load everything", so a store primed
/// through the second was fully populated and not marked loaded — and walked
/// the whole scope again on the very next mutation. The first run of the
/// woneprpb20 scale suite did exactly that and reported a cold store and a
/// warm store costing the same. The measurement was telling the truth about a
/// setup that was wrong, and a performance claim a caller cannot reproduce is
/// worse than no claim.
///
/// Two things were needed, and the second was found by measuring rather than
/// by reading the item:
///
///  * the hook is `@protected` — on the base **and on every override**, since
///    the analyzer resolves the annotation on the member actually called, so
///    annotating only the abstract declaration leaves every concrete store
///    wide open. The same rule now covers `persist` and `retireSource`, which
///    are the same shape: a transport hook behind an entry that owns
///    bookkeeping.
///  * `load()` shares the walk that is **in flight**. The flag is set after
///    the walk, so two callers arriving during one both saw false and both
///    walked. Measured at three concurrent `load()`s costing three whole
///    scopes — and reachable without anyone writing concurrent code, because
///    every mutator goes through `loadSection`, which implies `load`.
///
/// Every case here asserts a **request count**, never the flag. The flag is
/// the mechanism; what a caller was promised is that the walk happens once.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_webwork_testkit/fake_github_server.dart';
import 'woneprp6_github_issue_store_test.dart' as h;

/// The base with a counted transport, so the contract can be asserted for
/// every backend at once rather than for whichever one a case happens to use.
final class _CountingStore extends WebworkAnnotationStoreBase {
  @override
  final WebworkAnnotationScope scope = const WebworkAnnotationScope('/docs');

  int walks = 0;

  /// Completed by the test, so a walk can be held open while other callers
  /// arrive — which is the whole of the concurrency this is about.
  Completer<void>? gate;

  /// Thrown by the next walk, once.
  Object? failNext;

  @override
  Future<void> loadAll() async {
    walks++;
    if (gate != null) await gate!.future;
    final failure = failNext;
    if (failure != null) {
      failNext = null;
      throw failure;
    }
  }

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

/// Family-label walks only.
///
/// Matched on the **exact** list path, because `GET /repos/o/r/issues/1/comments`
/// is a §6 thread fetch and shares the prefix — counting that as a walk is how
/// a case about re-walking ends up measuring something a load never did.
int walksIn(FakeGitHubServer server, int from) => server.requestLog
    .skip(from)
    .where((r) => r.startsWith('GET /repos/') && r.endsWith('/issues'))
    .length;

void main() {
  group('woneprpc71 the walk happens once', () {
    test('C71-01: calling load() twice walks once [0921]', () async {
      final store = _CountingStore();
      await store.load();
      await store.load();
      expect(store.walks, 1);
    });

    test('C71-02: callers arriving during a walk share it [0921]', () async {
      // The defect. `_loaded` is set after the walk returns, so without a
      // shared in-flight future every caller that arrives while it is running
      // starts its own.
      final store = _CountingStore()..gate = Completer<void>();
      final calls = [store.load(), store.load(), store.load()];
      await Future<void>.delayed(Duration.zero);
      expect(store.walks, 1, reason: 'one walk, three callers');
      store.gate!.complete();
      await Future.wait(calls);

      await store.load();
      expect(store.walks, 1, reason: 'and it is memoised afterwards');
    });

    test(
      'C71-03: a walk that failed is retried, not remembered [0921]',
      () async {
        // The other half of sharing an in-flight future: caching a *failed* one
        // would make a transient outage permanent for the life of the store.
        final store = _CountingStore()..failNext = StateError('transport down');
        await expectLater(store.load(), throwsA(isA<StateError>()));
        expect(store.walks, 1);

        await store.load();
        expect(store.walks, 2, reason: 'the second attempt actually ran');

        await store.load();
        expect(store.walks, 2, reason: 'and having succeeded, it is memoised');
      },
    );

    test('C71-04: concurrent callers all see the failure [0921]', () async {
      // They share the walk, so they share its outcome — none may be left
      // believing the store is loaded.
      final store = _CountingStore()
        ..gate = Completer<void>()
        ..failNext = StateError('transport down');
      final calls = [store.load(), store.load()];
      final caught = <Object>[];
      for (final call in calls) {
        unawaited(call.catchError((Object e) => caught.add(e)));
      }
      store.gate!.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(store.walks, 1);
      expect(caught, hasLength(2));
    });
  });

  group('woneprpc71 the guarantee a caller was given', () {
    test(
      'C71-05: a loaded store pays no walk on its next mutation [0921]',
      () async {
        // The observable form of the whole item, and the one the woneprpb20
        // measurement got wrong: after `load()`, a write must not re-walk.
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

        expect(
          walksIn(server, mark),
          0,
          reason: 'the scope was loaded; a mutation resolves from the index',
        );
      },
    );

    test('C71-06: and neither does a second load [0921]', () async {
      final server = h.serverWithRepos();
      final seed = h.storeOn(server);
      await seed.addTodo(h.idTasks, h.fullTodo());
      await seed.flush();
      await seed.dispose();

      final store = h.storeOn(server);
      addTearDown(store.dispose);
      await store.load();

      final mark = server.requestLog.length;
      await store.load();
      await store.loadSection(h.idTasks);

      expect(
        walksIn(server, mark),
        0,
        reason: 'loadSection implies load, and load is already done',
      );
      expect(
        server.requestLog.skip(mark).where((r) => r.contains('/comments')),
        hasLength(1),
        reason:
            "what it does spend is the section's own thread, once — which "
            'is §6 fetching on demand, not a scope being re-walked',
      );
    });

    test('C71-07: three concurrent loads cost one scope, over the wire '
        '[0921]', () async {
      // The same property as C71-02, asserted where it is paid: since
      // woneprpc70 a walk is two paginated walks, one of them against the
      // 30/minute search budget, so a store that walked per caller spent that
      // budget per caller too.
      final server = h.serverWithRepos();
      final seed = h.storeOn(server);
      await seed.addTodo(h.idTasks, h.fullTodo());
      await seed.flush();
      await seed.dispose();

      final store = h.storeOn(server);
      addTearDown(store.dispose);
      final mark = server.requestLog.length;
      await Future.wait([store.load(), store.load(), store.load()]);

      final issued = server.requestLog.skip(mark).toList();
      expect(
        issued.where((r) => r.startsWith('GET /search/issues')),
        hasLength(1),
        reason: 'one marker enumeration, not three',
      );
      expect(walksIn(server, mark), 1, reason: 'one family walk, not three');
    });
  });
}
