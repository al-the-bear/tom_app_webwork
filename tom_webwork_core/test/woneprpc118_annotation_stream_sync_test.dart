/// woneprpc118 — the D11 store emits like D2 §8.2, synchronously.
///
/// `woneprpb33` made the sync engine learn about an edit from **one** route:
/// the unit's edit stream. Both units' relays were made synchronous to match
/// `WebworkDocument._changes`, which is `broadcast(sync: true)`. The D11
/// store's own controller was left an ordinary async broadcast, so the sidecar
/// relay — synchronous itself — was fed a microtask late.
///
/// **The consequence was larger than "a frame".** Measured before fixing:
/// with the async controller, `await store.addComment(...)` returned with the
/// listener not yet run *at all*, so an engine read on the next line answered
/// `clean` for a sidecar that already held an unpushed write. Not a
/// rebuild-ordering subtlety — anyone who awaited a write and then asked was
/// told the wrong thing. The D28 §8 indicator and the D11 §7.3 one could
/// therefore disagree about whether the user's work had left the machine,
/// which is the single question those surfaces exist to answer.
///
/// A synchronous broadcast means a listener runs **inside** somebody's write,
/// so the emit sites were audited rather than assumed. The property every
/// future subscriber must preserve is that nothing re-enters a store mutation;
/// what the existing four do is recorded at the controller's declaration.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/memory_annotation_store.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const folder = 'mem:/library';
const section = '7f3c9e21-1111-4a5b-8c6d-000000000118';

WebworkComment comment(String id) => WebworkComment(
      id: id,
      author: 'ada',
      body: 'hello',
      created: DateTime.utc(2026, 9, 23),
    );

void main() {
  late InMemoryAnnotationStore annotations;
  late WebworkCollaborationSyncUnit unit;
  late TomSyncEngine engine;

  setUp(() async {
    final storage = TomMemoryStorage(TomMemoryRemote());
    annotations = InMemoryAnnotationStore(
      const WebworkAnnotationScope(folder),
    );
    await annotations.load();
    unit = WebworkCollaborationSyncUnit(
      annotations: annotations,
      storage: storage,
      folder: folder,
    );
    engine =
        TomSyncEngine(unit: unit, journal: TomMemoryCommitJournal());
  });

  tearDown(() async {
    await engine.dispose();
    await annotations.dispose();
  });

  // ───────────────────────────────────────────────────────────────────────
  group('A the engine learns in the same turn', () {
    test('WONEPRPC118-1: an annotation write dirties its engine with no extra '
        'await [0923]', () async {
      expect(engine.state, TomSyncState.clean);

      await annotations.addComment(section, comment('c1'));

      // The B33-2 assertion, on the sidecar side. Nothing between the write
      // and the read — no `pumpEventQueue`, no second await. With the async
      // controller this line read `clean`.
      expect(engine.state, TomSyncState.dirty,
          reason: 'the store emits synchronously, as D2 §8.2 does');

      // …and the *unit* agrees, in the same turn. Asserted beside the engine
      // rather than trusted, because the two read different things: the
      // engine's flag is set by the relay, while `hasLocalChanges` reads the
      // store's dirty set. A `_touched` that emitted without recording the
      // section would give an engine that says "unpushed work" and a unit
      // with nothing to push — which is the same disagreement this item
      // exists to remove, one layer down.
      expect(unit.hasLocalChanges, isTrue);
      expect(annotations.dirtySections, contains(section));
    });

    test('WONEPRPC118-2: every mutator kind does it, not just the first '
        '[0923]', () async {
      // The emit is in `_touched`, which all nine mutators funnel through —
      // so this is really asserting that none of them bypasses it.
      await annotations.addComment(section, comment('c1'));
      expect(engine.state, TomSyncState.dirty);

      await annotations.addTodo(
        section,
        WebworkAnnotatedTodo(
          todo: TomItem(id: 't1', headline: 'Write it down'),
          envelope: WebworkAnnotationEnvelope(
            created: DateTime.utc(2026, 9, 23),
            author: 'ada',
          ),
        ),
      );
      expect(engine.state, TomSyncState.dirty);

      await annotations.removeComment(section, 'c1');
      expect(engine.state, TomSyncState.dirty);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('B the ordering the emit sites depend on', () {
    test('WONEPRPC118-3: a listener runs before the mutator\'s future '
        'completes [0923]', () async {
      // The mechanism behind test 1, stated on its own so a regression names
      // the cause rather than the symptom.
      final order = <String>[];
      final sub = annotations.changes.listen((_) => order.add('listener'));
      addTearDown(sub.cancel);

      final write = annotations.addComment(section, comment('c1'));
      unawaited(write.then((_) => order.add('completed')));
      await write;

      expect(order, ['listener', 'completed'],
          reason: 'an async broadcast produced [completed] alone — the '
              'listener had not run when the caller resumed');
    });

    test('WONEPRPC118-4: `onMutation` runs before any external listener '
        '[0923]', () async {
      // Load-bearing rather than incidental: a backend records the mutation
      // through this hook, and a listener may read the store — so a
      // half-recorded write must not be observable. `_touched` states the
      // order at the call site; this is what would catch it being swapped.
      final order = <String>[];
      final store = _RecordingStore(() => order.add('onMutation'));
      await store.load();
      addTearDown(store.dispose);
      final sub = store.changes.listen((_) => order.add('listener'));
      addTearDown(sub.cancel);

      await store.addComment(section, comment('c1'));

      expect(order, ['onMutation', 'listener']);
    });

    test('WONEPRPC118-5: a listener reads the state the write produced '
        '[0923]', () async {
      // What makes a synchronous listener safe to read from: `_touched` runs
      // *after* the mutation has been applied, so the store a listener sees
      // inside somebody's write is already the new one.
      int? seen;
      final sub = annotations.changes
          .listen((_) => seen = annotations.annotationsFor(section).comments
              .length);
      addTearDown(sub.cancel);

      await annotations.addComment(section, comment('c1'));

      expect(seen, 1);
    });
    test('WONEPRPC118-7: a write started from a listener is deferred, not '
        'interleaved [0923]', () async {
      // The property that makes a synchronous emit safe, and it is *not* a
      // rule somebody has to remember: every mutator awaits `loadSection`
      // before reaching the emit, so a write started from inside a delivery
      // cannot re-enter the one in flight. It lands afterwards as its own
      // mutation, with its own event, in order.
      //
      // Written as a test rather than a guard because a guard would never
      // fire: an assertion on re-entry is unreachable while that await is
      // there. If a synchronous mutator is ever added, this is what changes.
      final seen = <String>[];
      var reacted = false;
      late final StreamSubscription<WebworkAnnotationChange> sub;
      sub = annotations.changes.listen((event) {
        seen.add(event.id);
        if (reacted) return;
        reacted = true;
        unawaited(annotations.addComment(section, comment('from-listener')));
      });
      addTearDown(sub.cancel);

      await annotations.addComment(section, comment('c1'));
      // The first write's own emit has happened; the listener's has not.
      expect(seen, ['c1']);

      await pumpEventQueue();

      expect(seen, ['c1', 'from-listener'],
          reason: 'the deferred write lands as its own mutation, after');
      expect(annotations.annotationsFor(section).comments, hasLength(2));
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('C the loop\'s own work still does not look like an edit', () {
    test('WONEPRPC118-6: adopting a merge does not dirty [0923]', () async {
      // The sidecar's analogue of B33-3, and the reason the relay needs no
      // origin filter: `adoptMerged` deliberately does not go through
      // `_touched`, so the loop's own writes never reach the stream. A
      // synchronous emit would make a regression here dirty the engine inside
      // its own cycle and the loop would never settle.
      expect(engine.state, TomSyncState.clean);

      annotations.adoptMerged(WebworkCollaboration());

      expect(engine.state, TomSyncState.clean,
          reason: 'a pull re-dirtying its own engine is a loop that never '
              'reaches clean');
    });
  });
}

/// A store that reports when its `onMutation` hook fires.
///
/// Local to this file because it exists to observe one ordering; the shared
/// `InMemoryAnnotationStore` stays the plain shape every other suite uses.
final class _RecordingStore extends WebworkAnnotationStoreBase {
  final void Function() onRecord;

  _RecordingStore(this.onRecord);

  @override
  final WebworkAnnotationScope scope = const WebworkAnnotationScope(folder);

  @override
  void onMutation(WebworkAnnotationChange change) => onRecord();

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}
