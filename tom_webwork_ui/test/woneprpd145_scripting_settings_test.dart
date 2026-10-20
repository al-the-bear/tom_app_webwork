/// woneprpd145 — the D3 §1.2 `scripting` ceiling is editable per profile from
/// the settings panel, only ever withholds, reaches the next run, and a
/// refused write says so.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

WebworkAppState _state({
  WebworkScriptHost? host,
  Future<bool> Function(ScriptingPermissionSet)? persist,
  ScriptingPermissionSet settings = ScriptingPermissionSet.empty,
}) {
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
    scripts: WebworkScriptController(
      host: host,
      persistSettings: persist,
      settings: settings,
    ),
  );
}

Future<void> _show(WidgetTester tester, WebworkAppState state) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(
          body: SingleChildScrollView(child: WebworkScriptingSettingsSection()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

CheckboxListTile _box(WidgetTester tester, String key) =>
    tester.widget<CheckboxListTile>(find.byKey(Key(key)));

void main() {
  testWidgets('WONEPRPD145-U1: absent when no script host is linked', (
    tester,
  ) async {
    final state = _state();
    addTearDown(state.dispose);
    await _show(tester, state);
    expect(find.byKey(const Key('webwork-settings-scripting')), findsNothing);
  });

  testWidgets(
    'WONEPRPD145-U2: each profile shows its defaults, and what a profile '
    'lacks cannot be switched on',
    (tester) async {
      final state = _state(host: FakeScriptHost());
      addTearDown(state.dispose);
      await _show(tester, state);

      for (final name in ['dcliBridges', 'agentsApi', 'allowSave']) {
        final full = _box(tester, 'webwork-scripting-full-$name');
        expect(full.value, isTrue, reason: 'full has $name by default');
        expect(full.onChanged, isNotNull);
        final agent = _box(tester, 'webwork-scripting-agent-$name');
        expect(agent.value, isFalse);
        expect(
          agent.onChanged,
          isNull,
          reason: 'a setting can withhold, never add',
        );
      }
      expect(
        find.textContaining(
          'keeps an agent\'s script from starting '
          'another agent',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('at most 30'), findsOneWidget);
      expect(find.textContaining('at most 10'), findsOneWidget);
    },
  );

  testWidgets(
    'WONEPRPD145-U3: withholding is applied, persisted, and is what a run '
    'resolves against',
    (tester) async {
      final written = <ScriptingPermissionSet>[];
      final host = FakeScriptHost();
      final state = _state(
        host: host,
        persist: (set) async {
          written.add(set);
          return true;
        },
      );
      addTearDown(state.dispose);
      await _show(tester, state);

      await tester.tap(
        find.byKey(const Key('webwork-scripting-full-dcliBridges')),
      );
      await tester.enterText(
        find.byKey(const Key('webwork-scripting-agent-timeout')),
        '4',
      );
      await tester.tap(find.byKey(const Key('webwork-scripting-apply')));
      await tester.pumpAndSettle();

      final expected = ScriptingPermissionSet.empty
          .withProfile(
            ScriptProfile.full,
            const WebworkScriptPermissionsNarrowing(dcliBridges: false),
          )
          .withProfile(
            ScriptProfile.agent,
            const WebworkScriptPermissionsNarrowing(timeout: Duration(seconds: 4)),
          );
      expect(written, [expected]);
      expect(state.scripts.settings, expected);
      expect(state.scripts.settingsPersisted, isTrue);
      expect(
        find.byKey(const Key('webwork-scripting-not-saved')),
        findsNothing,
      );

      final resolution = webworkResolveScriptPermissions(
        profile: ScriptProfile.full,
        settings: state.scripts.settings,
      );
      expect(resolution.ceiling.dcliBridges, isFalse);
      expect(resolution.settingsWithheld, ['dcliBridges']);
    },
  );

  testWidgets('WONEPRPD145-U4: a refused write is applied and said', (
    tester,
  ) async {
    final state = _state(host: FakeScriptHost(), persist: (_) async => false);
    addTearDown(state.dispose);
    await _show(tester, state);
    await tester.tap(find.byKey(const Key('webwork-scripting-full-allowSave')));
    await tester.tap(find.byKey(const Key('webwork-scripting-apply')));
    await tester.pumpAndSettle();

    expect(
      state.scripts.settings.forProfile(ScriptProfile.full).allowSave,
      isFalse,
      reason: 'the ceiling holds for this session regardless',
    );
    expect(
      find.byKey(const Key('webwork-scripting-not-saved')),
      findsOneWidget,
    );
  });

  testWidgets('WONEPRPD145-U5: a longer run than the default is refused', (
    tester,
  ) async {
    final written = <ScriptingPermissionSet>[];
    final state = _state(
      host: FakeScriptHost(),
      persist: (set) async {
        written.add(set);
        return true;
      },
    );
    addTearDown(state.dispose);
    await _show(tester, state);
    await tester.enterText(
      find.byKey(const Key('webwork-scripting-full-timeout')),
      '120',
    );
    await tester.tap(find.byKey(const Key('webwork-scripting-apply')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('webwork-scripting-problem')), findsOneWidget);
    expect(
      find.textContaining('can shorten a run, not lengthen it'),
      findsOneWidget,
    );
    expect(written, isEmpty);
  });

  testWidgets('WONEPRPD145-U6: a stored ceiling is shown as it stands', (
    tester,
  ) async {
    final stored = ScriptingPermissionSet.empty.withProfile(
      ScriptProfile.full,
      const WebworkScriptPermissionsNarrowing(
        allowSave: false,
        timeout: Duration(seconds: 7),
      ),
    );
    final state = _state(host: FakeScriptHost(), settings: stored);
    addTearDown(state.dispose);
    await _show(tester, state);

    expect(_box(tester, 'webwork-scripting-full-allowSave').value, isFalse);
    expect(_box(tester, 'webwork-scripting-full-dcliBridges').value, isTrue);
    final field = tester.widget<TextField>(
      find.byKey(const Key('webwork-scripting-full-timeout')),
    );
    expect(field.controller!.text, '7');
  });
}
