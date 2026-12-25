/// woneqr41 — the desktop root wires D4 §5's two Settings tabs: "This device"
/// to `device.webwork.yaml` (the device theme, the layout reset) and "My
/// settings" to the container (the token keeper).
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

Directory _scratch() {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  return (Directory(
    '${dir.path}/ztmp/woneqr41',
  )..createSync(recursive: true)).createTempSync('app-');
}

TomDeviceSettings _device(Directory dir) => TomDeviceSettings(
  locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
  storage: const TomLocalFileSystemStorage(),
);

Future<void> _boot(WidgetTester tester, Directory dir) async {
  await tester.pumpWidget(
    WebworkApp(
      key: UniqueKey(),
      auditLog: AgentMemoryAuditLog(),
      aiTransports: (_) => const [],
      secrets: TomInMemorySecretStore(),
      dataDirectory: dir.path,
    ),
  );
  await tester.pumpAndSettle();
}

WebworkAppState _app(WidgetTester tester) =>
    WebworkAppState.of(tester.element(find.byType(WebworkShell)));

void main() {
  testWidgets(
    'WONEQR41-B15: This device names the root\'s device file, and a device '
    'theme is written there and applied over the synced one [1003]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      await _boot(tester, dir);
      final app = _app(tester);

      expect(app.device.location, '${dir.path}/${WebworkDeviceKeys.fileName}');
      expect(app.device.persistThemeOverride, isNotNull);

      final landed = await tester.runAsync(
        () => app.device.applyThemeOverride(WebworkThemeMode.dark),
      );
      expect(landed, isTrue);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(app.preferences.preferences.themeMode, WebworkThemeMode.system);

      final device = _device(dir);
      await tester.runAsync(device.load);
      expect(device.appearanceThemeMode, WebworkThemeMode.dark);
    },
  );

  testWidgets(
    'WONEQR41-B16: the layout reset removes the four layout keys from the '
    'device file and keeps the rest [1003]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      final seed = _device(dir);
      await tester.runAsync(() async {
        await seed.load();
        seed
          ..sidePanelWidth = 420
          ..overlayClusterCorner = 'topLeft'
          ..overlayClusterArrangement = 'row'
          ..cacheQuotaBytes = 3 << 20;
        await seed.save();
      });

      await _boot(tester, dir);
      final app = _app(tester);
      // The side panel width stored before the area layout is the Documents
      // area's left panel width now.
      expect(app.areaLayout.leftWidth, 420);

      app.areaLayout.resetLayout();
      final cleared = await tester.runAsync(app.layoutPersistence.reset);
      expect(cleared, isTrue);
      await tester.runAsync(app.areaLayout.flushed);
      expect(
        app.areaLayout.leftWidth,
        TomAreaLayoutController.defaultSideWidth,
      );
      expect(app.workspace.overlayCorner, WebworkOverlayCorner.bottomRight);

      final device = _device(dir);
      await tester.runAsync(device.load);
      for (final key in WebworkDeviceKeys.layoutKeys) {
        expect(device[key], isNull, reason: key);
      }
      expect(device.cacheQuotaBytes, 3 << 20);
      expect(device.settingsKeyHandle, isNotNull);
    },
  );

  testWidgets(
    'WONEQR41-B17: the token keeper is the root\'s token source — a token '
    'kept is listed without its secret and revoked from the session and '
    'the container [1003]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      await _boot(tester, dir);
      final keeper = _app(tester).tokens;
      expect(keeper, isA<WebworkAppTokenSource>());
      keeper as WebworkAppTokenSource;

      final stored = await tester.runAsync(
        () => keeper.storeToken(
          const TomToken(host: 'github.com', secret: 's3', account: 'me'),
        ),
      );
      expect(stored, isTrue);
      expect(await tester.runAsync(keeper.listTokens), const [
        TomTokenListing(host: 'github.com', account: 'me'),
      ]);

      expect(
        await tester.runAsync(() => keeper.revokeToken('github.com')),
        isTrue,
      );
      expect(
        await tester.runAsync(() => keeper.tokenFor('github.com')),
        isNull,
      );
      expect(await tester.runAsync(keeper.listTokens), isEmpty);
    },
  );
}
