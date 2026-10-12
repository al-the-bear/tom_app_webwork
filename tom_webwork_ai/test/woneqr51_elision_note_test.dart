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
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'support/sessions.dart';

/// A transport that answers at once and keeps every request it was handed.
class _RecordingTransport implements WebworkAiTransport {
  /// Lives only where it was made: its state is the test's.
  @override
  WebworkAiTransport Function()? get sessionCopy => null;

  final List<WebworkAiCompletionRequest> received = [];
  bool _connected = false;

  @override
  String get id => 'recording';

  @override
  WebworkAiCapabilities get capabilities => const WebworkAiCapabilities(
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
  Stream<WebworkAiCompletionEvent> complete(WebworkAiCompletionRequest request) {
    received.add(request);
    return Stream.value(const WebworkAiTrailed(WebworkAiTextDelta('ok')));
  }

  @override
  Future<void> close() async => _connected = false;
}

Future<({AnthropicWebworkAiProvider provider, _RecordingTransport transport})>
    _provider() async {
  final transport = _RecordingTransport();
  final selector = WebworkAiTransportSelector([transport]);
  addTearDown(selector.dispose);
  await selector.initialize();
  return (
    provider: AnthropicWebworkAiProvider(sessions: testSessions(inProcess: true), selector: selector),
    transport: transport,
  );
}

void main() {
  test('WONEQR51-4d: elided and excluded sections reach the wire, after the '
      'context', () async {
    final p = await _provider();
    await p.provider
        .complete(const WebworkAiRequest(
          task: WebworkAiTask.summarize,
          prompt: 'Summarize.',
          context: '# Chapter\n\nBody.',
          contextMetadata: WebworkAiContextMetadata(
            approxTokens: 5,
            truncated: true,
            elidedSectionIds: ['sib-1'],
            excludedSectionIds: ['off-1'],
          ),
        ))
        .drain<void>();

    final sent = p.transport.received.single;
    expect(sent.context, startsWith('# Chapter\n\nBody.\n\n'),
        reason: 'the material first, the caveat about it second');
    expect(sent.wirePrompt, contains('sib-1'));
    expect(sent.wirePrompt, contains('off-1'));
    expect(sent.wirePrompt, contains('AI is switched off'));
  });

  test('WONEQR51-4e: a complete context goes out untouched', () async {
    final p = await _provider();
    await p.provider
        .complete(const WebworkAiRequest(
          task: WebworkAiTask.generate,
          prompt: 'Go on.',
          context: '# Chapter\n\nBody.',
        ))
        .drain<void>();
    expect(p.transport.received.single.context, '# Chapter\n\nBody.');
  });

  test('WONEQR51-4f: a request whose only context is excluded still says so',
      () {
    // A focus whose own document opted out assembles to nothing; the model is
    // told why there is nothing rather than handed an empty context.
    final note = webworkContextForModel(const WebworkAiRequest(
      task: WebworkAiTask.summarize,
      prompt: 'Summarize.',
      contextMetadata: WebworkAiContextMetadata(
        approxTokens: 0,
        truncated: false,
        elidedSectionIds: [],
        excludedSectionIds: ['focus'],
      ),
    ));
    expect(note, startsWith('Note on this context'));
    expect(note, contains('focus'));
  });
}
