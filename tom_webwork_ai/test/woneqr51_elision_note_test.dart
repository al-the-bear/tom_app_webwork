/// woneqr51 (4) — D13 §3: the provider tells the model what the context
/// leaves out.
///
/// The assembler records what it dropped to fit the budget and what it
/// excluded because a document opted out of AI; the request carries that
/// record. What is tested here is the last step — that it reaches the wire —
/// against an in-process transport that keeps the request it was handed.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_llm/tom_llm.dart';
import 'support/sessions.dart';

/// A transport that answers at once and keeps every request it was handed.
class _RecordingTransport implements AgentSdkServerTransport {
  /// Lives only where it was made: its state is the test's.
  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  final List<AgentSdkCompletionRequest> received = [];
  bool _connected = false;

  @override
  String get id => 'recording';

  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    maxContextTokens: 1000,
  );

  @override
  bool get isConnected => _connected;

  @override
  String? get unavailableReason => null;

  @override
  String? get selectionNotice => null;

  @override
  Future<bool> probe() async => true;

  @override
  Future<void> connect() async => _connected = true;

  @override
  Stream<AgentSdkCompletionEvent> complete(AgentSdkCompletionRequest request) {
    received.add(request);
    return Stream.value(const AgentSdkTrailed(LlmTextDelta('ok')));
  }

  @override
  Future<void> close() async => _connected = false;
}

Future<({AgentSdkSessionProvider provider, _RecordingTransport transport})>
_provider() async {
  final transport = _RecordingTransport();
  final selector = AgentSdkTransportSelector([transport]);
  addTearDown(selector.dispose);
  await selector.initialize();
  return (
    provider: webworkAiProvider(
      sessions: testSessions(inProcess: true),
      selector: selector,
    ),
    transport: transport,
  );
}

void main() {
  test('WONEQR51-4d: elided and excluded sections reach the wire, after the '
      'context', () async {
    final p = await _provider();
    await llmAnswerText(
      p.provider.run(
        webworkAiRequest(
          task: WebworkAiTask.summarize,
          instruction: 'Summarize.',
          context: '# Chapter\n\nBody.',
          contextMetadata: WebworkAiContextMetadata(
            approxTokens: 5,
            truncated: true,
            elidedSectionIds: ['sib-1'],
            excludedSectionIds: ['off-1'],
          ),
        ),
      ),
    ).drain<void>();

    final sent = p.transport.received.single;
    expect(
      sent.prompt,
      startsWith('# Chapter\n\nBody.\n\n'),
      reason: 'the material first, the caveat about it second',
    );
    expect(sent.prompt, contains('sib-1'));
    expect(sent.prompt, contains('off-1'));
    expect(sent.prompt, contains('AI is switched off'));
    expect(sent.prompt, endsWith('Summarize.'));
  });

  test('WONEQR51-4e: a complete context goes out untouched', () async {
    final p = await _provider();
    await llmAnswerText(
      p.provider.run(
        webworkAiRequest(
          task: WebworkAiTask.generate,
          instruction: 'Go on.',
          context: '# Chapter\n\nBody.',
        ),
      ),
    ).drain<void>();
    expect(p.transport.received.single.prompt, '# Chapter\n\nBody.\n\nGo on.');
  });

  test(
    'WONEQR51-4f: a request whose only context is excluded still says so',
    () {
      // A focus whose own document opted out assembles to nothing; the model is
      // told why there is nothing rather than handed an empty context.
      final note = (webworkAiRequest(
        task: WebworkAiTask.summarize,
        instruction: 'Summarize.',
        contextMetadata: WebworkAiContextMetadata(
          approxTokens: 0,
          truncated: false,
          elidedSectionIds: [],
          excludedSectionIds: ['focus'],
        ),
      )).prompt.system;
      expect(note, startsWith('Note on this context'));
      expect(note, contains('focus'));
    },
  );
}
