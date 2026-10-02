/// woneprpc108 — the D33 §5.1 Run affordance and the §3.7 degraded editor, on
/// screen.
///
/// The controller suite beside this one pins what the shell *decides*; this one
/// pins what a person can see and press. The two properties worth pumping a
/// frame for are the ones a reader cannot check by inspection:
///
///  * **Absent vs disabled.** D32 §1.2 hides every script affordance when no
///    host is linked, because that is the S25 capability seam and nothing the
///    user does will open it. §5.1's `language` gate is the other kind — a body
///    field — so it disables and says which value would work.
///  * **The editor writes through the D2 §2.3 API.** A body that kept its own
///    buffer would look identical until somebody pressed undo.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

const idRoot = '00000000-0000-4000-8000-0000000c1084';
const idScript = '00000000-0000-4000-8000-0000000c1085';

WebworkDocument doc({String language = 'dart'}) {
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
      content: {'language': language, 'source': 'int main() => 1;'},
    ),
  ]);
  d.markClean();
  return d;
}

WebworkAppState buildState({
  WebworkScriptHost? host,
  WebworkDocument? document,
}) {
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
  // The one registration under test — the same call both composition roots
  // make, minus the four content packages this package may not name.
  state.registry.register(
    WebworkSectionType.script,
    (context, data) => WebworkScriptSectionBody(
      key: ValueKey(data.section.id),
      data: data,
    ),
  );
  state.workspace.openDocument(
    WebworkOpenDocument(locator: 'a.webwork', document: document ?? doc()),
  );
  state.workspace.openSection(locator: 'a.webwork', sectionId: idScript);
  return state;
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// Advances the frame while a run is in flight.
///
/// Not `pumpAndSettle`: once a run starts, the D33 §5.4 panel below the editor
/// shows a progress indicator, which animates for as long as the run lasts —
/// so there is nothing to settle to, and waiting for one is waiting for the
/// run to be over before asking whether it started.
Future<void> pumpRunning(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  // ───────────────────────────────────────────────────────────────────────
  group('R1 the §5.1 affordance', () {
    testWidgets('WONEPRPC108-W1: no host linked, no control at all [0923]',
        (tester) async {
      // D32 §1.2 — "every script-triggered affordance is hidden rather than
      // errored". This is the S25 capability seam, not a transient failure:
      // a disabled button would advertise something this build will never do.
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      expect(find.byKey(const Key('webwork-action-script')), findsNothing);
      // ...and the body still renders, because §3.7 is an editor, not a gate:
      // reading and editing a script never depended on being able to run it.
      expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);
    });

    testWidgets('WONEPRPC108-W2: a host linked, the control appears and runs '
        '[0923]', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final scriptHost = FakeScriptHost();
      final state = buildState(host: scriptHost);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      final button = find.byKey(const Key('webwork-action-script'));
      expect(button, findsOneWidget);
      expect(tester.widget<PopupMenuButton<WebworkScriptAction>>(button).enabled,
          isTrue);

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-script-run')), findsOneWidget);
      // Cancel is offered only while something is running.
      expect(find.byKey(const Key('webwork-script-cancel')), findsNothing);

      await tester.tap(find.byKey(const Key('webwork-script-run')));
      await pumpRunning(tester);
      expect(scriptHost.runs, hasLength(1));
      expect(scriptHost.runs.single.source.sectionId, idScript);
      expect(state.scripts.isRunning('a.webwork', idScript), isTrue);

      // Now it is, and the icon says so.
      await tester.tap(button);
      await pumpRunning(tester);
      expect(find.byKey(const Key('webwork-script-cancel')), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-script-cancel')));
      await pumpRunning(tester);
      expect(state.scripts.isRunning('a.webwork', idScript), isFalse);
    });

    testWidgets('WONEPRPC108-W3: a foreign language disables and says why '
        '[0923]', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final state = buildState(
        host: FakeScriptHost(),
        document: doc(language: 'python'),
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      final button = find.byKey(const Key('webwork-action-script'));
      final widget = tester.widget<PopupMenuButton<WebworkScriptAction>>(button);
      expect(widget.enabled, isFalse,
          reason: '§5.1 — disabled, because the language is a body field the '
              'user can change');
      expect(widget.tooltip, contains('python'));
    });

    testWidgets('WONEPRPC108-W4: a second run is refused on screen [0923]',
        (tester) async {
      // §5.5 — "refused with an 'already running' notice rather than queued".
      // Run therefore stays *enabled* during a run: a refusal the user can hear
      // beats a control that has quietly gone grey.
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final scriptHost = FakeScriptHost();
      final state = buildState(host: scriptHost);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const Key('webwork-action-script')));
        await pumpRunning(tester);
        await tester.tap(find.byKey(const Key('webwork-script-run')));
        await pumpRunning(tester);
      }

      expect(scriptHost.runs, hasLength(1));
      expect(find.byKey(const Key('webwork-script-notice')), findsOneWidget);
      expect(find.textContaining('already running'), findsOneWidget);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 the §3.7 degraded editor', () {
    testWidgets('WONEPRPC108-W5: typing writes through the D2 §2.3 API [0923]',
        (tester) async {
      // The property a hand-rolled buffer would fail: an edit is a *document*
      // mutation, so it is dirty, reversible, and visible to everything else
      // reading the section.
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final document = doc();
      final state = buildState(host: FakeScriptHost(), document: document);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      // The shell's own history, not a second one built here: a document has
      // one recorder, so a stack made beside it would displace the shell's and
      // the test would be checking a stack the app does not use.
      final undo = state.undoFor('a.webwork')!;

      await tester.enterText(
        find.byKey(const Key('webwork-script-source')),
        'int main() => 2;',
      );
      await tester.pump();

      expect(
          const WebworkScriptCodec()
              .scriptFromSection(document.sections[idScript]!)
              .source,
          'int main() => 2;');
      expect(document.dirty, isTrue);
      expect(document.sections[idScript]!.content['language'], 'dart',
          reason: 'only the source changed — the language survives an edit');

      await undo.undo();
      await tester.pump();
      expect(
          const WebworkScriptCodec()
              .scriptFromSection(document.sections[idScript]!)
              .source,
          'int main() => 1;');
      expect(
          tester
              .widget<TextField>(find.byKey(const Key('webwork-script-source')))
              .controller!
              .text,
          'int main() => 1;',
          reason: 'and the editor takes the body back, so an undo is visible '
              'rather than merely applied');
    });

    testWidgets('WONEPRPC108-W6: the §5.1 keyboard shortcut runs it [0923]',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final scriptHost = FakeScriptHost();
      final state = buildState(host: scriptHost);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      await tester.tap(find.byKey(const Key('webwork-script-source')));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await pumpRunning(tester);

      expect(scriptHost.runs, hasLength(1),
          reason: '§5.1 asks for a shortcut as well as the menu item, and it '
              'is scoped to the editor so it means "run the thing I am looking '
              'at"');
    });

    testWidgets('WONEPRPC108-W7: the gutter numbers every line [0923]',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final document = doc();
      document.updateContent(
        idScript,
        {'language': 'dart', 'source': 'void main() {\n  print(1);\n}'},
      );
      document.markClean();
      final state = buildState(host: FakeScriptHost(), document: document);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));

      for (final line in const ['1', '2', '3']) {
        expect(find.text(line), findsWidgets, reason: 'gutter line $line');
      }
      expect(find.text('4'), findsNothing,
          reason: 'three lines, three numbers');
    });

    testWidgets('WONEPRPC108-W8: a read-only body refuses to write [0923]',
        (tester) async {
      // What the D5 §5 merge view hands in for its base/ours/theirs panes. The
      // field stays *readable* — a merge pane whose content was hidden would
      // be worse than one that cannot be typed into.
      final document = doc();
      final scope = WebworkRenderScope(
        document: document,
        registry: WebworkContentViewRegistry(),
        resolver: (ref) => document.sections[ref.sectionId],
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WebworkScriptSectionBody(
            data: WebworkContentViewContext(
              scope: scope,
              section: document.sections[idScript]!,
              mode: WebworkViewMode.rendered,
              readOnly: true,
            ),
          ),
        ),
      ));

      final field = find.byKey(const Key('webwork-script-source'));
      expect(tester.widget<TextField>(field).readOnly, isTrue);
      expect(tester.widget<TextField>(field).controller!.text,
          'int main() => 1;');
      expect(document.dirty, isFalse);
    });
  });
}
