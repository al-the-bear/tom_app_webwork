/// woneprpd20 — letting go of a store, on a widget test's clock.
///
/// **The rule.** A subscription's `cancel()` is never awaited. A store's
/// `dispose()` and a **broadcast** stream controller's `close()` are, and they
/// complete. Every controller on these paths is a broadcast one; a test in
/// `tom_webwork_core` holds that, and holds that no cancel is awaited.
///
/// **Why.** Under `testWidgets` the future `cancel()` returns does not
/// complete. A flow that awaits one stops where it stands, and `pumpAndSettle`
/// returns as though it had finished — so a test reads a state the flow only
/// passes through. A cancel takes effect when it is called, so nothing is lost
/// by not waiting for it.
///
/// The first group pins the three facts about `dart:async` the rule rests on,
/// so a Flutter upgrade that changes either says so here. The second drives
/// every path that lets go of a store from inside `testWidgets`, with no
/// `runAsync`, and requires each to run to its end.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/durable_annotation_store.dart';

const _doc = 'github:al-the-bear/docs/handbook.webwork.kdbx';

void main() {
  group('WONEPRPD20 — the three facts', () {
    for (final (name, make, broadcast)
        in <(String, StreamController<int> Function(), bool)>[
      ('a broadcast', StreamController<int>.broadcast, true),
      (
        'a synchronous broadcast',
        () => StreamController<int>.broadcast(sync: true),
        true,
      ),
      ('a single-subscription', StreamController<int>.new, false),
    ]) {
      if (broadcast) {
        testWidgets('WONEPRPD20-1: closing $name controller completes, with '
            'a listener that was let go without waiting', (t) async {
          final controller = make();
          final sub = controller.stream.listen((_) {});
          unawaited(sub.cancel());
          await controller.close();
          expect(controller.isClosed, isTrue);
        });
      } else {
        testWidgets('WONEPRPD20-1b: closing $name controller does NOT '
            'complete once its listener is gone, which is why there is none '
            'on these paths', (t) async {
          final controller = make();
          final sub = controller.stream.listen((_) {});
          unawaited(sub.cancel());
          var completed = false;
          unawaited(controller.close().then((_) => completed = true));
          await t.pump();
          await t.pump(const Duration(seconds: 1));
          expect(completed, isFalse);
        });
      }

      testWidgets('WONEPRPD20-2: the future a cancel on $name stream returns '
          'does not complete here', (t) async {
        final controller = make();
        final sub = controller.stream.listen((_) {});
        var completed = false;
        unawaited(sub.cancel().then((_) => completed = true));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        // If this starts failing, the clock has changed and awaiting a cancel
        // has become safe; the rule can then be relaxed on purpose.
        expect(completed, isFalse);
        unawaited(controller.close());
      });
    }

    testWidgets('WONEPRPD20-3: closing completes with a live listener too',
        (t) async {
      final controller = StreamController<int>.broadcast();
      var done = false;
      controller.stream.listen((_) {}, onDone: () => done = true);
      await controller.close();
      await t.pump();
      expect(done, isTrue);
    });
  });

  group('WONEPRPD20 — every path that lets go of a store runs to its end', () {
    late List<FakeDurableAnnotationStore> built;
    late Map<String, Map<String, WebworkSectionAnnotations>> durable;

    WebworkAnnotationController controllerFor() => WebworkAnnotationController(
          settings: WebworkCollaborationSettings(),
          createStore: (scope, backend, form) {
            final store = FakeDurableAnnotationStore(scope, backend, durable);
            built.add(store);
            return WebworkAnnotationStoreResult(store);
          },
          persistSettings: (_) async => true,
          convertContainer: (scope, target) async => target,
        );

    setUp(() {
      built = [];
      durable = {};
    });

    testWidgets('WONEPRPD20-4: release', (t) async {
      final controller = controllerFor();
      await controller.retain(_doc);
      expect(controller.storeFor(_doc), isNotNull);

      await controller.release(_doc);

      expect(controller.storeFor(_doc), isNull);
      controller.dispose();
    });

    testWidgets('WONEPRPD20-5: a migration, and the retirement after it',
        (t) async {
      final controller = controllerFor();
      await controller.retain(_doc);
      final scope = WebworkAnnotationScope.forDocument(_doc);

      final migration = await controller.beginMigration(
        scope: scope,
        to: WebworkAnnotationBackend.sidecar,
      );
      expect(controller.backendOf(scope), WebworkAnnotationBackend.sidecar,
          reason: 'the swap is after the point a cancel used to be awaited');

      await migration.retireSource(heldSections: const {});
      expect(migration.isSettled, isTrue);
      controller.dispose();
    });

    testWidgets('WONEPRPD20-6: a migration abandoned', (t) async {
      final controller = controllerFor();
      await controller.retain(_doc);
      final migration = await controller.beginMigration(
        scope: WebworkAnnotationScope.forDocument(_doc),
        to: WebworkAnnotationBackend.sidecar,
      );
      await migration.abandon();
      expect(migration.isSettled, isTrue);
      controller.dispose();
    });
  });

  group('WONEPRPD20 — the sync layer lets go the same way', () {
    testWidgets('WONEPRPD20-7: a unit, an engine and a scheduler dispose to '
        'their end', (t) async {
      final document = WebworkDocument.of(rootId: 'r', sections: [
        WebworkSection(
          id: 'r',
          headline: 'Root',
          type: WebworkSectionType.container,
        ),
      ]);
      final unit = WebworkDocumentSyncUnit(
        store: WebworkDocumentStore(backends: const []),
        open: WebworkOpenDocument(locator: 'a.webwork', document: document),
      );
      // Subscribed, so there is a subscription to let go of.
      unit.edits.listen((_) {});
      await unit.dispose();

      final scheduler = TomSyncScheduler();
      await scheduler.remove('a.webwork');
      await scheduler.dispose();
    });
  });
}
