/// woneprpc139 — a sidecar conflict resolved in the merge view reaches the
/// remote through the loop that found it.
///
/// A collaboration container on the D28 loop (woneprpc65) can come back from a
/// pull with a D11 §7.2 conflict: two devices edited the same annotation item
/// differently. The merge view shows it, and its decision goes through
/// `WebworkSyncController.resolveAnnotation`, whose branch for a
/// `WebworkCollaborationSyncUnit` hands the chosen map to the unit — the only
/// object that owns the store under the one-writer rule (D11 §9 criterion 17).
/// That branch had no test that took it, and the merge view's annotation row
/// had none at all.
///
/// So this drives the whole path with nothing stubbed between the layers: two
/// devices converge a real conflict over one remote, device B's merge view
/// picks the side the automatic merge overruled, and one tick on each device
/// later, device A reads that version. Along the way it checks the one-writer
/// rule from outside — no store persisted, no `.history/` member was pushed.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// The key controller is built over the kdbx-side `WebworkKeyProvider`; the
// lifecycle controller wants one whether or not this test opens a kdbx file.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'support/collaboration_sync_client.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

const folder = 'mem:/library';
const locator = '$folder/handbook.webwork';
const idIntro = 'c1390000-0000-4000-8000-000000000001';

final t0 = DateTime.utc(2026, 9, 29, 9);

WebworkComment comment(String body, {DateTime? at}) => WebworkComment(
      id: 'c1390000-0000-4000-8000-0000000000c1',
      created: t0,
      author: 'woneprpc139',
      body: body,
      updated: at,
    );

/// Device B's shell state, over the controllers the fixture built for it.
WebworkAppState appFor(CollaborationSyncClient client) {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [client.storage],
    ),
    keys: keys,
    sync: client.sync,
    annotations: client.annotations,
  );
}

void main() {
  testWidgets(
      'WONEPRPC139-01: the merge view\'s choice for a sidecar conflict is '
      'published by the unit and read by the other device [0929]',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final remote = MemoryRemote();
    final a = CollaborationSyncClient(remote);
    final b = CollaborationSyncClient(remote);
    final sidecar = a.sidecarIn(folder);

    late WebworkAnnotationConflict conflict;
    await tester.runAsync(() async {
      await a.annotations.retain(locator);
      await b.annotations.retain(locator);

      // A common ancestor on both devices.
      await a.storeFor(folder).addComment(idIntro, comment('original'));
      await a.sync.syncNow();
      await b.sync.syncNow();
      expect(b.storeFor(folder).annotationsFor(idIntro).comments.single.body,
          'original');

      // Both edit the same item differently; A publishes first.
      await a.storeFor(folder).updateComment(
          idIntro, comment('from A', at: t0.add(const Duration(hours: 2))));
      await b.storeFor(folder).updateComment(
          idIntro, comment('from B', at: t0.add(const Duration(hours: 1))));
      await a.sync.syncNow();
      await b.sync.syncNow();
    });

    final group = b.sync.conflicts.singleWhere((g) => g.locator == sidecar);
    conflict = group.conflicts.single as WebworkAnnotationConflict;
    // Whichever side the automatic merge kept, the other one is what a person
    // would have to rescue — and choosing it is what makes the decision
    // observable, since the default outcome already holds the winner.
    final lost = conflict.loser!;
    final lostBody = lost['body'];
    final lostSide =
        conflict.winner == WebworkAnnotationSide.ours ? 'theirs' : 'ours';
    expect({conflict.ours?['body'], conflict.theirs?['body']},
        {'from A', 'from B'});
    expect(b.storeFor(folder).annotationsFor(idIntro).comments.single.body,
        isNot(lostBody),
        reason: 'before the decision, B holds the version the merge kept');

    final app = appFor(b);
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: Scaffold(body: WebworkMergeView(locator: sidecar)),
      ),
    ));
    await tester.pumpAndSettle();

    // Rendered as an annotation row — one table per side and one for the
    // result — not as a section conflict.
    expect(find.byKey(const Key('webwork-merge-annotation-table')),
        findsWidgets);
    await tester.tap(find.byKey(Key('webwork-merge-take-$lostSide')));
    await tester.pump();
    // Confirm awaits the store write, which runs on real async.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();

    // The record is retired and the view says so.
    expect(b.sync.conflicts.where((g) => g.locator == sidecar), isEmpty);
    expect(find.byKey(const Key('webwork-merge-empty')), findsOneWidget);
    // The choice is in B's store, written through the store's own mutations
    // (which is what marks the section dirty for the loop).
    expect(b.storeFor(folder).annotationsFor(idIntro).comments.single.body,
        lostBody);

    await tester.runAsync(() async {
      await b.sync.syncNow();
      await a.sync.syncNow();
    });

    expect(a.storeFor(folder).annotationsFor(idIntro).comments.single.body,
        lostBody,
        reason: 'the resolution must reach the remote through B\'s unit and '
            'come back to A through A\'s');

    // One writer per container (D11 §9 criterion 17), observed from outside:
    // neither store persisted, and nothing the unit pushed carried a
    // `.history/` member — a synced container is versioned by its backend.
    expect(a.storeFor(folder).persists, 0);
    expect(b.storeFor(folder).persists, 0);
    for (final changeset in remote.changesets) {
      for (final path in [...changeset.writes.keys, ...changeset.deletes]) {
        expect(path, isNot(contains('.history/')));
      }
    }

    await tester.runAsync(() async {
      await a.dispose();
      await b.dispose();
    });
  });
}
