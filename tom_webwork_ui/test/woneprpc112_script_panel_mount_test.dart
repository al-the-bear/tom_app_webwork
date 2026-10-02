/// woneprpc112 — the §5.4 panel where a person can actually reach it.
///
/// The item's premise was that `WebworkScriptResultPanel` "exists, is exported
/// and is tested, and nothing in the shell renders it" — so the D32 §4.3.2
/// narrowing sentence had exactly one home and that home was off screen.
/// `woneprpc111` mounted the panel while fixing the jump; this suite is the
/// other half of the item, and it found three things the mount had wrong.
///
///  * **Where the panel may appear.** An *embed* carries the rooting document
///    rather than the section's own, so a cross-document embed would file (and
///    start) runs under the host's locator. A *read-only* body is the D5 §5
///    merge pane, which draws three historical versions of one section: three
///    panels, one live verdict, about none of the three. Both are now excluded
///    by the same predicate that gates §5.1's keyboard shortcut, because the
///    shortcut mis-fires for exactly the same reasons.
///  * **Where the collapse flag lives.** In the body's `State` it would have
///    been lost the moment a tab was dragged between panes (D4 §3.1), which
///    re-parents the subtree — a panel springing open because the user moved
///    the tab. It is device state on the controller, beside the run state it
///    annotates, so the two have one lifetime.
///  * **That none of it reaches the document.** §5.4 is emphatic: not
///    serialized, does not dirty, discarded when the tab closes.
library;


import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

const idRoot = '00000000-0000-4000-8000-0000000c1124';
const idScript = '00000000-0000-4000-8000-0000000c1125';
const program = 'int main() => 1;';

late WebworkDocument document;

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idScript))],
    ),
    WebworkSection(
      id: idScript,
      headline: 'Tidy up',
      type: WebworkSectionType.script,
      content: {'language': 'dart', 'source': program},
    ),
  ]);
  d.markClean();
  return d;
}

WebworkAppState buildState(FakeScriptHost host) {
  document = doc();
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
    ),
    keys: keys,
    scripts: WebworkScriptController(host: host),
  );
  state.registry.register(
    WebworkSectionType.script,
    (context, data) => WebworkScriptSectionBody(
      key: ValueKey(data.section.id),
      data: data,
    ),
  );
  state.workspace.openDocument(
    WebworkOpenDocument(locator: 'a.webwork', document: document),
  );
  state.workspace.openSection(locator: 'a.webwork', sectionId: idScript);
  return state;
}

Widget shell(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// A result whose record carries a document narrowing, or not.
WebworkScriptResult resultOf(
  FakeScriptHost host, {
  bool narrowed = false,
  ScriptRunStatus status = ScriptRunStatus.ok,
  Object? value,
}) =>
    WebworkScriptResult(
      record: ScriptRunRecord.fromResolution(
        webworkResolveScriptPermissions(
          profile: ScriptProfile.full,
          document: narrowed
              ? ScriptingPermissionSet.fromMap({
                  'full': {'dcliBridges': false},
                })
              : ScriptingPermissionSet.empty,
        ),
        runId: 'run-1',
        startedAt: DateTime.now().toUtc(),
        sourceHash: 'sha256:abc',
        status: status,
        elapsed: const Duration(milliseconds: 42),
      ),
      value: value,
    );

/// Presses Run from the §5.1 menu and leaves the run in flight.
Future<void> startRun(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-action-script')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-script-run')));
  // Not `pumpAndSettle`: a run in flight animates a progress indicator, so
  // there is nothing to settle to.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> finish(WidgetTester tester, WebworkScriptResult result,
    FakeScriptHost host) async {
  host.pending!.complete(result);
  await tester.pump();
  await tester.pump();
}

void main() {
  late FakeScriptHost host;
  late WebworkAppState state;

  setUp(() {
    host = FakeScriptHost();
    state = buildState(host);
  });
  tearDown(() => state.dispose());

  Future<void> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(shell(state));
  }

  // ───────────────────────────────────────────────────────────────────────
  group('M1 the verdict, and the sentence that had nowhere to be read', () {
    testWidgets('WONEPRPC112-M1: a section that has never been run shows no '
        'panel [0923]', (tester) async {
      await pumpShell(tester);
      expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);
      expect(find.textContaining('Succeeded'), findsNothing);
      expect(find.textContaining('Failed'), findsNothing);
    });

    testWidgets('WONEPRPC112-M2: a finished run states the verdict and the '
        'elapsed time [0923]', (tester) async {
      await pumpShell(tester);
      await startRun(tester);
      await finish(tester, resultOf(host, value: 7), host);

      expect(find.textContaining('Succeeded in 42 ms'), findsOneWidget);
      expect(find.textContaining('7'), findsWidgets);
    });

    testWidgets('WONEPRPC112-M3: under a narrowing document the withholding '
        'sentence is on screen [0923]', (tester) async {
      // The item's WHY, and the whole reason the mount mattered: until this
      // passed, "the narrowing is visible" was true of a widget test and of
      // nothing else.
      await pumpShell(tester);
      await startRun(tester);
      await finish(tester, resultOf(host, narrowed: true, value: 1), host);

      expect(find.textContaining('withholds dcliBridges'), findsOneWidget);
      expect(find.textContaining('for full scripts'), findsOneWidget);
    });

    testWidgets('WONEPRPC112-M4: re-running keeps the panel and drops the old '
        'verdict [0923]', (tester) async {
      await pumpShell(tester);
      await startRun(tester);
      await finish(tester, resultOf(host, value: 7), host);
      expect(find.textContaining('Succeeded in 42 ms'), findsOneWidget);

      await startRun(tester);
      // The panel is still there — the layout does not jump…
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.textContaining('Running'), findsOneWidget);
      // …and the previous verdict is not attributed to the run now going.
      expect(find.textContaining('Succeeded in 42 ms'), findsNothing);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('M2 Cancel is offered exactly while there is something to cancel', () {
    testWidgets('WONEPRPC112-M5: offered while running, absent once finished '
        '[0923]', (tester) async {
      await pumpShell(tester);
      await startRun(tester);
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);

      await finish(tester, resultOf(host, value: 1), host);
      expect(find.widgetWithText(TextButton, 'Cancel'), findsNothing);
    });

    testWidgets('WONEPRPC112-M6: pressing it ends the run [0923]',
        (tester) async {
      await pumpShell(tester);
      await startRun(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      await tester.pump();

      expect(state.scripts.isRunning('a.webwork', idScript), isFalse);
      expect(find.textContaining('Cancelled after'), findsOneWidget);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('M3 the transcript arrives through the mount', () {
    testWidgets('WONEPRPC112-M7: a line printed mid-run is on screen before '
        'the verdict is [0923]', (tester) async {
      // §5.4 streams rather than buffering, and the mount is what hands the
      // live transcript over. Asserting it after the run would pass for a
      // mount that only showed a settled one.
      await pumpShell(tester);
      await startRun(tester);

      host.runs.single.onOutput!(WebworkScriptOutput(
        stream: WebworkScriptStream.stdout,
        text: 'halfway through',
      ));
      await tester.pump();

      expect(find.textContaining('halfway through'), findsOneWidget);
      expect(find.textContaining('Succeeded'), findsNothing,
          reason: 'the output block is the one part of the body not gated on '
              'there being a verdict');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('M4 the collapse flag is device state, and survives the right things',
      () {
    Finder collapse() => find.byTooltip('Collapse');

    testWidgets('WONEPRPC112-M8: collapsing hides the body and survives a '
        'rebuild [0923]', (tester) async {
      await pumpShell(tester);
      await startRun(tester);
      await finish(tester, resultOf(host, value: 7), host);
      expect(find.textContaining('Succeeded in 42 ms'), findsOneWidget);

      await tester.tap(collapse());
      await tester.pump();
      // The *body* goes — here, the Result block. The headline deliberately
      // stays: a collapsed panel still says how the run ended, which is what
      // makes collapsing it a reasonable thing to do.
      expect(find.text('Result'), findsNothing);
      expect(find.textContaining('Succeeded in 42 ms'), findsOneWidget);
      expect(find.byTooltip('Expand'), findsOneWidget);

      // A plain rebuild.
      await tester.pumpWidget(shell(state));
      await tester.pump();
      expect(find.byTooltip('Expand'), findsOneWidget);
    });

    testWidgets('WONEPRPC112-M9: and survives the body being rebuilt from '
        'scratch — a tab dragged between panes [0923]', (tester) async {
      // D4 §3.1 lets a tab move between panes, which re-parents the subtree
      // and takes its `State` with it. Held in the body, the flag would spring
      // open because the user moved the tab; a fresh `State` over the same
      // controller is that situation without a drag gesture.
      await pumpShell(tester);
      await startRun(tester);
      await finish(tester, resultOf(host, value: 7), host);
      await tester.tap(collapse());
      await tester.pump();

      expect(state.scripts.expandedFor('a.webwork', idScript), isFalse);

      final section = document.sections[idScript]!;
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: Scaffold(
            body: SizedBox(
              height: 600,
              child: WebworkScriptSectionBody(
                // A different key, so Flutter builds a new State rather than
                // re-using the one the shell had.
                key: const ValueKey('moved'),
                data: WebworkContentViewContext(
                  scope: state.renderScopeFor(document),
                  section: section,
                  mode: WebworkViewMode.rendered,
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      expect(find.byTooltip('Expand'), findsOneWidget,
          reason: 'still collapsed, in a State that has never seen the tap');
    });

    testWidgets('WONEPRPC112-M10: none of it reaches the document [0923]',
        (tester) async {
      await pumpShell(tester);
      final before = Map<String, Object?>.from(
          document.sections[idScript]!.content);
      await startRun(tester);
      await finish(tester, resultOf(host, value: 7), host);
      await tester.tap(collapse());
      await tester.pump();

      expect(document.sections[idScript]!.content, before,
          reason: '§5.4 — not serialized into `content`');
      expect(document.dirty, isFalse,
          reason: '§5.4 — running and collapsing do not dirty a document');
    });

    testWidgets('WONEPRPC112-M11: closing the document discards it [0923]',
        (tester) async {
      await pumpShell(tester);
      await startRun(tester);
      await finish(tester, resultOf(host, value: 7), host);
      await tester.tap(collapse());
      await tester.pump();
      expect(state.scripts.expandedFor('a.webwork', idScript), isFalse);

      state.workspace.closeDocument('a.webwork');
      await tester.pump();

      expect(state.scripts.expandedFor('a.webwork', idScript), isTrue,
          reason: '§5.4 — device state is discarded when the tab closes, and '
              'the collapse flag has the same lifetime as the verdict it '
              'annotates rather than one of its own');
      expect(state.scripts.resultFor('a.webwork', idScript), isNull);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('M5 the panel appears only in the section\'s own live editor', () {
    testWidgets('WONEPRPC112-M12: an embedded section renders no panel and no '
        'shortcut [0923]', (tester) async {
      // An embed carries the *rooting* document, so a cross-document embed
      // would file its run state — and start its runs — under the host's
      // locator. Excluded by depth, which is the fact that says "this is not
      // the section's own frame".
      await pumpShell(tester);
      await startRun(tester);
      await finish(tester, resultOf(host, value: 7), host);
      expect(find.textContaining('Succeeded in 42 ms'), findsOneWidget);

      final section = document.sections[idScript]!;
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: Scaffold(
            body: SizedBox(
              height: 600,
              child: WebworkScriptSectionBody(
                data: WebworkContentViewContext(
                  scope: state.renderScopeFor(document),
                  section: section,
                  mode: WebworkViewMode.rendered,
                  // Depth alone, so it is depth being tested and not the
                  // read-only flag `embed()` also sets.
                  depth: 1,
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);
      expect(find.textContaining('Succeeded in 42 ms'), findsNothing);
    });

    testWidgets('WONEPRPC112-M14: a read-only body renders no panel either '
        '[0923]', (tester) async {
      // The predicate's other clause, and a different wrong. The D5 §5 merge
      // pane draws three historical versions of one section, each read-only:
      // a panel in each would be three copies of one live verdict, about none
      // of the three versions shown.
      await pumpShell(tester);
      await startRun(tester);
      await finish(tester, resultOf(host, value: 7), host);
      expect(find.textContaining('Succeeded in 42 ms'), findsOneWidget);

      final section = document.sections[idScript]!;
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: Scaffold(
            body: SizedBox(
              height: 600,
              child: WebworkScriptSectionBody(
                data: WebworkContentViewContext(
                  scope: state.renderScopeFor(document),
                  section: section,
                  mode: WebworkViewMode.rendered,
                  // Depth 0, so it is the read-only flag being tested and not
                  // the depth clause M12 already covers.
                  readOnly: true,
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);
      expect(find.textContaining('Succeeded in 42 ms'), findsNothing);
    });

    testWidgets('WONEPRPC112-M13: the §5.1 shortcut is inert there too [0923]',
        (tester) async {
      // The same predicate gates both, because the shortcut mis-fires for the
      // same reason the panel mis-reports: it would run the embedded section
      // against whatever document happens to be hosting the view.
      final section = document.sections[idScript]!;
      await tester.pumpWidget(MaterialApp(
        home: WebworkAppScope(
          state: state,
          child: Scaffold(
            body: SizedBox(
              height: 600,
              child: WebworkScriptSectionBody(
                data: WebworkContentViewContext(
                  scope: state.renderScopeFor(document),
                  section: section,
                  mode: WebworkViewMode.rendered,
                  depth: 1,
                ),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.byKey(const Key('webwork-script-source')));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(host.runs, isEmpty);
    });
  });
}
