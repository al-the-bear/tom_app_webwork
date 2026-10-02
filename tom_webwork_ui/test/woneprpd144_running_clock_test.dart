/// woneprpd144 — the D33 §5.4 panel's elapsed time advances while a run is in
/// flight, and nothing keeps ticking once it is over.
///
/// The controller notifies when a run starts and ends, never on a clock, so a
/// panel that only rebuilt with its parent showed the elapsed time of the
/// moment the run began for as long as it lasted. The panel now reads a clock
/// on its own tick — and the second half matters as much: a periodic rebuild
/// that outlived its run would be invisible until somebody profiled, so these
/// tests count reads of the clock after the run has ended. (flutter_test also
/// fails any test that ends with a timer still pending.)
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;
import 'woneprpc108_script_surface_test.dart'
    show buildState, host, idScript, pumpRunning;

/// A clock the test moves, counting how often it is read.
class _Clock {
  Duration now = Duration.zero;
  int reads = 0;

  Duration read() {
    reads++;
    return now;
  }
}

Widget _panel(WebworkScriptRunState state, _Clock clock) => MaterialApp(
  home: Scaffold(
    body: WebworkScriptResultPanel(
      state: state,
      elapsed: clock.read,
      result: state == WebworkScriptRunState.running
          ? null
          : WebworkScriptResult(
              record: ScriptRunRecord.fromResolution(
                webworkResolveScriptPermissions(
                  profile: ScriptProfile.full,
                  settings: ScriptingPermissionSet.empty,
                  document: ScriptingPermissionSet.empty,
                ),
                runId: 'run-1',
                startedAt: DateTime.utc(2026, 10, 1),
                sourceHash: 'hash',
                status: ScriptRunStatus.ok,
                elapsed: const Duration(seconds: 2),
              ),
            ),
    ),
  ),
);

/// Advances [count] frames of 100 ms each. One long pump produces a single
/// frame however often a timer fires, so ticking is only visible frame by
/// frame — and so is a timer that should have stopped.
Future<void> _steps(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

String _label(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const Key('webwork-script-running-clock')))
    .data!;

void main() {
  testWidgets(
    'WONEPRPD144-1: the elapsed time advances with nothing else rebuilding',
    (tester) async {
      final clock = _Clock();
      await tester.pumpWidget(_panel(WebworkScriptRunState.running, clock));
      expect(_label(tester), 'Running… 0.0 s');

      clock.now = const Duration(milliseconds: 2300);
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        _label(tester),
        'Running… 2.3 s',
        reason: 'the panel reads the clock on its own tick',
      );

      clock.now = const Duration(seconds: 10);
      await tester.pump(const Duration(milliseconds: 150));
      expect(_label(tester), 'Running… 10.0 s');
    },
  );

  testWidgets(
    'WONEPRPD144-2: when the run ends, the clock is never read again',
    (tester) async {
      final clock = _Clock();
      await tester.pumpWidget(_panel(WebworkScriptRunState.running, clock));
      await _steps(tester, 10);
      expect(clock.reads, greaterThan(5), reason: 'it ticks while running');

      await tester.pumpWidget(_panel(WebworkScriptRunState.finished, clock));
      final after = clock.reads;
      await _steps(tester, 50);
      expect(
        clock.reads,
        after,
        reason: 'no timer survives the run to rebuild a finished panel',
      );
      expect(
        find.byKey(const Key('webwork-script-running-clock')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'WONEPRPD144-3: a panel removed while its run is in flight stops too',
    (tester) async {
      final clock = _Clock();
      await tester.pumpWidget(_panel(WebworkScriptRunState.running, clock));
      await _steps(tester, 5);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final after = clock.reads;
      await _steps(tester, 50);
      expect(clock.reads, after);
    },
  );

  testWidgets(
    'WONEPRPD144-4: through the section body, the clock runs while the run '
    'does and is gone when it finishes',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final scriptHost = FakeScriptHost();
      final state = buildState(host: scriptHost);
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-action-script')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-script-run')));
      await pumpRunning(tester);
      expect(
        find.byKey(const Key('webwork-script-running-clock')),
        findsOneWidget,
      );

      scriptHost.finish();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-script-running-clock')),
        findsNothing,
      );
      expect(
        state.scripts.stateFor('a.webwork', idScript),
        WebworkScriptRunState.finished,
      );
    },
  );
}
