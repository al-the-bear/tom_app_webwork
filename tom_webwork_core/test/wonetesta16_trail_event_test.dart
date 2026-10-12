/// wonetesta16 — D13 §12.2: the trail event model, as a closed sealed type
/// that crosses an isolate as primitives; §12.3: `complete` is the run
/// reduced to its text; §12.7: no event carries the context text.
library;

import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// One of every event, each field set — the closed set of §12.2.
final List<WebworkAiTrailEvent> _everyKind = [
  const WebworkAiSessionOpened(
    sessionId: 'default',
    sessionKind: WebworkAiSessionKind.internal,
  ),
  const WebworkAiSessionClosed(
    WebworkAiSessionCloseReason.failed,
    message: 'stopped',
  ),
  const WebworkAiRunStarted(task: WebworkAiTask.agent, transportId: 'hosted'),
  const WebworkAiUserPrompt(
    instruction: 'Summarize.',
    contextSectionIds: ['a', 'b'],
    contextLength: 120,
    elidedCount: 1,
    excludedCount: 2,
  ),
  const WebworkAiSystemInit(model: 'claude', tools: ['webwork_get_section']),
  const WebworkAiThinkingDelta('Let me see.'),
  const WebworkAiTextDelta('Hello.'),
  const WebworkAiToolCall(
    callId: 't1',
    name: 'webwork_update_section',
    arguments: {
      'sectionId': 'a',
      'headline': '409',
      'nested': {'n': 1},
    },
  ),
  const WebworkAiToolResult(
    callId: 't1',
    isError: true,
    text: 'E_NOT_FOUND',
    fullLength: 11,
  ),
  const WebworkAiRetry(
    attempt: 2,
    delay: Duration(seconds: 4),
    cause: 'HTTP 529: server_error',
  ),
  const WebworkAiUsage(
    inputTokens: 10,
    outputTokens: 20,
    cacheReadTokens: 30,
    cacheWriteTokens: 40,
    costUsd: 0.25,
    apiDuration: Duration(milliseconds: 1500),
    models: [
      WebworkAiModelUsage(
        model: 'claude',
        inputTokens: 10,
        outputTokens: 20,
        cacheReadTokens: 30,
        cacheWriteTokens: 40,
        costUsd: 0.25,
      ),
    ],
  ),
  const WebworkAiStall(Duration(seconds: 120)),
  const WebworkAiTrailNotice('Waiting for background tasks.'),
  const WebworkAiRunError(WebworkAiTransportErrorKind.timeout, 'Silent.'),
  const WebworkAiRunEnded(
    WebworkAiRunOutcome.completed,
    rounds: 3,
    toolCalls: 1,
    duration: Duration(milliseconds: 4200),
  ),
];

/// Through JSON and back, as an isolate message would be after encoding.
WebworkAiTrailEvent _roundTrip(WebworkAiTrailEvent event) =>
    WebworkAiTrailEvent.fromMap(
      (jsonDecode(jsonEncode(event.toMap())) as Map).cast<String, Object?>(),
    );

void main() {
  test('WONETESTA16-E1: fifteen kinds, each named once [1012]', () {
    final kinds = [for (final e in _everyKind) e.kind];
    expect(kinds.toSet(), hasLength(15));
    expect(kinds, [
      'sessionOpened',
      'sessionClosed',
      'runStarted',
      'userPrompt',
      'systemInit',
      'thinkingDelta',
      'textDelta',
      'toolCall',
      'toolResult',
      'retry',
      'usage',
      'stall',
      'notice',
      'error',
      'runEnded',
    ]);
  });

  test('WONETESTA16-E2: every event round-trips through primitives [1012]',
      () {
    for (final event in _everyKind) {
      final back = _roundTrip(event);
      expect(back.runtimeType, event.runtimeType, reason: event.kind);
      expect(back.toMap(), event.toMap(), reason: event.kind);
    }
  });

  test('WONETESTA16-E3: an event with only its required fields round-trips '
      '[1012]', () {
    for (final event in [
      const WebworkAiSessionClosed(WebworkAiSessionCloseReason.closed),
      const WebworkAiSystemInit(),
      const WebworkAiRetry(),
      const WebworkAiUsage(),
      const WebworkAiRunEnded(WebworkAiRunOutcome.cancelled),
    ]) {
      expect(_roundTrip(event).toMap(), event.toMap(), reason: event.kind);
    }
  });

  test('WONETESTA16-E4: a map that is not an event is refused [1012]', () {
    expect(() => WebworkAiTrailEvent.fromMap(const {'kind': 'nope'}),
        throwsFormatException);
    expect(() => WebworkAiTrailEvent.fromMap(const {'kind': 'textDelta'}),
        throwsFormatException);
  });

  test('WONETESTA16-E5: a record carries its envelope and keeps time in UTC '
      '[1012]', () {
    final record = WebworkAiTrailRecord(
      sessionId: 'chat',
      runId: 'r7',
      seq: 42,
      at: DateTime.utc(2026, 10, 12, 15, 30, 1, 2, 3).toLocal(),
      event: const WebworkAiTextDelta('Hi.'),
    );
    final back = WebworkAiTrailRecord.fromMap(
      (jsonDecode(jsonEncode(record.toMap())) as Map).cast<String, Object?>(),
    );
    expect(back.sessionId, 'chat');
    expect(back.runId, 'r7');
    expect(back.seq, 42);
    expect(back.at, DateTime.utc(2026, 10, 12, 15, 30, 1, 2, 3));
    expect(back.at.isUtc, isTrue);
    expect((back.event as WebworkAiTextDelta).text, 'Hi.');
  });

  test('WONETESTA16-E6: the prelude names the task and transport, and '
      'summarizes the context without its text [1012]', () {
    const request = WebworkAiRequest(
      task: WebworkAiTask.summarize,
      prompt: 'Summarize the chapter.',
      context: '# Chapter\n\nThe secret plan is in the garden.',
      contextMetadata: WebworkAiContextMetadata(
        approxTokens: 12,
        truncated: true,
        includedSectionIds: ['c1'],
        elidedSectionIds: ['c2', 'c3'],
        excludedSectionIds: ['c4'],
      ),
    );
    final prelude = webworkAiRunPrelude(request, transportId: 'standalone');
    final started = prelude.first as WebworkAiRunStarted;
    expect(started.task, WebworkAiTask.summarize);
    expect(started.transportId, 'standalone');
    final prompt = prelude.last as WebworkAiUserPrompt;
    expect(prompt.instruction, 'Summarize the chapter.');
    expect(prompt.contextSectionIds, ['c1']);
    expect(prompt.contextLength, request.context.length);
    expect(prompt.elidedCount, 2);
    expect(prompt.excludedCount, 1);
    expect(jsonEncode([for (final e in prelude) e.toMap()]),
        isNot(contains('secret plan')),
        reason: 'D13 §12.7: the context text is in no record');
  });

  test('WONETESTA16-E7: the answer is the text deltas; a run error fails it '
      'naming the transport [1012]', () async {
    final ok = webworkAiAnswerText(Stream.fromIterable(const [
      WebworkAiRunStarted(task: WebworkAiTask.generate, transportId: 'hosted'),
      WebworkAiThinkingDelta('hmm'),
      WebworkAiTextDelta('Hel'),
      WebworkAiTextDelta('lo.'),
      WebworkAiRunEnded(WebworkAiRunOutcome.completed),
    ]));
    expect(await ok.join(), 'Hello.');

    final failed = webworkAiAnswerText(Stream.fromIterable(const [
      WebworkAiRunStarted(task: WebworkAiTask.generate, transportId: 'hosted'),
      WebworkAiTextDelta('Hel'),
      WebworkAiRunError(WebworkAiTransportErrorKind.remote, 'Overloaded.'),
      WebworkAiRunEnded(WebworkAiRunOutcome.failed),
    ]));
    await expectLater(
      failed.join(),
      throwsA(isA<WebworkAiTransportException>()
          .having((e) => e.kind, 'kind', WebworkAiTransportErrorKind.remote)
          .having((e) => e.message, 'message', 'Overloaded.')
          .having((e) => e.transportId, 'transportId', 'hosted')),
    );
  });

  test('WONETESTA16-E8: cancelling the answer cancels the run [1012]',
      () async {
    var cancelled = false;
    final run = StreamController<WebworkAiTrailEvent>(
      onCancel: () => cancelled = true,
    );
    final subscription = webworkAiAnswerText(run.stream).listen((_) {});
    run.add(const WebworkAiTextDelta('Hel'));
    await Future<void>.delayed(Duration.zero);
    await subscription.cancel();
    expect(cancelled, isTrue);
  });

  test('WONETESTA16-E9: the assembler names the sections the context carries '
      '[1012]', () {
    const idRoot = '00000000-0000-4000-8000-0000000a1610';
    const idChild = '00000000-0000-4000-8000-0000000a1611';
    final document = WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idChild))],
      ),
      WebworkSection(
        id: idChild,
        headline: 'Child',
        type: WebworkSectionType.text,
        content: {'format': webworkDocFormat, 'blocks': <Object?>[]},
      ),
    ]);
    final assembled =
        const WebworkAiContextAssembler().assemble(document, idRoot);
    expect(assembled.metadata.includedSectionIds, [idRoot, idChild]);
  });
}
