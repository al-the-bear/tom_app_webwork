/// woneqr50 item 7 — seam S25: a capability is **present in the standalone
/// root and absent when hosted in Forge, from the same code, with no fork.**
///
/// The capability is D34 §4.5's formula-backend choice in the Settings area.
/// Its section (`WebworkFormulaBackendSettingsSection`) is one widget in the
/// one settings registry (`WebworkSettingsPanel.deviceSections`) both hosts
/// render, and it shows itself only when the composition root handed the
/// state a `WebworkFormulaBackendChoice`. The standalone desktop root does
/// (`tom_webwork_app/lib/main.dart` chooses the process's backend before the
/// first frame). The Forge module forwards the choice its host gives it
/// (`WebworkForgeModule.formulaBackend`) and never makes one: the backend is
/// per process, so the host that owns the process — Webforge's root — decides,
/// and a module given none shows no section. So whether the capability exists
/// is a composition-root decision — the S25 mechanism — and the settings code
/// is the same object in both.
///
/// The test renders the shared panel both ways and reads the two roots'
/// source for the one line that differs.
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'e0500000-0000-4000-8000-000000000071';
const _section = Key('webwork-settings-formula-backend');

/// The standalone root's choice, as far as the Settings area can see it.
class _Choice implements WebworkFormulaBackendChoice {
  @override
  String get active => 'native';
  @override
  String get selected => 'native';
  @override
  Future<bool> select(String id) async => true;
}

/// A workspace state wired the way the standalone desktop root wires it, as
/// far as this capability goes: the shared controllers, plus the choice.
WebworkAppState _standaloneState() {
  final keys = WebworkKeyController(
    provider: TomMemoryKeyRegistry(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
    formulaBackend: _Choice(),
  );
}

Future<void> _showDeviceTab(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-settings-tab-device')));
  await tester.pumpAndSettle();
}

void main() {
  late Directory dir;
  late String bundle;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = tomWorkspaceZtmp().createTempSync('woneqr50-s25-');
    bundle = '${dir.path}/notes.webwork';
    final app = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
    await app.lifecycle.save(WebworkOpenDocument(
      locator: bundle,
      document: WebworkDocument.of(rootId: _idRoot, sections: [
        WebworkSection(
          id: _idRoot,
          headline: 'Notes',
          type: WebworkSectionType.container,
        ),
      ]),
    ));
    app.dispose();
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  testWidgets('WONEQR50-7a: the formula-backend section is present in the '
      'standalone root and absent in Forge, rendered by the same panel '
      '[1004]', (tester) async {
    // Standalone: the shared panel over the root's state.
    final standalone = _standaloneState();
    addTearDown(standalone.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WebworkAppScope(
          state: standalone,
          child: const WebworkSettingsPanel(),
        ),
      ),
    ));
    await _showDeviceTab(tester);
    expect(find.byKey(_section), findsOneWidget,
        reason: 'the standalone root offers the formula backend');

    // Forge: the module's config panel over a hosted document.
    final navigatorKey = GlobalKey<NavigatorState>();
    final shell = DefaultShellApi.withDefaults(
      fileSystemSeed: const {},
      appName: 'forge',
      navigatorKey: navigatorKey,
    );
    final module = WebworkForgeModule(navigatorKey: navigatorKey);
    (shell.modules as DefaultModuleRegistry).register(module);
    module.activate(shell);
    addTearDown(module.deactivate);
    await tester.runAsync(() async {
      await module.openDocument(bundle);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      home: Scaffold(
        body: Builder(builder: module.configPanels.single.builder),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(WebworkSettingsPanel), findsOneWidget,
        reason: 'Forge renders the standalone panel itself — no fork');
    await _showDeviceTab(tester);
    expect(find.byType(WebworkFormulaBackendSettingsSection), findsOneWidget,
        reason: 'the section is in the shared registry in Forge too');
    expect(find.byKey(_section), findsNothing,
        reason: 'a Forge-hosted state carries no formula-backend choice, so '
            'the same section is absent');
    expect(module.activeEditor.value!.app.formulaBackend, isNull);
  });

  test('WONEQR50-7b: the difference is one composition-root argument, and '
      'the Forge side neither chooses the backend nor declares settings code '
      'of its own [1004] [1104]', () {
    final repo = tomFindRepositoryRoot().path;
    final standaloneRoot =
        File('$repo/tom_webwork_app/lib/main.dart').readAsStringSync();
    expect(standaloneRoot, contains('formulaBackend: widget.formulaBackend'),
        reason: 'the standalone root is where the capability is switched on');
    final webforgeRoot =
        File('$repo/tom_webwork_webforge/lib/main.dart').readAsStringSync();
    expect(webforgeRoot, contains('selectWebworkFormulaBackend(device)'),
        reason: 'Webforge owns its process, so Webforge chooses the backend');

    final forgeSources = [
      for (final root in [
        '$repo/tom_webwork_forge/lib',
      ])
        if (Directory(root).existsSync())
          for (final file in Directory(root)
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart')))
            file,
    ];
    expect(forgeSources, isNotEmpty);
    final declaration = RegExp(
        r'^\s*(?:final\s+|abstract\s+|base\s+)*class\s+(\w*Settings\w*)',
        multiLine: true);
    for (final file in forgeSources) {
      final source = file.readAsStringSync();
      expect(source, isNot(contains('selectWebworkFormulaBackend(')),
          reason: '${file.path} chooses the process\'s backend in Forge, '
              'which is the host\'s choice');
      expect(declaration.allMatches(source).map((m) => m.group(1)), isEmpty,
          reason: '${file.path} declares settings UI of its own — a fork of '
              'the shared panel');
    }
  });
}
