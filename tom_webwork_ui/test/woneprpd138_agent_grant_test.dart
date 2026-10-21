/// woneprpd138 — the D35 §5.2 grant is a per-invocation act that shows the
/// §5.4 statement, and the §10 `agentTools` section carries the budgets.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

WebworkAppState _state({
  WebworkScriptHost? host,
  Future<bool> Function(WebworkAgentToolSettings)? persist,
}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    ai: WebworkAiController(persistAgentToolSettings: persist),
    scripts: WebworkScriptController(host: host),
  );
}

/// A button that asks for the grant, recording the answer.
class _Asker extends StatelessWidget {
  const _Asker({required this.ai, required this.answers});

  final WebworkAiController ai;
  final List<AgentInvocation?> answers;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () async =>
        answers.add(await showWebworkScriptExecutionGrant(context, ai)),
    child: const Text('ask'),
  );
}

void main() {
  group('WONEPRPD138 the grant', () {
    Future<List<AgentInvocation?>> ask(
      WidgetTester tester,
      WebworkAiController ai,
      Key choice,
    ) async {
      final answers = <AgentInvocation?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _Asker(ai: ai, answers: answers),
          ),
        ),
      );
      await tester.tap(find.text('ask'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-script-execution-grant')),
        findsOneWidget,
      );
      final shown = tester.widget<Text>(
        find.byKey(const Key('webwork-script-execution-risk')),
      );
      expect(
        shown.data,
        webworkAgentResidualRiskStatement,
        reason: '§5.4: shown where it is granted, in its own words',
      );
      await tester.tap(find.byKey(choice));
      await tester.pumpAndSettle();
      return answers;
    }

    testWidgets('WONEPRPD138-U1: allowing mints a grant for this action only', (
      tester,
    ) async {
      final ai = WebworkAiController(
        agentToolSettings: const WebworkAgentToolSettings(scriptStepBudget: 9),
      );
      addTearDown(ai.dispose);
      final answers = await ask(
        tester,
        ai,
        const Key('webwork-script-execution-allow'),
      );
      final granted = answers.single!;
      expect(granted.allowExecution, isTrue);
      expect(granted.stepBudget, 9);

      // The next ordinary entry is not granted: nothing was remembered.
      expect(ai.mintInvocation().allowExecution, isFalse);
    });

    testWidgets('WONEPRPD138-U2: declining mints nothing', (tester) async {
      final ai = WebworkAiController();
      addTearDown(ai.dispose);
      final answers = await ask(
        tester,
        ai,
        const Key('webwork-script-execution-deny'),
      );
      expect(answers.single, isNull);
    });
  });

  group('WONEPRPD138 the agentTools settings section', () {
    Future<void> show(WidgetTester tester, WebworkAppState state) async {
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: state,
            child: const Scaffold(
              body: SingleChildScrollView(
                child: WebworkAgentToolsSettingsSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('WONEPRPD138-U3: the budgets are absent with no script host '
        '(the section stays, for its master switch — woneqr53)', (
      tester,
    ) async {
      final state = _state();
      addTearDown(state.dispose);
      await show(tester, state);
      expect(
        find.byKey(const Key('webwork-settings-agent-tools')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('webwork-agent-step-budget')), findsNothing);
      expect(find.byKey(const Key('webwork-agent-time-budget')), findsNothing);
    });

    testWidgets(
      'WONEPRPD138-U4: states the residual risk and applies the budgets',
      (tester) async {
        final written = <WebworkAgentToolSettings>[];
        final state = _state(
          host: FakeScriptHost(),
          persist: (settings) async {
            written.add(settings);
            return true;
          },
        );
        addTearDown(state.dispose);
        await show(tester, state);

        final statement = tester.widget<Text>(
          find.byKey(const Key('webwork-agent-residual-risk')),
        );
        expect(statement.data, webworkAgentResidualRiskStatement);
        // §5.2: consent is not a setting, so no toggle grants it — the two
        // switches are the §10 master switch and the default scope.
        expect(find.byType(Switch), findsNWidgets(2));
        for (final tile in tester.widgetList<SwitchListTile>(
          find.byType(SwitchListTile),
        )) {
          expect((tile.title! as Text).data, isNot(contains('script')));
        }

        await tester.enterText(
          find.byKey(const Key('webwork-agent-step-budget')),
          '25',
        );
        await tester.enterText(
          find.byKey(const Key('webwork-agent-time-budget')),
          '4',
        );
        await tester.tap(find.byKey(const Key('webwork-agent-budgets-apply')));
        await tester.pumpAndSettle();

        const expected = WebworkAgentToolSettings(
          scriptStepBudget: 25,
          scriptTimeBudget: Duration(seconds: 4),
        );
        expect(written, [expected]);
        expect(state.ai.agentToolSettings, expected);
        expect(
          state.ai.mintInvocation().timeBudget,
          const Duration(seconds: 4),
        );
      },
    );

    testWidgets('WONEPRPD138-U5: a budget of zero is refused, not applied', (
      tester,
    ) async {
      final state = _state(host: FakeScriptHost());
      addTearDown(state.dispose);
      await show(tester, state);
      await tester.enterText(
        find.byKey(const Key('webwork-agent-step-budget')),
        '0',
      );
      await tester.tap(find.byKey(const Key('webwork-agent-budgets-apply')));
      await tester.pumpAndSettle();
      expect(
        find.text('Each value is a whole number above zero.'),
        findsOneWidget,
      );
      expect(state.ai.agentToolSettings, WebworkAgentToolSettings.defaults);
    });
  });
}
