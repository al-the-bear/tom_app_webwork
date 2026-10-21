/// woneprpd140 — the D35 §7.4 agent run in the shell.
///
/// Absent for a provider that cannot use tools; for one that can, the model's
/// calls land in the open documents, the user sees them in place and keeps or
/// discards the whole run, and a refused call rolls everything back.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

import 'support/ai_run_host.dart';

import 'woneprpc108_script_controller_test.dart' show FakeScriptHost;

const idRoot = '00000000-0000-4000-8000-0000000014c0';
const idText = '00000000-0000-4000-8000-0000000014c1';
const idNever = '00000000-0000-4000-8000-0000000014cf';
const locator = '/docs/handbook.webwork';

/// A provider that uses the tool binding the way a model would: it makes the
/// scripted calls through it, then answers.
class _ToolProvider extends LlmProvider {
  @override
  String get id => 'tool-provider';

  _ToolProvider({this.canUseTools = true});

  final bool canUseTools;
  List<(String, Map<String, Object?>)> calls = [];
  final List<LlmRequest> requests = [];

  @override
  bool get isAvailable => true;

  @override
  String? get unavailableReason => null;

  @override
  LlmCapabilities get capabilities => LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    canUseTools: canUseTools,
    maxContextTokens: 8000,
  );

  @override
  Stream<LlmEvent> run(LlmRequest request) =>
      fakeAiRun(request, _answer(request));

  Stream<String> _answer(LlmRequest request) async* {
    requests.add(request);
    final binding = request.toolBinding! as AgentToolBinding;
    for (final (name, input) in calls) {
      await binding.dispatch(name, input);
    }
    yield 'I renamed the chapter.';
  }

  @override
  Future<List<double>> embed(String text) => throw UnsupportedError('no');
}

WebworkDocument _doc() => WebworkDocument.of(
  rootId: idRoot,
  sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idText))],
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
    ),
  ],
);

({WebworkAppState app, _ToolProvider provider, WebworkDocument document})
_harness({bool canUseTools = true, WebworkScriptHost? host}) {
  final provider = _ToolProvider(canUseTools: canUseTools);
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    ai: WebworkAiController(provider: provider),
    scripts: WebworkScriptController(host: host),
  );
  final document = _doc();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: document),
  );
  app.workspace.openSection(locator: locator, sectionId: idText);
  return (app: app, provider: provider, document: document);
}

Future<void> _mount(WidgetTester tester, WebworkAppState app) async {
  // Tall enough that the run docked in the trail view (wonetestb22) shows
  // whole, the script checkbox included, without scrolling.
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: AiRunHost())),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _ask(
  WidgetTester tester,
  String instruction, {
  bool scripts = false,
}) async {
  await tester.tap(find.byKey(const Key('webwork-action-ai')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-ai-agent')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('webwork-agent-run-instruction')),
    instruction,
  );
  if (scripts) {
    // The run is docked in the trail view, whose view scrolls.
    await tester.ensureVisible(
      find.byKey(const Key('webwork-agent-run-allow-scripts')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-agent-run-allow-scripts')));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const Key('webwork-agent-run-start')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'WONEPRPD140-U1: absent for a provider that cannot use tools, present '
    'for one that can',
    (tester) async {
      final without = _harness(canUseTools: false);
      addTearDown(without.app.dispose);
      await _mount(tester, without.app);
      await tester.tap(find.byKey(const Key('webwork-action-ai')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-agent')), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      final with_ = _harness();
      addTearDown(with_.app.dispose);
      await _mount(tester, with_.app);
      await tester.tap(find.byKey(const Key('webwork-action-ai')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-agent')), findsOneWidget);
    },
  );

  testWidgets(
    'WONEPRPD140-U2: the run is previewed in place, and keeping it is one '
    'undo step',
    (tester) async {
      final h = _harness();
      addTearDown(h.app.dispose);
      h.provider.calls = [
        (
          'webwork_update_section',
          {'sectionId': idText, 'headline': 'Renamed'},
        ),
      ];
      await _mount(tester, h.app);
      await _ask(tester, 'Rename the chapter');

      // The model was sent the binding, not asked to act on its own.
      expect(h.provider.requests.single.purpose, WebworkAiTask.agent.name);
      expect(h.provider.requests.single.toolBinding, isNotNull);
      // Previewing: the write is visible while the user decides.
      expect(h.document.sections[idText]!.headline, 'Renamed');
      expect(find.byKey(const Key('webwork-agent-run-step-1')), findsOneWidget);
      expect(find.text('I renamed the chapter.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('webwork-agent-run-accept')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-agent-run-result')), findsOneWidget);
      expect(h.document.sections[idText]!.headline, 'Renamed');
      expect(h.app.undoFor(locator)!.undoCount, 1);
      expect(h.app.audit.entries.single.op, 'updateHeadline');
      expect(h.app.audit.entries.single.outcome, AgentAuditOutcome.applied);
    },
  );

  testWidgets('WONETESTB19-G1: the agent runs in the session chosen for it '
      '(D13 §12.8) [1019]', (tester) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    await h.app.aiTrail.registry.create('Planning');
    h.app.aiTrail.registry.useForAgent('planning');
    h.provider.calls = [];
    await _mount(tester, h.app);
    await _ask(tester, 'Look around');
    expect(h.provider.requests.single.options.sessionId, 'planning');
  });

  testWidgets('WONEPRPD140-U3: discarding is the compound rollback', (
    tester,
  ) async {
    final h = _harness();
    addTearDown(h.app.dispose);
    h.provider.calls = [
      ('webwork_update_section', {'sectionId': idText, 'headline': 'Renamed'}),
    ];
    await _mount(tester, h.app);
    await _ask(tester, 'Rename the chapter');
    await tester.tap(find.byKey(const Key('webwork-agent-run-reject')));
    await tester.pumpAndSettle();

    expect(h.document.sections[idText]!.headline, 'Chapter 1');
    expect(h.app.undoFor(locator)!.canUndo, isFalse);
    expect(find.textContaining('Discarded'), findsOneWidget);
    expect(h.app.audit.entries.single.outcome, AgentAuditOutcome.rolledBack);
  });

  testWidgets(
    'WONEPRPD140-U4: a refused call rolls the run back and names the step',
    (tester) async {
      final h = _harness();
      addTearDown(h.app.dispose);
      h.provider.calls = [
        (
          'webwork_update_section',
          {'sectionId': idText, 'headline': 'Renamed'},
        ),
        ('webwork_delete_section', {'sectionId': idNever}),
      ];
      await _mount(tester, h.app);
      await _ask(tester, 'Tidy up');

      expect(
        find.byKey(const Key('webwork-agent-run-accept')),
        findsNothing,
        reason: 'a failed run is never offered for keeping',
      );
      expect(
        find.textContaining('Step 2 (webwork_delete_section) was refused'),
        findsOneWidget,
      );
      expect(h.document.sections[idText]!.headline, 'Chapter 1');
    },
  );

  testWidgets('WONEPRPD140-U5: letting it run scripts asks for the grant, and '
      'declining runs nothing', (tester) async {
    final h = _harness(host: FakeScriptHost());
    addTearDown(h.app.dispose);
    await _mount(tester, h.app);
    await _ask(tester, 'Run the tidy script', scripts: true);

    expect(
      find.byKey(const Key('webwork-script-execution-grant')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('webwork-script-execution-deny')));
    await tester.pumpAndSettle();
    expect(h.provider.requests, isEmpty);
    expect(find.byKey(const Key('webwork-agent-run-start')), findsOneWidget);

    await tester.tap(find.byKey(const Key('webwork-agent-run-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-script-execution-allow')));
    await tester.pumpAndSettle();
    final binding = h.provider.requests.single.toolBinding! as AgentToolBinding;
    expect(binding.invocation.allowExecution, isTrue);
    expect(binding.context, isA<WebworkHostedAgentToolContext>());
  });
}
