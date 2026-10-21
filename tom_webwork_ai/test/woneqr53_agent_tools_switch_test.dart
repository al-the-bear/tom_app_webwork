/// woneqr53 — D35 §10 `agentTools.enabled`, at the provider both wave-1
/// transports sit under: switched off, the provider reports no tool use and
/// refuses a request carrying a binding before anything is sent, so neither
/// transport is ever handed a tool declaration. Switched on, the tools pass
/// through as before.
///
/// The standalone transport is constructed for its capabilities only; nothing
/// here starts it. The bound is the seam audit's rule for any test that names
/// a transport which could spawn a child.
@Timeout(Duration(seconds: 30))
library;

import 'package:test/test.dart';
import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_core_llm/tom_core_llm.dart';
import 'support/sessions.dart';

/// Stands in for a real transport: its capabilities are the real one's, and it
/// records what it was handed instead of putting it on a wire.
class _Recording implements AgentSdkServerTransport {
  /// Lives only where it was made: its state is the test's.
  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  _Recording(this.id, this.capabilities);

  @override
  final String id;
  @override
  final LlmCapabilities capabilities;

  final List<AgentSdkCompletionRequest> sent = [];

  @override
  bool get isConnected => true;
  @override
  String? get unavailableReason => null;
  @override
  String? get selectionNotice => null;
  @override
  Future<bool> probe() async => true;
  @override
  Future<void> connect() async {}
  @override
  Stream<AgentSdkCompletionEvent> complete(AgentSdkCompletionRequest request) {
    sent.add(request);
    return Stream.value(const AgentSdkTrailed(LlmTextDelta('answer')));
  }

  @override
  Future<void> close() async {}
}

AgentToolBinding<WebworkAgentToolContext> _binding() {
  final document = WebworkDocument.of(
    rootId: 'root',
    sections: [
      WebworkSection(
        id: 'root',
        headline: 'Root',
        type: WebworkSectionType.container,
      ),
    ],
  );
  return AgentToolBinding(
    context: WebworkAgentToolContext(
      invocation: webworkAgentInvocation(),
      audit: AgentMemoryAuditLog(),
      documents: [
        WebworkAgentDocument(
          locator: 'doc.webwork',
          dom: WebworkScopedDom(document, WebworkLocalDomSink(document)),
          document: document,
        ),
      ],
    ),
    registry: webworkAgentTools,
  );
}

void main() {
  // The capabilities each real transport reports — both claim tool use.
  final transports = {
    'hosted': HostedCliServerAiTransport().capabilities,
    'standalone': StandaloneNodeAiTransport(
      node: llmNodeAt('unused'),
      serverScript: 'unused.js',
    ).capabilities,
  };

  for (final MapEntry(key: name, value: capabilities) in transports.entries) {
    test('WONEQR53-8-$name: with agentTools off the provider declares no '
        'tools over the $name transport; on, it does', () async {
      expect(capabilities.canUseTools, isTrue);
      final transport = _Recording(name, capabilities);
      final selector = AgentSdkTransportSelector([transport]);
      await selector.initialize();
      addTearDown(selector.dispose);

      var enabled = false;
      final provider = webworkAiProvider(
        sessions: testSessions(inProcess: true),
        selector: selector,
        agentToolsEnabled: () => enabled,
      );
      expect(provider.capabilities.canUseTools, isFalse);
      expect(provider.capabilities.canComplete, isTrue);
      expect(
        provider.capabilities.maxContextTokens,
        capabilities.maxContextTokens,
      );
      expect(
        () => provider.complete(
          webworkAiRequest(
            task: WebworkAiTask.agent,
            instruction: 'do things',
            toolBinding: _binding(),
          ),
        ),
        throwsUnsupportedError,
      );
      expect(transport.sent, isEmpty, reason: 'nothing was sent');

      // A plain completion still goes, and carries no tools.
      await llmAnswerText(
        provider.run(
          webworkAiRequest(task: WebworkAiTask.summarize, instruction: 'x'),
        ),
      ).join();
      expect(transport.sent.single.tools, isNull);

      // Read live: switching it on needs no new provider.
      enabled = true;
      expect(provider.capabilities.canUseTools, isTrue);
      await llmAnswerText(
        provider.run(
          webworkAiRequest(
            task: WebworkAiTask.agent,
            instruction: 'do things',
            toolBinding: _binding(),
          ),
        ),
      ).join();
      expect(transport.sent.last.tools!.declarations, isNotEmpty);
    });
  }

  test(
    'WONEQR53-8-default: a provider built without the switch is on',
    () async {
      final selector = AgentSdkTransportSelector([
        _Recording('hosted', transports['hosted']!),
      ]);
      await selector.initialize();
      addTearDown(selector.dispose);
      final provider = webworkAiProvider(
        sessions: testSessions(inProcess: true),
        selector: selector,
      );
      expect(provider.capabilities.canUseTools, isTrue);
    },
  );
}
