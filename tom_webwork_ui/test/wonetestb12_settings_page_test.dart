/// wonetestb12 — Settings is a page in the editing area (D4 §5, W15); the
/// side panel and the phone's drawer show its contents.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAppState _app() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );
  addTearDown(app.dispose);
  return app;
}

Future<WebworkAppState> _pumpShell(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final app = _app();
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: app,
      child: const Scaffold(body: WebworkShell()),
    ),
  ));
  await tester.pumpAndSettle();
  return app;
}

Finder _inPane(Finder f) => find.descendant(
    of: find.byType(WebworkSettingsPanel), matching: f);

void main() {
  testWidgets('WONETESTB12-1: the Settings activity opens the page in the '
      'editing area and the side panel shows its contents [1013]',
      (tester) async {
    final app = await _pumpShell(tester, const Size(1600, 1000));
    await tester.tap(find.byKey(const Key('webwork-activity-settings')));
    await tester.pumpAndSettle();

    expect(app.workspace.activeItem, isA<WebworkSettingsTab>());
    expect(find.byType(WebworkSettingsPanel), findsOneWidget);
    expect(find.byType(WebworkSettingsContents), findsOneWidget);
    expect(
      tester.getRect(find.byType(WebworkSettingsPanel)).left,
      greaterThan(tester.getRect(find.byType(WebworkSettingsContents)).right),
      reason: 'the page is in the editing area, right of the side panel',
    );
    expect(find.text('Settings'), findsWidgets,
        reason: 'the tab is titled Settings');
  });

  testWidgets('WONETESTB12-2: a wide page lays the sections out in two '
      'columns; a narrow one in one [1013]', (tester) async {
    await _pumpShell(tester, const Size(1600, 1000));
    await tester.tap(find.byKey(const Key('webwork-activity-settings')));
    await tester.pumpAndSettle();
    expect(_inPane(find.byKey(const Key('webwork-settings-columns-synced'))),
        findsOneWidget);

    await _pumpShell(tester, const Size(800, 1000));
    await tester.tap(find.byKey(const Key('webwork-activity-settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-settings-columns-synced')),
        findsNothing);
  });

  testWidgets('WONETESTB12-3: a contents entry switches the tab and scrolls '
      'the page to its section [1013]', (tester) async {
    final app = await _pumpShell(tester, const Size(1000, 600));
    await tester.tap(find.byKey(const Key('webwork-activity-settings')));
    await tester.pumpAndSettle();

    final entry = find.byKey(const Key('webwork-settings-contents-formula'));
    await tester.scrollUntilVisible(
      entry,
      100,
      scrollable: find
          .descendant(
              of: find.byType(WebworkSettingsContents),
              matching: find.byType(Scrollable))
          .first,
    );
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(app.settingsNavigator.scope, WebworkSettingsScope.device);
    expect(app.settingsNavigator.pendingSection, isNull,
        reason: 'the page reached the section');
    final section = app.settingsNavigator.keyFor('formula').currentContext!;
    final box = section.findRenderObject()! as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    expect(top, lessThan(600), reason: 'the section is on screen');
  });

  testWidgets('WONETESTB12-4: there is one Settings page per window — '
      'opening it again reveals it [1013]', (tester) async {
    final app = await _pumpShell(tester, const Size(1600, 1000));
    app.workspace.openSettings();
    app.workspace.openSettings();
    await tester.pumpAndSettle();
    final count = app.workspace.panes
        .expand((p) => p.tabs)
        .whereType<WebworkSettingsTab>()
        .length;
    expect(count, 1);
  });

  test('WONETESTB12-5: the page is remembered with the layout and comes back '
      '[1013]', () {
    final workspace = WebworkWorkspaceController()..openSettings();
    final decoded = WebworkWorkspaceLayout.decode(
        jsonDecode(jsonEncode(workspace.layout.encode())));
    final restored = WebworkWorkspaceController()..restoreLayout([], decoded);
    expect(restored.activeItem, isA<WebworkSettingsTab>());
  });

  testWidgets('WONETESTB12-6: on a phone the drawer opens the page full '
      'screen [1013]', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = _app();
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(state: app, child: const WebworkPhoneShell()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-overlay-menu')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
        find.byKey(const Key('webwork-drawer-tab-settings')));
    await tester.tap(find.byKey(const Key('webwork-drawer-tab-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-settings-contents-synced')));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    expect(tester.getSize(find.byType(WebworkSettingsPanel)).width, 390);
  });
}
