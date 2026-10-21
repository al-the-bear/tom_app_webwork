/// woneqr53 — the D35 residuals in the shell: AI-off documents are not offered
/// to the agent's discovery (§3.2), the preview says which calls a dry run
/// would refuse (§7.4, D31 §3.2), the `agentTools` master switch and default
/// scope (§10), and the residual-risk statement in the user documentation
/// (§5.4).
library;

import 'dart:io';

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

const idRoot = '00000000-0000-4000-8000-0000000053d0';
const idText = '00000000-0000-4000-8000-0000000053d1';
const idScript = '00000000-0000-4000-8000-0000000053d2';
const idMade = '00000000-0000-4000-8000-0000000053d3';
const idRootOff = '00000000-0000-4000-8000-0000000053e0';
const locator = '/docs/handbook.webwork';
const offLocator = '/docs/diary.webwork';

/// A provider that makes the scripted calls through the binding, keeping each
/// answer, then answers.
class _ToolProvider extends LlmProvider {
  @override
  String get id => 'tool-provider';

  List<(String, Map<String, Object?>)> calls = [];
  final List<AgentToolResult> answers = [];
  final List<LlmRequest> requests = [];

  @override
  bool get isAvailable => true;

  @override
  String? get unavailableReason => null;

  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    canUseTools: true,
    maxContextTokens: 8000,
  );

  @override
  Stream<LlmEvent> run(LlmRequest request) =>
      fakeAiRun(request, _answer(request));

  Stream<String> _answer(LlmRequest request) async* {
    requests.add(request);
    final binding = request.toolBinding! as AgentToolBinding;
    for (final (name, input) in calls) {
      answers.add(await binding.dispatch(name, input));
    }
    yield 'Done.';
  }

  @override
  Future<List<double>> embed(String text) => throw UnsupportedError('no');
}

/// A script host whose "script" creates [idMade] — the run's write, made on
/// the document it was handed, so it lands in the run's group.
class _WritingHost implements WebworkScriptHost {
  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    run.document.createSection(
      id: idMade,
      type: WebworkSectionType.text,
      headline: 'Made by the script',
      parentId: idRoot,
    );
    return WebworkScriptResult(
      record: ScriptRunRecord.fromResolution(
        webworkResolveScriptPermissions(
          profile: run.profile,
          settings: run.settings,
          document: ScriptingPermissionSet.empty,
        ),
        runId: 'fake',
        startedAt: DateTime.now().toUtc(),
        sourceHash: run.source.sourceHash,
        status: ScriptRunStatus.ok,
        elapsed: Duration.zero,
        mutationCount: 1,
      ),
    );
  }

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      WebworkScriptAnalysis.clean;
}

WebworkDocument _doc() => WebworkDocument.of(
  rootId: idRoot,
  sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idText)),
        WebworkChild(ref: WebworkRef(sectionId: idScript)),
      ],
    ),
    WebworkSection(
      id: idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
    ),
    WebworkSection(
      id: idScript,
      headline: 'Make a section',
      type: WebworkSectionType.script,
      content: const {'language': 'dart', 'source': 'void main() {}'},
    ),
  ],
);

/// A document that has AI switched off in itself (D13 §4.2).
WebworkDocument _offDoc() => WebworkDocument.of(
  rootId: idRootOff,
  sections: [
    WebworkSection(
      id: idRootOff,
      headline: 'Private diary',
      type: WebworkSectionType.container,
    ),
  ],
  preferences: WebworkPreferences.fromMap(const {
    WebworkPreferences.aiGroup: {WebworkPreferences.aiEnabledKey: false},
  }),
);

({WebworkAppState app, _ToolProvider provider, WebworkDocument document})
_harness({
  WebworkScriptHost? host,
  WebworkAgentToolSettings agentTools = WebworkAgentToolSettings.defaults,
  Future<bool> Function(WebworkAgentToolSettings)? persist,
}) {
  final provider = _ToolProvider();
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
    ai: WebworkAiController(
      provider: provider,
      agentToolSettings: agentTools,
      persistAgentToolSettings: persist,
    ),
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
  if (scripts) {
    await tester.tap(find.byKey(const Key('webwork-script-execution-allow')));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'WONEQR53-1-U: the shell\'s binding withholds a document with AI off — '
    'not listed, not searched, refused by name',
    (tester) async {
      final h = _harness();
      addTearDown(h.app.dispose);
      h.app.workspace.openDocument(
        WebworkOpenDocument(locator: offLocator, document: _offDoc()),
      );
      h.app.workspace.openSection(locator: locator, sectionId: idText);
      h.provider.calls = [
        ('webwork_list_documents', const {}),
        ('webwork_find_sections', {'query': 'diary'}),
        ('webwork_get_toc', {'documentLocator': offLocator}),
      ];
      await _mount(tester, h.app);
      await _ask(tester, 'What is open?');

      final listed = (h.provider.answers[0].value! as List).cast<Map>();
      expect([for (final d in listed) d['documentLocator']], [locator]);
      expect(h.provider.answers[1].value, isEmpty);
      expect(h.provider.answers[2].isError, isTrue);
      expect(h.provider.answers[2].toText(), contains('E_AI_DISABLED'));
    },
  );

  testWidgets(
    'WONEQR53-7: the preview says which calls a dry run would refuse',
    (tester) async {
      final h = _harness(host: _WritingHost());
      addTearDown(h.app.dispose);
      h.provider.calls = [
        ('webwork_update_section', {'sectionId': idText, 'headline': 'One'}),
        ('webwork_run_script', {'sectionId': idScript}),
        ('webwork_update_section', {'sectionId': idMade, 'headline': 'Two'}),
      ];
      await _mount(tester, h.app);
      await _ask(tester, 'Make and rename', scripts: true);

      // Previewing: every call succeeded, so the run is offered for keeping.
      expect(find.byKey(const Key('webwork-agent-run-accept')), findsOneWidget);
      expect(h.document.sections[idMade]!.headline, 'Two');
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('webwork-agent-run-dry-summary')),
            )
            .data,
        'A dry run from where the agent started would refuse 1 of these '
        'calls. 1 ran a script, which a dry run does not do.',
      );
      expect(find.byKey(const Key('webwork-agent-run-dry-1')), findsNothing);
      expect(find.byKey(const Key('webwork-agent-run-dry-2')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('webwork-agent-run-dry-3')))
            .data,
        startsWith('A dry run would refuse this call: E_NOT_FOUND'),
      );

      // The dry run wrote nothing: discarding leaves the document as it was.
      await tester.tap(find.byKey(const Key('webwork-agent-run-reject')));
      await tester.pumpAndSettle();
      expect(h.document.sections.containsKey(idMade), isFalse);
      expect(h.document.sections[idText]!.headline, 'Chapter 1');
      expect(find.byKey(const Key('webwork-agent-run-dry-3')), findsNothing);
    },
  );

  group('WONEQR53-8 agentTools.enabled and defaultScope in the shell', () {
    testWidgets('WONEQR53-8a: switched off, the agent action is absent', (
      tester,
    ) async {
      final h = _harness(
        agentTools: const WebworkAgentToolSettings(enabled: false),
      );
      addTearDown(h.app.dispose);
      expect(h.app.ai.canUseAgentTools, isFalse);
      expect(
        h.app.ai.agentSwitchFor(h.document, locator: locator),
        WebworkAiSwitch.offByAgentTools,
      );
      expect(
        h.app.ai.switchFor(h.document, locator: locator),
        WebworkAiSwitch.on,
        reason: 'the other AI actions are unaffected',
      );
      await _mount(tester, h.app);
      await tester.tap(find.byKey(const Key('webwork-action-ai')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-ai-agent')), findsNothing);
      expect(find.byKey(const Key('webwork-ai-summarize')), findsOneWidget);
    });

    testWidgets('WONEQR53-8b: the settings section edits both, and a run is '
        'minted with the default scope', (tester) async {
      final written = <WebworkAgentToolSettings>[];
      final h = _harness(
        persist: (settings) async {
          written.add(settings);
          return true;
        },
      );
      addTearDown(h.app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: h.app,
            child: const Scaffold(
              body: SingleChildScrollView(
                child: WebworkAgentToolsSettingsSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('webwork-agent-tools-allow-write')),
      );
      await tester.pumpAndSettle();
      expect(h.app.ai.agentToolSettings.defaultScope.allowWrite, isFalse);
      expect(h.app.ai.mintInvocation().scope.allowWrite, isFalse);

      await tester.tap(find.byKey(const Key('webwork-agent-tools-enabled')));
      await tester.pumpAndSettle();
      expect(h.app.ai.agentToolSettings.enabled, isFalse);
      expect(h.app.ai.canUseAgentTools, isFalse);
      expect(written.last, h.app.ai.agentToolSettings);
      expect(written.last.toMap(), {
        'enabled': false,
        'defaultScope': {'allowWrite': false},
      });

      // The switch that brings the surface back stays in reach.
      await tester.tap(find.byKey(const Key('webwork-agent-tools-enabled')));
      await tester.pumpAndSettle();
      expect(h.app.ai.canUseAgentTools, isTrue);
    });

    testWidgets('WONEQR53-8c: a read-only default scope reaches the run — '
        'every write the agent asks for is refused', (tester) async {
      final h = _harness(
        agentTools: const WebworkAgentToolSettings(
          defaultScope: WebworkAgentDefaultScope(allowWrite: false),
        ),
      );
      addTearDown(h.app.dispose);
      h.provider.calls = [
        ('webwork_update_section', {'sectionId': idText, 'headline': 'No'}),
      ];
      await _mount(tester, h.app);
      await _ask(tester, 'Rename');
      expect(h.provider.answers.single.toText(), contains('E_READ_ONLY'));
      expect(h.document.sections[idText]!.headline, 'Chapter 1');
    });
  });

  test('WONEQR53-9: the user documentation quotes the residual-risk '
      'statement, word for word, from core\'s one constant', () {
    final doc = File('doc/agent_tools.md').readAsStringSync();
    final start = doc.indexOf('<!-- residual-risk:start -->');
    final end = doc.indexOf('<!-- residual-risk:end -->');
    expect(start, isNonNegative, reason: 'the start marker is there');
    expect(end, greaterThan(start), reason: 'the end marker follows it');
    final quoted = doc
        .substring(start, end)
        .split('\n')
        .skip(1)
        .where((line) => line.trim().isNotEmpty)
        .map((line) {
          expect(line, startsWith('> '), reason: 'a blockquote, line by line');
          return line.substring(2).trim();
        })
        .join(' ');
    expect(quoted, webworkAgentResidualRiskStatement);
  });
}
