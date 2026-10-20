/// swd20 — Shell smoke tests (spec_app_shell §1): layout selection by shortest
/// side, the welcome pane on an empty workspace, and a document open surfacing
/// its root as a tab.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';

WebworkAppState buildState() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
}

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
    id: idRoot, headline: 'Root', type: WebworkSectionType.container),
  ]);
  return d;
}

/// A save handle for a document that has never been written.
WebworkOpenDocument opened(String locator) =>
    WebworkOpenDocument(locator: locator, document: doc());

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  group('layoutFor', () {
    test('a phone-width window (shortest side < 600) is the phone shell', () {
      expect(WebworkShell.layoutFor(const Size(400, 900)),
          WebworkLayoutMode.phone);
    });

    test('a tablet/desktop window is the desktop shell', () {
      expect(WebworkShell.layoutFor(const Size(1200, 800)),
          WebworkLayoutMode.desktop);
      // A rotated tablet keeps the desktop shell (shortest side still ≥ 600).
      expect(WebworkShell.layoutFor(const Size(1024, 768)),
          WebworkLayoutMode.desktop);
    });
  });

  testWidgets('empty workspace shows the welcome pane', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    expect(find.text('Open or create a document to begin.'), findsOneWidget);
  });

  testWidgets('opening a document surfaces its root as a tab', (tester) async {
    final state = buildState();
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));

    state.workspace.openDocument(opened('a.webwork'));
    await tester.pump();

    // The root headline appears as the tab label (and the welcome pane is gone).
    expect(find.text('Root'), findsWidgets);
    expect(find.text('Open or create a document to begin.'), findsNothing);
  });
}
