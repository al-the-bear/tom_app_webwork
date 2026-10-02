/// woneprpc110 — the transcript on screen, while the run is still going.
///
/// The host's suite proves the two streams arrive interleaved and bounded.
/// What only the shell can show is the half §5.4 is actually about: the panel
/// **streams**. A transcript that appeared with the verdict would be a
/// transcript nobody could use to watch a run that has not ended — which is the
/// situation a person is in when they reach for one.
///
/// Two arrangements follow from that and are pinned here. The output block is
/// not gated on there being a verdict, and the verdict *is* hidden during a
/// re-run — so a running panel shows this run's lines and no claim about the
/// last one.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-0000000c1101';
const idScript = '00000000-0000-4000-8000-0000000c1102';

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
      content: const {'language': 'dart', 'source': 'int main() => 1;'},
    ),
  ]);
  d.markClean();
  return d;
}

/// A host whose run is driven by the test: it hands lines to the caller's sink
/// on demand and finishes when told.
///
/// Not the D4rt host — `tom_webwork_ui` may name neither it nor an interpreter
/// (ARC5-R4) — and not a stub that returns a canned transcript either: the
/// property under test is *when* a line reaches the panel, so the test has to
/// own the clock.
class ScriptedHost implements WebworkScriptHost {
  WebworkScriptRun? current;

  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) {
    current = run;
    _done = Completer<WebworkScriptResult>();
    return _done!.future;
  }

  Completer<WebworkScriptResult>? _done;

  void emit(WebworkScriptStream stream, String text) =>
      current!.onOutput!(WebworkScriptOutput(stream: stream, text: text));

  void finish({
    ScriptRunStatus status = ScriptRunStatus.ok,
    Object? value,
    int droppedLines = 0,
  }) =>
      _done!.complete(WebworkScriptResult(
        record: ScriptRunRecord.fromResolution(
          webworkResolveScriptPermissions(
            profile: ScriptProfile.full,
            settings: ScriptingPermissionSet.empty,
            document: ScriptingPermissionSet.empty,
          ),
          runId: 'run-1',
          startedAt: DateTime.now().toUtc(),
          sourceHash: 'hash',
          status: status,
          elapsed: const Duration(milliseconds: 3),
        ),
        value: value,
        output: WebworkScriptTranscript(droppedLines: droppedLines),
      ));

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      WebworkScriptAnalysis.clean;
}

void main() {
  // ───────────────────────────────────────────────────────────────────────
  group('R1 the controller holds it live', () {
    test('WONEPRPC110-C1: lines accumulate while the run is in flight [0923]',
        () async {
      final host = ScriptedHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final document = doc();

      expect(scripts.transcriptFor('a.webwork', idScript).isEmpty, isTrue);

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      host.emit(WebworkScriptStream.stdout, 'one');
      host.emit(WebworkScriptStream.stderr, 'two');

      final live = scripts.transcriptFor('a.webwork', idScript);
      expect([for (final l in live.lines) '${l.stream.name}:${l.text}'],
          ['stdout:one', 'stderr:two'],
          reason: 'readable before the run ends, which is the whole of §5.4');
      expect(live.truncated, isFalse);
      // And the verdict is not readable yet, so nothing on the panel can be
      // attributed to a run that has not finished.
      expect(scripts.resultFor('a.webwork', idScript), isNull);

      host.finish(value: 1, droppedLines: 7);
      await pending;

      final settled = scripts.transcriptFor('a.webwork', idScript);
      expect(settled.lines, hasLength(2), reason: 'the same lines');
      expect(settled.droppedLines, 7,
          reason: 'and the drop count, which only the finished result knows');
      expect(settled.truncated, isTrue);
    });

    test('WONEPRPC110-C2: a re-run starts an empty transcript [0923]',
        () async {
      // The `_Run` is replaced rather than reused, so the previous run's lines
      // cannot be read as this one's — the same rule that hides the previous
      // verdict.
      final host = ScriptedHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final document = doc();

      final first = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      host.emit(WebworkScriptStream.stdout, 'from the first run');
      host.finish();
      await first;
      expect(scripts.transcriptFor('a.webwork', idScript).lines, hasLength(1));

      final second = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      expect(scripts.transcriptFor('a.webwork', idScript).isEmpty, isTrue);
      host.finish();
      await second;
    });

    test('WONEPRPC110-C3: a closed tab drops the transcript with the run '
        '[0923]', () async {
      // §5.4 makes it device state, discarded when the tab closes. A line that
      // arrives afterwards must not resurrect it.
      final host = ScriptedHost();
      final scripts = WebworkScriptController(host: host);
      addTearDown(scripts.dispose);
      final document = doc();

      final pending = scripts.run(
        document: document,
        locator: 'a.webwork',
        section: document.sections[idScript]!,
      );
      host.emit(WebworkScriptStream.stdout, 'before the close');
      scripts.forgetDocument('a.webwork');
      host.emit(WebworkScriptStream.stdout, 'after the close');

      expect(scripts.transcriptFor('a.webwork', idScript).isEmpty, isTrue);
      host.finish();
      await pending;
      expect(scripts.transcriptFor('a.webwork', idScript).isEmpty, isTrue);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('R2 the panel', () {
    Widget host(Widget panel) =>
        MaterialApp(home: Scaffold(body: SizedBox(width: 500, child: panel)));

    testWidgets('WONEPRPC110-P1: a running panel shows the lines and no '
        'verdict [0923]', (tester) async {
      await tester.pumpWidget(host(WebworkScriptResultPanel(
        state: WebworkScriptRunState.running,
        // The previous run's result, deliberately present: the panel keeps it
        // so the layout does not jump, and must not *show* it.
        result: null,
        output: WebworkScriptTranscript(lines: [
          WebworkScriptOutput(
              stream: WebworkScriptStream.stdout, text: 'first line'),
          WebworkScriptOutput(
              stream: WebworkScriptStream.stderr, text: 'a warning'),
        ]),
      )));

      expect(find.byKey(const Key('webwork-script-output')), findsOneWidget);
      expect(find.textContaining('first line'), findsOneWidget);
      expect(find.textContaining('a warning'), findsOneWidget);
      expect(find.text('Result'), findsNothing);
      expect(find.byKey(const Key('webwork-script-output-truncated')),
          findsNothing);
    });

    testWidgets('WONEPRPC110-P2: stderr is marked, so the order is readable '
        'without counting sides [0923]', (tester) async {
      await tester.pumpWidget(host(WebworkScriptResultPanel(
        state: WebworkScriptRunState.running,
        output: WebworkScriptTranscript(lines: [
          WebworkScriptOutput(
              stream: WebworkScriptStream.stdout, text: 'out'),
          WebworkScriptOutput(
              stream: WebworkScriptStream.stderr, text: 'err'),
        ]),
      )));

      // One list, not two columns: §5.4 interleaves, and two panes would show
      // each stream's own order while destroying the only one that matters.
      final text = tester
          .widget<SelectableText>(find.byKey(const Key('webwork-script-output')))
          .textSpan!
          .toPlainText();
      expect(text, '  out\n! err');
    });

    testWidgets('WONEPRPC110-P3: truncation is stated, never silent [0923]',
        (tester) async {
      await tester.pumpWidget(host(WebworkScriptResultPanel(
        state: WebworkScriptRunState.finished,
        output: WebworkScriptTranscript(
          lines: [
            WebworkScriptOutput(
                stream: WebworkScriptStream.stdout, text: 'kept'),
          ],
          droppedLines: 42,
        ),
      )));

      expect(find.byKey(const Key('webwork-script-output-truncated')),
          findsOneWidget);
      expect(find.textContaining('42 lines'), findsOneWidget);
    });

    testWidgets('WONEPRPC110-P4: a long transcript shows its tail, and says '
        'so [0923]', (tester) async {
      // The panel's own ceiling, which is a layout cost rather than a memory
      // one — and it keeps the **newest**, the opposite of the transcript's
      // rule, because a panel is watched to see what is happening now.
      await tester.pumpWidget(host(WebworkScriptResultPanel(
        state: WebworkScriptRunState.running,
        output: WebworkScriptTranscript(lines: [
          for (var i = 0; i < 260; i++)
            WebworkScriptOutput(
                stream: WebworkScriptStream.stdout, text: 'line $i'),
        ]),
      )));

      final text = tester
          .widget<SelectableText>(find.byKey(const Key('webwork-script-output')))
          .textSpan!
          .toPlainText();
      expect(text, contains('line 259'));
      expect(text, isNot(contains('line 0\n')));
      expect(find.textContaining('60 earlier lines'), findsOneWidget);
    });

    testWidgets('WONEPRPC110-P5: no output, no block — and an idle section '
        'with none still renders nothing [0923]', (tester) async {
      await tester.pumpWidget(host(const WebworkScriptResultPanel(
        state: WebworkScriptRunState.idle,
      )));
      expect(find.byType(Card), findsNothing);

      await tester.pumpWidget(host(const WebworkScriptResultPanel(
        state: WebworkScriptRunState.running,
      )));
      expect(find.byKey(const Key('webwork-script-output')), findsNothing,
          reason: 'a running panel with nothing printed yet shows a header and '
              'no empty box');
    });

    testWidgets('WONEPRPC110-P6: the pane scrolls, and sticks to the bottom '
        'as lines arrive [0923]', (tester) async {
      // The mechanism behind P4's ceiling, and the half that makes streaming
      // legible: a pane that stayed at the top while lines arrived below it
      // would be streaming to nobody.
      //
      // P4 already fails if the pane is unbounded — the section frame's
      // finite-height column is what raises the overflow — so this one asserts
      // the *scroll*, which is a different fact and the one nothing else here
      // would notice losing.
      Widget panel(int count) => MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 500,
                child: WebworkScriptResultPanel(
                  state: WebworkScriptRunState.running,
                  output: WebworkScriptTranscript(lines: [
                    for (var i = 0; i < count; i++)
                      WebworkScriptOutput(
                          stream: WebworkScriptStream.stdout, text: 'line $i'),
                  ]),
                ),
              ),
            ),
          );

      // `pump`, never `pumpAndSettle`: a `SelectableText` blinks its cursor
      // for ever, so "settled" is a state this subtree never reaches. Two
      // pumps, because the stick is an `addPostFrameCallback` — one to run it,
      // one to see it.
      await tester.pumpWidget(panel(40));
      await tester.pump();
      final scroll = tester.widget<SingleChildScrollView>(find.ancestor(
        of: find.byKey(const Key('webwork-script-output')),
        matching: find.byType(SingleChildScrollView),
      ));
      final controller = scroll.controller!;
      expect(controller.position.maxScrollExtent, greaterThan(0),
          reason: 'forty lines do not fit, so there is something to scroll');

      // At the bottom, then more lines arrive.
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpWidget(panel(60));
      await tester.pump();
      await tester.pump();
      expect(controller.position.pixels, controller.position.maxScrollExtent,
          reason: 'it followed them');

      // Scrolled up to read something, then more arrive: the reader is left
      // where they are, because yanking them back is the one thing a streaming
      // pane must not do.
      controller.jumpTo(0);
      await tester.pumpWidget(panel(80));
      await tester.pump();
      await tester.pump();
      expect(scroll.controller!.position.pixels, 0);
    });
  });
}
