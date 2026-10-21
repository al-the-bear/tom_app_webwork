/// woneqr27 — a **real model calling the D35 document tools** through each
/// transport.
///
/// The offline relay tests (`woneqr27_tool_relay_test.dart`) prove the wire
/// against a fixture that sends the tool calls we scripted. This proves the
/// assumptions a fixture can only encode: that the far end really does rebuild
/// the declared tools into an SDK MCP server the model can see — the VS Code
/// extension's `AgentSdkBridge` on the hosted path, `agent_sdk_server.js` on
/// the standalone one — that the model's calls really do arrive as
/// `agentSdk.toolCall` on the socket the query uses, and that the answers
/// really do reach the model so the run can continue to a write.
///
/// Gated exactly as `woneprp8_anthropic_live_test.dart` is, and for the same
/// reasons: `AGENT_SDK_LIVE=1` for the standalone half (Node ≥ 20, `npm ci`
/// in `node/`, and `ANTHROPIC_API_KEY` or the ambient Claude Code login),
/// `AGENT_SDK_LIVE_HOSTED=1` for the hosted half (a VS Code window running
/// the Tom extension's CLI server; `AGENT_SDK_LIVE_WORKSPACE` optionally pins
/// it). Each half probes first (woneprpd111): a transport with no model
/// behind it SKIPS naming the credential, an unreachable one FAILS.
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_agent_sdk/live_probe.dart';
import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

import 'package:tom_core_agent_sdk/testing.dart';
import 'support/sessions.dart';

const _liveVar = 'AGENT_SDK_LIVE';
const _liveHostedVar = 'AGENT_SDK_LIVE_HOSTED';
const _keyVar = 'ANTHROPIC_API_KEY';
const _workspaceVar = 'AGENT_SDK_LIVE_WORKSPACE';

const _idRoot = '00000000-0000-4000-8000-0000000027b0';
const _idText = '00000000-0000-4000-8000-0000000027b1';
const _newHeadline = 'Renamed by the agent';

/// An instruction whose correct execution is two specific tool calls, so the
/// assertions are about the relay rather than about the model's judgement.
const _instruction =
    'The open document has a section with id $_idText. First call '
    'webwork_get_section with that sectionId to read it. Then call '
    'webwork_update_section with that sectionId and headline '
    '"$_newHeadline". Do not call any other tool. When both calls have '
    'succeeded, reply with the single word DONE.';

bool _enabled(String name) {
  final value = Platform.environment[name];
  return value != null && value.isNotEmpty;
}

/// Run when a model answered, SKIP naming the credential when none did, FAIL
/// when the transport was unreachable (woneprpd111).
bool _skipWithoutModel(AgentSdkProbe probe) {
  switch (probe.outcome) {
    case AgentSdkProbeOutcome.answered:
      return false;
    case AgentSdkProbeOutcome.noModel:
      markTestSkipped(probe.detail);
      return true;
    case AgentSdkProbeOutcome.unreachable:
      fail('the live transport could not be reached: ${probe.detail}');
  }
}

WebworkDocument _document() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _idText))],
    ),
    WebworkSection(
      id: _idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
      content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
    ),
  ],
);

/// Drives one agent run through [transport] and checks the model read, then
/// wrote, through the binding.
Future<void> _expectToolRun(AgentSdkServerTransport transport) async {
  final selector = AgentSdkTransportSelector([transport]);
  await selector.initialize();
  addTearDown(selector.dispose);
  expect(
    selector.isAvailable,
    isTrue,
    reason: 'the live transport did not become available',
  );
  final provider = webworkAiProvider(
    sessions: testSessions(),
    selector: selector,
  );
  expect(provider.capabilities.canUseTools, isTrue);

  final document = _document();
  final binding = AgentToolBinding(
    context: WebworkAgentToolContext(
      invocation: webworkAgentInvocation(),
      audit: AgentMemoryAuditLog(),
      documents: [
        WebworkAgentDocument(
          locator: 'handbook.webwork',
          dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
          document: document,
        ),
      ],
    ),
    registry: webworkAgentTools,
  );

  final answer = await llmAnswerText(
    provider.run(
      webworkAiRequest(
        task: WebworkAiTask.agent,
        instruction: _instruction,
        toolBinding: binding,
      ),
    ),
  ).join();

  final calls = [for (final step in binding.steps) step.toolName];
  // ignore: avoid_print
  print('WONEQR27 ${transport.id}: calls=$calls answer="${answer.trim()}"');
  expect(
    calls,
    contains('webwork_get_section'),
    reason: 'the model never read the section through the relay',
  );
  expect(
    calls,
    contains('webwork_update_section'),
    reason: 'the model never wrote through the relay',
  );
  expect(
    calls.indexOf('webwork_get_section'),
    lessThan(calls.indexOf('webwork_update_section')),
  );
  expect(
    binding.failure,
    isNull,
    reason: 'a call was refused: ${binding.failure?.error}',
  );
  expect(document.sections[_idText]!.headline, _newHeadline);
  expect(answer.toUpperCase(), contains('DONE'));
}

void main() {
  group('standalone (own Node process)', () {
    if (!_enabled(_liveVar)) {
      test(
        'WONEQR27-LIVE-STANDALONE: skipped — set $_liveVar to run a real '
        'tool-calling agent run through the standalone server [1002]',
        () {},
        skip: 'set $_liveVar=1 to enable',
      );
      return;
    }
    final node = findNodeForTests();
    if (node == null) {
      test(
        'WONEQR27-LIVE-STANDALONE: skipped — needs Node >= 20 [1002]',
        () {},
        skip: 'no Node >= 20 found',
      );
      return;
    }
    final script = resolveDefaultServerScript();
    StandaloneNodeAiTransport build() => StandaloneNodeAiTransport(
      node: llmNodeAt(node),
      serverScript: script,
      apiKey: Platform.environment[_keyVar],
      startupTimeout: const Duration(seconds: 60),
      onStderr: (line) => printOnFailure('[server] $line'),
    );

    late final AgentSdkProbe probe;
    setUpAll(() async {
      probe = await probeAgentSdkModel(build());
      // ignore: avoid_print
      print('WONEQR27 standalone probe: $probe');
    });

    test('WONEQR27-LIVE-STANDALONE: the model reads and writes through the '
        'relayed document tools [1002]', () async {
      if (_skipWithoutModel(probe)) return;
      await _expectToolRun(build());
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('hosted (VS Code CLI server)', () {
    if (!_enabled(_liveHostedVar)) {
      test(
        'WONEQR27-LIVE-HOSTED: skipped — set $_liveHostedVar with VS Code '
        'running to run a real tool-calling agent run through the CLI server '
        '[1002]',
        () {},
        skip: 'set $_liveHostedVar=1 with VS Code running to enable',
      );
      return;
    }
    HostedCliServerAiTransport build() => HostedCliServerAiTransport(
      workspaceName: Platform.environment[_workspaceVar],
    );

    late final AgentSdkProbe probe;
    setUpAll(() async {
      probe = await probeAgentSdkModel(build());
      // ignore: avoid_print
      print('WONEQR27 hosted probe: $probe');
    });

    test('WONEQR27-LIVE-HOSTED: the model reads and writes through the relayed '
        'document tools [1002]', () async {
      if (_skipWithoutModel(probe)) return;
      await _expectToolRun(build());
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
