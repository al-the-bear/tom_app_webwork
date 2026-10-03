/// woneqr15 — the Settings area's formula-backend section (D34 §4.5).
///
/// The choice is diagnostic and per process: absent where the build offers no
/// second backend, recorded for the next start where it does, and honest about
/// which backend the running session is still using.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

class _Choice implements WebworkFormulaBackendChoice {
  @override
  String active = 'native';

  @override
  String selected = 'native';

  bool recordable = true;

  @override
  Future<bool> select(String id) async {
    if (recordable) selected = id;
    return recordable;
  }
}

WebworkAppState _state({WebworkFormulaBackendChoice? choice}) {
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
    formulaBackend: choice,
  );
}

Widget _host(WebworkAppState state) => MaterialApp(
  home: WebworkAppScope(
    state: state,
    child: const Scaffold(
      body: SizedBox(width: 400, height: 1400, child: WebworkSettingsPanel()),
    ),
  ),
);

Future<void> _choose(WidgetTester tester, String id) async {
  await tester.ensureVisible(find.byKey(const Key('webwork-formula-backend')));
  await tester.tap(find.byKey(const Key('webwork-formula-backend')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('webwork-formula-backend-$id')).last);
  await tester.pumpAndSettle();
}

/// The section is on the Settings panel's "This device" tab (D4 §5).
Future<void> _toDevice(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-settings-tab-device')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEQR15-U1: no choice offered, no section', (tester) async {
    final state = _state();
    addTearDown(state.dispose);
    await tester.pumpWidget(_host(state));
    await _toDevice(tester);
    expect(find.byKey(const Key('webwork-settings-formula-backend')),
        findsNothing);
    expect(find.byKey(const Key('webwork-settings-panel')), findsOneWidget);
  });

  testWidgets('WONEQR15-U2: a choice is recorded for the next start',
      (tester) async {
    final choice = _Choice();
    final state = _state(choice: choice);
    addTearDown(state.dispose);
    await tester.pumpWidget(_host(state));
    await _toDevice(tester);
    expect(find.text('Native (default)'), findsOneWidget);
    expect(find.byKey(const Key('webwork-formula-backend-pending')),
        findsNothing);

    await _choose(tester, 'd4rt');
    expect(choice.selected, 'd4rt');
    expect(choice.active, 'native');
    expect(find.byKey(const Key('webwork-formula-backend-pending')),
        findsOneWidget);
  });

  testWidgets('WONEQR15-U3: a refused write is said', (tester) async {
    final choice = _Choice()..recordable = false;
    final state = _state(choice: choice);
    addTearDown(state.dispose);
    await tester.pumpWidget(_host(state));
    await _toDevice(tester);
    await _choose(tester, 'd4rt');
    expect(find.byKey(const Key('webwork-formula-backend-not-saved')),
        findsOneWidget);
  });
}
