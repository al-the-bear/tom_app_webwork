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
///
/// **Both save affordances are driven here, and they are in one file on
/// purpose** (`woneprpc48`). The shell has two: the §2.4 icon bar on desktop
/// and the §3.2 floating overlay cluster on the phone. They used to be
/// identical because both delegated to the same host command; since
/// `woneprpb14` made saving host-free, each carries **its own enablement
/// expression** — `!hasActive` in the icon bar, `app.workspace.activeTab ==
/// null` in the overlay. Two expressions that must agree, in two files, is how
/// they drift; keeping their tests adjacent is what makes a divergence show up
/// as a diff rather than as a bug report from a phone.
library;

import 'dart:async';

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

/// A local-only workspace: a bundle on disk, no sync loop.
///
/// That is the harder half of the claim, not the easier one — with no engine
/// there is nothing to later re-detect what a save merged, so the notice the
/// save produces is the *only* notice there will ever be.
WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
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
    theirs.document.updateContent(idIntro, const {'text': 'theirs'});
    await state.lifecycle.save(theirs);

    mine.document.updateContent(idIntro, const {'text': 'ours'});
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
    mine.document.updateContent(idIntro, const {'text': 'ours'});
    await tester.pump();

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();

    // A merge view that shows up when nothing was merged trains the user to
    // dismiss the one that matters.
    expect(find.byType(WebworkMergeView), findsNothing);
    expect(state.sync.hasConflicts, isFalse);
    expect(state.workspace.isDirty(locator), isFalse);
  });

  // ── The §3.2 phone overlay, the shell's OTHER save affordance ────────────
  //
  // Everything above taps `webwork-action-save`. The phone additionally has a
  // save in the §3.2 floating overlay cluster, with its OWN enablement
  // expression — and nothing drove it, so nothing would have noticed it losing
  // its wiring. The failure would also have been invisible on every machine a
  // developer tests on, since the cluster is not built above the §3.9
  // breakpoint at all.
  //
  // Worth knowing while reading these, because the first draft of B14-6
  // asserted the opposite and was caught by its own guard: the phone shell
  // does NOT drop the icon bar. It renders `WebworkIconBar(compact: true)` in
  // its AppBar, and Save survives the §3.1 reduction — so on a phone BOTH
  // affordances are on screen at once, each computing its own answer to the
  // same question. (Whether Save should be dropped from the compact row, by
  // that row's own stated criterion, is `woneprpd56`.)
  //
  // The overlay's claim is materially different from the icon bar's, too: the
  // cluster is inside an `Align` inside a `Padding` inside a `Draggable`, and
  // re-lays-out as a row or a column, so "reachable and wired" is a thing that
  // can break there for reasons that cannot touch a toolbar button.

  /// A phone-sized surface. 360×800 is the sweep's own "phone portrait", and
  /// `layoutFor` is asserted rather than assumed — a breakpoint change would
  /// otherwise leave these three silently testing the desktop shell, which is
  /// the exact failure mode they exist to prevent one layer up.
  void phoneSurface(WidgetTester tester) {
    const size = Size(360, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    expect(WebworkShell.layoutFor(size), WebworkLayoutMode.phone,
        reason: 'these cases are about the phone shell; if the breakpoint '
            'moves they must fail rather than quietly test the desktop one');
  }

  testWidgets('B14-6: the phone overlay save opens the merge view too — the '
      'same race, the other affordance', (tester) async {
    phoneSurface(tester);
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    await raceOnIntro(tester, state);

    // Anti-vacuity: without this, a breakpoint change would leave this case
    // tapping a desktop overlay that does not exist — or, worse, passing for
    // some other reason while proving nothing about the phone.
    expect(find.byType(WebworkPhoneShell), findsOneWidget);
    expect(find.byType(WebworkMergeView), findsNothing);

    await tester.tap(find.byKey(const Key('webwork-overlay-save')));
    await tester.pumpAndSettle();

    expect(find.byType(WebworkMergeView), findsOneWidget);
    expect(find.text('Intro'), findsWidgets);
  });

  testWidgets('B14-7: the overlay save needs no host either — B14-2 at the '
      'other breakpoint', (tester) async {
    phoneSurface(tester);
    final state = buildState();
    addTearDown(state.dispose);
    expect(state.actions, isNull);

    await tester.pumpWidget(host(state));
    await raceOnIntro(tester, state);

    final save = tester.widget<FloatingActionButton>(
      find.byKey(const Key('webwork-overlay-save')),
    );
    expect(save.onPressed, isNotNull);

    // Its neighbours are the control: they DO need a host, so a change that
    // enabled everything would satisfy the line above while breaking §3.2.
    final open = tester.widget<FloatingActionButton>(
      find.byKey(const Key('webwork-overlay-new')),
    );
    expect(open.onPressed, isNull);
  });

  // ── What "resolved" means on disk (woneprpc49) ──────────────────────────
  //
  // `_confirm` writes the chosen side into the open document and marks it
  // dirty. It does NOT re-save, deliberately — see `webworkResolutionNeedsSave`
  // for the three reasons. In a workspace with a sync loop the next cycle
  // carries it; in a local-only one, the save that would have carried it has
  // already finished, because it is what produced the conflict.
  //
  // So "resolved" and "persisted" are genuinely different states here, and
  // these pin both halves: that they differ, and that the view says so.

  testWidgets('B14-9: a resolution is in memory only until the next save, and '
      'the disk still holds the other side', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceOnIntro(tester, state);

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();
    // THEIRS, deliberately — and this is the whole point of the case. The save
    // that produced the conflict did not fail: it committed the merged
    // document, and a §8.3 merge that cannot settle a section keeps OURS and
    // records the conflict. So the container already holds 'ours'. Resolving to
    // 'ours' would agree with disk by accident and prove nothing; resolving to
    // 'theirs' is the only choice that can show the gap.
    await tester.tap(find.byKey(const Key('webwork-merge-take-theirs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
    await tester.pumpAndSettle();

    // In memory: settled, the user's way.
    expect(state.workspace.documents[locator]!.sections[idIntro]!
        .content['text'], 'theirs');
    expect(state.sync.hasConflicts, isFalse);

    // On disk: the AUTO-merge's answer, not the user's. That is a sharper gap
    // than "unsaved": the container is not empty or stale, it holds a
    // DIFFERENT, plausible version — so nothing about it looks wrong until
    // somebody compares. Read through a second lifecycle handle, because the
    // workspace's is the in-memory one this case is distinguishing it from.
    expect(state.workspace.isDirty(locator), isTrue,
        reason: 'a resolution that left the document clean would be a '
            'resolution the user believes is on disk');
    final onDisk = await state.lifecycle.open(locator);
    expect(onDisk.document.sections[idIntro]!.content['text'], 'ours',
        reason: 'the merge kept ours and flagged the conflict; the user chose '
            'theirs, and that choice has not been carried anywhere yet');

    // And the next save carries it — the behaviour the statement promises.
    //
    // The Close is not ceremony: settling the last conflict does NOT dismiss
    // the view, which stays open showing "No conflicts to resolve" until the
    // user closes it. Saving without this taps the modal barrier and silently
    // does nothing — which is how the first draft of this case "proved" that
    // an explicit save does not persist a resolution.
    expect(find.byKey(const Key('webwork-merge-empty')), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-merge-close')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();
    final after = await state.lifecycle.open(locator);
    expect(after.document.sections[idIntro]!.content['text'], 'theirs');
    expect(state.workspace.isDirty(locator), isFalse);
  });

  // ── WONEPRPD57: the backstop, at the close ─────────────────────────────

  /// Raises the close-dirty dialog as a closing tab would, with the document's
  /// own history, and leaves through Cancel.
  Future<void> askToClose(
    WidgetTester tester,
    WebworkAppState state,
    String locator,
  ) async {
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(showWebworkDirtyDialog(
      context,
      locator,
      history: state.undoFor(locator),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Discard'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
  }

  Future<void> cancel(WidgetTester tester) async {
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'WONEPRPD57-W1: closing with only a resolution unsaved names it, and '
      'after the save it is an ordinary dialog again', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceOnIntro(tester, state);

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-take-theirs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-merge-close')));
    await tester.pumpAndSettle();

    await askToClose(tester, state, locator);
    expect(find.byKey(const Key('webwork-dirty-with-resolution')),
        findsOneWidget);
    expect(find.textContaining('a conflict you resolved'), findsOneWidget);
    expect(find.textContaining('keeps the merged version'), findsOneWidget);
    await cancel(tester);

    // Undone, the resolution is not among the changes any more.
    await state.undo(locator);
    await tester.pumpAndSettle();
    await askToClose(tester, state, locator);
    expect(find.byKey(const Key('webwork-dirty-plain')), findsOneWidget);
    await cancel(tester);
    await state.redo(locator);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();
    state.workspace.documents[locator]!
        .updateHeadline(idIntro, 'Renamed after the save');
    await tester.pumpAndSettle();
    await askToClose(tester, state, locator);
    expect(find.byKey(const Key('webwork-dirty-plain')), findsOneWidget,
        reason: 'the resolution is stored; only the rename is not');
    await cancel(tester);
  });

  testWidgets(
      'WONEPRPD57-W2: closing with an ordinary edit does not mention a '
      'resolution, and neither does a dialog given no history',
      (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    final locator = await raceOnIntro(tester, state);

    await askToClose(tester, state, locator);
    expect(find.byKey(const Key('webwork-dirty-plain')), findsOneWidget);
    expect(find.textContaining('you resolved'), findsNothing);
    await cancel(tester);

    final context = tester.element(find.byType(Scaffold).first);
    unawaited(showWebworkDirtyDialog(context, locator));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-dirty-plain')), findsOneWidget);
    await cancel(tester);
  });

  test('B14-11: the statement appears for exactly one of the four cases', () {
    // Decided as a function because three of the four combinations need a
    // scheduler or a sidecar store to reach through the widget, and a rule
    // whose branches can only be exercised by building half the app is a rule
    // with untested branches.
    //
    // Only a SECTION conflict in an UNTRACKED document needs saying. The other
    // three would be false statements, not merely noisy ones:
    //   - an annotation resolution is already on disk (the D11 store flushes);
    //   - a tracked document is carried by the next sync cycle;
    //   - and both at once, likewise.
    expect(
      webworkResolutionNeedsSave(isSectionConflict: true, isTracked: false),
      isTrue,
    );
    expect(
      webworkResolutionNeedsSave(isSectionConflict: true, isTracked: true),
      isFalse,
      reason: 'the loop carries it; the sync indicator is that surface',
    );
    expect(
      webworkResolutionNeedsSave(isSectionConflict: false, isTracked: false),
      isFalse,
      reason: 'resolveAnnotation goes through the store, which flushes',
    );
    expect(
      webworkResolutionNeedsSave(isSectionConflict: false, isTracked: true),
      isFalse,
    );
  });

  testWidgets('B14-10: the decision bar says so BEFORE the user confirms',
      (tester) async {
    // Before, not after: a consequence learned once you have already acted is
    // one you could not take into account. A snack bar after confirm would
    // also be consumed on display and missed by anyone resolving several.
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    await raceOnIntro(tester, state);

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-merge-needs-save')), findsOneWidget);
    expect(find.text('Saved with your next save'), findsOneWidget);
    // Still there while a side is being chosen, since the statement is about
    // the decision rather than about any particular answer to it.
    await tester.tap(find.byKey(const Key('webwork-merge-take-theirs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-merge-needs-save')), findsOneWidget);
  });

  testWidgets('B14-8: with no open tab BOTH affordances are disabled — the '
      'half that catches a drift the other way', (tester) async {
    // The two expressions have to agree in both directions. B14-2 and B14-7
    // pin "enabled without a host"; a change that dropped the active-tab test
    // would pass both of those and hand the user a Save button with nothing to
    // save. So this checks each affordance at its own breakpoint, in one case,
    // because the point is the AGREEMENT rather than either half.
    final state = buildState();
    addTearDown(state.dispose);
    expect(state.workspace.activeTab, isNull);

    phoneSurface(tester);
    await tester.pumpWidget(host(state));
    await tester.pump();
    expect(
      tester
          .widget<FloatingActionButton>(
              find.byKey(const Key('webwork-overlay-save')))
          .onPressed,
      isNull,
      reason: 'the phone overlay offers a save with no document open',
    );

    tester.view.physicalSize = const Size(1400, 900);
    await tester.pumpWidget(host(state));
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('webwork-action-save')))
          .onPressed,
      isNull,
      reason: 'the icon bar offers a save with no document open',
    );
  });
}
