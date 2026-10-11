/// woneprpb30 — the D33 §5.4 result panel, and the D32 §4.3.2 sentence on it.
///
/// The panel is the only place a person ever sees the narrowing, so this suite
/// tests the two halves of "visible, not silent" as *separate* claims, because
/// they fail separately:
///
///  * a narrowed run shows the sentence — the half §4.3.2 asks for;
///  * an un-narrowed run shows **nothing**, not an empty section — the half
///    that decides whether anyone still reads the panel by the time it matters.
///    A row that is permanently present and permanently blank is a row the eye
///    learns to skip, and it is the one row §4.3.2 requires the eye to catch.
///
/// The wording itself is not asserted here beyond the substring: it is minted
/// in `tom_webwork_core` by `webworkDocumentNarrowingSummary`, guarded by the
/// vocabulary seam, and settled in core's own suite. What this file owns is
/// that the panel shows what core said, unedited.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

ScriptRunRecord recordOf({
  bool narrowed = false,
  ScriptRunStatus status = ScriptRunStatus.ok,
  int mutationCount = 0,
}) =>
    ScriptRunRecord.fromResolution(
      webworkResolveScriptPermissions(
        profile: ScriptProfile.full,
        document: narrowed
            ? ScriptingPermissionSet.fromMap({
                'full': {'dcliBridges': false},
              })
            : ScriptingPermissionSet.empty,
      ),
      runId: 'run-1',
      startedAt: DateTime.utc(2026, 9, 5, 12),
      sourceHash: 'sha256:abc',
      status: status,
      elapsed: const Duration(milliseconds: 240),
      mutationCount: mutationCount,
    );

WebworkScriptResult resultOf({
  bool narrowed = false,
  ScriptRunStatus status = ScriptRunStatus.ok,
  Object? value,
  WebworkScriptError? error,
  int mutationCount = 0,
}) =>
    WebworkScriptResult(
      record: recordOf(
          narrowed: narrowed, status: status, mutationCount: mutationCount),
      value: value,
      error: error,
    );

Future<void> pump(
  WidgetTester tester, {
  required WebworkScriptRunState state,
  WebworkScriptResult? result,
  Duration Function()? elapsed,
  VoidCallback? onCancel,
}) =>
    tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WebworkScriptResultPanel(
          state: state,
          result: result,
          elapsed: elapsed,
          onCancel: onCancel,
          onExpandedChanged: (_) {},
        ),
      ),
    ));

void main() {
  group('woneprpb30 — narrowing on the §5.4 panel', () {
    testWidgets(
        'WONEPRPB30-15: a run under a narrowing document states what the '
        'document withholds [0905]', (tester) async {
      await pump(
        tester,
        state: WebworkScriptRunState.finished,
        result: resultOf(narrowed: true, value: 7),
      );

      expect(find.textContaining('withholds the shell and file commands'), findsOneWidget);
      // The sentence names the profile too, because a document narrows per
      // profile: "withholds dcliBridges" without "for full scripts" would be
      // true of a document that only narrowed agent runs.
      expect(find.textContaining('for full scripts'), findsOneWidget);
    });

    testWidgets(
        'WONEPRPB30-16: a run under a document that withheld nothing shows no '
        'notice at all — not an empty one [0905]', (tester) async {
      await pump(
        tester,
        state: WebworkScriptRunState.finished,
        result: resultOf(value: 7),
      );

      // The panel is there (the run happened and succeeded)…
      expect(find.textContaining('Succeeded'), findsOneWidget);
      // …and carries no narrowing row, empty or otherwise.
      expect(find.textContaining('withholds'), findsNothing);
      expect(find.byIcon(Icons.info_outline), findsNothing);
    });

    testWidgets(
        'WONEPRPB30-17: the notice is stated as information, not as a warning '
        '[0905]', (tester) async {
      // D-D32-5, in pixels: the document withholding a path is a choice its
      // author made. An alarm colour would tell the reader something went
      // wrong when nothing did, and the run in this test succeeded.
      await pump(
        tester,
        state: WebworkScriptRunState.finished,
        result: resultOf(narrowed: true, value: 7),
      );

      expect(find.byIcon(Icons.info_outline), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_outlined), findsNothing);
      expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    });

    testWidgets(
        'WONEPRPB30-18: a narrowed run that failed shows both the failure and '
        'the notice, and does not conflate them [0905]', (tester) async {
      // The whole point of the todo: a script failing for a reason the user
      // chose has to be distinguishable from one failing for a reason they did
      // not. So both statements appear, separately, and the notice does not
      // claim to be the cause.
      await pump(
        tester,
        state: WebworkScriptRunState.finished,
        result: resultOf(
          narrowed: true,
          status: ScriptRunStatus.failed,
          // No frames: an undefined name is a *resolution* failure, which
          // the parser accepts and the interpreter reports with no position
          // at all — so the panel has a message and nothing to jump to.
          error: const WebworkScriptError('Undefined name "sh"'),
        ),
      );

      expect(find.textContaining('Failed'), findsOneWidget);
      expect(find.textContaining('Undefined name "sh"'), findsOneWidget);
      expect(find.textContaining('withholds the shell and file commands'), findsOneWidget);
      expect(find.text('No changes were applied.'), findsOneWidget);
    });
  });

  group('woneprpb30 — what else the panel must say', () {
    testWidgets(
        'WONEPRPB30-19: every ending but ok states that no changes were '
        'applied (§5.6) [0905]', (tester) async {
      // A fact about the *status*, not about the mutation count: the rollback
      // already happened inside the group, so a run that applied fifty writes
      // and then threw applied none of them. The fixture says fifty precisely
      // to make a count-based implementation fail here.
      for (final status in [
        ScriptRunStatus.failed,
        ScriptRunStatus.cancelled,
        ScriptRunStatus.timedOut,
      ]) {
        await pump(
          tester,
          state: WebworkScriptRunState.finished,
          result: resultOf(status: status, mutationCount: 50),
        );
        expect(find.text('No changes were applied.'), findsOneWidget,
            reason: 'status $status must state the rollback plainly');
      }

      await pump(
        tester,
        state: WebworkScriptRunState.finished,
        result: resultOf(mutationCount: 50),
      );
      expect(find.text('No changes were applied.'), findsNothing);
    });

    testWidgets(
        'WONEPRPB30-20: a section that has never been run renders nothing '
        '[0905]', (tester) async {
      // §5.4 puts the panel inside the section frame, under the editor. A
      // permanently-present "Idle" card would cost every script section a
      // block of vertical space to say that nothing has happened.
      await pump(tester, state: WebworkScriptRunState.idle);
      expect(find.byType(Card), findsNothing);
      expect(find.byType(Text), findsNothing);
    });

    testWidgets(
        'WONEPRPB30-21: a run in flight hides the previous verdict but keeps '
        'the panel [0905]', (tester) async {
      // Keeping the panel avoids a layout jump on every re-run; hiding the
      // verdict avoids attributing the old outcome to the run now going.
      await pump(
        tester,
        state: WebworkScriptRunState.running,
        result: resultOf(status: ScriptRunStatus.failed),
        elapsed: () => const Duration(milliseconds: 1500),
        onCancel: () {},
      );

      expect(find.textContaining('Running…'), findsOneWidget);
      expect(find.textContaining('1.5 s'), findsOneWidget);
      expect(find.textContaining('Failed'), findsNothing);
      expect(find.text('Cancel'), findsOneWidget);
    });

    testWidgets(
        'WONEPRPB30-22: no Cancel control when the caller holds no token '
        '[0905]', (tester) async {
      // A button that cannot cancel is worse than no button: it is pressed
      // once, does nothing, and teaches that the panel's controls are decor.
      await pump(
        tester,
        state: WebworkScriptRunState.running,
        elapsed: () => const Duration(milliseconds: 300),
      );
      expect(find.text('Cancel'), findsNothing);
    });

    testWidgets(
        'WONEPRPB30-23: an unavailable host reports the build, and reports no '
        'narrowing [0905]', (tester) async {
      // §1.2 hides the Run affordance when no host is linked, so this state is
      // a wiring fault. It deliberately carries no narrowing notice: nothing
      // ran, so nothing was resolved, and there is nothing about this document
      // to report.
      await pump(
        tester,
        state: WebworkScriptRunState.finished,
        result: WebworkScriptResult(
          record: recordOf(narrowed: true, status: ScriptRunStatus.unavailable),
        ),
      );

      expect(find.textContaining('not available'), findsOneWidget);
      expect(find.textContaining('withholds'), findsNothing);
    });
  });
}
