/// woneprpc58 — the D5 §5 view opens on a **reopened** conflict, in both modes.
///
/// Every merge-view test until now drove a `TomMergeConflict<WebworkSection>` — the rich
/// object a merge produces with both sides in hand, which lives only as long as
/// the process does. The §8.4 `TomConflictRecord<WebworkSection>` is the other kind: what a
/// document remembers about an unsettled section across a save, a close and a
/// reopen, and it reaches the same view through the same queue.
///
/// It had no coverage at all, which is what the todo names as its second
/// consequence. The two shapes of it are genuinely different and both are here:
///
///  * a record whose superseded state came back with it (the ordinary reopen,
///    in either serialization) renders two sides like any other conflict;
///  * a record whose snapshot was already gone renders the superseded side as
///    **unreachable**, not as a deletion — because "this side removed the
///    section" and "this side's content is missing from the container" call for
///    opposite decisions, and the pane a person reads is where that difference
///    has to be visible.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprp12_sync_widgets_test.dart' as harness;

const locA = '/ws/a.webwork';

WebworkSection losing() => WebworkSection(
      id: harness.idIntro,
      headline: 'Intro',
      type: WebworkSectionType.text,
      created: DateTime.utc(2026),
      modified: DateTime.utc(2026),
      content: {'text': 'the superseded text'},
    );

Widget launcher(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                key: const Key('c58-launch'),
                onPressed: () => showWebworkMergeView(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

Future<void> openView(
  WidgetTester tester,
  WebworkAppState state,
  TomConflictRecord<WebworkSection> record,
) async {
  await tester.pumpWidget(launcher(state));
  state.workspace.openDocument(harness.opened(locA));
  state.sync.recordConflicts(locA, [record]);
  await tester.pump();
  await tester.tap(find.byKey(const Key('c58-launch')));
  await tester.pumpAndSettle();
}

void main() {
  woneprpd71();
  group('WONEPRPC58 the D5 §5 view opens on a reopened §8.4 record', () {
    testWidgets(
        'C58-W1: a record carrying its superseded state shows both sides '
        '[0921]', (tester) async {
      final state = harness.buildState(syncing: false);
      addTearDown(state.dispose);

      await openView(
        tester,
        state,
        TomConflictRecord<WebworkSection>(
          key: harness.idIntro,
          loser: '.history/${harness.idIntro}/20260921T090000000.webwork.yaml',
          retained: losing(),
        ),
      );

      expect(find.byKey(const Key('webwork-merge-confirm')), findsOneWidget,
          reason: 'the record reaches the same queue and the same view as a '
              'live merge conflict — D28 §8 adds no new conflict UI');
      expect(find.text('kept'), findsWidgets);
      expect(find.text('superseded'), findsWidgets);
      expect(find.byKey(const Key('webwork-merge-absent')), findsNothing,
          reason: 'the superseded state is here, so nothing is unreachable');
    });

    testWidgets(
        'C58-W2: a record whose snapshot is gone says so, and does not read '
        'as a deletion [0921]', (tester) async {
      // The state D1 §9.6 chose to keep rather than drop. Rendering it as
      // "(deleted on this side)" would tell the person deciding that one side
      // removed the section, which nobody did.
      final state = harness.buildState(syncing: false);
      addTearDown(state.dispose);

      await openView(
        tester,
        state,
        TomConflictRecord<WebworkSection>(
          key: harness.idIntro,
          loser: '.history/${harness.idIntro}/20260921T090000000.webwork.yaml',
        ),
      );

      expect(find.byKey(const Key('webwork-merge-absent')), findsOneWidget);
      expect(find.textContaining('no longer in the container'), findsOneWidget);
      expect(find.textContaining('still unsettled'), findsOneWidget);
      expect(find.textContaining('deleted on this side'), findsNothing,
          reason: 'removing the section and losing its stored content call '
              'for opposite decisions');
    });

    testWidgets(
        'C58-W3: the row is still resolvable — the loss does not strand it '
        '[0921]', (tester) async {
      // The point of keeping the record: a person can settle the section even
      // though the losing text is gone. Keeping the live side is a real
      // decision and is the one on offer.
      final state = harness.buildState(syncing: false);
      addTearDown(state.dispose);

      await openView(
        tester,
        state,
        TomConflictRecord<WebworkSection>(key: harness.idIntro, loser: '3'),
      );

      expect(find.byKey(const Key('webwork-merge-confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
      await tester.pumpAndSettle();

      expect(state.sync.hasConflicts, isFalse,
          reason: 'resolving clears the record, which is what stops an '
              'unreachable snapshot becoming a permanent conflicted state');
    });
  });
}

// ── woneprpd71 ──────────────────────────────────────────────────────────────

/// Opens the view over a queue of two: a record whose superseded state is
/// gone, recorded FIRST, and one that carries it.
Future<WebworkAppState> openMixed(WidgetTester tester) async {
  final state = harness.buildState(syncing: false);
  addTearDown(state.dispose);
  await tester.pumpWidget(launcher(state));
  state.workspace.openDocument(harness.opened(locA));
  state.sync.recordConflicts(locA, [
    TomConflictRecord<WebworkSection>(key: harness.idIntro, loser: '3'),
    TomConflictRecord<WebworkSection>(
      key: harness.idRoot,
      loser: '4',
      retained: WebworkSection(
        id: harness.idRoot,
        headline: 'Older root',
        type: WebworkSectionType.container,
        created: DateTime.utc(2026),
        modified: DateTime.utc(2026),
      ),
    ),
  ]);
  await tester.pump();
  return state;
}

void woneprpd71() {
  group('WONEPRPD71 a conflict with nothing to compare', () {
    testWidgets(
        'D71-W1: the status line counts it as any other conflict [0930]',
        (tester) async {
      final state = await openMixed(tester);
      final line =
          WebworkSyncPresentation.forWorkspace(state.sync.aggregate);
      expect(line.label, '2 conflicts');
      expect(line.opensMergeView, isTrue);
    });

    testWidgets(
        'D71-W2: the queue puts the conflict that can be compared first, and '
        'the other says there is nothing to compare [0930]', (tester) async {
      await openMixed(tester);
      await tester.tap(find.byKey(const Key('c58-launch')));
      await tester.pumpAndSettle();

      final tiles = tester
          .widgetList<ListTile>(find.descendant(
            of: find.byKey(const Key('webwork-merge-conflict-list')),
            matching: find.byType(ListTile),
          ))
          .toList();
      expect(tiles, hasLength(2));
      String subtitle(ListTile tile) => (tile.subtitle! as Text).data!;
      expect(subtitle(tiles[0]), isNot(contains('nothing to compare')));
      expect(subtitle(tiles[1]), contains('nothing to compare'));
      // The first is the one opened.
      expect(tiles[0].selected, isTrue);
      expect(find.byKey(const Key('webwork-merge-absent')), findsNothing);
    });

    testWidgets(
        'D71-W3: a side that cannot be shown cannot be taken, and the one '
        'button says what it does [0930]', (tester) async {
      final state = harness.buildState(syncing: false);
      addTearDown(state.dispose);
      await openView(
        tester,
        state,
        TomConflictRecord<WebworkSection>(key: harness.idIntro, loser: '3'),
      );

      expect(find.byKey(const Key('webwork-merge-take-superseded')),
          findsNothing,
          reason: 'its null is not a deletion; taking it would delete a '
              'section nobody decided to remove');
      expect(find.byKey(const Key('webwork-merge-take-kept')), findsNothing);
      expect(find.textContaining('Delete ('), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-merge-confirm')),
          matching: find.text('Keep this version'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
      await tester.pumpAndSettle();
      expect(state.sync.aggregate.conflictCount, 0);
      expect(
        state.workspace.documents[locA]!.sections[harness.idIntro],
        isNotNull,
      );
    });

    testWidgets(
        'D71-W4: a record that carries both sides keeps both buttons and the '
        'ordinary Confirm [0930]', (tester) async {
      final state = harness.buildState(syncing: false);
      addTearDown(state.dispose);
      await openView(
        tester,
        state,
        TomConflictRecord<WebworkSection>(
          key: harness.idIntro,
          loser: '3',
          retained: losing(),
        ),
      );

      expect(find.byKey(const Key('webwork-merge-take-kept')), findsOneWidget);
      expect(find.byKey(const Key('webwork-merge-take-superseded')),
          findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-merge-confirm')),
          matching: find.text('Confirm'),
        ),
        findsOneWidget,
      );
    });
  });
}
