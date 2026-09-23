/// woneprpc111 — the §5.4 frame list, and the jump it offers.
///
/// The item asked for "the D4rt stack mapped back to script source positions,
/// with a jump affordance". **There is no D4rt stack** — measured, and recorded
/// in `tom_webwork_scripts`' own suite beside this one — so what a run can
/// honestly state is the *parse* positions its analyzer already produced, and
/// nothing else. This file owns the other half: that those positions reach a
/// person, and that activating one moves the caret.
///
/// Writing it found the larger defect. `WebworkScriptResultPanel` had **no
/// production call site at all**: it was built in tests and nowhere else, so
/// §5.4's panel — run state, output, result, errors — was unreachable in the
/// product, and a jump between it and the editor was a jump between one widget
/// and a widget nobody built. §5.4 places the panel "inside the section frame,
/// below the editor", which makes it the body's, and that is where it now is.
///
/// The jump is a **direct call** rather than a request routed through the
/// controller, because the two are halves of one content view. The routed
/// version had a silent failure mode the direct one cannot have: addressing a
/// request needs the document's locator, which is null in every context with no
/// shell around it, so the editor would have ignored a jump with no diagnosis.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

const idRoot = '00000000-0000-4000-8000-0000000c1114';
const idScript = '00000000-0000-4000-8000-0000000c1115';

const program = '''
String main() {
  var a = 1;
  var b = 2;
  return 'x';
}''';

/// The document [buildState] opened — the shell indexes its documents by tab,
/// and every test below wants the object itself.
late WebworkDocument document;

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot);
  d.adoptSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    children: [WebworkChild(ref: WebworkRef(sectionId: idScript))],
  ));
  d.adoptSection(WebworkSection(
    id: idScript,
    headline: 'Tidy up',
    type: WebworkSectionType.script,
    content: {'language': 'dart', 'source': program},
  ));
  d.markClean();
  return d;
}

WebworkAppState buildState(FakeScriptHost host) {
  document = doc();
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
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

/// Completes the run in flight as a failure carrying [frames].
Future<void> completeFailure(
  WidgetTester tester,
  FakeScriptHost host, {
  required List<WebworkScriptFrame> frames,
  String message = 'Expected an identifier.',
}) async {
  host.pending!.complete(host.result(
    status: ScriptRunStatus.failed,
    error: WebworkScriptError(message, frames: frames, kind: 'parse'),
  ));
  await tester.pump();
  await tester.pump();
}

/// Runs the section from the §5.1 control and fails it.
Future<void> failWith(
  WidgetTester tester,
  FakeScriptHost host, {
  required List<WebworkScriptFrame> frames,
  String message = 'Expected an identifier.',
}) async {
  await tester.tap(find.byKey(const Key('webwork-action-script')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-script-run')));
  // Two pumps rather than `pumpAndSettle`: once a run is in flight the §5.4
  // panel shows a progress indicator, which animates for as long as the run
  // lasts — so there is nothing to settle to, and waiting for one is waiting
  // for the run to be over before asking whether it started.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await completeFailure(tester, host, frames: frames, message: message);
}

/// The caret offset in the §3.7 editor.
int caretOf(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const Key('webwork-script-source')))
    .controller!
    .selection
    .baseOffset;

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
  group('P1 the panel is somewhere a person can see it', () {
    testWidgets('WONEPRPC111-P1: the §5.4 panel renders under the editor '
        '[0923]', (tester) async {
      // The defect this file found. Before it, the panel had no call site: the
      // whole of §5.4 — state, output, result, errors — was built only by
      // tests.
      await pumpShell(tester);
      expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);
      // Nothing has run, so §5.4's panel renders nothing at all: an empty
      // panel that is always there is one the reader learns to skip.
      expect(find.textContaining('Failed after'), findsNothing);

      await failWith(tester, host, frames: const [
        WebworkScriptFrame(line: 2, column: 11),
      ]);

      expect(find.textContaining('Failed after'), findsOneWidget);
      // And it is *below* the editor, which is where §5.4 puts it.
      final editor =
          tester.getRect(find.byKey(const Key('webwork-script-source')));
      final frames =
          tester.getRect(find.byKey(const Key('webwork-script-frames')));
      expect(frames.top, greaterThan(editor.top));
    });

    testWidgets('WONEPRPC111-P2: every frame is listed, in order [0923]',
        (tester) async {
      await pumpShell(tester);
      await failWith(tester, host, frames: const [
        WebworkScriptFrame(line: 2, column: 11),
        WebworkScriptFrame(line: 3, column: 11),
      ]);

      expect(find.text('line 2:11'), findsOneWidget);
      expect(find.text('line 3:11'), findsOneWidget);
      expect(find.byKey(const Key('webwork-script-frame-0')), findsOneWidget);
      expect(find.byKey(const Key('webwork-script-frame-1')), findsOneWidget);
    });

    testWidgets('WONEPRPC111-P3: a failure with no position shows no frame '
        'list [0923]', (tester) async {
      // §5.4's "degrade to the message alone", which is the ordinary case: a
      // runtime throw has no position, because the interpreter tracks no
      // interpreted call stack. The message is still there.
      await pumpShell(tester);
      await failWith(tester, host,
          frames: const [], message: 'Bad state: boom');

      expect(find.textContaining('Bad state: boom'), findsOneWidget);
      expect(find.byKey(const Key('webwork-script-frames')), findsNothing);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('P2 activating a frame moves the caret', () {
    testWidgets(
        'WONEPRPC111-P4: the jump lands on the frame\'s line and column [0923]',
        (tester) async {
      // The DONE-WHEN, end to end: panel → editor, through the real body over
      // the real controller.
      await pumpShell(tester);
      await failWith(tester, host, frames: const [
        WebworkScriptFrame(line: 3, column: 7),
      ]);

      await tester.tap(find.byKey(const Key('webwork-script-frame-0')));
      await tester.pump();

      // `program` opens with a newline, so line 3 is `  var b = 2;`.
      final lines = program.split('\n');
      final expected =
          lines.take(2).fold<int>(0, (n, l) => n + l.length + 1) + 6;
      expect(caretOf(tester), expected);
      expect(program.substring(expected, expected + 1), 'b',
          reason: 'column 7 of `  var b = 2;` is the `b` — the assertion is '
              'about the character, not about an arithmetic coincidence');
    });

    testWidgets('WONEPRPC111-P5: the editor takes focus, so the caret is one '
        'you can type from [0923]', (tester) async {
      await pumpShell(tester);
      await failWith(tester, host, frames: const [
        WebworkScriptFrame(line: 2, column: 3),
      ]);

      final field = find.byKey(const Key('webwork-script-source'));
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      await tester.tap(find.byKey(const Key('webwork-script-frame-0')));
      await tester.pump();
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    });

    testWidgets('WONEPRPC111-P6: a line past the end of an edited source '
        'clamps [0923]', (tester) async {
      // The source can be edited between the run and the jump — that is the
      // ordinary way somebody responds to a parse error. Landing on the last
      // line beats doing nothing while the reader watches for a response.
      await pumpShell(tester);
      await failWith(tester, host, frames: const [
        WebworkScriptFrame(line: 99, column: 4),
      ]);

      await tester.tap(find.byKey(const Key('webwork-script-frame-0')));
      await tester.pump();

      expect(caretOf(tester), lessThanOrEqualTo(program.length));
      expect(caretOf(tester), greaterThan(0),
          reason: 'clamped to the last line, not silently ignored and not 0');
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('P3 a frame is offered only where it leads somewhere', () {
    testWidgets('WONEPRPC111-P7: a read-only body renders no panel, so no '
        'frame leads anywhere [0923]', (tester) async {
      // The D5 §5 merge pane draws three *historical* versions of one section,
      // each read-only. A panel in each would be three copies of one live
      // verdict, about none of the three — so the body renders none, and the
      // question of where a frame leads does not arise.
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
                  readOnly: true,
                ),
              ),
            ),
          ),
        ),
      ));

      unawaited(state.scripts.run(
        locator: 'a.webwork',
        document: document,
        section: section,
      ));
      await tester.pump();
      await completeFailure(tester, host, frames: const [
        WebworkScriptFrame(line: 2, column: 11),
      ]);

      // The source is there — §3.7 is an editor, and a merge pane shows one.
      expect(find.byKey(const Key('webwork-script-source')), findsOneWidget);
      // The panel is not, verdict and frames alike.
      expect(find.textContaining('Failed after'), findsNothing);
      expect(find.byKey(const Key('webwork-script-frames')), findsNothing);
    });
  });
}
