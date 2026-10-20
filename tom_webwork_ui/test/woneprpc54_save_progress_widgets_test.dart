/// woneprpc54 — the D28 §8 indicator shows a save in flight, with a
/// proportion.
///
/// Before this, the indicator's vocabulary was sync *state* plus a
/// pending-change count. During a save neither moves: there is one operation
/// in flight and no number changing, so a 27-second upload of a D21 asset
/// looked exactly like a hang.
///
/// Three properties are asserted rather than the pixels:
///
///  * an in-flight commit outranks `syncing` but not the two states that need
///    a person (C54-W3/W4) — an upload is a *more specific* form of syncing
///    and deserves the single line the status bar has, while a conflict or a
///    key block is where somebody has stopped;
///  * the ring is **determinate** (C54-W1), because an indeterminate spinner
///    is exactly the thing that already failed to tell a user anything;
///  * a workspace with sync switched **off** still shows it (C54-W6), because
///    a document on a remote backend saves in seconds whether or not the poll
///    loop is armed.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'woneprp12_sync_widgets_test.dart' as harness;

const locA = '/ws/a.webwork';

/// woneprpb15's measured GitHub blob ceiling, spelled out rather than imported
/// — seam S26 keeps `tom_webwork_ui` off the `tom_webwork_github` entry point,
/// and a shell that could name the backend would be a shell that could depend
/// on one.
const nearCeilingBytes = 41820160;

TomCommitProgress progress({
  int done = 0,
  int total = 1000,
  int objectsDone = 0,
  int objectsTotal = 1,
  String? path = 'assets/hero.png',
  int current = 1000,
}) =>
    TomCommitProgress(
      bytesCompleted: done,
      bytesTotal: total,
      objectsCompleted: objectsDone,
      objectsTotal: objectsTotal,
      currentPath: path,
      currentBytes: current,
    );

void main() {
  group('WONEPRPC54 the indicator reports a save in flight', () {
    testWidgets('C54-W1: a determinate ring replaces the icon [0918]',
        (tester) async {
      final state = harness.buildState();
      state.workspace.openDocument(harness.opened(locA));
      state.sync.reportCommitProgress(locA, progress(done: 250, total: 1000));

      await tester.pumpWidget(harness.host(state));
      await tester.pump();

      final ring = tester.widget<CircularProgressIndicator>(
          find.byKey(const Key('webwork-sync-progress')).first);
      expect(ring.value, 0.25,
          reason: 'determinate — an indeterminate spinner is the thing that '
              'already failed to tell the user anything');
    });

    testWidgets(
        'C54-W2: the object in flight is named with its size [0918]',
        (tester) async {
      final state = harness.buildState();
      state.workspace.openDocument(harness.opened(locA));
      state.sync.reportCommitProgress(
          locA,
          progress(
            total: nearCeilingBytes,
            current: nearCeilingBytes,
          ));

      await tester.pumpWidget(harness.host(state));
      await tester.pump();

      // The single-object case: the proportion will not move for the whole
      // upload, so the name and the size carry the whole message.
      expect(find.textContaining('assets/hero.png'), findsWidgets);
      expect(find.textContaining('41.8 MB'), findsWidgets);
    });

    testWidgets('C54-W3: an upload outranks `syncing` [0918]', (tester) async {
      final presentation = WebworkSyncPresentation.forDocument(
        WebworkSyncStatus(
          locator: locA,
          state: WebworkSyncState.syncing,
          pendingCount: 3,
          conflicts: const [],
          offline: false,
          lastSyncedAt: null,
          lastError: null,
          commitProgress: progress(done: 500),
        ),
      );
      expect(presentation.label, startsWith('Saving'));
      expect(presentation.progress, 0.5);
    });

    testWidgets(
        'C54-W4: but not a conflict or a key block [0918]', (tester) async {
      final blocked = WebworkSyncPresentation.forDocument(
        WebworkSyncStatus(
          locator: locA,
          state: WebworkSyncState.syncing,
          pendingCount: 0,
          conflicts: const [],
          offline: false,
          lastSyncedAt: null,
          lastError: null,
          keyRequiredReason: 'no configured key opens it',
          commitProgress: progress(),
        ),
      );
      expect(blocked.opensKeyPrompt, isTrue);
      expect(blocked.progress, isNull,
          reason: 'a container the loop has stopped on is where a person is '
              'needed; a bar over it would be reporting motion that ended');
    });

    testWidgets(
        'C54-W5: two concurrent uploads are counted, not summed [0918]',
        (tester) async {
      final aggregate = WebworkAggregateSyncStatus.from([
        WebworkSyncStatus(
          locator: locA,
          state: WebworkSyncState.syncing,
          pendingCount: 0,
          conflicts: const [],
          offline: false,
          lastSyncedAt: null,
          lastError: null,
          commitProgress: progress(done: 100, total: 1000),
        ),
        WebworkSyncStatus(
          locator: '/ws/b.webwork',
          state: WebworkSyncState.syncing,
          pendingCount: 0,
          conflicts: const [],
          offline: false,
          lastSyncedAt: null,
          lastError: null,
          commitProgress: progress(done: 900, total: 1000),
        ),
      ]);

      expect(aggregate.uploadingDocuments, 2);
      expect(aggregate.commitProgress, isNull,
          reason: 'a combined fraction has a denominator that grows when a '
              'third save starts, so the bar would run backwards');
      expect(WebworkSyncPresentation.forWorkspace(aggregate).label,
          'Saving 2 documents');
    });

    testWidgets(
        'C54-W6: a workspace with no sync loop still shows it [0918]',
        (tester) async {
      final state = harness.buildState(syncing: false);
      state.workspace.openDocument(harness.opened(locA));
      await tester.pumpWidget(harness.host(state));
      await tester.pump();
      expect(find.byKey(const Key('webwork-sync-progress')), findsNothing,
          reason: 'nothing in flight, no loop — the indicator stays away');

      state.sync.reportCommitProgress(locA, progress(done: 100));
      await tester.pump();

      expect(find.byKey(const Key('webwork-sync-progress')), findsWidgets,
          reason: 'a document on a remote backend saves in seconds whether or '
              'not the poll loop is armed, so gating this on the loop would '
              'hide the upload from anyone who had switched sync off');
    });

    testWidgets(
        'C54-W7: clearing retires the report and the row with it [0918]',
        (tester) async {
      final state = harness.buildState(syncing: false);
      state.workspace.openDocument(harness.opened(locA));
      state.sync.reportCommitProgress(locA, progress(done: 100));
      await tester.pumpWidget(harness.host(state));
      await tester.pump();
      expect(find.byKey(const Key('webwork-sync-progress')), findsWidgets);

      state.sync.reportCommitProgress(locA, null);
      await tester.pump();

      expect(find.byKey(const Key('webwork-sync-progress')), findsNothing,
          reason: 'a save that ended — or threw — is a save no longer in '
              'flight; a bar left behind is a worse report than none');
      expect(state.sync.hasCommitInFlight, isFalse);
      expect(state.sync.statusFor(locA), isNull,
          reason: 'and the synthesized row goes with it — the same rule a '
              'resolved last conflict follows. Left behind, a document saved '
              'once would sit in the workspace count as permanently `dirty` '
              'for the rest of the session: invisible while nothing else '
              'opened the gate, and wrong the moment something did');
      expect(state.sync.aggregate.documentCount, 0);
    });

    testWidgets(
        'C54-W9: but a row with something else to say survives the clear '
        '[0918]', (tester) async {
      final state = harness.buildState(syncing: false);
      state.workspace.openDocument(harness.opened(locA));
      harness.flagConflicts(state, locA, [harness.conflict()]);
      state.sync.reportCommitProgress(locA, progress(done: 100));
      await tester.pumpWidget(harness.host(state));
      await tester.pump();

      state.sync.reportCommitProgress(locA, null);
      await tester.pump();

      expect(state.sync.statusFor(locA), isNotNull,
          reason: 'the conflict is still unresolved, so the row is still '
              'carrying something — retiring it would drop the D5 §5 queue '
              'entry with it');
      expect(state.sync.hasConflicts, isTrue);
    });

    testWidgets(
        'C54-W10: the phone strip keeps the ring, because it replaces the '
        'icon rather than the label [0918]', (tester) async {
      // The phone strip is `iconOnly: true` — a deliberate decision, because
      // it has no room for "Offline — 3 pending changes" and the Details sheet
      // carries the full line. That decision is exactly why the ring had to
      // replace the *icon*: put inside the label branch it would vanish on the
      // one surface with the least room to spare, and the phone would be the
      // only place a 27-second upload still looked like nothing at all.
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final state = harness.buildState(syncing: false);
      state.workspace.openDocument(harness.opened(locA));
      state.sync.reportCommitProgress(
          locA, progress(done: 0, total: nearCeilingBytes,
              current: nearCeilingBytes));
      await tester.pumpWidget(harness.host(state));
      await tester.pump();

      expect(find.byType(WebworkPhoneShell), findsOneWidget,
          reason: 'anti-vacuity: at 360 px this is the phone shell, so the '
              'indicator under test is the icon-only one');
      expect(find.byKey(const Key('webwork-sync-progress')), findsWidgets);

      // And the words the strip cannot fit are in the sentence the Details
      // sheet renders, which is where this surface already puts them.
      final tooltip = WebworkSyncPresentation.forDocument(
        state.sync.statusFor(locA)!,
      ).tooltip;
      expect(tooltip, contains('assets/hero.png'));
      expect(tooltip, contains('41.8 MB'));
    });

    testWidgets(
        'C54-W11: the clear names every field `WebworkSyncStatus` declares '
        '[0918]', (tester) async {
      // `reportCommitProgress` rebuilds the status by hand. `WebworkSyncStatus`
      // has no `copyWith` and cannot usefully have one — clearing means writing
      // `commitProgress: null`, which is exactly what a copyWith cannot express
      // without a sentinel. So the hazard is a *construction* hazard: add a
      // tenth field and this silently drops it.
      //
      // Asserted at the source rather than by round-tripping a fixture, and the
      // first attempt here is why. A runtime guard only covers the fields the
      // fixture happens to set non-default: seeded through `recordConflicts`,
      // `keyRequiredReason` was null, so deleting that line from the
      // construction changed nothing and the mutation did not fire. The
      // invariant is about the *parameter list*, so this reads the parameter
      // list.
      final declaration = File('${findWebworkRepoRoot().path}'
          '/tom_webwork_core/lib/src/sync/sync_state.dart');
      final controller = File('lib/src/sync/sync_controller.dart');
      expect(declaration.existsSync(), isTrue,
          reason: 'anti-vacuity: no declaration, nothing compared');

      final ctor = RegExp(r'const WebworkSyncStatus\(\{(.*?)\}\);', dotAll: true)
          .firstMatch(declaration.readAsStringSync());
      expect(ctor, isNotNull);
      final declared = RegExp(r'this\.(\w+)')
          .allMatches(ctor!.group(1)!)
          .map((m) => m.group(1)!)
          .toSet();
      expect(declared.length, greaterThanOrEqualTo(9),
          reason: 'anti-vacuity: a regex that matched nothing proves nothing');

      final body = controller.readAsStringSync();
      final from = body.indexOf('void reportCommitProgress(');
      final construction = body.indexOf('_statuses[locator] = WebworkSyncStatus(', from);
      final named = RegExp(r'(\w+):')
          .allMatches(body.substring(
              construction, body.indexOf('\n    );', construction)))
          .map((m) => m.group(1)!)
          .toSet();

      expect(declared.difference(named), isEmpty,
          reason: 'a field the clear does not name is a field it drops, and it '
              'drops it silently — the shell then reports a document as not '
              'rate-limited, not key-blocked or never-synced because somebody '
              'added a field, not because anything changed');
    });

    testWidgets(
        'C54-W8: with the blobs up and the ref not yet moved, it says '
        'finishing [0918]', (tester) async {
      final presentation = WebworkSyncPresentation.forDocument(
        WebworkSyncStatus(
          locator: locA,
          state: WebworkSyncState.syncing,
          pendingCount: 0,
          conflicts: const [],
          offline: false,
          lastSyncedAt: null,
          lastError: null,
          commitProgress: const TomCommitProgress(
            bytesCompleted: 1000,
            bytesTotal: 1000,
            objectsCompleted: 2,
            objectsTotal: 2,
          ),
        ),
      );
      expect(presentation.label, 'Saving — finishing');
      expect(presentation.progress, 1.0,
          reason: 'the bytes are up but the tree, commit and ref steps are '
              'not — full is not the same as done, and the row stays');
    });
  });
}
