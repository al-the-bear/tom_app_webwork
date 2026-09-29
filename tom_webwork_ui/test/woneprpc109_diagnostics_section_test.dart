/// woneprpc109 — the Settings area's Diagnostics section.
///
/// D3 §7.1 makes the log device-local and puts its location in device settings,
/// which means the one thing a user needs from the shell is to be told where it
/// is. This section is a pointer, not a form: there is nothing here to edit,
/// because a §1.2 group is what a settings panel edits and the log's location
/// is not one.
///
/// The property worth a frame is **absence**. A build that keeps no log — the
/// browser, which has no rolling file to have — must show nothing at all,
/// because a section offering to reveal a file that cannot exist is worse than
/// no section.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

class _Log implements WebworkDiagnosticsLog {
  _Log(this.path, {this.failure});

  @override
  String path;

  @override
  String? failure;

  int reveals = 0;

  @override
  Future<void> reveal() async => reveals++;
}

WebworkAppState _state({WebworkDiagnosticsLog? log}) {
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
    diagnosticsLog: log,
  );
}

Widget _host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: SizedBox(
            width: 400,
            height: 900,
            child: WebworkSettingsPanel(),
          ),
        ),
      ),
    );

void main() {
  testWidgets('WONEPRPC109-S1: no log bound, no section [0923]',
      (tester) async {
    final state = _state();
    addTearDown(state.dispose);
    await tester.pumpWidget(_host(state));

    expect(find.byKey(const Key('webwork-settings-diagnostics')), findsNothing);
    // ...and the panel itself is there, so the absence above is evidence.
    expect(find.byKey(const Key('webwork-settings-panel')), findsOneWidget);
  });

  testWidgets('WONEPRPC109-S2: a log bound shows where it is and reveals it '
      '[0923]', (tester) async {
    final log = _Log('/tmp/x/logs/webwork.log');
    final state = _state(log: log);
    addTearDown(state.dispose);
    await tester.pumpWidget(_host(state));

    expect(
        find.byKey(const Key('webwork-settings-diagnostics')), findsOneWidget);
    expect(find.text('/tmp/x/logs/webwork.log'), findsOneWidget);
    expect(find.byKey(const Key('webwork-diagnostics-failure')), findsNothing);

    await tester.tap(find.byKey(const Key('webwork-diagnostics-reveal')));
    await tester.pumpAndSettle();
    expect(log.reveals, 1);
  });

  testWidgets('WONEPRPC109-S3: a stopped log says so, and stays visible '
      '[0923]', (tester) async {
    // Distinct from being absent: a build that keeps no log and a build whose
    // log has failed are different facts, and only the second is actionable.
    final log = _Log('/tmp/x/logs/webwork.log',
        failure: 'No space left on device');
    final state = _state(log: log);
    addTearDown(state.dispose);
    await tester.pumpWidget(_host(state));

    expect(
        find.byKey(const Key('webwork-settings-diagnostics')), findsOneWidget);
    expect(find.byKey(const Key('webwork-diagnostics-failure')), findsOneWidget);
    expect(find.textContaining('No space left on device'), findsOneWidget);
  });
}
