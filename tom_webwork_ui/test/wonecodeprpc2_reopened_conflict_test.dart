/// wonecodeprpc2 — a conflict nobody resolved is still there after a reopen.
///
/// `wonecodeprpb1` made a D1 §8.4 record *survive* a save: the document carries
/// the section and the place its losing version was retained, and both stores
/// rehydrate it on load. Nothing consumed it. The shell's queue learned about
/// conflicts only from `recordConflicts` calls made during a save or a sync
/// cycle, so a user who hit a conflict, closed the document and opened it again
/// saw the auto-chosen winner with nothing anywhere to say the merge had never
/// been reviewed — which from their seat is the bug §8.4 set out to close,
/// wearing the disguise of a document that looks settled.
///
/// So these tests are about the round trip rather than about any one wiring:
/// race a real bundle on disk, leave the conflict unresolved, close the
/// document, open it again, and ask whether the status line says so and the
/// D5 §5 view opens on it. Then resolve it and do the whole thing again, to
/// make sure "resolved" is a fact about the container and not only about the
/// screen.
///
/// The workspace is deliberately **local-only**: with no engine there is
/// nothing that could re-detect the conflict on a later cycle, so the reopen is
/// the only notice there will ever be.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// The documents here are plaintext bundles, but the shell's key controller is
// not optional.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idIntro = '00000000-0000-4000-8000-000000000002';

WebworkSection text(String id, String headline, String body) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      content: {'text': body},
    );

WebworkDocument seed() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
    ),
    text(idIntro, 'Intro', 'base'),
  ]);
  return d;
}

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    sync: WebworkSyncController.unsynced(),
  );
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  late Directory dir;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = Directory.systemTemp.createTempSync('webwork-reopened-conflict');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Creates a bundle, races two handles on the same section, and saves the
  /// losing one — leaving a stored, unresolved §8.4 record behind.
  ///
  /// The save is driven through the shell's own button rather than by calling
  /// the flow, so the record this leaves is the one the product actually
  /// produces.
  Future<String> raceAndLeaveUnresolved(
    WidgetTester tester,
    WebworkAppState state, {
    String name = 'a',
  }) async {
    final locator = '${dir.path}/$name.webwork';
    await state.lifecycle.create(locator, seed());

    final mine = await state.lifecycle.open(locator);
    state.workspace.openDocument(mine);

    final theirs = await state.lifecycle.open(locator);
    theirs.document.updateContent(idIntro, const {'text': 'theirs'});
    await state.lifecycle.save(theirs);

    mine.document.updateContent(idIntro, const {'text': 'ours'});
    await tester.pump();

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();
    // The race actually happened, and the view is up; close it without
    // resolving, which is the whole premise.
    expect(find.byType(WebworkMergeView), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-merge-close')));
    await tester.pumpAndSettle();
    return locator;
  }

  /// Closes the document and opens it again from disk.
  Future<void> reopen(
    WidgetTester tester,
    WebworkAppState state,
    String locator,
  ) async {
    state.workspace.closeDocument(locator);
    await tester.pumpAndSettle();
    state.workspace.openDocument(await state.lifecycle.open(locator));
    await tester.pumpAndSettle();
  }

  testWidgets('WONECODEPRPC2-1: the record is on disk and the reopened '
      'document carries it [0917]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceAndLeaveUnresolved(tester, state);

    // The premise, stated separately from the UI claims that follow: without a
    // stored record there is nothing for the shell to have missed, and the
    // tests below would pass over a document that simply had no conflict.
    final stored = await state.lifecycle.open(locator);
    expect(stored.document.hasConflicts, isTrue);
    final record = stored.document.conflictFor(idIntro)!;
    expect(record.loser, isNotNull, reason: 'the save named where it retained it');
    expect(
      record.retained?.content['text'],
      'theirs',
      reason: 'the losing version is readable again, which is what gives the '
          'reopened merge view its second pane. Theirs is the loser because '
          '§8.3 keeps the newer edit and ours on a tie, and ours was written '
          'second',
    );
  });

  testWidgets('WONECODEPRPC2-2: reopening it reports the conflict in the '
      'status line [0917]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceAndLeaveUnresolved(tester, state);

    await reopen(tester, state, locator);

    expect(state.sync.hasConflicts, isTrue);
    expect(find.text('1 conflict'), findsWidgets);
  });

  testWidgets('WONECODEPRPC2-3: the reopened conflict opens the merge view on '
      'two panes, kept and superseded [0917]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceAndLeaveUnresolved(tester, state);
    await reopen(tester, state, locator);

    await tester.tap(find.byKey(Key('webwork-sync-indicator-$locator')));
    await tester.pumpAndSettle();

    expect(find.byType(WebworkMergeView), findsOneWidget);
    expect(find.byKey(const Key('webwork-merge-take-kept')), findsOneWidget);
    expect(
      find.byKey(const Key('webwork-merge-take-superseded')),
      findsOneWidget,
    );
    // No ancestor: the base was consumed by the merge that produced the record,
    // so two panes is the D5 §5 degradation rather than a missing one — and
    // there are no ours/theirs labels either, because after a reload nobody
    // knows which side was which.
    expect(find.byKey(const Key('webwork-merge-take-base')), findsNothing);
    expect(find.byKey(const Key('webwork-merge-take-ours')), findsNothing);
    expect(find.byKey(const Key('webwork-merge-take-theirs')), findsNothing);
  });

  testWidgets('WONECODEPRPC2-4: resolving it writes the chosen side, and a '
      'save and reopen find nothing left [0917]', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceAndLeaveUnresolved(tester, state);
    await reopen(tester, state, locator);

    await tester.tap(find.byKey(Key('webwork-sync-indicator-$locator')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-take-superseded')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
    await tester.pumpAndSettle();

    // On screen.
    expect(state.sync.hasConflicts, isFalse);
    final live = state.workspace.documents[locator]!;
    expect(live.sections[idIntro]!.content['text'], 'theirs',
        reason: 'the superseded side is the one the auto-merge dropped');
    expect(
      live.hasConflicts,
      isFalse,
      reason: '§8.4: resolving a conflict removes its record',
    );

    await tester.tap(find.byKey(const Key('webwork-merge-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();
    await reopen(tester, state, locator);

    // And in the container, which is the claim that matters: a resolution that
    // lived only in memory would come back on the next open, which is exactly
    // the failure this todo set out to end.
    expect(state.sync.hasConflicts, isFalse);
    expect(state.workspace.documents[locator]!.hasConflicts, isFalse);
    expect(find.text('1 conflict'), findsNothing);
  });

  testWidgets('WONECODEPRPD3-1: undoing a confirmed resolution restores the '
      'section AND the conflict record; redo retires both [0929]',
      (tester) async {
    // Confirming does two things — the section swap and the record's
    // retirement — and they are one gesture. Before wonecodeprpd3 the second
    // had no inverse, so undo produced a document unsettled in content and
    // settled in its record: the old section back, the conflict flag gone,
    // and the next save storing it that way.
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceAndLeaveUnresolved(tester, state);
    await reopen(tester, state, locator);
    final live = state.workspace.documents[locator]!;
    final before = live.conflictFor(idIntro)!;

    await tester.tap(find.byKey(Key('webwork-sync-indicator-$locator')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-take-superseded')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
    await tester.pumpAndSettle();
    expect(live.sections[idIntro]!.content['text'], 'theirs');
    expect(live.hasConflicts, isFalse);
    expect(state.undoFor(locator)!.undoCount, 1, reason: 'one gesture');

    await state.undo(locator);
    await tester.pumpAndSettle();

    expect(live.sections[idIntro]!.content['text'], 'ours',
        reason: 'the section the merge kept is back');
    expect(live.hasConflicts, isTrue,
        reason: 'and so is the document\'s memory that it is unsettled');
    final restored = live.conflictFor(idIntro)!;
    expect(restored.loser, before.loser);
    expect(restored.retained?.content['text'], before.retained?.content['text'],
        reason: 're-recorded whole, so it can be resolved again');
    expect(state.sync.hasConflicts, isTrue,
        reason: 'the shell relays the record back into its queue');

    await state.redo(locator);
    await tester.pumpAndSettle();

    expect(live.sections[idIntro]!.content['text'], 'theirs');
    expect(live.hasConflicts, isFalse);
    expect(state.sync.hasConflicts, isFalse);
  });

  testWidgets('WONECODEPRPC2-5: a live conflict and its record occupy one row, '
      'not two [0917]', (tester) async {
    // The merge writes a record for every conflict it flags, so during a save
    // the same section is in the queue twice over: once richly, once as the
    // record the shell now relays. One section, one row — and the row that
    // survives is the rich one, because only it can show an ancestor.
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = '${dir.path}/live.webwork';
    await state.lifecycle.create(locator, seed());
    final mine = await state.lifecycle.open(locator);
    state.workspace.openDocument(mine);
    final theirs = await state.lifecycle.open(locator);
    theirs.document.updateContent(idIntro, const {'text': 'theirs'});
    await state.lifecycle.save(theirs);
    mine.document.updateContent(idIntro, const {'text': 'ours'});
    await tester.pump();

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();

    expect(find.text('1 conflict'), findsWidgets);
    expect(state.workspace.documents[locator]!.hasConflicts, isTrue,
        reason: 'the record really is there to have been deduplicated away');
    expect(
      tester
          .widgetList<ListTile>(find.descendant(
            of: find.byKey(const Key('webwork-merge-conflict-list')),
            matching: find.byType(ListTile),
          ))
          .length,
      1,
    );
    // The surviving row is the rich one: it has an ancestor to show.
    expect(find.byKey(const Key('webwork-merge-take-base')), findsOneWidget);
    expect(find.byKey(const Key('webwork-merge-take-kept')), findsNothing);
  });
}
