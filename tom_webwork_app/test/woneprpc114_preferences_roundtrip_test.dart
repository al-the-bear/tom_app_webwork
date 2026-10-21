/// woneprpc114 — the roaming `preferences` group, end to end.
///
/// The section suite in `tom_webwork_ui` pins what the widget does with a
/// controller. What it cannot see is the two joins on either side of it, and
/// both are this root's:
///
///  * the write path is bound here, because D3 §1.1 makes *where* settings
///    live a deployment decision — so "the edit survives a relaunch" is a
///    claim about this file and not about the panel;
///  * the theme is consumed here, by the `MaterialApp` **above** the shell, so
///    a panel that changes the controller and a root that reads a field of its
///    own would both be correct and the screen would never change.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-prefs-'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<WebworkAppState> launch(
    WidgetTester tester,
    TomSecretStore secrets,
  ) async {
    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: secrets,
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();
    return WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  }

  testWidgets('WONEPRPC114-R1: an edit made in the panel survives a relaunch '
      '[0923]', (tester) async {
    final secrets = TomInMemorySecretStore();

    final app = await launch(tester, secrets);
    expect(
      app.preferences.preferences.themeMode,
      WebworkThemeMode.system,
      reason:
          'the defaults, which are what a workspace with no container '
          'does',
    );

    expect(
      await app.preferences.apply(
        const WebworkRoamingPreferences(
          themeMode: WebworkThemeMode.dark,
          defaultCategories: ['zeta', 'alpha'],
        ),
      ),
      isTrue,
      reason:
          'the write path is bound by this root — a false here would mean '
          'the panel reported "applied, but not saved" on a build that can '
          'save perfectly well',
    );

    // A relaunch, read through a fresh settings object over the same directory
    // and the same keychain.
    final relaunched = await WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );
    await relaunched.hydrate();
    expect(relaunched.preferences.themeMode, WebworkThemeMode.dark);
    expect(relaunched.preferences.canonicalCategories, ['alpha', 'zeta']);
  });

  testWidgets('WONEPRPC114-R2: and the relaunched app adopts it without '
      'writing it back [0923]', (tester) async {
    final secrets = TomInMemorySecretStore();
    final seed = await WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );
    expect(
      await seed.persistPreferences(
        const WebworkRoamingPreferences(
          themeMode: WebworkThemeMode.light,
          defaultCategories: ['docs'],
        ),
      ),
      isTrue,
    );
    final container = File('${dir.path}/$webworkSettingsFileName');
    final before = container.readAsBytesSync();

    final app = await launch(tester, secrets);
    expect(app.preferences.preferences.themeMode, WebworkThemeMode.light);
    expect(app.preferences.preferences.canonicalCategories, ['docs']);

    // Adopted, not applied. Hydrating through the persisting path would author
    // a settings revision on every launch, so a user who never opened the
    // panel would still commit one — and on a shared location, a conflict —
    // purely by starting the app.
    expect(container.readAsBytesSync(), before);
  });

  testWidgets('WONEPRPC114-R3: the MaterialApp follows the controller [0923]', (
    tester,
  ) async {
    // The join the section suite cannot see. Before this the root held its own
    // field, so a panel that changed the controller would have been correct
    // and the screen would not have moved.
    final app = await launch(tester, TomInMemorySecretStore());
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );

    await app.preferences.apply(
      const WebworkRoamingPreferences(themeMode: WebworkThemeMode.dark),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });
}
