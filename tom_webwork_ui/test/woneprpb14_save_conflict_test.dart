/// woneprpb14 — a raced same-section save reaches the user, not just the log.
///
/// The woneprp12 merge tests inject synthetic [WebworkMergeConflict]s straight
/// into `recordConflicts`, and the one real CAS race in the suite
/// (`lifecycle_controller_test.dart`) edits *disjoint* sections and stops at the
/// store. Between them sat the seam this file covers: whether a
/// [WebworkSaveResult.conflicts] that a real store actually produced ever
/// reaches the view. Nothing asserted it, so nothing would have noticed it
/// breaking.
///
/// So these drive the whole route — two handles on one document in a real
/// temp-directory bundle, both editing the same section, the save triggered by
/// tapping the shell's own button. Pumping [runWebworkSave] directly would skip
/// the two things most likely to be wrong: that the button is reachable at all,
/// and that it is wired to the flow rather than to a host that may or may not
/// have one.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
// The key provider is KDBX-side; the documents raced here are plaintext
// bundles, but the shell's key controller is not optional.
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

/// A root container with one text section — the smallest document in which two
/// devices can disagree about the same thing.
WebworkDocument seed() {
  final d = WebworkDocument(rootId: idRoot);
  d.adoptSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
  ));
  d.adoptSection(text(idIntro, 'Intro', 'base'));
  return d;
}

/// A local-only workspace: a bundle on disk, no sync loop.
///
/// That is the harder half of the claim, not the easier one — with no engine
/// there is nothing to later re-detect what a save merged, so the notice the
/// save produces is the *only* notice there will ever be.
WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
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
    dir = Directory.systemTemp.createTempSync('webwork-save-conflict');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Opens one real bundle twice and has each side rewrite the same section,
  /// leaving the workspace holding the stale handle. Returns the locator.
  ///
  /// Both handles come from `open`, not from `create`: the creating handle has
  /// no stored ancestor to have loaded, so racing it would test the two-pane
  /// degenerate case while claiming to test the three-pane one. The second
  /// handle stands in for another device — it commits first, so the workspace's
  /// handle is the one that loses the race.
  Future<String> raceOnIntro(WidgetTester tester, WebworkAppState state) async {
    final locator = '${dir.path}/a.webwork';
    await state.lifecycle.create(locator, seed());

    final mine = await state.lifecycle.open(locator);
    state.workspace.openDocument(mine);

    final theirs = await state.lifecycle.open(locator);
    theirs.document.adoptSection(text(idIntro, 'Intro', 'theirs'));
    await state.lifecycle.save(theirs);

    mine.document.adoptSection(text(idIntro, 'Intro', 'ours'));
    state.workspace.markDirty(locator);
    // The save button enables on the active tab, so the tree has to have seen
    // the document before a tap can mean anything.
    await tester.pump();
    return locator;
  }

  testWidgets('B14-1: a raced same-section save opens the merge view by itself',
      (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    await raceOnIntro(tester, state);

    expect(find.byType(WebworkMergeView), findsNothing);

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();

    // Reached without the user asking for it: they pressed Save, so they are in
    // front of the one notice this conflict will ever produce.
    expect(find.byType(WebworkMergeView), findsOneWidget);
    expect(find.text('Intro'), findsWidgets);
  });

  testWidgets('B14-2: the save flow needs no host — the button works without '
      'a WebworkShellActions', (tester) async {
    // The regression this pins: while saving was a `WebworkShellActions`
    // command, a shell with no host saved nothing, and a host with one could
    // implement it without ever routing a conflict.
    final state = buildState();
    addTearDown(state.dispose);
    expect(state.actions, isNull);

    await tester.pumpWidget(host(state));
    await raceOnIntro(tester, state);

    final button = tester.widget<IconButton>(
      find.byKey(const Key('webwork-action-save')),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets('B14-3: the real store supplies all three sides', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    await raceOnIntro(tester, state);

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();

    // A base pane appears only when the handle carried an ancestor through the
    // race — which the synthetic conflicts of the woneprp12 tests can assert
    // the *rendering* of, but not the *production* of.
    expect(find.byKey(const Key('webwork-merge-take-base')), findsOneWidget);
    expect(find.byKey(const Key('webwork-merge-take-ours')), findsOneWidget);
    expect(find.byKey(const Key('webwork-merge-take-theirs')), findsOneWidget);
    expect(find.textContaining('ours'), findsWidgets);
    expect(find.textContaining('theirs'), findsWidgets);
  });

  testWidgets('B14-4: choosing a side writes it into the converged document '
      'and retires the conflict', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceOnIntro(tester, state);

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();
    expect(state.sync.hasConflicts, isTrue);

    await tester.tap(find.byKey(const Key('webwork-merge-take-theirs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
    await tester.pumpAndSettle();

    // The write lands in the *merged* document the save replaced the handle's
    // with, not the pre-race one — the reason the workspace stores handles.
    final live = state.workspace.documents[locator]!;
    expect(live.sections[idIntro]!.content['text'], 'theirs');
    expect(state.sync.hasConflicts, isFalse);
  });

  testWidgets('B14-5: an uncontended save reports nothing at all',
      (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));

    final locator = '${dir.path}/b.webwork';
    final mine = await state.lifecycle.create(locator, seed());
    state.workspace.openDocument(mine);
    mine.document.adoptSection(text(idIntro, 'Intro', 'ours'));
    state.workspace.markDirty(locator);
    await tester.pump();

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();

    // A merge view that shows up when nothing was merged trains the user to
    // dismiss the one that matters.
    expect(find.byType(WebworkMergeView), findsNothing);
    expect(state.sync.hasConflicts, isFalse);
    expect(state.workspace.isDirty(locator), isFalse);
  });
}
