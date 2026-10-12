/// wonetesta18 — D13 §12.5: records folded into what the trail view shows.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  var seq = 0;
  WebworkAiTrailRecord rec(String session, String? run, WebworkAiTrailEvent e) =>
      WebworkAiTrailRecord(
        sessionId: session,
        runId: run,
        seq: ++seq,
        at: DateTime.utc(2026, 10, 12, 18, 0, seq),
        event: e,
      );

  test('WONETESTA18-E1: a run folds into header, thinking, text, a tool card '
      'with its result, more text and a summary [1012]', () {
    final entries = webworkAiTrailEntries([
      rec('default', 'r1', const WebworkAiRunStarted(
          task: WebworkAiTask.agent, transportId: 'hosted')),
      rec('default', 'r1', const WebworkAiUserPrompt(
          instruction: 'Rename it', contextSectionIds: ['a'], contextLength: 9)),
      rec('default', 'r1', const WebworkAiSystemInit(model: 'm1', tools: ['t'])),
      rec('default', 'r1', const WebworkAiThinkingDelta('Let me ')),
      rec('default', 'r1', const WebworkAiThinkingDelta('think.')),
      rec('default', 'r1', const WebworkAiTextDelta('Reading')),
      rec('default', 'r1', const WebworkAiTextDelta(' it.')),
      rec('default', 'r1', const WebworkAiToolCall(
          callId: 'c1', name: 'webwork_get_section', arguments: {'id': 'a'})),
      rec('default', 'r1', const WebworkAiToolResult(
          callId: 'c1', isError: false, text: 'ok', fullLength: 2)),
      rec('default', 'r1', const WebworkAiTextDelta('Done.')),
      rec('default', 'r1', const WebworkAiUsage(
          inputTokens: 10, outputTokens: 5, costUsd: 0.0012)),
      rec('default', 'r1', const WebworkAiRunEnded(WebworkAiRunOutcome.completed,
          toolCalls: 1, duration: Duration(milliseconds: 1500))),
    ]);

    expect([for (final e in entries) e.kind], [
      WebworkAiTrailEntryKind.run,
      WebworkAiTrailEntryKind.thinking,
      WebworkAiTrailEntryKind.text,
      WebworkAiTrailEntryKind.tool,
      WebworkAiTrailEntryKind.text,
      WebworkAiTrailEntryKind.summary,
    ]);
    final header = entries[0] as WebworkAiTrailRunEntry;
    expect(header.instruction, 'Rename it');
    expect(header.model, 'm1');
    expect(header.task, WebworkAiTask.agent);
    expect((entries[1] as WebworkAiTrailThinkingEntry).text, 'Let me think.');
    expect((entries[2] as WebworkAiTrailTextEntry).text, 'Reading it.');
    final tool = entries[3] as WebworkAiTrailToolEntry;
    expect(tool.status, WebworkAiToolStatus.done);
    expect(tool.argumentsJson, '{\n  "id": "a"\n}');
    expect((entries[4] as WebworkAiTrailTextEntry).text, 'Done.');
    final summary = entries[5] as WebworkAiTrailSummaryEntry;
    expect(summary.line,
        'completed · 1.5 s · 1 tool call · m1 · 10 in · 5 out · \$0.0012');
  });

  test('WONETESTA18-E2: two sessions interleaved keep each run\'s text in one '
      'block [1012]', () {
    final entries = webworkAiTrailEntries([
      rec('default', 'a', const WebworkAiRunStarted(
          task: WebworkAiTask.generate, transportId: 't')),
      rec('chat', 'b', const WebworkAiRunStarted(
          task: WebworkAiTask.agent, transportId: 't')),
      rec('default', 'a', const WebworkAiTextDelta('one ')),
      rec('chat', 'b', const WebworkAiTextDelta('uno ')),
      rec('default', 'a', const WebworkAiTextDelta('two')),
      rec('chat', 'b', const WebworkAiTextDelta('dos')),
    ]);
    final texts = entries.whereType<WebworkAiTrailTextEntry>().toList();
    expect([for (final t in texts) '${t.sessionId}:${t.text}'],
        ['default:one two', 'chat:uno dos']);
  });

  test('WONETESTA18-E3: a running call, a failed call, retries, stalls, '
      'errors and session events [1012]', () {
    final entries = webworkAiTrailEntries([
      rec('chat', null, const WebworkAiSessionOpened(
          sessionId: 'chat', sessionKind: WebworkAiSessionKind.internal)),
      rec('chat', 'r', const WebworkAiRunStarted(
          task: WebworkAiTask.agent, transportId: 't')),
      rec('chat', 'r', const WebworkAiToolCall(callId: 'x', name: 'a')),
      rec('chat', 'r', const WebworkAiToolCall(callId: 'y', name: 'b')),
      rec('chat', 'r', const WebworkAiToolResult(
          callId: 'y', isError: true, text: 'E_NOT_FOUND', fullLength: 11)),
      rec('chat', 'r', const WebworkAiRetry(
          attempt: 2, delay: Duration(seconds: 3), cause: 'overloaded')),
      rec('chat', 'r', const WebworkAiStall(Duration(seconds: 120))),
      rec('chat', 'r', const WebworkAiRunError(
          WebworkAiTransportErrorKind.timeout, 'No answer.')),
      rec('chat', 'r', const WebworkAiRunEnded(WebworkAiRunOutcome.timeout)),
      rec('chat', null, const WebworkAiSessionClosed(
          WebworkAiSessionCloseReason.failed, message: 'stopped')),
    ]);
    final tools = entries.whereType<WebworkAiTrailToolEntry>().toList();
    expect([for (final t in tools) t.status],
        [WebworkAiToolStatus.running, WebworkAiToolStatus.failed]);
    final notices = entries.whereType<WebworkAiTrailNoticeEntry>().toList();
    expect([for (final n in notices) n.noticeKind], [
      WebworkAiTrailNoticeKind.session,
      WebworkAiTrailNoticeKind.retry,
      WebworkAiTrailNoticeKind.stall,
      WebworkAiTrailNoticeKind.error,
      WebworkAiTrailNoticeKind.session,
    ]);
    expect(notices[1].message, 'Retrying (attempt 2) in 3 s: overloaded.');
    expect([for (final n in notices) n.isError],
        [false, false, true, true, true]);
    expect(entries.last.plainText, 'Session chat failed: stopped.');
  });

  test('WONETESTA18-E4: every entry has plain text for Copy [1012]', () {
    final entries = webworkAiTrailEntries([
      rec('default', 'r', const WebworkAiRunStarted(
          task: WebworkAiTask.summarize, transportId: 'hosted')),
      rec('default', 'r', const WebworkAiUserPrompt(instruction: 'Sum up')),
      rec('default', 'r', const WebworkAiThinkingDelta('hmm')),
      rec('default', 'r', const WebworkAiToolCall(
          callId: 'c', name: 'n', arguments: {'k': 1})),
      rec('default', 'r', const WebworkAiToolResult(
          callId: 'c', isError: false, text: 'v', fullLength: 1)),
    ]);
    expect(entries[0].plainText, startsWith('summarize via hosted — '));
    expect(entries[0].plainText, endsWith('User: Sum up'));
    expect(entries[1].plainText, 'Thinking:\nhmm');
    expect(entries[2].plainText, 'Tool n {\n  "k": 1\n}\nResult: v');
  });
}
