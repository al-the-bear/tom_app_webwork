/// woneprpd140 — D35 §7.3: a provider that reports no tool use never sees a
/// tool declaration. A transport that reports `canUseTools: false` (the
/// fixture here; both wave-1 transports report true since woneqr27) makes a
/// request carrying a binding refused before anything is sent — sending the
/// prompt without its tools would run an agent that cannot act while appearing
/// to.
library;

import 'package:test/test.dart';
import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_core_llm/tom_core_llm.dart';
import 'support/sessions.dart';

class _Transport implements AgentSdkServerTransport {
  /// Lives only where it was made: its state is the test's.
  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  int completions = 0;

  @override
  String get id => 'fixture';
  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    canUseTools: false,
    maxContextTokens: 1000,
  );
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
    completions++;
    return Stream.value(const AgentSdkTrailed(LlmTextDelta('answer')));
  }

  @override
  Future<void> close() async {}
}

void main() {
  test(
    'WONEPRPD140-A1: a binding on a provider without tools is refused',
    () async {
      final transport = _Transport();
      final selector = AgentSdkTransportSelector([transport]);
      await selector.initialize();
      addTearDown(selector.dispose);
      final provider = webworkAiProvider(
        sessions: testSessions(inProcess: true),
        selector: selector,
      );
      expect(provider.capabilities.canUseTools, isFalse);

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
      final binding = AgentToolBinding(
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

      expect(
        () => provider.complete(
          webworkAiRequest(
            task: WebworkAiTask.agent,
            instruction: 'do things',
            toolBinding: binding,
          ),
        ),
        throwsUnsupportedError,
      );
      expect(transport.completions, 0, reason: 'nothing was sent');

      // Without a binding the same provider answers as before.
      expect(
        await llmAnswerText(
          provider.run(
            webworkAiRequest(task: WebworkAiTask.summarize, instruction: 'x'),
          ),
        ).join(),
        'answer',
      );
    },
  );
}
