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

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprp12_sync_widgets_test.dart' as harness;

const locA = '/ws/a.webwork';

/// woneprpb15's measured GitHub blob ceiling, spelled out rather than imported
/// — seam S26 keeps `tom_webwork_ui` off the `tom_webwork_github` entry point,
/// and a shell that could name the backend would be a shell that could depend
/// on one.
const nearCeilingBytes = 41820160;

WebworkCommitProgress progress({
  int done = 0,
  int total = 1000,
  int objectsDone = 0,
  int objectsTotal = 1,
  String? path = 'assets/hero.png',
  int current = 1000,
}) =>
    WebworkCommitProgress(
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
          commitProgress: const WebworkCommitProgress(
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
